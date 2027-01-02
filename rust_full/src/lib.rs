pub mod api;
pub mod audio_backend;
pub mod frb_generated;
pub mod jni_bridge;
pub mod models;
#[path = "../../rust/src/net_dns.rs"]
pub(crate) mod net_dns;
pub mod splash;
pub mod storage;
pub mod theme;
pub mod ui;

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "C" fn android_main(app: android_activity::AndroidApp) {
    use crate::audio_backend::AudioController;
    use crate::storage::AppStorage;
    use crate::ui::RustifyFullApp;
    use std::path::PathBuf;
    use std::sync::{Arc, Mutex};

    android_logger::init_once(
        android_logger::Config::default()
            .with_max_level(log::LevelFilter::Info)
            .with_tag("RustifyFull"),
    );

    let vm = Arc::new(
        unsafe { jni::JavaVM::from_raw(app.vm_as_ptr().cast()) }
            .expect("Failed to attach JavaVM"),
    );
    let activity_raw = app.activity_as_ptr();
    jni_bridge::init(vm.clone(), activity_raw);

    let files_dir = resolve_android_files_dir(&vm, &app).unwrap_or_else(|| {
        app.internal_data_path()
            .unwrap_or_else(|| PathBuf::from("/data/local/tmp/rustify_full"))
    });
    let storage = Arc::new(AppStorage::new(files_dir));
    let _ = api::youtube::init_youtube_client(storage.cache_dir.to_string_lossy().to_string());

    let rt = Arc::new(
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .expect("Failed to create Tokio runtime"),
    );

    let ctx_slot: Arc<Mutex<Option<eframe::egui::Context>>> = Arc::new(Mutex::new(None));
    let ctx_slot_cb = ctx_slot.clone();
    let repaint_cb: Arc<dyn Fn() + Send + Sync> = Arc::new(move || {
        if let Ok(guard) = ctx_slot_cb.lock() {
            if let Some(ctx) = guard.as_ref() {
                ctx.request_repaint();
            }
        }
    });
    let repaint_jni = repaint_cb.clone();
    jni_bridge::set_repaint_hook(Box::new(move || repaint_jni()));

    let audio = Arc::new(AudioController::new_android(
        vm,
        activity_raw,
        repaint_cb,
    ));
    let is_tv = jni_bridge::is_android_tv();

    let options = eframe::NativeOptions {
        android_app: Some(app),
        renderer: eframe::Renderer::Glow,
        ..Default::default()
    };

    let _ = eframe::run_native(
        "Rustify",
        options,
        Box::new(move |cc| {
            if let Ok(mut guard) = ctx_slot.lock() {
                *guard = Some(cc.egui_ctx.clone());
            }
            Ok(Box::new(RustifyFullApp::new(cc, rt, storage, audio, is_tv)))
        }),
    );
}

#[cfg(target_os = "android")]
fn resolve_android_files_dir(
    vm: &jni::JavaVM,
    app: &android_activity::AndroidApp,
) -> Option<std::path::PathBuf> {
    let mut env = vm.attach_current_thread().ok()?;
    let act_obj = unsafe { jni::objects::JObject::from_raw(app.activity_as_ptr().cast()) };
    let dir_obj = env
        .call_method(&act_obj, "getFilesDir", "()Ljava/io/File;", &[])
        .ok()?
        .l()
        .ok()?;
    let path_jstr = env
        .call_method(&dir_obj, "getAbsolutePath", "()Ljava/lang/String;", &[])
        .ok()?
        .l()
        .ok()?;
    let jstr: jni::objects::JString = path_jstr.into();
    let s = env.get_string(&jstr).ok()?.to_string_lossy().into_owned();
    std::mem::forget(act_obj);
    Some(std::path::PathBuf::from(s))
}

#[cfg(test)]
mod tests {
    use crate::models::{greeting_for_now, today_quote, AppSettings, LocalPlaylist, LyricLine, Song};
    use crate::storage::{AppStorage, VaultData};
    use crate::theme::{AppFontStyle, AppThemeStyle, RustifyPalette};
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn quote_and_greeting_non_empty() {
        let (q, a) = today_quote();
        assert!(!q.is_empty());
        assert!(!a.is_empty());
        assert!(!greeting_for_now().is_empty());
    }

    #[test]
    fn all_nine_palettes_and_three_fonts_valid() {
        for (style, name, _, _) in AppThemeStyle::SETTINGS_ORDER {
            assert!(!name.is_empty());
            assert_eq!(AppThemeStyle::from_name(style.as_name()), style);
            let p = RustifyPalette::from_style(style);
            assert_ne!(p.text_primary, p.bg);
        }
        for font in AppFontStyle::ALL {
            assert_eq!(AppFontStyle::from_name(font.as_name()), font);
            assert!(!font.display_name().is_empty());
        }
    }

    #[test]
    fn parse_lrc_timestamps_sorted() {
        let raw = "[00:45.20]Second line\n[00:12.34]First line\n[bad]ignore\n[01:05.5]Third line";
        let lines = LyricLine::parse_lrc(raw);
        assert_eq!(lines.len(), 3);
        assert_eq!(lines[0].text, "First line");
        assert_eq!(lines[0].timestamp_ms, 12_340);
        assert_eq!(lines[1].text, "Second line");
        assert_eq!(lines[1].timestamp_ms, 45_200);
        assert_eq!(lines[2].text, "Third line");
        assert_eq!(lines[2].timestamp_ms, 65_500);
    }

    #[test]
    fn rustify_backup_v5_roundtrip() {
        let ts = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let root = std::env::temp_dir().join(format!("rustify_full_test_{ts}"));
        let storage = AppStorage::new(root.clone());

        let mut v1 = VaultData::default();
        v1.upsert_song(Song {
            id: "vid123".into(),
            title: "Test Track".into(),
            artist: "Test Artist".into(),
            album: None,
            thumbnail_url: "https://example.com/a.jpg".into(),
            duration_secs: 185,
            local_path: None,
        });
        v1.favorites.push("vid123".into());
        v1.playlists.insert(
            "pl1".into(),
            LocalPlaylist {
                id: "pl1".into(),
                name: "Favorit Pagi".into(),
                song_ids: vec!["vid123".into()],
                created_at_ms: 1_700_000_000_000,
                cover_url: None,
                source: "local".into(),
            },
        );
        let mut s = AppSettings::default();
        s.theme_style = AppThemeStyle::Ocean;
        s.font_style = AppFontStyle::PlusJakarta;
        s.playback_speed = 1.25;
        v1.set_settings(&s);

        let exported = storage.export_full_backup_json(&v1);
        assert!(exported.contains("\"rustify_backup_v5\""));

        let mut v2 = VaultData::default();
        let (pls, favs, songs) = storage.merge_backup_json(&mut v2, &exported).unwrap();
        assert_eq!(pls, 1);
        assert_eq!(favs, 1);
        assert_eq!(songs, 1);
        let parsed = v2.parsed_settings();
        assert_eq!(parsed.theme_style, AppThemeStyle::Ocean);
        assert_eq!(parsed.font_style, AppFontStyle::PlusJakarta);
        assert!((parsed.playback_speed - 1.25).abs() < 1e-3);

        let _ = std::fs::remove_dir_all(&root);
    }
}
