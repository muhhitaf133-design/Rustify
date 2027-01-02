use crate::api::youtube;
use crate::jni_bridge;
use crate::models::SubScreen;
use crate::theme::{alpha_blend, lerp_color, AppFontStyle, AppThemeStyle, RustifyPalette, SPOTIFY_GREEN};
use crate::ui::widgets::{section_label, toggle_pill};
use crate::ui::RustifyFullApp;
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, Pos2, RichText, ScrollArea, Sense, Stroke,
    Vec2,
};

pub fn render(app: &mut RustifyFullApp, ctx: &egui::Context, p: &RustifyPalette) {
    let live_tint = app.live_tint(p);

    egui::CentralPanel::default()
        .frame(
            egui::Frame::new()
                .fill(p.bg)
                .inner_margin(Margin {
                    left: 16,
                    right: 16,
                    top: if cfg!(target_os = "android") { 36 } else { 14 },
                    bottom: 16,
                }),
        )
        .show(ctx, |ui| {
            // Top Bar
            ui.horizontal(|ui| {
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new("← Kembali")
                                .size(13.0)
                                .strong()
                                .color(p.text_primary),
                        )
                        .fill(p.surface_elevated)
                        .corner_radius(CornerRadius::same(12)),
                    )
                    .clicked()
                {
                    app.subscreen = SubScreen::None;
                }
                ui.add_space(8.0);
                ui.label(
                    RichText::new("Pengaturan")
                        .size(21.0)
                        .strong()
                        .color(p.text_primary),
                );
            });

            ui.add_space(12.0);

            ScrollArea::vertical()
                .id_salt("settings_scroll")
                .auto_shrink([false, false])
                .show(ui, |ui| {
                    // 1. PEMUTARAN
                    section_label(ui, "Pemutaran", p);
                    settings_card(ui, p, |ui| {
                        let mut changed = false;

                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(RichText::new("Autoplay Lagu Serupa").size(14.0).strong().color(p.text_primary));
                                ui.label(RichText::new("Putar lagu rekomendasi otomatis saat antrean habis").size(11.5).color(p.text_secondary));
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if toggle_pill(ui, app.settings.autoplay, p) {
                                    app.settings.autoplay = !app.settings.autoplay;
                                    changed = true;
                                }
                            });
                        });
                        ui.add_space(10.0);

                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(RichText::new("Normalisasi Volume").size(14.0).strong().color(p.text_primary));
                                ui.label(RichText::new("Seimbangkan level volume antar trek").size(11.5).color(p.text_secondary));
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if toggle_pill(ui, app.settings.normalize, p) {
                                    app.settings.normalize = !app.settings.normalize;
                                    changed = true;
                                }
                            });
                        });
                        ui.add_space(10.0);

                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(RichText::new("Transisi Halus (Fade)").size(14.0).strong().color(p.text_primary));
                                ui.label(RichText::new("Peralihan lembut saat memulai atau jeda audio").size(11.5).color(p.text_secondary));
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if toggle_pill(ui, app.settings.fade, p) {
                                    app.settings.fade = !app.settings.fade;
                                    changed = true;
                                }
                            });
                        });
                        ui.add_space(12.0);

                        ui.label(RichText::new("Kecepatan Putar").size(13.0).strong().color(p.text_primary));
                        ui.add_space(6.0);
                        ui.columns(4, |cols| {
                            for (i, sp) in [0.75_f32, 1.0, 1.25, 1.5].iter().enumerate() {
                                let active = (app.settings.playback_speed - *sp).abs() < 0.05;
                                if cols[i]
                                    .add_sized(
                                        [cols[i].available_width(), 34.0],
                                        egui::Button::new(
                                            RichText::new(format!("{sp:.2}×"))
                                                .size(12.5)
                                                .strong()
                                                .color(if active { Color32::WHITE } else { p.text_primary }),
                                        )
                                        .fill(if active { live_tint } else { p.surface_elevated })
                                        .corner_radius(CornerRadius::same(10)),
                                    )
                                    .clicked()
                                {
                                    app.settings.playback_speed = *sp;
                                    app.audio.set_speed(*sp);
                                    changed = true;
                                }
                            }
                        });

                        if changed {
                            app.save_settings_and_vault();
                        }
                    });

                    ui.add_space(14.0);

                    // 2. TAMPILAN & TV
                    section_label(ui, "Tampilan & TV", p);
                    settings_card(ui, p, |ui| {
                        ui.label(RichText::new("Tema Warna (9 Palet)").size(13.5).strong().color(p.text_primary));
                        ui.add_space(8.0);
                        for row in AppThemeStyle::SETTINGS_ORDER.chunks(3) {
                            ui.columns(3, |cols| {
                                for (idx, (style, name, bg_col, acc_col)) in row.iter().enumerate() {
                                    let selected = app.settings.theme_style == *style;
                                    let frame_fill = if selected {
                                        lerp_color(p.surface_elevated, *acc_col, 0.22)
                                    } else {
                                        p.surface_elevated
                                    };
                                    let border = if selected {
                                        Stroke::new(1.5_f32, *acc_col)
                                    } else {
                                        Stroke::new(0.75_f32, alpha_blend(p.border, p.surface))
                                    };
                                    let resp = egui::Frame::new()
                                        .fill(frame_fill)
                                        .stroke(border)
                                        .corner_radius(CornerRadius::same(12))
                                        .inner_margin(Margin::symmetric(8, 8))
                                        .show(&mut cols[idx], |ui| {
                                            ui.vertical_centered(|ui| {
                                                let (rect, _) = ui.allocate_exact_size(Vec2::splat(26.0), Sense::hover());
                                                let c = rect.center();
                                                ui.painter().circle_filled(c, 12.0, *bg_col);
                                                ui.painter().circle_filled(Pos2::new(c.x + 3.0, c.y + 2.0), 6.5, *acc_col);
                                                ui.painter().circle_stroke(c, 12.0, Stroke::new(1.0_f32, alpha_blend(p.border, *acc_col)));
                                                ui.add_space(4.0);
                                                ui.add(
                                                    egui::Label::new(
                                                        RichText::new(*name)
                                                            .size(11.0)
                                                            .strong()
                                                            .color(if selected { p.text_primary } else { p.text_secondary }),
                                                    )
                                                    .truncate(),
                                                );
                                            });
                                        })
                                        .response
                                        .interact(Sense::click());
                                    if resp.clicked() {
                                        app.settings.theme_style = *style;
                                        app.save_settings_and_vault();
                                    }
                                }
                            });
                            ui.add_space(6.0);
                        }

                        ui.add_space(8.0);
                        ui.label(RichText::new("Tipografi / Font").size(13.5).strong().color(p.text_primary));
                        ui.add_space(6.0);
                        for f in AppFontStyle::ALL {
                            let selected = app.settings.font_style == f;
                            let resp = egui::Frame::new()
                                .fill(if selected {
                                    lerp_color(p.surface_elevated, live_tint, 0.16)
                                } else {
                                    p.surface_elevated
                                })
                                .stroke(Stroke::new(
                                    0.75_f32,
                                    if selected { live_tint } else { alpha_blend(p.border, p.surface) },
                                ))
                                .corner_radius(CornerRadius::same(10))
                                .inner_margin(Margin::symmetric(10, 8))
                                .show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.vertical(|ui| {
                                            ui.label(RichText::new(f.display_name()).size(13.0).strong().color(p.text_primary));
                                            ui.label(RichText::new(f.subtitle()).size(11.0).color(p.text_secondary));
                                        });
                                        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                            if selected {
                                                ui.label(RichText::new("✓").size(15.0).strong().color(live_tint));
                                            }
                                        });
                                    });
                                })
                                .response
                                .interact(Sense::click());
                            if resp.clicked() {
                                app.settings.font_style = f;
                                app.save_settings_and_vault();
                            }
                            ui.add_space(4.0);
                        }

                        ui.add_space(8.0);
                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(RichText::new("Mode TV & Layar Lebar").size(14.0).strong().color(p.text_primary));
                                ui.label(RichText::new("Aktifkan sidebar rail permanen & orientasi lanskap").size(11.5).color(p.text_secondary));
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if toggle_pill(ui, app.settings.tv_mode_manual, p) {
                                    app.settings.tv_mode_manual = !app.settings.tv_mode_manual;
                                    jni_bridge::set_tv_orientation(app.is_tv_mode());
                                    app.save_settings_and_vault();
                                }
                            });
                        });
                        ui.add_space(8.0);
                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(RichText::new("Screensaver Ambient TV").size(14.0).strong().color(p.text_primary));
                                ui.label(RichText::new("Tampilkan jam & sampul saat diam 60 detik di Mode TV").size(11.5).color(p.text_secondary));
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if toggle_pill(ui, app.settings.ambient, p) {
                                    app.settings.ambient = !app.settings.ambient;
                                    app.save_settings_and_vault();
                                }
                            });
                        });
                    });

                    ui.add_space(14.0);

                    // 3. JARINGAN & DNS
                    section_label(ui, "Jaringan & DNS", p);
                    settings_card(ui, p, |ui| {
                        ui.label(RichText::new("DNS-over-HTTPS (Bypass ISP)").size(13.5).strong().color(p.text_primary));
                        ui.add_space(6.0);
                        let mut net_changed = false;
                        ui.columns(4, |cols| {
                            for (i, (key, lbl)) in [
                                ("auto", "Otomatis"),
                                ("cloudflare", "1.1.1.1"),
                                ("google", "8.8.8.8"),
                                ("system", "Sistem"),
                            ]
                            .iter()
                            .enumerate()
                            {
                                let active = app.settings.doh_provider == *key;
                                if cols[i]
                                    .add_sized(
                                        [cols[i].available_width(), 34.0],
                                        egui::Button::new(
                                            RichText::new(*lbl)
                                                .size(11.5)
                                                .strong()
                                                .color(if active { Color32::WHITE } else { p.text_primary }),
                                        )
                                        .fill(if active { live_tint } else { p.surface_elevated })
                                        .corner_radius(CornerRadius::same(10)),
                                    )
                                    .clicked()
                                {
                                    app.settings.doh_provider = (*key).to_string();
                                    net_changed = true;
                                }
                            }
                        });

                        ui.add_space(10.0);
                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(RichText::new("Paksa Koneksi IPv4").size(14.0).strong().color(p.text_primary));
                                ui.label(RichText::new("Hindari timeout IPv6 di jaringan seluler tertentu").size(11.5).color(p.text_secondary));
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if toggle_pill(ui, app.settings.force_ipv4, p) {
                                    app.settings.force_ipv4 = !app.settings.force_ipv4;
                                    net_changed = true;
                                }
                            });
                        });

                        if net_changed {
                            app.save_settings_and_vault();
                            let doh = app.settings.doh_provider.clone();
                            let ipv4 = app.settings.force_ipv4;
                            app.rt.spawn(async move {
                                let _ = youtube::set_network_config(doh, ipv4).await;
                            });
                            app.set_notice("Konfigurasi DNS & jaringan diperbarui.");
                        }

                        ui.add_space(10.0);
                        if ui
                            .add_sized(
                                [ui.available_width(), 38.0],
                                egui::Button::new(
                                    RichText::new("↻  Reset Sesi & Koneksi DNS")
                                        .size(12.5)
                                        .strong()
                                        .color(p.text_primary),
                                )
                                .fill(p.surface_elevated)
                                .corner_radius(CornerRadius::same(10)),
                            )
                            .clicked()
                        {
                            app.rt.spawn(async move {
                                let _ = youtube::reset_network_session().await;
                            });
                            app.set_notice("Sesi jaringan & resolver DNS direset.");
                        }
                    });

                    ui.add_space(14.0);

                    // 4. CADANGAN & DATA (rustify_backup_v5 kompatibel)
                    section_label(ui, "Cadangan & Data Vault", p);
                    settings_card(ui, p, |ui| {
                        let pl_n = app.vault.playlists.len();
                        let fav_n = app.vault.favorites.len();
                        let off_n = app.downloaded_songs().len();
                        ui.label(
                            RichText::new(format!(
                                "Vault v5: {pl_n} playlist • {fav_n} favorit • {off_n} lagu offline"
                            ))
                            .size(12.5)
                            .color(p.text_secondary),
                        );
                        ui.add_space(10.0);

                        if ui
                            .add_sized(
                                [ui.available_width(), 40.0],
                                egui::Button::new(
                                    RichText::new("💾  Simpan Cadangan ke Folder Download")
                                        .size(13.0)
                                        .strong()
                                        .color(Color32::BLACK),
                                )
                                .fill(SPOTIFY_GREEN)
                                .corner_radius(CornerRadius::same(11)),
                            )
                            .clicked()
                        {
                            let json = app.storage.export_full_backup_json(&app.vault);
                            match jni_bridge::export_backup_to_downloads(
                                "Rustify_Backup_Data.json",
                                &json,
                            ) {
                                Ok(path) => app.set_notice(format!("Tersimpan ke {path}")),
                                Err(e) => app.set_notice(format!("Gagal simpan cadangan: {e}")),
                            }
                        }
                        ui.add_space(6.0);

                        if ui
                            .add_sized(
                                [ui.available_width(), 40.0],
                                egui::Button::new(
                                    RichText::new("📥  Pulihkan Cadangan dari Download")
                                        .size(13.0)
                                        .strong()
                                        .color(p.text_primary),
                                )
                                .fill(p.surface_elevated)
                                .corner_radius(CornerRadius::same(11)),
                            )
                            .clicked()
                        {
                            match jni_bridge::import_backup_from_downloads("Rustify_Backup_Data.json") {
                                Ok(raw) => match app.storage.merge_backup_json(&mut app.vault, &raw) {
                                    Ok((pls, favs, songs)) => {
                                        app.settings = app.vault.parsed_settings();
                                        app.set_notice(format!(
                                            "Dipulihkan: {pls} playlist, {favs} favorit, {songs} lagu."
                                        ));
                                    }
                                    Err(e) => app.set_notice(e),
                                },
                                Err(e) => app.set_notice(e),
                            }
                        }
                        ui.add_space(6.0);

                        ui.columns(2, |cols| {
                            if cols[0]
                                .add_sized(
                                    [cols[0].available_width(), 36.0],
                                    egui::Button::new(
                                        RichText::new("📋 Salin JSON").size(12.0).color(p.text_primary),
                                    )
                                    .fill(p.surface_elevated)
                                    .corner_radius(CornerRadius::same(10)),
                                )
                                .clicked()
                            {
                                let json = app.storage.export_full_backup_json(&app.vault);
                                let _ = jni_bridge::set_clipboard(&json);
                                app.set_notice("JSON cadangan disalin ke clipboard.");
                            }
                            if cols[1]
                                .add_sized(
                                    [cols[1].available_width(), 36.0],
                                    egui::Button::new(
                                        RichText::new("📥 Tempel JSON").size(12.0).color(p.text_primary),
                                    )
                                    .fill(p.surface_elevated)
                                    .corner_radius(CornerRadius::same(10)),
                                )
                                .clicked()
                            {
                                app.show_paste_json = true;
                            }
                        });
                    });

                    ui.add_space(14.0);

                    // 5. TENTANG RUSTIFY
                    section_label(ui, "Tentang Rustify", p);
                    settings_card(ui, p, |ui| {
                        ui.label(
                            RichText::new("Rustify Full Rust Edition — v5.21.0+41")
                                .size(13.5)
                                .strong()
                                .color(p.text_primary),
                        );
                        ui.add_space(2.0);
                        ui.label(
                            RichText::new("Engine UI: egui + glow Native Rust • Stream & Lyrics: rustypipe + LRCLib • Kompatibel Vault v5 & APK Kembar Dart.")
                                .size(11.5)
                                .color(p.text_secondary),
                        );
                    });

                    ui.add_space(30.0);
                });
        });
}

fn settings_card<F>(ui: &mut egui::Ui, p: &RustifyPalette, body: F)
where
    F: FnOnce(&mut egui::Ui),
{
    egui::Frame::new()
        .fill(p.surface)
        .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface_elevated)))
        .corner_radius(CornerRadius::same(16))
        .inner_margin(Margin::symmetric(14, 12))
        .show(ui, |ui| {
            body(ui);
        });
}
