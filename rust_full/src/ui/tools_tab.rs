use crate::models::{AppTab, SubScreen};
use crate::theme::{alpha_blend, lerp_color, with_alpha, RustifyPalette};
use crate::ui::widgets::{header_action_icon, section_label};
use crate::ui::RustifyFullApp;
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, RichText, ScrollArea, Sense, Stroke,
};

#[derive(Clone, Copy)]
enum ToolAction {
    Queue,
    Sleep,
    CreatePlaylist,
    ImportYt,
    ScanLocal,
    ExportMp3,
    Settings,
    Stage2(&'static str),
}

struct ToolCard {
    icon: &'static str,
    title: &'static str,
    subtitle: String,
    accent: Color32,
    stage2: bool,
    action: ToolAction,
}

pub fn render(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    p: &RustifyPalette,
) {
    let live_tint = app.live_tint(p);
    let wrapped = app.wrapped_summary();

    ui.horizontal(|ui| {
        ui.vertical(|ui| {
            ui.label(
                RichText::new("Alat & Layanan")
                    .size(25.0)
                    .strong()
                    .color(p.text_primary),
            );
            ui.label(
                RichText::new("Utilitas cepat Rustify Full Native")
                    .size(11.5)
                    .color(p.text_secondary),
            );
        });
        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
            if header_action_icon(ui, "⚙", "Pengaturan", false, p) {
                app.subscreen = SubScreen::Settings;
            }
        });
    });

    ui.add_space(10.0);

    ScrollArea::vertical()
        .id_salt("tools_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            // Wrapped mini summary banner
            egui::Frame::new()
                .fill(lerp_color(p.surface_elevated, live_tint, 0.24))
                .stroke(Stroke::new(0.8_f32, with_alpha(live_tint, 0.45)))
                .corner_radius(CornerRadius::same(16))
                .inner_margin(Margin::symmetric(16, 13))
                .show(ui, |ui| {
                    ui.label(
                        RichText::new("STATISTIK PENDENGARAN")
                            .size(10.5)
                            .strong()
                            .color(live_tint),
                    );
                    ui.add_space(2.0);
                    ui.label(
                        RichText::new(format!(
                            "{} menit • {} kali putar • 🔥 {} hari streak",
                            wrapped.total_minutes,
                            wrapped.total_plays,
                            wrapped.current_streak
                        ))
                        .size(14.5)
                        .strong()
                        .color(p.text_primary),
                    );
                });

            ui.add_space(14.0);
            section_label(ui, "Alat aktif (Tahap 1)", p);

            let sleep_sub = if app.sleep_deadline.is_some() {
                "Timer aktif".to_string()
            } else {
                "Matikan otomatis".to_string()
            };

            let cards = vec![
                ToolCard {
                    icon: "☰",
                    title: "Antrean Putar",
                    subtitle: format!("{} lagu menunggu", app.queue.len()),
                    accent: Color32::from_rgb(0x8B, 0x5C, 0xF6),
                    stage2: false,
                    action: ToolAction::Queue,
                },
                ToolCard {
                    icon: "⏱",
                    title: "Sleep Timer",
                    subtitle: sleep_sub,
                    accent: Color32::from_rgb(0x3B, 0x82, 0xF6),
                    stage2: false,
                    action: ToolAction::Sleep,
                },
                ToolCard {
                    icon: "+",
                    title: "Buat Playlist",
                    subtitle: format!("{} playlist tersimpan", app.vault.playlists.len()),
                    accent: Color32::from_rgb(0x10, 0xB9, 0x81),
                    stage2: false,
                    action: ToolAction::CreatePlaylist,
                },
                ToolCard {
                    icon: "↓YT",
                    title: "Impor YouTube",
                    subtitle: "Salin playlist publik".to_string(),
                    accent: Color32::from_rgb(0xEF, 0x44, 0x44),
                    stage2: false,
                    action: ToolAction::ImportYt,
                },
                ToolCard {
                    icon: "↻HP",
                    title: "Scan Musik HP",
                    subtitle: format!("{} lagu lokal", app.local_device_songs.len()),
                    accent: Color32::from_rgb(0xF5, 0x9E, 0x0B),
                    stage2: false,
                    action: ToolAction::ScanLocal,
                },
                ToolCard {
                    icon: "MP3",
                    title: "Ekspor ke MP3",
                    subtitle: "Simpan ke Music/Rustify".to_string(),
                    accent: Color32::from_rgb(0x1D, 0xB9, 0x54),
                    stage2: false,
                    action: ToolAction::ExportMp3,
                },
                ToolCard {
                    icon: "💾",
                    title: "Cadangan Vault",
                    subtitle: "Backup & Pulihkan JSON".to_string(),
                    accent: Color32::from_rgb(0x06, 0xB6, 0xD4),
                    stage2: false,
                    action: ToolAction::Settings,
                },
                ToolCard {
                    icon: "🎨",
                    title: "Tema & Font",
                    subtitle: format!(
                        "{} • {}",
                        app.settings.theme_style.display_name(),
                        app.settings.font_style.display_name()
                    ),
                    accent: Color32::from_rgb(0xEC, 0x48, 0x99),
                    stage2: false,
                    action: ToolAction::Settings,
                },
            ];

            let mut clicked_action: Option<ToolAction> = None;
            let cols_n = if ui.available_width() >= 700.0 || app.is_tv_mode() {
                3
            } else {
                2
            };

            for chunk in cards.chunks(cols_n) {
                ui.columns(cols_n, |cols| {
                    for (idx, c) in chunk.iter().enumerate() {
                        if render_tool_card(&mut cols[idx], c, p) {
                            clicked_action = Some(c.action);
                        }
                    }
                });
                ui.add_space(8.0);
            }

            ui.add_space(12.0);
            section_label(ui, "Tahap 2 (Segera Hadir)", p);

            let stage2_cards = [
                ToolCard {
                    icon: "📺",
                    title: "Siaran TV Live",
                    subtitle: "Native ExoPlayer + EPG".to_string(),
                    accent: Color32::from_rgb(0xEF, 0x44, 0x44),
                    stage2: true,
                    action: ToolAction::Stage2("Siaran TV Live"),
                },
                ToolCard {
                    icon: "🎚",
                    title: "Equalizer Audio",
                    subtitle: "AudioEffect DSP 5-band".to_string(),
                    accent: Color32::from_rgb(0x63, 0x66, 0xF1),
                    stage2: true,
                    action: ToolAction::Stage2("Equalizer"),
                },
                ToolCard {
                    icon: "🎙",
                    title: "Deteksi Musik",
                    subtitle: "Kenali lagu dari mic".to_string(),
                    accent: Color32::from_rgb(0xF9, 0x73, 0x16),
                    stage2: true,
                    action: ToolAction::Stage2("Deteksi Musik"),
                },
                ToolCard {
                    icon: "📖",
                    title: "Al-Quran Audio",
                    subtitle: "114 Surah + Murottal".to_string(),
                    accent: Color32::from_rgb(0x10, 0xB9, 0x81),
                    stage2: true,
                    action: ToolAction::Stage2("Al-Quran"),
                },
                ToolCard {
                    icon: "✨",
                    title: "Rustify Wrapped",
                    subtitle: "Kilas balik 6 slide".to_string(),
                    accent: Color32::from_rgb(0xA8, 0x55, 0xF7),
                    stage2: true,
                    action: ToolAction::Stage2("Rustify Wrapped"),
                },
                ToolCard {
                    icon: "📡",
                    title: "Cast & QR Remote",
                    subtitle: "Kontrol dari browser LAN".to_string(),
                    accent: Color32::from_rgb(0x38, 0xBD, 0xF8),
                    stage2: true,
                    action: ToolAction::Stage2("Cast & QR Remote"),
                },
            ];

            for chunk in stage2_cards.chunks(cols_n) {
                ui.columns(cols_n, |cols| {
                    for (idx, c) in chunk.iter().enumerate() {
                        if render_tool_card(&mut cols[idx], c, p) {
                            clicked_action = Some(c.action);
                        }
                    }
                });
                ui.add_space(8.0);
            }

            if let Some(act) = clicked_action {
                match act {
                    ToolAction::Queue => app.show_queue_modal = true,
                    ToolAction::Sleep => app.show_sleep_modal = true,
                    ToolAction::CreatePlaylist => app.show_create_playlist = true,
                    ToolAction::ImportYt => app.show_import_yt = true,
                    ToolAction::ScanLocal => {
                        app.tab = AppTab::Offline;
                        app.offline_filter = 2;
                        app.scan_local_audio(true, ctx.clone());
                    }
                    ToolAction::ExportMp3 => {
                        let dls = app.downloaded_songs();
                        app.export_mp3_songs(dls, "Rustify".to_string(), ctx.clone());
                    }
                    ToolAction::Settings => app.subscreen = SubScreen::Settings,
                    ToolAction::Stage2(name) => {
                        app.set_notice(format!("{name} dijadwalkan untuk Tahap 2 Full Rust."));
                    }
                }
            }

            ui.add_space(28.0);
        });
}

