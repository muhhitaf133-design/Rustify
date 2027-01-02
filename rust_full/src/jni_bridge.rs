use crate::models::Song;
use std::sync::{Mutex, OnceLock};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MediaAction {
    PlayPause,
    Next,
    Previous,
    Stop,
}

static PENDING_MEDIA_ACTIONS: OnceLock<Mutex<Vec<MediaAction>>> = OnceLock::new();
static REPAINT_CB: OnceLock<Box<dyn Fn() + Send + Sync>> = OnceLock::new();

pub fn push_media_action(action: MediaAction) {
    let q = PENDING_MEDIA_ACTIONS.get_or_init(|| Mutex::new(Vec::new()));
    if let Ok(mut guard) = q.lock() {
        guard.push(action);
    }
    if let Some(cb) = REPAINT_CB.get() {
        cb();
    }
}

pub fn set_repaint_hook(cb: Box<dyn Fn() + Send + Sync>) {
    let _ = REPAINT_CB.set(cb);
}

pub fn drain_media_actions() -> Vec<MediaAction> {
    let Some(q) = PENDING_MEDIA_ACTIONS.get() else {
        return Vec::new();
    };
    let Ok(mut guard) = q.lock() else {
        return Vec::new();
    };
    std::mem::take(&mut *guard)
}

#[cfg(target_os = "android")]
mod android_jni {
    use super::*;
    use jni::objects::{GlobalRef, JObject, JString, JValue};
    use jni::sys::jint;
    use jni::{JNIEnv, JavaVM};
    use std::sync::Arc;

    static VM: OnceLock<Arc<JavaVM>> = OnceLock::new();
    static ACTIVITY: OnceLock<GlobalRef> = OnceLock::new();

    pub fn init(vm: Arc<JavaVM>, activity_raw: *mut std::ffi::c_void) {
        let _ = VM.set(vm.clone());
        if let Ok(mut env) = vm.attach_current_thread() {
            let obj = unsafe { JObject::from_raw(activity_raw.cast()) };
            if let Ok(gref) = env.new_global_ref(&obj) {
                let _ = ACTIVITY.set(gref);
            }
            std::mem::forget(obj);
        }
    }

    fn clear_exc(env: &mut jni::AttachGuard<'_>) -> Option<String> {
        if env.exception_check().unwrap_or(false) {
            let msg = env
                .exception_occurred()
                .ok()
                .and_then(|e| {
                    let _ = env.exception_clear();
                    env.call_method(&e, "getMessage", "()Ljava/lang/String;", &[])
                        .ok()
                        .and_then(|v| v.l().ok())
                        .and_then(|o| {
                            env.get_string((&o).into())
                                .ok()
                                .map(|s| s.to_string_lossy().into_owned())
                        })
                })
                .unwrap_or_else(|| "Android native error".to_string());
            let _ = env.exception_clear();
            Some(msg)
        } else {
            None
        }
    }

    fn with_activity<T, F>(f: F) -> Result<T, String>
    where
        F: FnOnce(&mut jni::AttachGuard<'_>, &JObject<'_>) -> Result<T, String>,
    {
        let vm = VM.get().ok_or_else(|| "JavaVM not initialized".to_string())?;
        let act = ACTIVITY
            .get()
            .ok_or_else(|| "Activity ref not initialized".to_string())?;
        let mut env = vm
            .attach_current_thread()
            .map_err(|e| format!("JNI attach failed: {e}"))?;
        let res = f(&mut env, act.as_obj());
        if let Some(err) = clear_exc(&mut env) {
            return Err(err);
        }
        res
    }

    pub fn is_android_tv() -> bool {
        with_activity(|env, act| {
            let val = env
                .call_method(act, "isAndroidTv", "()Z", &[])
                .map_err(|e| e.to_string())?
                .z()
                .unwrap_or(false);
            Ok(val)
        })
        .unwrap_or(false)
    }

    pub fn set_tv_orientation(tv: bool) {
        let _ = with_activity(|env, act| {
            let _ = env.call_method(
                act,
                "setOrientationForTv",
                "(Z)V",
                &[JValue::Bool(if tv { 1 } else { 0 })],
            );
            Ok(())
        });
    }

    pub fn request_media_permissions() {
        let _ = with_activity(|env, act| {
            let _ = env.call_method(act, "requestMediaPermissions", "()V", &[]);
            Ok(())
        });
    }

    pub fn set_clipboard(text: &str) -> Result<(), String> {
        with_activity(|env, act| {
            let j_s = env.new_string(text).map_err(|e| e.to_string())?;
            let j_obj: JObject<'_> = j_s.into();
            env.call_method(
                act,
                "setClipboardText",
                "(Ljava/lang/String;)V",
                &[JValue::Object(&j_obj)],
            )
            .map_err(|e| e.to_string())?;
            Ok(())
        })
    }

