use crate::audio_backend::AudioStatus;
use crate::models::{
    greeting_for_now, today_quote, GENRES, POPULAR_ARTISTS,
};
use crate::theme::{alpha_blend, lerp_color, with_alpha, RustifyPalette, SPOTIFY_GREEN};
use crate::ui::widgets::{header_action_icon, section_label, song_tile_row, SongRowEvent};
use crate::ui::RustifyFullApp;
use crate::models::{AppTab, Song, SubScreen};
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, RichText, ScrollArea, Sense, Stroke, Vec2,
};

pub fn render(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
) {
    let live_tint = app.live_tint(p);
    let current_id = app.current_song().map(|s| s.id.clone());
    let is_tv = app.is_tv_mode();

    ScrollArea::vertical()
        .id_salt("home_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            // 1. Header Bar (Greeting + TV Badge + Quick Actions + Settings)
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    ui.horizontal(|ui| {
                        ui.label(
                            RichText::new(greeting_for_now())
                                .size(24.0)
                                .strong()
                                .color(p.text_primary),
                        );
                        if is_tv {
                            ui.add_space(6.0);
                            egui::Frame::new()
                                .fill(with_alpha(live_tint, 0.20))
                                .stroke(Stroke::new(0.8_f32, with_alpha(live_tint, 0.55)))
                                .corner_radius(CornerRadius::same(8))
                                .inner_margin(Margin::symmetric(6, 2))
                                .show(ui, |ui| {
                                    ui.label(
                                        RichText::new("TV")
                                            .size(10.0)
                                            .strong()
                                            .color(live_tint),
                                    );
                                });
                        }
                    });
                    ui.label(
                        RichText::new("Rustify • Full Rust Engine")
                            .size(12.0)
                            .color(p.text_secondary),
                    );
                });

                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    if header_action_icon(ui, "⚙", "Pengaturan", false, p) {
                        app.subscreen = SubScreen::Settings;
                    }
                    ui.add_space(6.0);
                    if header_action_icon(
                        ui,
                        "☰",
                        "Antrean Putar",
                        app.show_queue_modal,
                        p,
                    ) {
                        app.show_queue_modal = true;
                    }
                    ui.add_space(6.0);
                    if header_action_icon(ui, "⏱", "Sleep Timer", app.sleep_deadline.is_some(), p)
                    {
                        app.show_sleep_modal = true;
                    }
                });
            });

            ui.add_space(12.0);

            // 2. Daily Quote Card (matches HomeScreen lobby quote card)
            let (quote_text, quote_author) = today_quote();
            egui::Frame::new()
                .fill(lerp_color(p.surface, live_tint, if p.is_light { 0.05 } else { 0.12 }))
                .stroke(Stroke::new(0.8_f32, with_alpha(live_tint, 0.28)))
                .corner_radius(CornerRadius::same(16))
                .inner_margin(Margin::symmetric(14, 11))
                .show(ui, |ui| {
                    ui.horizontal_top(|ui| {
                        ui.label(RichText::new("“").size(22.0).strong().color(live_tint));
                        ui.add_space(4.0);
                        ui.vertical(|ui| {
                            ui.add(
                                egui::Label::new(
                                    RichText::new(quote_text)
                                        .size(13.0)
                                        .italics()
                                        .color(p.text_primary),
                                )
                                .wrap(),
                            );
                            ui.add_space(2.0);
                            ui.label(
                                RichText::new(format!("— {quote_author}"))
                                    .size(11.0)
                                    .color(p.text_secondary),
                            );
                        });
                    });
                });

            ui.add_space(14.0);

            // 3. Quick Picks Grid (2 cols mobile, 3 cols TV/wide)
            let mut quick_picks = app.recent_songs();
            if quick_picks.is_empty() {
                quick_picks = app.discover_songs.iter().take(6).cloned().collect();
            } else {
                quick_picks.truncate(6);
            }
            if !quick_picks.is_empty() {
                let cols_n = if ui.available_width() >= 700.0 || is_tv {
                    3
                } else {
                    2
                };
                for chunk in quick_picks.chunks(cols_n) {
                    ui.columns(cols_n, |cols| {
                        for (idx, song) in chunk.iter().enumerate() {
                            let is_cur = current_id.as_deref() == Some(song.id.as_str());
                            let thumb = app.ensure_thumb(&song.thumbnail_url, Some(&song.id), ctx.clone());
                            let tile_bg = if is_cur {
                                lerp_color(p.surface_elevated, live_tint, 0.20)
                            } else {
                                p.surface
                            };
                            let border_c = if is_cur {
                                with_alpha(live_tint, 0.55)
                            } else {
                                alpha_blend(p.border, p.surface_elevated)
                            };
                            let frame_resp = egui::Frame::new()
                                .fill(tile_bg)
                                .stroke(Stroke::new(0.75_f32, border_c))
                                .corner_radius(CornerRadius::same(12))
                                .inner_margin(Margin::symmetric(6, 6))
                                .show(&mut cols[idx], |ui| {
                                    ui.horizontal(|ui| {
                                        let sz = Vec2::splat(42.0);
                                        let (r, _) = ui.allocate_exact_size(sz, Sense::hover());
                                        if let Some(tex) = thumb.as_ref() {
                                            egui::Image::new(tex)
                                                .fit_to_exact_size(sz)
                                                .corner_radius(CornerRadius::same(8))
                                                .paint_at(ui, r);
                                        } else {
                                            ui.painter().rect_filled(
                                                r,
                                                CornerRadius::same(8),
                                                p.surface_elevated,
                                            );
                                        }
                                        ui.add_space(4.0);
                                        ui.vertical(|ui| {
                                            ui.add(
                                                egui::Label::new(
                                                    RichText::new(&song.title)
                                                        .size(12.2)
                                                        .strong()
                                                        .color(if is_cur {
                                                            live_tint
                                                        } else {
                                                            p.text_primary
                                                        }),
                                                )
                                                .truncate(),
                                            );
                                            ui.add(
                                                egui::Label::new(
                                                    RichText::new(&song.artist)
                                                        .size(10.8)
                                                        .color(p.text_secondary),
                                                )
                                                .truncate(),
                                            );
                                        });
                                    });
                                })
                                .response
                                .interact(Sense::click());
                            if frame_resp.clicked() {
                                let pos = quick_picks
                                    .iter()
                                    .position(|x| x.id == song.id)
                                    .unwrap_or(0);
                                app.play_songs(quick_picks.clone(), pos, ctx.clone());
                            }
                        }
                    });
                    ui.add_space(6.0);
                }
                ui.add_space(6.0);
            }

            // 4. Listening Streak Card
            let wrapped = app.wrapped_summary();
            if wrapped.total_plays > 0 || wrapped.current_streak > 0 {
                egui::Frame::new()
                    .fill(p.surface)
                    .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                    .corner_radius(CornerRadius::same(14))
                    .inner_margin(Margin::symmetric(14, 10))
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            ui.vertical(|ui| {
                                ui.label(
                                    RichText::new(format!("🔥 {} hari beruntun", wrapped.current_streak.max(1)))
                                        .size(13.5)
                                        .strong()
                                        .color(p.text_primary),
                                );
                                ui.label(
                                    RichText::new(format!(
                                        "{} menit didengar • {} kali putar",
                                        wrapped.total_minutes, wrapped.total_plays
                                    ))
                                    .size(11.5)
                                    .color(p.text_secondary),
                                );
                            });
                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if ui
                                    .add(
                                        egui::Button::new(
                                            RichText::new("Tools →")
                                                .size(11.5)
                                                .strong()
                                                .color(live_tint),
                                        )
                                        .fill(with_alpha(live_tint, 0.14))
                                        .corner_radius(CornerRadius::same(10)),
                                    )
                                    .clicked()
                                {
                                    app.tab = AppTab::Tools;
                                }
                            });
                        });
                    });
                ui.add_space(12.0);
            }

            // 5. Genre Pills Strip
            let mut next_genre: Option<String> = None;
            ScrollArea::horizontal()
                .id_salt("home_genres_strip")
                .show(ui, |ui| {
                    ui.horizontal(|ui| {
                        for g in GENRES {
                            let active = app.selected_genre == g;
                            let fill = if active { live_tint } else { p.surface_elevated };
                            let fg = if active {
                                Color32::WHITE
                            } else {
                                p.text_secondary
                            };
                            if ui
                                .add(
                                    egui::Button::new(RichText::new(g).size(12.5).strong().color(fg))
                                        .fill(fill)
                                        .stroke(Stroke::new(
                                            0.75_f32,
                                            if active { live_tint } else { alpha_blend(p.border, p.surface) },
                                        ))
                                        .corner_radius(CornerRadius::same(18)),
                                )
                                .clicked()
                            {
                                next_genre = Some(g.to_string());
                            }
                            ui.add_space(4.0);
                        }
                    });
                });
            if let Some(g) = next_genre {
                app.load_discover(g, ctx.clone());
            }

            ui.add_space(10.0);

            // 6. Action Pills (Putar Semua, Acak, Mix Cepat)
            let songs_snap = app.discover_songs.clone();
            ScrollArea::horizontal()
                .id_salt("home_action_pills")
                .show(ui, |ui| {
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
                                .corner_radius(CornerRadius::same(18)),
                            )
                            .clicked()
                            && !songs_snap.is_empty()
                        {
                            app.play_songs(songs_snap.clone(), 0, ctx.clone());
                        }
                        ui.add_space(4.0);
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("⇄  Acak & Putar")
                                        .size(12.5)
                                        .strong()
                                        .color(p.text_primary),
                                )
                                .fill(p.surface_elevated)
                                .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                                .corner_radius(CornerRadius::same(18)),
                            )
                            .clicked()
                            && !songs_snap.is_empty()
                        {
                            let mut shuffled = songs_snap.clone();
                            shuffled.reverse();
                            app.shuffle_enabled = true;
                            app.play_songs(shuffled, 0, ctx.clone());
                        }
                        ui.add_space(4.0);
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("✦  Mix Radio")
                                        .size(12.5)
                                        .strong()
                                        .color(live_tint),
                                )
                                .fill(with_alpha(live_tint, 0.16))
                                .stroke(Stroke::new(0.75_f32, with_alpha(live_tint, 0.45)))
                                .corner_radius(CornerRadius::same(18)),
                            )
                            .clicked()
                        {
                            let g = app.selected_genre.clone();
                            app.quick_play_mix(format!("{g} mix playlist"), g, ctx.clone());
                        }
                    });
                });

            ui.add_space(12.0);
            section_label(ui, &format!("Pilihan {}", app.selected_genre), p);

            // 7. Discover Track List
            if app.discover_loading && songs_snap.is_empty() {
                ui.vertical_centered(|ui| {
                    ui.add_space(24.0);
                    ui.add(egui::Spinner::new().color(live_tint));
                    ui.add_space(8.0);
                    ui.label(
                        RichText::new("Memuat daftar musik...")
                            .size(13.0)
                            .color(p.text_secondary),
                    );
                    ui.add_space(24.0);
                });
            } else if let Some(err) = app.discover_error.clone() {
                egui::Frame::new()
                    .fill(p.surface)
                    .stroke(Stroke::new(0.8_f32, Color32::from_rgb(239, 68, 68)))
                    .corner_radius(CornerRadius::same(14))
                    .inner_margin(Margin::symmetric(14, 12))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new("Gagal memuat musik")
                                .size(14.0)
                                .strong()
                                .color(p.text_primary),
                        );
                        ui.add(
                            egui::Label::new(
                                RichText::new(&err).size(12.0).color(p.text_secondary),
                            )
                            .wrap(),
                        );
                        ui.add_space(8.0);
                        if ui
                            .add(egui::Button::new("Coba Lagi").fill(p.accent))
                            .clicked()
                        {
                            let g = app.selected_genre.clone();
                            app.load_discover(g, ctx.clone());
                        }
                    });
            } else {
                render_song_list(app, ui, ctx, status, p, &songs_snap, live_tint, false);
            }

            // 8. Horizontal Rail: Andalan Kamu (Favorites / Recent)
            let mut featured = app.favorite_songs();
            if featured.is_empty() {
                featured = app.recent_songs();
            }
            if !featured.is_empty() {
                featured.truncate(10);
                ui.add_space(16.0);
                section_label(ui, "Andalan kamu", p);
                ScrollArea::horizontal()
                    .id_salt("home_featured_rail")
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            for (idx, song) in featured.iter().enumerate() {
                                let thumb = app.ensure_thumb(
                                    &song.thumbnail_url,
                                    Some(&song.id),
                                    ctx.clone(),
                                );
                                let card_resp = egui::Frame::new()
                                    .fill(p.surface)
                                    .stroke(Stroke::new(
                                        0.75_f32,
                                        alpha_blend(p.border, p.surface_elevated),
                                    ))
                                    .corner_radius(CornerRadius::same(14))
                                    .inner_margin(Margin::same(8))
                                    .show(ui, |ui| {
                                        ui.set_width(126.0);
                                        let sz = Vec2::splat(118.0);
                                        let (r, _) = ui.allocate_exact_size(sz, Sense::hover());
                                        if let Some(tex) = thumb.as_ref() {
                                            egui::Image::new(tex)
                                                .fit_to_exact_size(sz)
                                                .corner_radius(CornerRadius::same(10))
                                                .paint_at(ui, r);
                                        } else {
                                            ui.painter().rect_filled(
                                                r,
                                                CornerRadius::same(10),
                                                p.surface_elevated,
                                            );
                                        }
                                        ui.add_space(6.0);
                                        ui.add(
                                            egui::Label::new(
                                                RichText::new(&song.title)
                                                    .size(12.5)
                                                    .strong()
                                                    .color(p.text_primary),
                                            )
                                            .truncate(),
                                        );
                                        ui.add(
                                            egui::Label::new(
                                                RichText::new(&song.artist)
                                                    .size(11.0)
                                                    .color(p.text_secondary),
                                            )
                                            .truncate(),
                                        );
                                    })
                                    .response
                                    .interact(Sense::click());
                                if card_resp.clicked() {
                                    app.play_songs(featured.clone(), idx, ctx.clone());
                                }
                                ui.add_space(8.0);
                            }
                        });
                    });
            }

            // 9. Artis Populer Horizontal Rail
            ui.add_space(16.0);
            section_label(ui, "Artis populer", p);
            ScrollArea::horizontal()
                .id_salt("home_artists_rail")
                .show(ui, |ui| {
                    ui.horizontal(|ui| {
                        for (idx, artist) in POPULAR_ARTISTS.iter().enumerate() {
                            let resp = ui.add(
                                egui::Button::new(
                                    RichText::new(*artist)
                                        .size(13.0)
                                        .strong()
                                        .color(p.text_primary),
                                )
                                .fill(p.surface_elevated)
                                .stroke(Stroke::new(0.75_f32, with_alpha(live_tint, 0.35)))
                                .corner_radius(CornerRadius::same(20)),
                            );
                            if resp.clicked() {
                                app.subscreen = SubScreen::Artist { name_idx: idx };
                            }
                            ui.add_space(6.0);
                        }
                    });
                });

            ui.add_space(28.0);
        });
}

