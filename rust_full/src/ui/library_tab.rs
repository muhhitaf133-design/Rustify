use crate::audio_backend::AudioStatus;
use crate::models::{Song, SubScreen};
use crate::theme::{alpha_blend, lerp_color, with_alpha, RustifyPalette, SPOTIFY_GREEN};
use crate::ui::widgets::{header_action_icon, section_label, song_tile_row, SongRowEvent};
use crate::ui::RustifyFullApp;
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, RichText, ScrollArea, Sense, Stroke, Vec2,
};

pub fn render(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    p: &RustifyPalette,
) {
    let live_tint = app.live_tint(p);

    ui.horizontal(|ui| {
        ui.label(
            RichText::new("Koleksi")
                .size(25.0)
                .strong()
                .color(p.text_primary),
        );
        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
            if header_action_icon(ui, "⚙", "Pengaturan", false, p) {
                app.subscreen = SubScreen::Settings;
            }
            ui.add_space(6.0);
            if header_action_icon(ui, "↓YT", "Impor Playlist YouTube", false, p) {
                app.show_import_yt = true;
            }
            ui.add_space(6.0);
            if header_action_icon(ui, "+", "Buat Playlist Baru", false, p) {
                app.show_create_playlist = true;
            }
        });
    });

    ui.add_space(10.0);

    ScrollArea::vertical()
        .id_salt("library_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            // Quick Mix Row
            let favs = app.favorite_songs();
            let recents = app.recent_songs();
            ui.columns(2, |cols| {
                let mix_btn = cols[0].add_sized(
                    [cols[0].available_width(), 44.0],
                    egui::Button::new(
                        RichText::new("✦  Mix Favoritku")
                            .size(13.0)
                            .strong()
                            .color(Color32::WHITE),
                    )
                    .fill(lerp_color(p.surface_elevated, live_tint, 0.35))
                    .stroke(Stroke::new(0.75_f32, with_alpha(live_tint, 0.55)))
                    .corner_radius(CornerRadius::same(12)),
                );
                if mix_btn.clicked() {
                    if favs.is_empty() {
                        app.quick_play_mix(
                            "musik santai populer indonesia".to_string(),
                            "Mix Koleksi".to_string(),
                            ctx.clone(),
                        );
                    } else {
                        let mut sh = favs.clone();
                        sh.reverse();
                        app.shuffle_enabled = true;
                        app.play_songs(sh, 0, ctx.clone());
                    }
                }

                let recent_btn = cols[1].add_sized(
                    [cols[1].available_width(), 44.0],
                    egui::Button::new(
                        RichText::new("↺  Putar Terakhir")
                            .size(13.0)
                            .strong()
                            .color(p.text_primary),
                    )
                    .fill(p.surface)
                    .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                    .corner_radius(CornerRadius::same(12)),
                );
                if recent_btn.clicked() {
                    if recents.is_empty() {
                        app.set_notice("Belum ada riwayat putar.");
                    } else {
                        app.play_songs(recents.clone(), 0, ctx.clone());
                    }
                }
            });

            ui.add_space(12.0);

            // Pinned Favorites Card (Lagu Disukai)
            let fav_card = egui::Frame::new()
                .fill(lerp_color(
                    p.surface_elevated,
                    Color32::from_rgb(0xEC, 0x48, 0x99),
                    0.18,
                ))
                .stroke(Stroke::new(
                    0.8_f32,
                    Color32::from_rgba_unmultiplied(0xEC, 0x48, 0x99, 100),
                ))
                .corner_radius(CornerRadius::same(14))
                .inner_margin(Margin::symmetric(12, 10))
                .show(ui, |ui| {
                    ui.horizontal(|ui| {
                        let (r, _) = ui.allocate_exact_size(Vec2::splat(48.0), Sense::hover());
                        ui.painter().rect_filled(
                            r,
                            CornerRadius::same(12),
                            Color32::from_rgb(0xEC, 0x48, 0x99),
                        );
                        ui.painter().text(
                            r.center(),
                            egui::Align2::CENTER_CENTER,
                            "♥",
                            egui::FontId::proportional(22.0),
                            Color32::WHITE,
                        );
                        ui.add_space(8.0);
                        ui.vertical(|ui| {
                            ui.label(
                                RichText::new("Lagu Disukai")
                                    .size(15.0)
                                    .strong()
                                    .color(p.text_primary),
                            );
                            ui.label(
                                RichText::new(format!("{} lagu favorit", favs.len()))
                                    .size(12.0)
                                    .color(p.text_secondary),
                            );
                        });
                        ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                            ui.label(
                                RichText::new("›")
                                    .size(20.0)
                                    .color(p.text_secondary),
                            );
                        });
                    });
                })
                .response
                .interact(Sense::click());
            if fav_card.clicked() {
                app.subscreen = SubScreen::PlaylistDetail {
                    is_favorites: true,
                    playlist_idx: 0,
                };
            }

            ui.add_space(16.0);
            section_label(ui, "Playlist kamu", p);

            let pls = app.ordered_playlists();
            if pls.is_empty() {
                egui::Frame::new()
                    .fill(p.surface)
                    .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                    .corner_radius(CornerRadius::same(14))
                    .inner_margin(Margin::symmetric(14, 14))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new("Belum ada playlist buatan atau impor YouTube.")
                                .size(13.0)
                                .color(p.text_secondary),
                        );
                        ui.add_space(8.0);
                        ui.horizontal(|ui| {
                            if ui
                                .add(egui::Button::new("+ Buat Playlist").fill(live_tint))
                                .clicked()
                            {
                                app.show_create_playlist = true;
                            }
                            if ui.button("↓ Impor YouTube").clicked() {
                                app.show_import_yt = true;
                            }
                        });
                    });
            } else {
                for (i, pl) in pls.iter().enumerate() {
                    let cover = pl
                        .cover_url
                        .as_deref()
                        .and_then(|u| app.ensure_thumb(u, None, ctx.clone()));
                    let resp = egui::Frame::new()
                        .fill(p.surface)
                        .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                        .corner_radius(CornerRadius::same(14))
                        .inner_margin(Margin::symmetric(10, 9))
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                let sz = Vec2::splat(46.0);
                                let (r, _) = ui.allocate_exact_size(sz, Sense::hover());
                                if let Some(tex) = cover.as_ref() {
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
                                    ui.painter().text(
                                        r.center(),
                                        egui::Align2::CENTER_CENTER,
                                        "♫",
                                        egui::FontId::proportional(20.0),
                                        live_tint,
                                    );
                                }
                                ui.add_space(6.0);
                                ui.vertical(|ui| {
                                    ui.label(
                                        RichText::new(&pl.name)
                                            .size(14.5)
                                            .strong()
                                            .color(p.text_primary),
                                    );
                                    let kind = if pl.source == "youtube" {
                                        "Impor YouTube"
                                    } else {
                                        "Playlist Lokal"
                                    };
                                    ui.label(
                                        RichText::new(format!("{} lagu • {kind}", pl.song_ids.len()))
                                            .size(11.5)
                                            .color(p.text_secondary),
                                    );
                                });
                                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                    ui.label(
                                        RichText::new("›")
                                            .size(19.0)
                                            .color(p.text_secondary),
                                    );
                                });
                            });
                        })
                        .response
                        .interact(Sense::click());
                    if resp.clicked() {
                        app.subscreen = SubScreen::PlaylistDetail {
                            is_favorites: false,
                            playlist_idx: i,
                        };
                    }
                    ui.add_space(6.0);
                }
            }

            if !recents.is_empty() {
                ui.add_space(14.0);
                section_label(ui, "Baru diputar", p);
                for (idx, s) in recents.iter().take(10).enumerate() {
                    let thumb = app.ensure_thumb(&s.thumbnail_url, Some(&s.id), ctx.clone());
                    let is_fav = app.is_favorite(&s.id);
                    let is_off = app.is_song_offline(s);
                    let dl_prog = app.active_downloads.get(&s.id).map(|d| d.progress);
                    let is_cur = app.current_song().map(|c| c.id.as_str()) == Some(s.id.as_str());
                    match song_tile_row(
                        ui,
                        s,
                        thumb.as_ref(),
                        is_cur,
                        false,
                        is_fav,
                        is_off,
                        dl_prog,
                        false,
                        live_tint,
                        p,
                    ) {
                        SongRowEvent::Play => app.play_songs(recents.clone(), idx, ctx.clone()),
                        SongRowEvent::Download => app.start_download(s.clone(), ctx.clone()),
                        SongRowEvent::ToggleFav => app.toggle_favorite(s),
                        SongRowEvent::OpenMenu => app.song_menu_target = Some(s.clone()),
                        _ => {}
                    }
                    ui.add_space(2.0);
                }
            }

            ui.add_space(28.0);
        });
}

