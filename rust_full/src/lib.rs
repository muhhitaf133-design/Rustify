pub mod api;
pub mod audio_backend;
pub mod frb_generated;
pub mod models;
#[path = "../../rust/src/net_dns.rs"]
pub(crate) mod net_dns;
pub mod storage;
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
    let repaint_cb = Arc::new(move || {
        if let Ok(guard) = ctx_slot_cb.lock() {
            if let Some(ctx) = guard.as_ref() {
                ctx.request_repaint();
            }
        }
    });

    let audio = Arc::new(AudioController::new_android(vm, repaint_cb));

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
            Ok(Box::new(RustifyFullApp::new(cc, rt, storage, audio)))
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
    use crate::models::{greeting_for_now, today_quote};

    #[test]
    fn quote_and_greeting_non_empty() {
        let (q, a) = today_quote();
        assert!(!q.is_empty());
        assert!(!a.is_empty());
        assert!(!greeting_for_now().is_empty());
    }
}