pub fn render_song_list(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
    songs: &[Song],
    live_tint: Color32,
    allow_delete: bool,
) {
    let current_id = app.current_song().map(|s| s.id.clone());
    for (idx, song) in songs.iter().enumerate() {
        let thumb = app.ensure_thumb(&song.thumbnail_url, Some(&song.id), ctx.clone());
        let is_cur = current_id.as_deref() == Some(song.id.as_str());
        let is_fav = app.is_favorite(&song.id);
        let is_off = app.is_song_offline(song);
        let dl_prog = app.active_downloads.get(&song.id).map(|d| d.progress);

        match song_tile_row(
            ui,
            song,
            thumb.as_ref(),
            is_cur,
            is_cur && status.is_playing,
            is_fav,
            is_off,
            dl_prog,
            allow_delete,
            live_tint,
            p,
        ) {
            SongRowEvent::Play => {
                app.play_songs(songs.to_vec(), idx, ctx.clone());
            }
            SongRowEvent::Download => {
                app.start_download(song.clone(), ctx.clone());
            }
            SongRowEvent::ToggleFav => {
                app.toggle_favorite(song);
            }
            SongRowEvent::OpenMenu => {
                app.song_menu_target = Some(song.clone());
            }
            SongRowEvent::Remove => {}
            SongRowEvent::None => {}
        }
        ui.add_space(2.0);
    }
}
