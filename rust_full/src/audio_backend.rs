use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex};

#[derive(Debug, Clone, Default)]
pub struct AudioStatus {
    pub is_playing: bool,
    pub is_loading: bool,
    pub paused_by_user: bool,
    pub position_ms: i64,
    pub duration_ms: i64,
    pub active_gen: u64,
    pub completed_gen: u64,
    pub speed: f32,
    pub error: Option<String>,
}

#[allow(dead_code)]
enum AudioCmd {
    PlayUrl { url: String, generation: u64 },
    TogglePause,
    SetPaused(bool),
    SeekMs(i64),
    SetVolume(f32),
    SetSpeed(f32),
    Stop,
}

pub struct AudioController {
    tx: Sender<AudioCmd>,
    pub status: Arc<Mutex<AudioStatus>>,
}

impl AudioController {
    pub fn play_url(&self, url: String, generation: u64) {
        if let Ok(mut st) = self.status.lock() {
            st.is_loading = true;
            st.is_playing = false;
            st.paused_by_user = false;
            st.position_ms = 0;
            st.duration_ms = 0;
            st.active_gen = generation;
            st.error = None;
        }
        let _ = self.tx.send(AudioCmd::PlayUrl { url, generation });
    }

    pub fn toggle_pause(&self) {
        let _ = self.tx.send(AudioCmd::TogglePause);
    }

    pub fn set_paused(&self, paused: bool) {
        let _ = self.tx.send(AudioCmd::SetPaused(paused));
    }

    pub fn seek_ms(&self, ms: i64) {
        if let Ok(mut st) = self.status.lock() {
            st.position_ms = ms.max(0);
        }
        let _ = self.tx.send(AudioCmd::SeekMs(ms.max(0)));
    }

    pub fn set_volume(&self, vol: f32) {
        let _ = self.tx.send(AudioCmd::SetVolume(vol.clamp(0.0, 1.0)));
    }

    pub fn set_speed(&self, speed: f32) {
        let s = speed.clamp(0.5, 2.0);
        if let Ok(mut st) = self.status.lock() {
            st.speed = s;
        }
        let _ = self.tx.send(AudioCmd::SetSpeed(s));
    }

    pub fn stop(&self) {
        let _ = self.tx.send(AudioCmd::Stop);
    }

    pub fn snapshot(&self) -> AudioStatus {
        self.status
            .lock()
            .map(|s| s.clone())
            .unwrap_or_else(|_| AudioStatus {
                speed: 1.0,
                ..Default::default()
            })
    }
}

#[cfg(target_os = "android")]
mod android_impl {
    use super::*;
    use jni::objects::{GlobalRef, JObject, JValue};
    use jni::{AttachGuard, JavaVM};
    use std::sync::mpsc::Receiver;
    use std::time::Duration;

    impl AudioController {
        pub fn new_android(vm: Arc<JavaVM>, activity_raw: *mut std::ffi::c_void, repaint_cb: Arc<dyn Fn() + Send + Sync>) -> Self {
            let (tx, rx) = mpsc::channel::<AudioCmd>();
            let status = Arc::new(Mutex::new(AudioStatus {
                speed: 1.0,
                ..Default::default()
            }));
            let status_bg = status.clone();
            let act_addr = activity_raw as usize;

            std::thread::Builder::new()
                .name("rustify-mediaplayer".to_string())
                .spawn(move || {
                    run_android_audio_loop(vm, act_addr, rx, status_bg, repaint_cb);
                })
                .ok();

            Self { tx, status }
        }
    }

    fn clear_jni_exception(env: &mut AttachGuard<'_>) -> Option<String> {
        if env.exception_check().unwrap_or(false) {
            let msg = env
                .exception_occurred()
                .ok()
                .and_then(|exc| {
                    let _ = env.exception_clear();
                    env.call_method(&exc, "toString", "()Ljava/lang/String;", &[])
                        .ok()
                        .and_then(|v| v.l().ok())
                        .and_then(|o| {
                            env.get_string((&o).into())
                                .ok()
                                .map(|s| s.to_string_lossy().into_owned())
                        })
                })
                .unwrap_or_else(|| "MediaPlayer error".to_string());
            let _ = env.exception_clear();
            Some(msg)
        } else {
            None
        }
    }