    pub fn get_clipboard() -> Result<String, String> {
        with_activity(|env, act| {
            let obj = env
                .call_method(act, "getClipboardText", "()Ljava/lang/String;", &[])
                .map_err(|e| e.to_string())?
                .l()
                .map_err(|e| e.to_string())?;
            if obj.is_null() {
                return Ok(String::new());
            }
            let jstr: JString<'_> = obj.into();
            let s = env
                .get_string(&jstr)
                .map_err(|e| e.to_string())?
                .to_string_lossy()
                .into_owned();
            Ok(s)
        })
    }

    pub fn scan_local_audio() -> Result<Vec<Song>, String> {
        let raw_json = with_activity(|env, act| {
            let obj = env
                .call_method(act, "scanLocalAudioJson", "()Ljava/lang/String;", &[])
                .map_err(|e| e.to_string())?
                .l()
                .map_err(|e| e.to_string())?;
            if obj.is_null() {
                return Ok("[]".to_string());
            }
            let jstr: JString<'_> = obj.into();
            let s = env
                .get_string(&jstr)
                .map_err(|e| e.to_string())?
                .to_string_lossy()
                .into_owned();
            Ok(s)
        })?;
        let items: Vec<serde_json::Value> = serde_json::from_str(&raw_json).unwrap_or_default();
        let mut songs = Vec::with_capacity(items.len());
        for it in items {
            let id = it["id"].as_str().unwrap_or_default().to_string();
            let title = it["title"].as_str().unwrap_or("Audio Lokal").to_string();
            let artist = it["artist"].as_str().unwrap_or("Artis Lokal").to_string();
            let album = it["album"].as_str().map(str::to_string);
            let dur = it["durationSecs"].as_i64().unwrap_or(0);
            let content_uri = it["contentUri"].as_str().map(str::to_string);
            let file_path = it["path"].as_str().map(str::to_string);
            let chosen_path = content_uri.or(file_path);
            if id.is_empty() || chosen_path.is_none() {
                continue;
            }
            songs.push(Song {
                id,
                title,
                artist,
                album,
                thumbnail_url: String::new(),
                duration_secs: dur,
                local_path: chosen_path,
            });
        }
        Ok(songs)
    }

    pub fn export_backup_to_downloads(filename: &str, content: &str) -> Result<String, String> {
        with_activity(|env, act| {
            let jf = env.new_string(filename).map_err(|e| e.to_string())?;
            let jc = env.new_string(content).map_err(|e| e.to_string())?;
            let jfo: JObject<'_> = jf.into();
            let jco: JObject<'_> = jc.into();
            let out = env
                .call_method(
                    act,
                    "exportBackupToDownloads",
                    "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(&jfo), JValue::Object(&jco)],
                )
                .map_err(|e| e.to_string())?
                .l()
                .map_err(|e| e.to_string())?;
            if out.is_null() {
                return Err("Gagal menyimpan cadangan ke Download".to_string());
            }
            let jstr: JString<'_> = out.into();
            let s = env
                .get_string(&jstr)
                .map_err(|e| e.to_string())?
                .to_string_lossy()
                .into_owned();
            Ok(s)
        })
    }

    pub fn import_backup_from_downloads(filename: &str) -> Result<String, String> {
        with_activity(|env, act| {
            let jf = env.new_string(filename).map_err(|e| e.to_string())?;
            let jfo: JObject<'_> = jf.into();
            let out = env
                .call_method(
                    act,
                    "importBackupFromDownloads",
                    "(Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(&jfo)],
                )
                .map_err(|e| e.to_string())?
                .l()
                .map_err(|e| e.to_string())?;
            if out.is_null() {
                return Err("File cadangan belum ditemukan di Download/Rustify".to_string());
            }
            let jstr: JString<'_> = out.into();
            let s = env
                .get_string(&jstr)
                .map_err(|e| e.to_string())?
                .to_string_lossy()
                .into_owned();
            Ok(s)
        })
    }

    pub fn decode_to_pcm(input: &str, output: &str) -> Result<(u32, u8), String> {
        let info = with_activity(|env, act| {
            let ji = env.new_string(input).map_err(|e| e.to_string())?;
            let jo = env.new_string(output).map_err(|e| e.to_string())?;
            let jio: JObject<'_> = ji.into();
            let joo: JObject<'_> = jo.into();
            let out = env
                .call_method(
                    act,
                    "decodeToPcmJson",
                    "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(&jio), JValue::Object(&joo)],
                )
                .map_err(|e| e.to_string())?
                .l()
                .map_err(|e| e.to_string())?;
            if out.is_null() {
                return Err("Decoder mengembalikan hasil kosong".to_string());
            }
            let jstr: JString<'_> = out.into();
            let s = env
                .get_string(&jstr)
                .map_err(|e| e.to_string())?
                .to_string_lossy()
                .into_owned();
            Ok(s)
        })?;
        let v: serde_json::Value =
            serde_json::from_str(&info).map_err(|e| format!("Decode info invalid: {e}"))?;
        let rate = v["rate"].as_u64().unwrap_or(44100) as u32;
        let ch = v["channels"].as_u64().unwrap_or(2) as u8;
        Ok((rate, ch))
    }

