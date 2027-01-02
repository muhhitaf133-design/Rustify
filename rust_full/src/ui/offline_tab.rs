use crate::audio_backend::AudioStatus;
use crate::models::{Song, SubScreen};
use crate::theme::{alpha_blend, with_alpha, RustifyPalette, SPOTIFY_GREEN};
use crate::ui::widgets::{header_action_icon, section_label, song_tile_row, SongRowEvent};
use crate::ui::RustifyFullApp;
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, ProgressBar, RichText, ScrollArea, Stroke,
};

fn format_bytes_human(bytes: u64) -> String {
    if bytes < 1024 {
        format!("{bytes} B")
    } else if bytes < 1024 * 1024 {
        format!("{:.1} KB", bytes as f64 / 1024.0)
    } else if bytes < 1024 * 1024 * 1024 {
        format!("{:.1} MB", bytes as f64 / (1024.0 * 1024.0))
    } else {
        format!("{:.2} GB", bytes as f64 / (1024.0 * 1024.0 * 1024.0))
    }
}

pub fn render(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
) {
    let live_tint = app.live_tint(p);
    let storage_bytes = app.storage.offline_storage_bytes();

    ui.horizontal(|ui| {
        ui.vertical(|ui| {
            ui.label(
                RichText::new("Offline")
                    .size(25.0)
                    .strong()
                    .color(p.text_primary),
            );
            ui.label(
                RichText::new(format!("Cache Unduhan: {}", format_bytes_human(storage_bytes)))
                    .size(11.5)
                    .color(p.text_secondary),
            );
        });
        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
            if header_action_icon(ui, "⚙", "Pengaturan", false, p) {
                app.subscreen = SubScreen::Settings;
            }
            ui.add_space(6.0);
            if header_action_icon(ui, "↻ HP", "Scan Musik di HP", app.scanning_local, p) {
                app.scan_local_audio(true, ctx.clone());
            }
            ui.add_space(6.0);
            if header_action_icon(ui, "MP3", "Ekspor ke Music/Rustify", app.exporting_mp3, p) {
                let dls = app.downloaded_songs();
                app.export_mp3_songs(dls, "Rustify".to_string(), ctx.clone());
            }
        });
    });

    ui.add_space(10.0);

    // Filter Pills: 0 = Semua, 1 = Unduhan, 2 = Musik HP
    ui.horizontal(|ui| {
        let all_n = app.all_offline_songs().len();
        let dl_n = app.downloaded_songs().len();
        let loc_n = app.local_device_songs.len();
        for (idx, lbl) in [
            (0usize, format!("Semua ({all_n})")),
            (1usize, format!("Unduhan ({dl_n})")),
            (2usize, format!("Musik HP ({loc_n})")),
        ] {
            let active = app.offline_filter == idx;
            if ui
                .add(
                    egui::Button::new(
                        RichText::new(lbl)
                            .size(12.2)
                            .strong()
                            .color(if active { Color32::WHITE } else { p.text_secondary }),
                    )
                    .fill(if active { live_tint } else { p.surface_elevated })
                    .corner_radius(CornerRadius::same(16)),
                )
                .clicked()
            {
                app.offline_filter = idx;
            }
            ui.add_space(4.0);
        }
    });

    ui.add_space(10.0);

    ScrollArea::vertical()
        .id_salt("offline_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            // Active downloads
            if !app.active_downloads.is_empty() {
                section_label(
                    ui,
                    &format!("Sedang mengunduh ({})", app.active_downloads.len()),
                    p,
                );
                let active_list: Vec<_> = app.active_downloads.values().cloned().collect();
                for dl in active_list {
                    egui::Frame::new()
                        .fill(p.surface)
                        .stroke(Stroke::new(0.75_f32, with_alpha(live_tint, 0.45)))
                        .corner_radius(CornerRadius::same(12))
                        .inner_margin(Margin::symmetric(12, 10))
                        .show(ui, |ui| {
                            ui.label(
                                RichText::new(&dl.song.title)
                                    .size(13.0)
                                    .strong()
                                    .color(p.text_primary),
                            );
                            ui.add_space(4.0);
                            ui.add(
                                ProgressBar::new(dl.progress.clamp(0.02, 1.0))
                                    .show_percentage()
                                    .fill(live_tint),
                            );
                        });
                    ui.add_space(6.0);
                }
            }

            // Failed downloads with Retry button
            if !app.failed_downloads.is_empty() {
                section_label(ui, "Unduhan gagal", p);
                let failed = app.failed_downloads.clone();
                for (song, err) in failed {
                    egui::Frame::new()
                        .fill(p.surface)
                        .stroke(Stroke::new(
                            0.75_f32,
                            Color32::from_rgba_unmultiplied(239, 68, 68, 120),
                        ))
                        .corner_radius(CornerRadius::same(12))
                        .inner_margin(Margin::symmetric(12, 9))
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.vertical(|ui| {
                                    ui.label(
                                        RichText::new(&song.title)
                                            .size(13.0)
                                            .strong()
                                            .color(p.text_primary),
                                    );
                                    ui.label(
                                        RichText::new(&err)
                                            .size(11.0)
                                            .color(Color32::from_rgb(248, 113, 113)),
                                    );
                                });
                                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                    if ui
                                        .add(
                                            egui::Button::new("Coba Lagi")
                                                .fill(p.accent)
                                                .corner_radius(CornerRadius::same(10)),
                                        )
                                        .clicked()
                                    {
                                        app.start_download(song.clone(), ctx.clone());
                                    }
                                });
                            });
                        });
                    ui.add_space(6.0);
                }
            }

            if app.scanning_local {
                ui.horizontal(|ui| {
                    ui.add(egui::Spinner::new().color(live_tint));
                    ui.label(
                        RichText::new("Memindai file audio di perangkat...")
                            .size(12.5)
                            .color(p.text_secondary),
                    );
                });
                ui.add_space(8.0);
            }

            if let Some(err) = app.local_scan_error.clone() {
                egui::Frame::new()
                    .fill(p.surface)
                    .corner_radius(CornerRadius::same(12))
                    .inner_margin(Margin::symmetric(12, 9))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new(format!("Scan HP: {err}"))
                                .size(12.0)
                                .color(p.text_secondary),
                        );
                    });
                ui.add_space(8.0);
            }

            let list: Vec<Song> = match app.offline_filter {
                1 => app.downloaded_songs(),
                2 => app.local_device_songs.clone(),
                _ => app.all_offline_songs(),
            };

            if list.is_empty() {
                egui::Frame::new()
                    .fill(p.surface)
                    .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                    .corner_radius(CornerRadius::same(14))
                    .inner_margin(Margin::symmetric(16, 18))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new("Belum ada lagu offline")
                                .size(15.0)
                                .strong()
                                .color(p.text_primary),
                        );
                        ui.add_space(4.0);
                        ui.label(
                            RichText::new("Unduh lagu dari Beranda / Cari, atau tekan '↻ HP' untuk memindai audio MP3/M4A di perangkat Android Anda.")
                                .size(12.5)
                                .color(p.text_secondary),
                        );
                        ui.add_space(10.0);
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("Scan Musik di HP")
                                        .size(12.5)
                                        .strong()
                                        .color(Color32::WHITE),
                                )
                                .fill(live_tint)
                                .corner_radius(CornerRadius::same(12)),
                            )
                            .clicked()
                        {
                            app.scan_local_audio(true, ctx.clone());
                        }
                    });
                return;
            }

            // Bulk Action Bar
            ui.horizontal(|ui| {
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new("▶  Putar Semua")
                                .size(12.5)
                                .strong()
                                .color(Color32::BLACK),
                        )
                        .fill(SPOTIFY_GREEN)
                        .corner_radius(CornerRadius::same(16)),
                    )
                    .clicked()
                {
                    app.play_songs(list.clone(), 0, ctx.clone());
                }
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new("⇄  Acak Offline")
                                .size(12.5)
                                .color(p.text_primary),
                        )
                        .fill(p.surface_elevated)
                        .corner_radius(CornerRadius::same(16)),
                    )
                    .clicked()
                {
                    let mut sh = list.clone();
                    sh.reverse();
                    app.shuffle_enabled = true;
                    app.play_songs(sh, 0, ctx.clone());
                }
            });

            ui.add_space(10.0);

            let current_id = app.current_song().map(|s| s.id.clone());
            let mut delete_song: Option<Song> = None;

            for (idx, s) in list.iter().enumerate() {
                let thumb = app.ensure_thumb(&s.thumbnail_url, Some(&s.id), ctx.clone());
                let is_cur = current_id.as_deref() == Some(s.id.as_str());
                let is_fav = app.is_favorite(&s.id);
                let can_delete = !s.is_local_or_quran();

                match song_tile_row(
                    ui,
                    s,
                    thumb.as_ref(),
                    is_cur,
                    is_cur && status.is_playing,
                    is_fav,
                    true,
                    None,
                    can_delete,
                    live_tint,
                    p,
                ) {
                    SongRowEvent::Play => app.play_songs(list.clone(), idx, ctx.clone()),
                    SongRowEvent::ToggleFav => app.toggle_favorite(s),
                    SongRowEvent::OpenMenu => app.song_menu_target = Some(s.clone()),
                    SongRowEvent::Remove => delete_song = Some(s.clone()),
                    SongRowEvent::Download | SongRowEvent::None => {}
                }
                ui.add_space(2.0);
            }

            if let Some(ds) = delete_song {
                if let Some(path) = ds.local_path.as_ref() {
                    let _ = std::fs::remove_file(path);
                }
                if let Some(path2) = app.storage.offline_path_for(&ds.id) {
                    let _ = std::fs::remove_file(path2);
                }
                if let Some(stored) = app.vault.songs.get_mut(&ds.id) {
                    stored.local_path = None;
                }
                app.storage.save_atomic(&app.vault);
                app.set_notice(format!("Cache offline '{}' dihapus.", ds.title));
            }

            ui.add_space(28.0);
        });
}