pub fn render_playlist_detail(
    app: &mut RustifyFullApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
    status: &AudioStatus,
    p: &RustifyPalette,
    is_favorites: bool,
    playlist_idx: usize,
) {
    let live_tint = app.live_tint(p);
    let pls = app.ordered_playlists();
    let pl_opt = if is_favorites {
        None
    } else {
        pls.get(playlist_idx).cloned()
    };

    if !is_favorites && pl_opt.is_none() {
        app.subscreen = SubScreen::None;
        return;
    }

    let (title, subtitle, songs): (String, String, Vec<Song>) = if is_favorites {
        let f = app.favorite_songs();
        (
            "Lagu Disukai".to_string(),
            format!("{} lagu favorit Anda", f.len()),
            f,
        )
    } else if let Some(pl) = &pl_opt {
        let list: Vec<Song> = pl
            .song_ids
            .iter()
            .filter_map(|id| app.find_song(id))
            .collect();
        (
            pl.name.clone(),
            format!("{} lagu", list.len()),
            list,
        )
    } else {
        ("Playlist".to_string(), String::new(), Vec::new())
    };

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
        if let Some(pl) = &pl_opt {
            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new("Hapus Playlist")
                                .size(11.5)
                                .color(Color32::from_rgb(248, 113, 113)),
                        )
                        .fill(Color32::from_rgba_unmultiplied(239, 68, 68, 28))
                        .corner_radius(CornerRadius::same(10)),
                    )
                    .clicked()
                {
                    app.vault.playlists.remove(&pl.id);
                    app.storage.save_atomic(&app.vault);
                    app.subscreen = SubScreen::None;
                    app.set_notice(format!("Playlist '{}' dihapus.", pl.name));
                }
            });
        }
    });

    ui.add_space(10.0);

    ScrollArea::vertical()
        .id_salt("playlist_detail_scroll")
        .auto_shrink([false, false])
        .show(ui, |ui| {
            egui::Frame::new()
                .fill(lerp_color(p.surface_elevated, live_tint, 0.24))
                .stroke(Stroke::new(0.8_f32, with_alpha(live_tint, 0.45)))
                .corner_radius(CornerRadius::same(16))
                .inner_margin(Margin::symmetric(16, 14))
                .show(ui, |ui| {
                    ui.label(
                        RichText::new(&title)
                            .size(22.0)
                            .strong()
                            .color(p.text_primary),
                    );
                    ui.label(
                        RichText::new(&subtitle)
                            .size(12.5)
                            .color(p.text_secondary),
                    );
                    ui.add_space(10.0);
                    ui.horizontal_wrapped(|ui| {
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("▶ Putar Semua")
                                        .size(12.5)
                                        .strong()
                                        .color(Color32::BLACK),
                                )
                                .fill(SPOTIFY_GREEN)
                                .corner_radius(CornerRadius::same(16)),
                            )
                            .clicked()
                            && !songs.is_empty()
                        {
                            app.play_songs(songs.clone(), 0, ctx.clone());
                        }
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("⇄ Acak")
                                        .size(12.5)
                                        .color(p.text_primary),
                                )
                                .fill(p.surface)
                                .corner_radius(CornerRadius::same(16)),
                            )
                            .clicked()
                            && !songs.is_empty()
                        {
                            let mut sh = songs.clone();
                            sh.reverse();
                            app.shuffle_enabled = true;
                            app.play_songs(sh, 0, ctx.clone());
                        }
                        if ui
                            .add(
                                egui::Button::new(
                                    RichText::new("📥 Ekspor MP3")
                                        .size(12.5)
                                        .color(p.text_primary),
                                )
                                .fill(p.surface)
                                .corner_radius(CornerRadius::same(16)),
                            )
                            .clicked()
                        {
                            app.export_mp3_songs(songs.clone(), title.clone(), ctx.clone());
                        }
                    });
                });

            ui.add_space(12.0);
            if songs.is_empty() {
                ui.label(
                    RichText::new("Belum ada lagu di daftar ini.")
                        .size(13.0)
                        .color(p.text_secondary),
                );
            } else {
                let current_id = app.current_song().map(|s| s.id.clone());
                let mut remove_id: Option<String> = None;
                for (idx, s) in songs.iter().enumerate() {
                    let thumb = app.ensure_thumb(&s.thumbnail_url, Some(&s.id), ctx.clone());
                    let is_cur = current_id.as_deref() == Some(s.id.as_str());
                    let is_fav = app.is_favorite(&s.id);
                    let is_off = app.is_song_offline(s);
                    let dl_prog = app.active_downloads.get(&s.id).map(|d| d.progress);

                    match song_tile_row(
                        ui,
                        s,
                        thumb.as_ref(),
                        is_cur,
                        is_cur && status.is_playing,
                        is_fav,
                        is_off,
                        dl_prog,
                        true,
                        live_tint,
                        p,
                    ) {
                        SongRowEvent::Play => app.play_songs(songs.clone(), idx, ctx.clone()),
                        SongRowEvent::Download => app.start_download(s.clone(), ctx.clone()),
                        SongRowEvent::ToggleFav => app.toggle_favorite(s),
                        SongRowEvent::OpenMenu => app.song_menu_target = Some(s.clone()),
                        SongRowEvent::Remove => remove_id = Some(s.id.clone()),
                        SongRowEvent::None => {}
                    }
                    ui.add_space(2.0);
                }

                if let Some(rid) = remove_id {
                    if is_favorites {
                        app.vault.favorites.retain(|x| x != &rid);
                    } else if let Some(pl) = &pl_opt {
                        if let Some(mut_pl) = app.vault.playlists.get_mut(&pl.id) {
                            mut_pl.song_ids.retain(|x| x != &rid);
                        }
                    }
                    app.storage.save_atomic(&app.vault);
                    app.set_notice("Lagu dihapus dari daftar.");
                }
            }
            ui.add_space(28.0);
        });
}