    pub fn save_to_music(path: &str, name: &str, folder: &str) -> Result<String, String> {
        with_activity(|env, act| {
            let jp = env.new_string(path).map_err(|e| e.to_string())?;
            let jn = env.new_string(name).map_err(|e| e.to_string())?;
            let jf = env.new_string(folder).map_err(|e| e.to_string())?;
            let jpo: JObject<'_> = jp.into();
            let jno: JObject<'_> = jn.into();
            let jfo: JObject<'_> = jf.into();
            let out = env
                .call_method(
                    act,
                    "saveToMusic",
                    "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;",
                    &[JValue::Object(&jpo), JValue::Object(&jno), JValue::Object(&jfo)],
                )
                .map_err(|e| e.to_string())?
                .l()
                .map_err(|e| e.to_string())?;
            if out.is_null() {
                return Err("Gagal menyimpan MP3 ke Music".to_string());
            }
            let jstr: JString<'_> = out.into();
            let s = env
                .get_string(&jstr)
                .map_err(|e| e.to_string())?
                .to_string_lossy()
                .into_owned();
            Ok(s)
        })
    }

    pub fn update_download_notification(title: &str, progress: i32, count: i32) {
        let _ = with_activity(|env, act| {
            let jt = env.new_string(title).map_err(|e| e.to_string())?;
            let jto: JObject<'_> = jt.into();
            let _ = env.call_method(
                act,
                "updateDownloadNotification",
                "(Ljava/lang/String;II)V",
                &[JValue::Object(&jto), JValue::Int(progress), JValue::Int(count)],
            );
            Ok(())
        });
    }

    pub fn stop_download_notification() {
        let _ = with_activity(|env, act| {
            let _ = env.call_method(act, "stopDownloadNotification", "()V", &[]);
            Ok(())
        });
    }

    pub fn update_media_notification(title: &str, artist: &str, is_playing: bool) {
        let _ = with_activity(|env, act| {
            let jt = env.new_string(title).map_err(|e| e.to_string())?;
            let ja = env.new_string(artist).map_err(|e| e.to_string())?;
            let jto: JObject<'_> = jt.into();
            let jao: JObject<'_> = ja.into();
            let _ = env.call_method(
                act,
                "updateMediaNotification",
                "(Ljava/lang/String;Ljava/lang/String;Z)V",
                &[
                    JValue::Object(&jto),
                    JValue::Object(&jao),
                    JValue::Bool(if is_playing { 1 } else { 0 }),
                ],
            );
            Ok(())
        });
    }

    pub fn clear_media_notification() {
        let _ = with_activity(|env, act| {
            let _ = env.call_method(act, "clearMediaNotification", "()V", &[]);
            Ok(())
        });
    }

    #[no_mangle]
    pub extern "C" fn Java_com_fatzreal_ytm_1rust_1player_RustifyNativeActivity_nativeOnMediaCommand(
        _env: JNIEnv<'_>,
        _class: JObject<'_>,
        code: jint,
    ) {
        let act = match code {
            1 => MediaAction::PlayPause,
            2 => MediaAction::Next,
            3 => MediaAction::Previous,
            4 => MediaAction::Stop,
            _ => return,
        };
        push_media_action(act);
    }
}

#[cfg(not(target_os = "android"))]
mod desktop_jni {
    use super::*;

    pub fn is_android_tv() -> bool {
        false
    }
    pub fn set_tv_orientation(_tv: bool) {}
    pub fn request_media_permissions() {}
    pub fn set_clipboard(_text: &str) -> Result<(), String> {
        Ok(())
    }
    pub fn get_clipboard() -> Result<String, String> {
        Ok(String::new())
    }
    pub fn scan_local_audio() -> Result<Vec<Song>, String> {
        Ok(Vec::new())
    }
    pub fn export_backup_to_downloads(filename: &str, _content: &str) -> Result<String, String> {
        Ok(format!("Download/Rustify/{filename}"))
    }
    pub fn import_backup_from_downloads(_filename: &str) -> Result<String, String> {
        Err("Hanya tersedia di Android".to_string())
    }
    pub fn decode_to_pcm(_input: &str, _output: &str) -> Result<(u32, u8), String> {
        Err("Hanya tersedia di Android".to_string())
    }
    pub fn save_to_music(_path: &str, name: &str, folder: &str) -> Result<String, String> {
        Ok(format!("Music/Rustify/{folder}/{name}"))
    }
    pub fn update_download_notification(_title: &str, _progress: i32, _count: i32) {}
    pub fn stop_download_notification() {}
    pub fn update_media_notification(_title: &str, _artist: &str, _is_playing: bool) {}
    pub fn clear_media_notification() {}
}

#[cfg(target_os = "android")]
pub use android_jni::*;
#[cfg(not(target_os = "android"))]
pub use desktop_jni::*;
