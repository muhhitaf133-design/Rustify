use crate::audio_backend::AudioStatus;
use crate::jni_bridge;
use crate::models::{format_ms, RepeatMode, Song, SubScreen};
use crate::theme::{alpha_blend, lerp_color, with_alpha, RustifyPalette, SPOTIFY_GREEN};
use crate::ui::widgets::{header_action_icon, live_equalizer_bars};
use crate::ui::RustifyFullApp;
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, Pos2, Rect, RichText, ScrollArea, Sense, Stroke,
    Vec2,
};

pub fn render(
    app: &mut RustifyFullApp,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
) {
    let Some(song) = app.current_song().cloned() else {
        app.subscreen = SubScreen::None;
        return;
    };

    let live_tint = app.live_tint(p);
    let is_fav = app.is_favorite(&song.id);
    let is_off = app.is_song_offline(&song);
    let screen_w = ctx.screen_rect().width();
    let is_wide = screen_w >= 820.0 || app.is_tv_mode();

    let bg_fill = if p.is_light {
        lerp_color(p.bg, live_tint, 0.08)
    } else {
        lerp_color(p.bg, live_tint, 0.18)
    };

    egui::CentralPanel::default()
        .frame(
            egui::Frame::new()
                .fill(bg_fill)
                .inner_margin(Margin {
                    left: 16,
                    right: 16,
                    top: if cfg!(target_os = "android") { 36 } else { 14 },
                    bottom: 16,
                }),
        )
        .show(ctx, |ui| {
            // Soft atmospheric top wash matching Flutter dynamic artwork wash
            let top_wash = Rect::from_min_size(
                ctx.screen_rect().min,
                Vec2::new(ctx.screen_rect().width(), 280.0),
            );
            ui.painter().rect_filled(
                top_wash,
                0.0_f32,
                with_alpha(live_tint, if p.is_light { 0.09 } else { 0.22 }),
            );

            // Top App Bar
            ui.horizontal(|ui| {
                if header_action_icon(ui, "⌄", "Tutup Pemutar", false, p) {
                    app.subscreen = SubScreen::None;
                }
                ui.add_space(6.0);
                ui.vertical(|ui| {
                    ui.label(
                        RichText::new("Sedang Diputar")
                            .size(12.5)
                            .strong()
                            .color(live_tint),
                    );
                    let src_lbl = if is_off {
                        if song.id.starts_with("local_") {
                            "Musik Perangkat"
                        } else {
                            "Offline Cache"
                        }
                    } else {
                        "Online Streaming"
                    };
                    ui.label(
                        RichText::new(src_lbl)
                            .size(10.8)
                            .color(if is_off { SPOTIFY_GREEN } else { p.text_secondary }),
                    );
                });

                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    if header_action_icon(ui, "•••", "Opsi Lagu", false, p) {
                        app.song_menu_target = Some(song.clone());
                    }
                    ui.add_space(4.0);
                    if header_action_icon(ui, "☰", "Antrean Putar", app.show_queue_modal, p) {
                        app.show_queue_modal = true;
                    }
                    ui.add_space(4.0);
                    if header_action_icon(
                        ui,
                        if is_fav { "♥" } else { "♡" },
                        "Favorit",
                        is_fav,
                        p,
                    ) {
                        app.toggle_favorite(&song);
                    }
                });
            });

            if !is_wide {
                ui.add_space(8.0);
                ui.vertical_centered(|ui| {
                    ui.horizontal(|ui| {
                        let avail = ui.available_width();
                        ui.add_space((avail - 170.0).max(0.0) * 0.5);
                        for (lbl, is_lyrics) in [("Sampul", false), ("Lirik Karaoke", true)] {
                            let active = app.lyrics_mode == is_lyrics;
                            if ui
                                .add_sized(
                                    [82.0, 30.0],
                                    egui::Button::new(
                                        RichText::new(lbl).size(12.0).strong().color(if active {
                                            Color32::WHITE
                                        } else {
                                            p.text_secondary
                                        }),
                                    )
                                    .fill(if active {
                                        live_tint
                                    } else {
                                        p.surface_elevated
                                    })
                                    .corner_radius(CornerRadius::same(15)),
                                )
                                .clicked()
                            {
                                app.lyrics_mode = is_lyrics;
                            }
                        }
                    });
                });
            }

            ui.add_space(10.0);

            if is_wide {
                ui.columns(2, |cols| {
                    render_artwork_and_controls(
                        app,
                        &mut cols[0],
                        ctx,
                        &song,
                        status,
                        live_tint,
                        p,
                        true,
                    );
                    render_lyrics_panel(app, &mut cols[1], ctx, &song, status, live_tint, p);
                });
            } else if app.lyrics_mode {
                render_lyrics_panel(app, ui, ctx, &song, status, live_tint, p);
                ui.add_space(10.0);
                render_scrubber_and_transport(app, ui, ctx, &song, status, live_tint, p, true);
            } else {
                render_artwork_and_controls(app, ui, ctx, &song, status, live_tint, p, false);
            }
        });
}