    fn apply_audio_attributes(env: &mut AttachGuard<'_>, mp: &JObject<'_>) {
        if let Ok(builder) = env.new_object("android/media/AudioAttributes$Builder", "()V", &[]) {
            if let Ok(b1) = env.call_method(
                &builder,
                "setUsage",
                "(I)Landroid/media/AudioAttributes$Builder;",
                &[JValue::Int(1)],
            ) {
                if let Ok(b1o) = b1.l() {
                    if let Ok(b2) = env.call_method(
                        &b1o,
                        "setContentType",
                        "(I)Landroid/media/AudioAttributes$Builder;",
                        &[JValue::Int(2)],
                    ) {
                        if let Ok(b2o) = b2.l() {
                            if let Ok(attrs) = env.call_method(
                                &b2o,
                                "build",
                                "()Landroid/media/AudioAttributes;",
                                &[],
                            ) {
                                if let Ok(attrs_obj) = attrs.l() {
                                    let _ = env.call_method(
                                        mp,
                                        "setAudioAttributes",
                                        "(Landroid/media/AudioAttributes;)V",
                                        &[JValue::Object(&attrs_obj)],
                                    );
                                }
                            }
                        }
                    }
                }
            }
        }
        let _ = clear_jni_exception(env);
    }

    fn create_mediaplayer(env: &mut AttachGuard<'_>) -> Option<GlobalRef> {
        let obj = env.new_object("android/media/MediaPlayer", "()V", &[]).ok()?;
        apply_audio_attributes(env, &obj);
        env.new_global_ref(obj).ok()
    }

    fn apply_playback_speed(env: &mut AttachGuard<'_>, mp: &JObject<'_>, speed: f32) {
        if (speed - 1.0).abs() < 0.01 {
            // Only force 1.0 if PlaybackParams is supported (API 23+, our minSdk=23)
        }
        if let Ok(params) = env.call_method(
            mp,
            "getPlaybackParams",
            "()Landroid/media/PlaybackParams;",
            &[],
        ) {
            if let Ok(p_obj) = params.l() {
                if let Ok(updated) = env.call_method(
                    &p_obj,
                    "setSpeed",
                    "(F)Landroid/media/PlaybackParams;",
                    &[JValue::Float(speed)],
                ) {
                    if let Ok(up_obj) = updated.l() {
                        let _ = env.call_method(
                            mp,
                            "setPlaybackParams",
                            "(Landroid/media/PlaybackParams;)V",
                            &[JValue::Object(&up_obj)],
                        );
                    }
                }
            }
        }
        let _ = clear_jni_exception(env);
    }

    fn set_data_source_url_or_content(
        env: &mut AttachGuard<'_>,
        mp: &JObject<'_>,
        act_obj: &JObject<'_>,
        url: &str,
    ) -> Result<(), String> {
        if url.starts_with("content://") {
            let j_url = env.new_string(url).map_err(|e| e.to_string())?;
            let j_url_obj: JObject<'_> = j_url.into();
            let uri_val = env
                .call_static_method(
                    "android/net/Uri",
                    "parse",
                    "(Ljava/lang/String;)Landroid/net/Uri;",
                    &[JValue::Object(&j_url_obj)],
                )
                .map_err(|e| e.to_string())?;
            let uri_obj = uri_val.l().map_err(|e| e.to_string())?;
            let _ = env.call_method(
                mp,
                "setDataSource",
                "(Landroid/content/Context;Landroid/net/Uri;)V",
                &[JValue::Object(act_obj), JValue::Object(&uri_obj)],
            );
        } else {
            let j_url = env.new_string(url).map_err(|e| e.to_string())?;
            let j_url_obj: JObject<'_> = j_url.into();
            let _ = env.call_method(
                mp,
                "setDataSource",
                "(Ljava/lang/String;)V",
                &[JValue::Object(&j_url_obj)],
            );
        }
        if let Some(err) = clear_jni_exception(env) {
            return Err(err);
        }
        Ok(())
    }

