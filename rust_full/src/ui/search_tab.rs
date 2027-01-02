use crate::audio_backend::AudioStatus;
use crate::models::{
    AppTab, Song, SubScreen, EXPLORE_CATEGORIES, POPULAR_ARTISTS, TRENDING_SEARCHES,
};
use crate::theme::{alpha_blend, lerp_color, with_alpha, RustifyPalette, SPOTIFY_GREEN};
use crate::ui::home_tab::render_song_list;
use crate::ui::widgets::section_label;
use crate::ui::RustifyFullApp;
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, RichText, ScrollArea, Sense, Stroke,
};

pub fn render(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
) {
    let live_tint = app.live_tint(p);

    ui.horizontal(|ui| {
        ui.label(
            RichText::new("Cari")
                .size(25.0)
                .strong()
                .color(p.text_primary),
        );
        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
            if !app.search_results.is_empty() && ui.small_button("Jelajahi Mood").clicked() {
                app.search_results.clear();
                app.search_error = None;
            }
        });
    });

    ui.add_space(10.0);

    // Search Input Capsule
    let mut trigger_search = false;
    let mut query_changed = false;
    egui::Frame::new()
        .fill(p.surface_elevated)
        .stroke(Stroke::new(0.85_f32, with_alpha(live_tint, 0.42)))
        .corner_radius(CornerRadius::same(16))
        .inner_margin(Margin::symmetric(12, 8))
        .show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label(RichText::new("🔍").size(15.0).color(live_tint));
                let resp = ui.add(
                    egui::TextEdit::singleline(&mut app.search_query)
                        .hint_text("Cari lagu, artis, atau album...")
                        .frame(false)
                        .desired_width((ui.available_width() - 92.0).max(110.0)),
                );
                if resp.changed() {
                    query_changed = true;
                }
                if resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter)) {
                    trigger_search = true;
                }
                if !app.search_query.is_empty()
                    && ui
                        .add(
                            egui::Button::new(
                                RichText::new("✕").size(12.5).color(p.text_secondary),
                            )
                            .fill(Color32::TRANSPARENT)
                            .stroke(Stroke::NONE),
                        )
                        .clicked()
                {
                    app.search_query.clear();
                    app.suggestions.clear();
                    app.search_results.clear();
                    app.search_error = None;
                }
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new("Cari")
                                .size(12.0)
                                .strong()
                                .color(Color32::WHITE),
                        )
                        .fill(live_tint)
                        .corner_radius(CornerRadius::same(10)),
                    )
                    .clicked()
                {
                    trigger_search = true;
                }
            });
        });

    if query_changed {
        let q = app.search_query.clone();
        app.request_suggestions(q, ctx.clone());
    }
    if trigger_search {
        let q = app.search_query.clone();
        app.perform_search(q, ctx.clone());
    }

    // Live Suggestions Strip
    if !app.suggestions.is_empty() && !app.search_loading {
        ui.add_space(6.0);
        let suggs = app.suggestions.clone();
        ScrollArea::horizontal()
            .id_salt("search_suggestions_strip")
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    for s in suggs.iter().take(6) {
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new(format!("🔍 {s}"))
                                        .size(11.5)
                                        .color(p.text_primary),
                                )
                                .fill(p.surface)
                                .stroke(Stroke::new(0.75_f32, with_alpha(live_tint, 0.35)))
                                .corner_radius(CornerRadius::same(14)),
                            )
                            .clicked()
                        {
                            app.perform_search(s.clone(), ctx.clone());
                        }
                        ui.add_space(4.0);
                    }
                });
            });
    }

    ui.add_space(10.0);

    ScrollArea::vertical()
        .id_salt("search_body_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            if app.search_loading {
                ui.vertical_centered(|ui| {
                    ui.add_space(28.0);
                    ui.add(egui::Spinner::new().color(live_tint));
                    ui.add_space(8.0);
                    ui.label(
                        RichText::new("Mencari musik terbaik...")
                            .size(13.0)
                            .color(p.text_secondary),
                    );
                    ui.add_space(28.0);
                });
                return;
            }

            if let Some(err) = app.search_error.clone() {
                egui::Frame::new()
                    .fill(p.surface)
                    .stroke(Stroke::new(0.8_f32, Color32::from_rgb(239, 68, 68)))
                    .corner_radius(CornerRadius::same(14))
                    .inner_margin(Margin::symmetric(14, 12))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new(format!("Gagal mencari: {err}"))
                                .size(13.0)
                                .color(p.text_primary),
                        );
                        ui.add_space(6.0);
                        if ui
                            .add(egui::Button::new("Coba Lagi").fill(p.accent))
                            .clicked()
                        {
                            let q = app.search_query.clone();
                            app.perform_search(q, ctx.clone());
                        }
                    });
                return;
            }

            let results = app.search_results.clone();
            if !results.is_empty() {
                ui.horizontal(|ui| {
                    section_label(ui, &format!("Hasil ({} lagu)", results.len()), p);
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("▶ Putar Semua")
                                        .size(11.5)
                                        .strong()
                                        .color(Color32::BLACK),
                                )
                                .fill(SPOTIFY_GREEN)
                                .corner_radius(CornerRadius::same(14)),
                            )
                            .clicked()
                        {
                            app.play_songs(results.clone(), 0, ctx.clone());
                        }
                    });
                });
                render_song_list(app, ui, ctx, status, p, &results, live_tint, false);
                ui.add_space(24.0);
                return;
            }

            // Recent Search History
            if !app.vault.search_queries.is_empty() {
                let history = app.vault.search_queries.clone();
                ui.horizontal(|ui| {
                    section_label(ui, "Riwayat pencarian", p);
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        if ui.small_button("Bersihkan").clicked() {
                            app.vault.search_queries.clear();
                            app.storage.save_atomic(&app.vault);
                        }
                    });
                });
                ui.horizontal_wrapped(|ui| {
                    for h in history {
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new(format!("↺ {h}"))
                                        .size(12.0)
                                        .color(p.text_primary),
                                )
                                .fill(p.surface)
                                .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                                .corner_radius(CornerRadius::same(14)),
                            )
                            .clicked()
                        {
                            app.perform_search(h, ctx.clone());
                        }
                    }
                });
                ui.add_space(12.0);
            }

            // Trending Searches
            section_label(ui, "Pencarian populer", p);
            ui.horizontal_wrapped(|ui| {
                for tr in TRENDING_SEARCHES {
                    if ui
                        .add(
                            egui::Button::new(
                                RichText::new(tr).size(12.0).color(p.text_primary),
                            )
                            .fill(p.surface_elevated)
                            .stroke(Stroke::new(0.75_f32, with_alpha(live_tint, 0.30)))
                            .corner_radius(CornerRadius::same(16)),
                        )
                        .clicked()
                    {
                        app.perform_search(tr.to_string(), ctx.clone());
                    }
                }
            });

            ui.add_space(16.0);

            // Mood & Genre 2/4-Col Tiles (EXPLORE_CATEGORIES)
            section_label(ui, "Jelajahi mood & genre", p);
            let cols_n = if ui.available_width() >= 700.0 || app.is_tv_mode() {
                4
            } else {
                2
            };
            for chunk in EXPLORE_CATEGORIES.chunks(cols_n) {
                ui.columns(cols_n, |cols| {
                    for (idx, cat) in chunk.iter().enumerate() {
                        let card_fill = lerp_color(p.surface_elevated, cat.color, 0.58);
                        let resp = egui::Frame::new()
                            .fill(card_fill)
                            .stroke(Stroke::new(0.75_f32, with_alpha(cat.color, 0.72)))
                            .corner_radius(CornerRadius::same(14))
                            .inner_margin(Margin::symmetric(12, 12))
                            .show(&mut cols[idx], |ui| {
                                ui.set_min_height(52.0);
                                ui.label(
                                    RichText::new(cat.title)
                                        .size(14.0)
                                        .strong()
                                        .color(Color32::WHITE),
                                );
                                ui.label(
                                    RichText::new(cat.subtitle)
                                        .size(11.0)
                                        .color(Color32::from_rgba_unmultiplied(255, 255, 255, 200)),
                                );
                            })
                            .response
                            .interact(Sense::click());
                        if resp.clicked() {
                            app.perform_search(cat.query.to_string(), ctx.clone());
                        }
                    }
                });
                ui.add_space(8.0);
            }

            ui.add_space(14.0);
            section_label(ui, "Artis populer", p);
            let artist_cols = if ui.available_width() >= 680.0 { 4 } else { 2 };
            for chunk in POPULAR_ARTISTS.chunks(artist_cols) {
                ui.columns(artist_cols, |cols| {
                    for (offset, artist) in chunk.iter().enumerate() {
                        let idx = POPULAR_ARTISTS
                            .iter()
                            .position(|a| a == artist)
                            .unwrap_or(offset);
                        if cols[offset]
                            .add_sized(
                                [cols[offset].available_width(), 42.0],
                                egui::Button::new(
                                    RichText::new(*artist)
                                        .size(13.0)
                                        .strong()
                                        .color(p.text_primary),
                                )
                                .fill(p.surface)
                                .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                                .corner_radius(CornerRadius::same(12)),
                            )
                            .clicked()
                        {
                            app.subscreen = SubScreen::Artist { name_idx: idx };
                        }
                    }
                });
                ui.add_space(6.0);
            }

            ui.add_space(28.0);
        });
}