#[allow(clippy::too_many_arguments)]
fn render_artwork_and_controls(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    song: &Song,
    status: &AudioStatus,
    live_tint: Color32,
    p: &RustifyPalette,
    wide_layout: bool,
) {
    let thumb = app.ensure_thumb(&song.thumbnail_url, Some(&song.id), ctx.clone());
    let art_sz = (ui.available_width() - 36.0)
        .min(if wide_layout { 250.0 } else { 276.0 })
        .max(150.0);

    ui.vertical_centered(|ui| {
        let (art_rect, _) = ui.allocate_exact_size(Vec2::splat(art_sz), Sense::hover());
        // Ambient glow behind cover art
        ui.painter().rect_filled(
            art_rect.expand(8.0),
            CornerRadius::same(26),
            with_alpha(live_tint, if p.is_light { 0.14 } else { 0.24 }),
        );
        if let Some(tex) = thumb.as_ref() {
            egui::Image::new(tex)
                .fit_to_exact_size(Vec2::splat(art_sz))
                .corner_radius(CornerRadius::same(22))
                .paint_at(ui, art_rect);
        } else {
            ui.painter()
                .rect_filled(art_rect, CornerRadius::same(22), p.surface_elevated);
            ui.painter().text(
                art_rect.center(),
                egui::Align2::CENTER_CENTER,
                "♫",
                egui::FontId::proportional(54.0),
                live_tint,
            );
        }

        if status.is_playing {
            let eq_rect = Rect::from_min_size(
                Pos2::new(art_rect.right() - 34.0, art_rect.bottom() - 34.0),
                Vec2::splat(24.0),
            );
            ui.painter().rect_filled(
                eq_rect,
                CornerRadius::same(8),
                Color32::from_rgba_unmultiplied(0, 0, 0, 150),
            );
            let mut eq_ui = ui.new_child(egui::UiBuilder::new().max_rect(eq_rect.shrink(4.0)));
            live_equalizer_bars(&mut eq_ui, true, Color32::WHITE, 16.0);
        }
    });

    ui.add_space(16.0);

    // Track Metadata
    ui.vertical_centered(|ui| {
        ui.add(
            egui::Label::new(
                RichText::new(&song.title)
                    .size(21.0)
                    .strong()
                    .color(p.text_primary),
            )
            .wrap(),
        );
        ui.add_space(2.0);
        ui.add(
            egui::Label::new(
                RichText::new(&song.artist)
                    .size(14.5)
                    .color(p.text_secondary),
            )
            .truncate(),
        );
        if let Some(alb) = &song.album {
            if !alb.trim().is_empty() {
                ui.label(
                    RichText::new(alb)
                        .size(11.5)
                        .color(with_alpha(p.text_secondary, 0.78)),
                );
            }
        }
    });

    if let Some(err) = &status.error {
        ui.add_space(8.0);
        egui::Frame::new()
            .fill(Color32::from_rgba_unmultiplied(239, 68, 68, 28))
            .stroke(Stroke::new(0.75_f32, Color32::from_rgb(248, 113, 113)))
            .corner_radius(CornerRadius::same(12))
            .inner_margin(Margin::symmetric(12, 8))
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.add(
                        egui::Label::new(
                            RichText::new(err)
                                .size(11.5)
                                .color(Color32::from_rgb(252, 165, 165)),
                        )
                        .truncate(),
                    );
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        if ui.small_button("Detail").clicked() {
                            app.show_error_detail = Some(err.clone());
                        }
                    });
                });
            });
    }

    ui.add_space(12.0);
    render_scrubber_and_transport(app, ui, ctx, song, status, live_tint, p, false);
}