    fn run_android_audio_loop(
        vm: Arc<JavaVM>,
        act_addr: usize,
        rx: Receiver<AudioCmd>,
        status: Arc<Mutex<AudioStatus>>,
        repaint_cb: Arc<dyn Fn() + Send + Sync>,
    ) {
        let Ok(mut env) = vm.attach_current_thread() else {
            return;
        };
        let Some(mp_ref) = create_mediaplayer(&mut env) else {
            return;
        };
        let act_tmp = unsafe { JObject::from_raw(act_addr as *mut _) };
        let act_ref = env.new_global_ref(&act_tmp).ok();
        std::mem::forget(act_tmp);

        let mut prepared = false;
        let mut current_gen: u64 = 0;
        let mut paused_by_user = false;
        let mut was_playing = false;
        let mut current_volume: f32 = 1.0;
        let mut current_speed: f32 = 1.0;

        loop {
            let cmd = match rx.recv_timeout(Duration::from_millis(180)) {
                Ok(c) => Some(c),
                Err(mpsc::RecvTimeoutError::Timeout) => None,
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            };

            let mut pending = Vec::new();
            if let Some(first) = cmd {
                pending.push(first);
            }
            while let Ok(more) = rx.try_recv() {
                pending.push(more);
            }

            for c in pending {
                let mp = mp_ref.as_obj();
                match c {
                    AudioCmd::PlayUrl { url, generation } => {
                        let latest_queued = status.lock().map(|s| s.active_gen).unwrap_or(generation);
                        if generation < latest_queued {
                            continue;
                        }

                        current_gen = generation;
                        paused_by_user = false;
                        was_playing = false;
                        prepared = false;

                        let _ = env.call_method(mp, "reset", "()V", &[]);
                        let _ = clear_jni_exception(&mut env);
                        apply_audio_attributes(&mut env, mp);

                        let null_obj = JObject::null();
                        let act_jobj = act_ref
                            .as_ref()
                            .map(|g| g.as_obj())
                            .unwrap_or(&null_obj);
                        if let Err(err) = set_data_source_url_or_content(&mut env, mp, act_jobj, &url) {
                            if let Ok(mut st) = status.lock() {
                                st.is_loading = false;
                                st.error = Some(err);
                            }
                            repaint_cb();
                            continue;
                        }

                        let _ = env.call_method(mp, "prepare", "()V", &[]);
                        if let Some(err) = clear_jni_exception(&mut env) {
                            if let Ok(mut st) = status.lock() {
                                st.is_loading = false;
                                st.error = Some(err);
                            }
                            repaint_cb();
                            continue;
                        }

                        let _ = env.call_method(
                            mp,
                            "setVolume",
                            "(FF)V",
                            &[JValue::Float(current_volume), JValue::Float(current_volume)],
                        );
                        if (current_speed - 1.0).abs() >= 0.01 {
                            apply_playback_speed(&mut env, mp, current_speed);
                        }
                        let _ = env.call_method(mp, "start", "()V", &[]);
                        let _ = clear_jni_exception(&mut env);
                        prepared = true;
                        was_playing = true;

                        let dur = env
                            .call_method(mp, "getDuration", "()I", &[])
                            .ok()
                            .and_then(|v| v.i().ok())
                            .unwrap_or(0) as i64;
                        let _ = clear_jni_exception(&mut env);

                        if let Ok(mut st) = status.lock() {
                            if st.active_gen == current_gen {
                                st.is_loading = false;
                                st.is_playing = true;
                                st.paused_by_user = false;
                                st.duration_ms = dur.max(0);
                                st.position_ms = 0;
                                st.speed = current_speed;
                                st.error = None;
                            }
                        }
                        repaint_cb();
                    }
                    AudioCmd::TogglePause => {
                        if !prepared {
                            continue;
                        }
                        let playing = env
                            .call_method(mp, "isPlaying", "()Z", &[])
                            .ok()
                            .and_then(|v| v.z().ok())
                            .unwrap_or(false);
                        let _ = clear_jni_exception(&mut env);
                        if playing {
                            let _ = env.call_method(mp, "pause", "()V", &[]);
                            paused_by_user = true;
                            was_playing = false;
                        } else {
                            let _ = env.call_method(mp, "start", "()V", &[]);
                            paused_by_user = false;
                            was_playing = true;
                        }
                        let _ = clear_jni_exception(&mut env);
                        if let Ok(mut st) = status.lock() {
                            st.is_playing = !paused_by_user;
                            st.paused_by_user = paused_by_user;
                        }
                        repaint_cb();
                    }
                    AudioCmd::SetPaused(pause) => {
                        if !prepared {
                            continue;
                        }
                        if pause {
                            let _ = env.call_method(mp, "pause", "()V", &[]);
                            paused_by_user = true;
                            was_playing = false;
                        } else {
                            let _ = env.call_method(mp, "start", "()V", &[]);
                            paused_by_user = false;
                            was_playing = true;
                        }
                        let _ = clear_jni_exception(&mut env);
                        if let Ok(mut st) = status.lock() {
                            st.is_playing = !pause;
                            st.paused_by_user = pause;
                        }
                        repaint_cb();
                    }
                    AudioCmd::SeekMs(ms) => {
                        if !prepared {
                            continue;
                        }
                        let _ = env.call_method(mp, "seekTo", "(I)V", &[JValue::Int(ms as i32)]);
                        let _ = clear_jni_exception(&mut env);
                        if let Ok(mut st) = status.lock() {
                            st.position_ms = ms;
                        }
                        repaint_cb();
                    }
                    AudioCmd::SetVolume(vol) => {
                        current_volume = vol;
                        if prepared {
                            let _ = env.call_method(
                                mp,
                                "setVolume",
                                "(FF)V",
                                &[JValue::Float(vol), JValue::Float(vol)],
                            );
                            let _ = clear_jni_exception(&mut env);
                        }
                    }
                    AudioCmd::SetSpeed(s) => {
                        current_speed = s;
                        if prepared {
                            apply_playback_speed(&mut env, mp, s);
                            if paused_by_user {
                                let _ = env.call_method(mp, "pause", "()V", &[]);
                                let _ = clear_jni_exception(&mut env);
                            }
                        }
                    }
                    AudioCmd::Stop => {
                        prepared = false;
                        paused_by_user = true;
                        was_playing = false;
                        let _ = env.call_method(mp, "reset", "()V", &[]);
                        let _ = clear_jni_exception(&mut env);
                        if let Ok(mut st) = status.lock() {
                            st.is_playing = false;
                            st.is_loading = false;
                            st.position_ms = 0;
                        }
                        repaint_cb();
                    }
                }
            }

            if prepared {
                let mp = mp_ref.as_obj();
                let playing = env
                    .call_method(mp, "isPlaying", "()Z", &[])
                    .ok()
                    .and_then(|v| v.z().ok())
                    .unwrap_or(false);
                let pos = env
                    .call_method(mp, "getCurrentPosition", "()I", &[])
                    .ok()
                    .and_then(|v| v.i().ok())
                    .unwrap_or(0) as i64;
                let dur = env
                    .call_method(mp, "getDuration", "()I", &[])
                    .ok()
                    .and_then(|v| v.i().ok())
                    .unwrap_or(0) as i64;
                let _ = clear_jni_exception(&mut env);

                let finished = was_playing && !playing && !paused_by_user && dur > 2000 && pos + 1200 >= dur;
                if playing {
                    was_playing = true;
                }

                let mut changed = false;
                if let Ok(mut st) = status.lock() {
                    if st.active_gen == current_gen {
                        if st.is_playing != playing || (st.position_ms - pos).abs() >= 250 {
                            changed = true;
                        }
                        st.is_playing = playing;
                        st.position_ms = pos.max(0);
                        if dur > 0 {
                            st.duration_ms = dur;
                        }
                        if finished && st.completed_gen < current_gen {
                            st.completed_gen = current_gen;
                            prepared = false;
                            was_playing = false;
                            changed = true;
                        }
                    }
                }
                if changed {
                    repaint_cb();
                }
            }
        }

        let _ = env.call_method(mp_ref.as_obj(), "release", "()V", &[]);
        let _ = clear_jni_exception(&mut env);
    }
}