pub fn render_artist_detail(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
    name_idx: usize,
) {
    let artist = POPULAR_ARTISTS
        .get(name_idx)
        .copied()
        .unwrap_or("Artis Pilihan");
    let live_tint = app.live_tint(p);

    ui.horizontal(|ui| {
        if ui
            .add(
                egui::Button::new(RichText::new("← Kembali").size(13.0).color(p.text_primary))
                    .fill(p.surface_elevated)
                    .corner_radius(CornerRadius::same(12)),
            )
            .clicked()
        {
            app.subscreen = SubScreen::None;
        }
    });

    ui.add_space(10.0);

    ScrollArea::vertical()
        .id_salt("artist_detail_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            egui::Frame::new()
                .fill(lerp_color(p.surface_elevated, live_tint, 0.34))
                .stroke(Stroke::new(0.8_f32, with_alpha(live_tint, 0.45)))
                .corner_radius(CornerRadius::same(18))
                .inner_margin(Margin::symmetric(16, 16))
                .show(ui, |ui| {
                    ui.label(
                        RichText::new("ARTIS POPULER")
                            .size(10.5)
                            .strong()
                            .color(live_tint),
                    );
                    ui.label(
                        RichText::new(artist)
                            .size(24.0)
                            .strong()
                            .color(p.text_primary),
                    );
                    ui.add_space(10.0);
                    ui.horizontal(|ui| {
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("▶ Putar Radio Artis")
                                        .size(12.5)
                                        .strong()
                                        .color(Color32::BLACK),
                                )
                                .fill(SPOTIFY_GREEN)
                                .corner_radius(CornerRadius::same(16)),
                            )
                            .clicked()
                        {
                            app.quick_play_mix(
                                format!("{artist} top songs"),
                                artist.to_string(),
                                ctx.clone(),
                            );
                        }
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("Cari Semua Lagu")
                                        .size(12.5)
                                        .color(p.text_primary),
                                )
                                .fill(p.surface)
                                .corner_radius(CornerRadius::same(16)),
                            )
                            .clicked()
                        {
                            app.subscreen = SubScreen::None;
                            app.tab = AppTab::Search;
                            app.perform_search(artist.to_string(), ctx.clone());
                        }
                    });
                });

            ui.add_space(14.0);

            // Show cached/known tracks by this artist
            let needle = artist.to_ascii_lowercase();
            let mut matched: Vec<Song> = app
                .vault
                .songs
                .values()
                .filter(|s| {
                    s.artist.to_ascii_lowercase().contains(&needle)
                        || s.title.to_ascii_lowercase().contains(&needle)
                })
                .cloned()
                .collect();
            for s in &app.search_results {
                if (s.artist.to_ascii_lowercase().contains(&needle)
                    || s.title.to_ascii_lowercase().contains(&needle))
                    && !matched.iter().any(|x| x.id == s.id)
                {
                    matched.push(s.clone());
                }
            }

            if matched.is_empty() {
                ui.label(
                    RichText::new("Belum ada lagu artis ini di cache lokal. Ketuk 'Putar Radio Artis' atau 'Cari Semua Lagu'.")
                        .size(12.5)
                        .color(p.text_secondary),
                );
            } else {
                section_label(ui, &format!("Lagu {artist}"), p);
                render_song_list(app, ui, ctx, status, p, &matched, live_tint, false);
            }
        });
}