#[allow(clippy::too_many_arguments)]
fn render_scrubber_and_transport(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    song: &Song,
    status: &AudioStatus,
    live_tint: Color32,
    p: &RustifyPalette,
    compact: bool,
) {
    let dur_ms = status.duration_ms.max(song.duration_secs * 1000).max(1);
    let mut slider_ms = app
        .dragging_seek_ms
        .unwrap_or(status.position_ms as f32)
        .clamp(0.0, dur_ms as f32);

    ui.scope(|ui| {
        ui.style_mut().spacing.slider_width = ui.available_width();
        let resp = ui.add(
            egui::Slider::new(&mut slider_ms, 0.0..=(dur_ms as f32))
                .show_value(false)
                .trailing_fill(true),
        );
        if resp.dragged() {
            app.dragging_seek_ms = Some(slider_ms);
        }
        if resp.drag_stopped() || (resp.changed() && !resp.dragged()) {
            app.dragging_seek_ms = None;
            app.audio.seek_ms(slider_ms as i64);
        }
    });

    ui.horizontal(|ui| {
        ui.label(
            RichText::new(format_ms(slider_ms as i64))
                .size(11.5)
                .color(p.text_secondary),
        );
        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
            ui.label(
                RichText::new(format_ms(dur_ms))
                    .size(11.5)
                    .color(p.text_secondary),
            );
        });
    });

    ui.add_space(if compact { 6.0 } else { 12.0 });

    // Transport Controls Row
    ui.columns(5, |cols| {
        // 1. Shuffle
        cols[0].vertical_centered(|ui| {
            let fg = if app.shuffle_enabled {
                live_tint
            } else {
                p.text_secondary
            };
            if ui
                .add_sized(
                    [44.0, 44.0],
                    egui::Button::new(RichText::new("⇄").size(18.0).strong().color(fg))
                        .fill(Color32::TRANSPARENT)
                        .stroke(Stroke::NONE),
                )
                .clicked()
            {
                app.shuffle_enabled = !app.shuffle_enabled;
                app.set_notice(if app.shuffle_enabled {
                    "Acak diaktifkan"
                } else {
                    "Acak dimatikan"
                });
            }
        });

        // 2. Previous
        cols[1].vertical_centered(|ui| {
            if ui
                .add_sized(
                    [48.0, 48.0],
                    egui::Button::new(RichText::new("⏮").size(22.0).color(p.text_primary))
                        .fill(Color32::TRANSPARENT)
                        .stroke(Stroke::NONE),
                )
                .clicked()
            {
                app.skip_to_previous(status, ctx.clone());
            }
        });

        // 3. Play / Pause Hero Button
        cols[2].vertical_centered(|ui| {
            let btn_sz = if compact { 52.0 } else { 64.0 };
            if status.is_loading {
                ui.add_sized(
                    [btn_sz, btn_sz],
                    egui::Spinner::new().color(if p.is_light { live_tint } else { Color32::WHITE }),
                );
            } else {
                let bg = if p.is_light {
                    p.text_primary
                } else {
                    Color32::WHITE
                };
                let fg = if p.is_light {
                    Color32::WHITE
                } else {
                    Color32::BLACK
                };
                let lbl = if status.is_playing { "❚❚" } else { "▶" };
                if ui
                    .add_sized(
                        [btn_sz, btn_sz],
                        egui::Button::new(RichText::new(lbl).size(22.0).strong().color(fg))
                            .fill(bg)
                            .stroke(Stroke::NONE)
                            .corner_radius(CornerRadius::same((btn_sz * 0.5) as u8)),
                    )
                    .clicked()
                {
                    if status.error.is_some() {
                        app.start_current_song(ctx.clone());
                    } else {
                        app.audio.toggle_pause();
                    }
                }
            }
        });

        // 4. Next
        cols[3].vertical_centered(|ui| {
            if ui
                .add_sized(
                    [48.0, 48.0],
                    egui::Button::new(RichText::new("⏭").size(22.0).color(p.text_primary))
                        .fill(Color32::TRANSPARENT)
                        .stroke(Stroke::NONE),
                )
                .clicked()
            {
                app.skip_to_next(ctx.clone());
            }
        });

        // 5. Repeat
        cols[4].vertical_centered(|ui| {
            let (icon, active) = match app.repeat_mode {
                RepeatMode::Off => ("🔁", false),
                RepeatMode::All => ("🔁", true),
                RepeatMode::One => ("🔂", true),
            };
            let fg = if active { live_tint } else { p.text_secondary };
            if ui
                .add_sized(
                    [44.0, 44.0],
                    egui::Button::new(RichText::new(icon).size(18.0).color(fg))
                        .fill(Color32::TRANSPARENT)
                        .stroke(Stroke::NONE),
                )
                .clicked()
            {
                app.cycle_repeat_mode();
            }
        });
    });

    if !compact {
        ui.add_space(12.0);
        // Bottom utility pills row
        let is_off = app.is_song_offline(song);
        ScrollArea::horizontal()
            .id_salt("player_quick_pills")
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    if ui
                        .add(
                            egui::Button::new(
                                RichText::new("⏱ Sleep").size(11.8).color(if app.sleep_deadline.is_some() {
                                    live_tint
                                } else {
                                    p.text_primary
                                }),
                            )
                            .fill(p.surface)
                            .corner_radius(CornerRadius::same(14)),
                        )
                        .clicked()
                    {
                        app.show_sleep_modal = true;
                    }
                    if ui
                        .add(
                            egui::Button::new(
                                RichText::new("+ Playlist").size(11.8).color(p.text_primary),
                            )
                            .fill(p.surface)
                            .corner_radius(CornerRadius::same(14)),
                        )
                        .clicked()
                    {
                        app.add_playlist_target = Some(song.clone());
                    }
                    if !song.is_local_or_quran()
                        && ui
                            .add(
                                egui::Button::new(
                                    RichText::new(if is_off { "✓ Offline" } else { "↓ Unduh" })
                                        .size(11.8)
                                        .color(if is_off { SPOTIFY_GREEN } else { p.text_primary }),
                                )
                                .fill(p.surface)
                                .corner_radius(CornerRadius::same(14)),
                            )
                            .clicked()
                    {
                        app.start_download(song.clone(), ctx.clone());
                    }
                    if !song.is_local_or_quran()
                        && ui
                            .add(
                                egui::Button::new(
                                    RichText::new("✦ Radio").size(11.8).color(p.text_primary),
                                )
                                .fill(p.surface)
                                .corner_radius(CornerRadius::same(14)),
                            )
                            .clicked()
                    {
                        app.start_radio(song.clone(), ctx.clone());
                    }
                    let spd = app.settings.playback_speed;
                    if ui
                        .add(
                            egui::Button::new(
                                RichText::new(format!("{spd:.2}×"))
                                    .size(11.8)
                                    .strong()
                                    .color(if (spd - 1.0).abs() > 0.01 {
                                        live_tint
                                    } else {
                                        p.text_primary
                                    }),
                            )
                            .fill(p.surface)
                            .corner_radius(CornerRadius::same(14)),
                        )
                        .clicked()
                    {
                        let next_sp = if spd < 0.9 {
                            1.0
                        } else if spd < 1.15 {
                            1.25
                        } else if spd < 1.4 {
                            1.5
                        } else {
                            0.75
                        };
                        app.settings.playback_speed = next_sp;
                        app.audio.set_speed(next_sp);
                        app.save_settings_and_vault();
                    }
                });
            });
    }
}