#[cfg(not(target_os = "android"))]
mod desktop_stub {
    use super::*;

    impl AudioController {
        pub fn new_desktop(_repaint_cb: Arc<dyn Fn() + Send + Sync>) -> Self {
            let (tx, rx) = mpsc::channel::<AudioCmd>();
            let status = Arc::new(Mutex::new(AudioStatus {
                speed: 1.0,
                ..Default::default()
            }));
            let status_bg = status.clone();
            std::thread::spawn(move || {
                while let Ok(cmd) = rx.recv() {
                    match cmd {
                        AudioCmd::PlayUrl { generation, .. } => {
                            if let Ok(mut st) = status_bg.lock() {
                                st.active_gen = generation;
                                st.is_loading = false;
                                st.is_playing = true;
                                st.duration_ms = 180_000;
                            }
                        }
                        AudioCmd::TogglePause => {
                            if let Ok(mut st) = status_bg.lock() {
                                st.is_playing = !st.is_playing;
                            }
                        }
                        AudioCmd::SetPaused(p) => {
                            if let Ok(mut st) = status_bg.lock() {
                                st.is_playing = !p;
                            }
                        }
                        AudioCmd::SeekMs(ms) => {
                            if let Ok(mut st) = status_bg.lock() {
                                st.position_ms = ms;
                            }
                        }
                        AudioCmd::SetSpeed(s) => {
                            if let Ok(mut st) = status_bg.lock() {
                                st.speed = s;
                            }
                        }
                        AudioCmd::Stop => {
                            if let Ok(mut st) = status_bg.lock() {
                                st.is_playing = false;
                            }
                        }
                        AudioCmd::SetVolume(_) => {}
                    }
                }
            });
            Self { tx, status }
        }
    }
}