fn render_tool_card(ui: &mut egui::Ui, c: &ToolCard, p: &RustifyPalette) -> bool {
    let fill = if c.stage2 {
        p.surface
    } else {
        lerp_color(p.surface_elevated, c.accent, 0.14)
    };
    let border = if c.stage2 {
        alpha_blend(p.border, p.surface)
    } else {
        with_alpha(c.accent, 0.36)
    };
    let resp = egui::Frame::new()
        .fill(fill)
        .stroke(Stroke::new(0.75_f32, border))
        .corner_radius(CornerRadius::same(14))
        .inner_margin(Margin::symmetric(12, 11))
        .show(ui, |ui| {
            ui.set_min_height(66.0);
            ui.horizontal(|ui| {
                egui::Frame::new()
                    .fill(with_alpha(c.accent, 0.20))
                    .corner_radius(CornerRadius::same(10))
                    .inner_margin(Margin::symmetric(8, 5))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new(c.icon)
                                .size(14.0)
                                .strong()
                                .color(c.accent),
                        );
                    });
                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    if c.stage2 {
                        ui.label(
                            RichText::new("Tahap 2")
                                .size(10.0)
                                .color(p.text_secondary),
                        );
                    }
                });
            });
            ui.add_space(6.0);
            ui.label(
                RichText::new(c.title)
                    .size(13.5)
                    .strong()
                    .color(if c.stage2 { p.text_secondary } else { p.text_primary }),
            );
            ui.add(
                egui::Label::new(
                    RichText::new(&c.subtitle)
                        .size(11.0)
                        .color(p.text_secondary),
                )
                .truncate(),
            );
        })
        .response
        .interact(Sense::click());
    resp.clicked()
}