fn render_lyrics_panel(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    song: &Song,
    status: &AudioStatus,
    live_tint: Color32,
    p: &RustifyPalette,
) {
    // Lyrics Controls Header Bar
    ui.horizontal(|ui| {
        if ui.small_button("A-").clicked() {
            app.lyrics_font_scale = (app.lyrics_font_scale - 0.1).clamp(0.7, 1.8);
        }
        if ui.small_button("A+").clicked() {
            app.lyrics_font_scale = (app.lyrics_font_scale + 0.1).clamp(0.7, 1.8);
        }
        if ui.small_button("🔍 Cari").clicked() {
            app.manual_lyrics_buf = format!("{} {}", song.title, song.artist);
            app.show_manual_lyrics = true;
        }
        if ui.small_button("↻ Muat Ulang").clicked() {
            app.load_lyrics_for_song(song, true, ctx.clone());
        }
        if ui.small_button("Salin").clicked() {
            let full_txt = if !app.synced_lyrics.is_empty() {
                app.synced_lyrics
                    .iter()
                    .map(|l| l.text.clone())
                    .collect::<Vec<_>>()
                    .join("\n")
            } else {
                app.plain_lyrics.clone().unwrap_or_default()
            };
            if full_txt.trim().is_empty() {
                app.set_notice("Belum ada teks lirik untuk disalin.");
            } else {
                let _ = jni_bridge::set_clipboard(&full_txt);
                app.set_notice("Lirik disalin ke clipboard.");
            }
        }
    });

    if !app.lyrics_source.is_empty() {
        ui.label(
            RichText::new(format!("Sumber: {}", app.lyrics_source))
                .size(11.0)
                .color(p.text_secondary),
        );
    }
    ui.add_space(6.0);

    let panel_h = (ui.available_height() - 180.0).max(200.0);
    egui::Frame::new()
        .fill(lerp_color(p.surface, live_tint, if p.is_light { 0.04 } else { 0.10 }))
        .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
        .corner_radius(CornerRadius::same(16))
        .inner_margin(Margin::symmetric(14, 12))
        .show(ui, |ui| {
            ui.set_min_height(panel_h);
            if app.lyrics_loading {
                ui.vertical_centered(|ui| {
                    ui.add_space(40.0);
                    ui.add(egui::Spinner::new().color(live_tint));
                    ui.add_space(8.0);
                    ui.label(
                        RichText::new("Mencari lirik lagu...")
                            .size(13.0)
                            .color(p.text_secondary),
                    );
                });
                return;
            }

            let active_idx = app.active_lyric_index(status.position_ms);
            let scale = app.lyrics_font_scale;
            let synced_snap = app.synced_lyrics.clone();
            let plain_snap = app.plain_lyrics.clone();
            let mut seek_target: Option<i64> = None;

            ScrollArea::vertical()
                .id_salt("player_lyrics_scroll")
                .max_height(panel_h)
                .auto_shrink([false, false])
                .show(ui, |ui| {
                    if !synced_snap.is_empty() {
                        for (idx, line) in synced_snap.iter().enumerate() {
                            let is_active = active_idx == Some(idx);
                            let txt_col = if is_active {
                                if p.is_light {
                                    live_tint
                                } else {
                                    Color32::WHITE
                                }
                            } else {
                                with_alpha(p.text_secondary, 0.72)
                            };
                            let sz = if is_active { 18.5 * scale } else { 15.0 * scale };
                            let rich = if is_active {
                                RichText::new(&line.text).size(sz).strong().color(txt_col)
                            } else {
                                RichText::new(&line.text).size(sz).color(txt_col)
                            };
                            let resp = ui.add(
                                egui::Label::new(rich).wrap().sense(Sense::click()),
                            );
                            if resp.clicked() {
                                seek_target = Some(line.timestamp_ms);
                            }
                            if is_active && status.is_playing && !ui.ui_contains_pointer() {
                                resp.scroll_to_me(Some(Align::Center));
                            }
                            ui.add_space(10.0);
                        }
                    } else if let Some(plain) = plain_snap {
                        ui.add(
                            egui::Label::new(
                                RichText::new(plain)
                                    .size(15.0 * scale)
                                    .color(p.text_primary),
                            )
                            .wrap(),
                        );
                    } else {
                        ui.vertical_centered(|ui| {
                            ui.add_space(36.0);
                            ui.label(
                                RichText::new("Lirik belum tersedia.")
                                    .size(14.0)
                                    .strong()
                                    .color(p.text_primary),
                            );
                            ui.add_space(4.0);
                            ui.label(
                                RichText::new("Ketuk '🔍 Cari' di atas untuk mencari lirik secara manual.")
                                    .size(12.0)
                                    .color(p.text_secondary),
                            );
                        });
                    }
                });

            if let Some(ms) = seek_target {
                app.audio.seek_ms(ms);
            }
        });
}
