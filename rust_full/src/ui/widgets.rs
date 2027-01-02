use crate::models::Song;
use crate::theme::{alpha_blend, lerp_color, with_alpha, RustifyPalette, SPOTIFY_GREEN};
use eframe::egui::{
    self, Align, Color32, CornerRadius, Margin, Pos2, Rect, RichText, Sense, Stroke,
    TextureHandle, Vec2,
};
use std::time::{SystemTime, UNIX_EPOCH};

pub fn now_secs_f64() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

/// 3 vertical bars pulsing rhythmically when audio is playing (identical to LiveEqualizerBars).
pub fn live_equalizer_bars(ui: &mut egui::Ui, is_playing: bool, color: Color32, size: f32) {
    let (rect, _) = ui.allocate_exact_size(Vec2::splat(size), Sense::hover());
    let bar_w = (size * 0.19).clamp(2.2, 4.0);
    let gap = (size * 0.12).clamp(1.5, 3.0);
    let total_w = bar_w * 3.0 + gap * 2.0;
    let start_x = rect.center().x - total_w * 0.5;
    let t = (now_secs_f64() / 0.95) as f32;
    let phases = [0.0_f32, 0.37_f32, 0.71_f32];
    let static_h = [0.42_f32, 0.72_f32, 0.50_f32];

    for i in 0..3 {
        let frac = if !is_playing {
            static_h[i]
        } else {
            let phase = (t + phases[i]).fract();
            let tri = if phase < 0.5 { phase * 2.0 } else { 2.0 - phase * 2.0 };
            0.24 + tri * 0.76
        };
        let h = (size * frac).clamp(3.0, size);
        let x0 = start_x + (bar_w + gap) * i as f32;
        let bar_rect = Rect::from_min_max(
            Pos2::new(x0, rect.bottom() - h),
            Pos2::new(x0 + bar_w, rect.bottom()),
        );
        ui.painter()
            .rect_filled(bar_rect, CornerRadius::same(bar_w.round() as u8), color);
    }
}

/// Glowing pulsing live red dot (identical to PulsingLiveDot).
pub fn pulsing_live_dot(ui: &mut egui::Ui, color: Color32, size: f32) {
    let (rect, _) = ui.allocate_exact_size(Vec2::splat(size + 8.0), Sense::hover());
    let t = ((now_secs_f64() * 2.4).sin() * 0.5 + 0.5) as f32;
    let center = rect.center();
    ui.painter().circle_filled(
        center,
        size * 0.5 + 2.5 + t * 2.5,
        with_alpha(color, 0.22 + t * 0.25),
    );
    ui.painter().circle_filled(center, size * 0.5, color);
}

pub fn row_divider(ui: &mut egui::Ui, p: &RustifyPalette) {
    let col = alpha_blend(p.border, p.surface_elevated);
    let (rect, _) = ui.allocate_exact_size(
        Vec2::new((ui.available_width() - 32.0).max(20.0), 1.0),
        Sense::hover(),
    );
    ui.painter().line_segment(
        [Pos2::new(rect.left() + 16.0, rect.center().y), Pos2::new(rect.right() - 16.0, rect.center().y)],
        Stroke::new(0.75_f32, col),
    );
}

pub fn section_label(ui: &mut egui::Ui, text: &str, p: &RustifyPalette) {
    ui.label(
        RichText::new(text.to_uppercase())
            .size(11.5)
            .strong()
            .color(p.text_secondary),
    );
    ui.add_space(6.0);
}

pub fn header_action_icon(
    ui: &mut egui::Ui,
    label: &str,
    tooltip: &str,
    highlight: bool,
    p: &RustifyPalette,
) -> bool {
    let fill = if highlight {
        alpha_blend(with_alpha(p.accent, if p.is_light { 0.14 } else { 0.22 }), p.bg)
    } else {
        alpha_blend(with_alpha(p.surface_elevated, 0.86), p.bg)
    };
    let border_col = if highlight {
        with_alpha(p.accent, 0.45)
    } else {
        alpha_blend(p.border, p.surface_elevated)
    };
    let resp = ui
        .add_sized(
            [36.0, 36.0],
            egui::Button::new(
                RichText::new(label)
                    .size(13.5)
                    .strong()
                    .color(if highlight { p.accent } else { p.text_primary }),
            )
            .fill(fill)
            .stroke(Stroke::new(0.75_f32, border_col))
            .corner_radius(CornerRadius::same(18)),
        )
        .on_hover_text(tooltip);
    resp.clicked()
}

pub fn toggle_pill(ui: &mut egui::Ui, value: bool, p: &RustifyPalette) -> bool {
    let desired = Vec2::new(46.0, 26.0);
    let (rect, resp) = ui.allocate_exact_size(desired, Sense::click());
    let bg = if value {
        p.accent
    } else if p.is_light {
        Color32::from_rgb(0xD1, 0xD5, 0xDB)
    } else {
        Color32::from_rgb(0x2D, 0x31, 0x3F)
    };
    ui.painter().rect_filled(rect, CornerRadius::same(13), bg);
    let knob_x = if value {
        rect.right() - 13.0
    } else {
        rect.left() + 13.0
    };
    ui.painter()
        .circle_filled(Pos2::new(knob_x, rect.center().y), 10.0, Color32::WHITE);
    resp.clicked()
}

pub enum SongRowEvent {
    None,
    Play,
    Download,
    ToggleFav,
    OpenMenu,
    Remove,
}

#[allow(clippy::too_many_arguments)]
pub fn song_tile_row(
    ui: &mut egui::Ui,
    song: &Song,
    thumb: Option<&TextureHandle>,
    is_current: bool,
    is_playing: bool,
    is_fav: bool,
    is_offline: bool,
    dl_progress: Option<f32>,
    allow_delete: bool,
    live_tint: Color32,
    p: &RustifyPalette,
) -> SongRowEvent {
    let mut ev = SongRowEvent::None;
    let row_bg = if is_current {
        lerp_color(p.surface_elevated, live_tint, 0.14)
    } else {
        Color32::TRANSPARENT
    };
    let border = if is_current {
        Stroke::new(0.8_f32, with_alpha(live_tint, 0.45))
    } else {
        Stroke::NONE
    };

    egui::Frame::new()
        .fill(row_bg)
        .stroke(border)
        .corner_radius(CornerRadius::same(14))
        .inner_margin(Margin::symmetric(10, 7))
        .show(ui, |ui| {
            ui.horizontal(|ui| {
                // Left cover image
                let img_sz = Vec2::splat(50.0);
                let (img_rect, img_resp) = ui.allocate_exact_size(img_sz, Sense::click());
                if let Some(tex) = thumb {
                    egui::Image::new(tex)
                        .fit_to_exact_size(img_sz)
                        .corner_radius(CornerRadius::same(10))
                        .paint_at(ui, img_rect);
                } else {
                    ui.painter().rect_filled(img_rect, CornerRadius::same(10), p.surface_elevated);
                }
                if is_current {
                    ui.painter().rect_filled(
                        img_rect,
                        CornerRadius::same(10),
                        Color32::from_rgba_unmultiplied(0, 0, 0, 96),
                    );
                    let mut child_ui = ui.new_child(egui::UiBuilder::new().max_rect(
                        Rect::from_center_size(img_rect.center(), Vec2::splat(16.0)),
                    ));
                    live_equalizer_bars(&mut child_ui, is_playing, Color32::WHITE, 16.0);
                }
                if img_resp.clicked() {
                    ev = SongRowEvent::Play;
                }

                ui.add_space(6.0);

                // Middle title + artist + duration
                let right_reserved = 104.0;
                let text_w = (ui.available_width() - right_reserved).max(80.0);
                let info_resp = ui
                    .allocate_ui_with_layout(
                        Vec2::new(text_w, 48.0),
                        egui::Layout::top_down(Align::LEFT),
                        |ui| {
                            ui.add(
                                egui::Label::new(
                                    RichText::new(&song.title)
                                        .size(14.0)
                                        .strong()
                                        .color(if is_current { live_tint } else { p.text_primary }),
                                )
                                .truncate(),
                            );
                            let sub = if song.id.starts_with("local_") {
                                format!("{} • Lokal HP", song.artist)
                            } else if is_offline {
                                format!("{} • {} • Offline", song.artist, song.formatted_duration())
                            } else if song.duration_secs > 0 {
                                format!("{} • {}", song.artist, song.formatted_duration())
                            } else {
                                song.artist.clone()
                            };
                            ui.add(
                                egui::Label::new(
                                    RichText::new(sub)
                                        .size(11.8)
                                        .color(if is_offline { SPOTIFY_GREEN } else { p.textSecondary_compat() }),
                                )
                                .truncate(),
                            );
                        },
                    )
                    .response
                    .interact(Sense::click());
                if info_resp.clicked() {
                    ev = SongRowEvent::Play;
                }

                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    if ui
                        .add_sized(
                            [30.0, 32.0],
                            egui::Button::new(
                                RichText::new("•••")
                                    .size(11.0)
                                    .color(p.text_secondary),
                            )
                            .fill(Color32::TRANSPARENT)
                            .stroke(Stroke::NONE),
                        )
                        .clicked()
                    {
                        ev = SongRowEvent::OpenMenu;
                    }

                    if allow_delete {
                        if ui
                            .add_sized(
                                [32.0, 32.0],
                                egui::Button::new(
                                    RichText::new("Hps")
                                        .size(10.5)
                                        .color(Color32::from_rgb(248, 113, 113)),
                                )
                                .fill(Color32::from_rgba_unmultiplied(239, 68, 68, 28))
                                .corner_radius(CornerRadius::same(8)),
                            )
                            .clicked()
                        {
                            ev = SongRowEvent::Remove;
                        }
                    } else if let Some(prog) = dl_progress {
                        let pct = (prog * 100.0).clamp(1.0, 99.0).round() as i32;
                        ui.label(
                            RichText::new(format!("{pct}%"))
                                .size(11.5)
                                .strong()
                                .color(p.accent),
                        );
                    } else if is_offline {
                        ui.label(
                            RichText::new("✓")
                                .size(14.5)
                                .strong()
                                .color(SPOTIFY_GREEN),
                        );
                    } else if !song.is_local_or_quran()
                        && ui
                            .add_sized(
                                [32.0, 32.0],
                                egui::Button::new(
                                    RichText::new("↓")
                                        .size(14.0)
                                        .strong()
                                        .color(p.text_secondary),
                                )
                                .fill(Color32::TRANSPARENT)
                                .stroke(Stroke::NONE),
                            )
                            .clicked()
                    {
                        ev = SongRowEvent::Download;
                    }

                    if ui
                        .add_sized(
                            [30.0, 32.0],
                            egui::Button::new(
                                RichText::new(if is_fav { "♥" } else { "♡" })
                                    .size(15.0)
                                    .color(if is_fav {
                                        Color32::from_rgb(0xEC, 0x48, 0x99)
                                    } else {
                                        p.text_secondary
                                    }),
                            )
                            .fill(Color32::TRANSPARENT)
                            .stroke(Stroke::NONE),
                        )
                        .clicked()
                    {
                        ev = SongRowEvent::ToggleFav;
                    }
                });
            });
        });
    ev
}

pub enum MiniPlayerAction {
    None,
    OpenFullPlayer,
    ToggleFav,
    TogglePlayPause,
    Next,
}

#[allow(clippy::too_many_arguments)]
pub fn render_mini_player(
    ui: &mut egui::Ui,
    song: &Song,
    thumb: Option<&TextureHandle>,
    is_playing: bool,
    is_loading: bool,
    pos_ms: i64,
    dur_ms: i64,
    last_error: Option<&str>,
    is_fav: bool,
    live_tint: Color32,
    p: &RustifyPalette,
) -> MiniPlayerAction {
    let mut act = MiniPlayerAction::None;
    let capsule_bg = if p.is_light {
        lerp_color(Color32::WHITE, live_tint, 0.07)
    } else {
        lerp_color(Color32::from_rgb(0x17, 0x18, 0x1E), live_tint, 0.24)
    };
    let border_col = with_alpha(live_tint, if p.is_light { 0.22 } else { 0.30 });

    egui::Frame::new()
        .fill(capsule_bg)
        .stroke(Stroke::new(0.9_f32, border_col))
        .corner_radius(CornerRadius::same(22))
        .inner_margin(Margin {
            left: 8,
            right: 8,
            top: 6,
            bottom: 4,
        })
        .show(ui, |ui| {
            ui.horizontal(|ui| {
                // Art thumbnail 44x44
                let img_sz = Vec2::splat(44.0);
                let (art_rect, art_resp) = ui.allocate_exact_size(img_sz, Sense::click());
                if let Some(tex) = thumb {
                    egui::Image::new(tex)
                        .fit_to_exact_size(img_sz)
                        .corner_radius(CornerRadius::same(14))
                        .paint_at(ui, art_rect);
                } else {
                    ui.painter()
                        .rect_filled(art_rect, CornerRadius::same(14), live_tint);
                }
                if is_playing {
                    ui.painter().rect_filled(
                        art_rect,
                        CornerRadius::same(14),
                        Color32::from_rgba_unmultiplied(0, 0, 0, 86),
                    );
                    let mut child_ui = ui.new_child(egui::UiBuilder::new().max_rect(
                        Rect::from_center_size(art_rect.center(), Vec2::splat(16.0)),
                    ));
                    live_equalizer_bars(&mut child_ui, true, Color32::WHITE, 16.0);
                }
                if art_resp.clicked() {
                    act = MiniPlayerAction::OpenFullPlayer;
                }

                ui.add_space(6.0);

                // Title & artist area
                let text_w = (ui.available_width() - 118.0).max(70.0);
                let info_resp = ui
                    .allocate_ui_with_layout(
                        Vec2::new(text_w, 42.0),
                        egui::Layout::top_down(Align::LEFT),
                        |ui| {
                            ui.add(
                                egui::Label::new(
                                    RichText::new(&song.title)
                                        .size(13.8)
                                        .strong()
                                        .color(p.text_primary),
                                )
                                .truncate(),
                            );
                            let sub = if last_error.is_some() {
                                "Ketuk untuk coba putar ulang"
                            } else {
                                song.artist.as_str()
                            };
                            ui.add(
                                egui::Label::new(
                                    RichText::new(sub)
                                        .size(12.0)
                                        .color(if last_error.is_some() {
                                            Color32::from_rgb(251, 146, 60)
                                        } else {
                                            p.text_secondary
                                        }),
                                )
                                .truncate(),
                            );
                        },
                    )
                    .response
                    .interact(Sense::click());
                if info_resp.clicked() {
                    act = MiniPlayerAction::OpenFullPlayer;
                }

                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                    if ui
                        .add_sized(
                            [34.0, 36.0],
                            egui::Button::new(
                                RichText::new("⏭")
                                    .size(16.0)
                                    .color(p.text_primary),
                            )
                            .fill(Color32::TRANSPARENT)
                            .stroke(Stroke::NONE),
                        )
                        .clicked()
                    {
                        act = MiniPlayerAction::Next;
                    }

                    if is_loading {
                        ui.add_sized([38.0, 38.0], egui::Spinner::new().color(if p.is_light { live_tint } else { Color32::WHITE }));
                    } else {
                        let btn_bg = if p.is_light { p.text_primary } else { Color32::WHITE };
                        let btn_fg = if p.is_light { Color32::WHITE } else { Color32::BLACK };
                        if ui
                            .add_sized(
                                [38.0, 38.0],
                                egui::Button::new(
                                    RichText::new(if is_playing { "❚❚" } else { "▶" })
                                        .size(13.5)
                                        .strong()
                                        .color(btn_fg),
                                )
                                .fill(btn_bg)
                                .stroke(Stroke::NONE)
                                .corner_radius(CornerRadius::same(19)),
                            )
                            .clicked()
                        {
                            act = MiniPlayerAction::TogglePlayPause;
                        }
                    }

                    if ui
                        .add_sized(
                            [32.0, 36.0],
                            egui::Button::new(
                                RichText::new(if is_fav { "♥" } else { "♡" })
                                    .size(16.0)
                                    .color(if is_fav { p.accent_glow } else { p.text_secondary }),
                            )
                            .fill(Color32::TRANSPARENT)
                            .stroke(Stroke::NONE),
                        )
                        .clicked()
                    {
                        act = MiniPlayerAction::ToggleFav;
                    }
                });
            });

            ui.add_space(4.0);
            let frac = if dur_ms > 0 {
                (pos_ms as f32 / dur_ms as f32).clamp(0.0, 1.0)
            } else {
                0.0
            };
            let (bar_rect, _) = ui.allocate_exact_size(
                Vec2::new((ui.available_width() - 16.0).max(20.0), 2.5),
                Sense::hover(),
            );
            let track_bg = if p.is_light {
                Color32::from_rgba_unmultiplied(0, 0, 0, 20)
            } else {
                Color32::from_rgba_unmultiplied(255, 255, 255, 26)
            };
            let fill_col = if p.is_light {
                live_tint
            } else {
                Color32::from_rgba_unmultiplied(255, 255, 255, 224)
            };
            ui.painter().rect_filled(bar_rect, CornerRadius::same(2), track_bg);
            let mut filled = bar_rect;
            filled.set_width(bar_rect.width() * frac);
            ui.painter().rect_filled(filled, CornerRadius::same(2), fill_col);
        });

    act
}

trait PaletteCompat {
    #[allow(non_snake_case)]
    fn textSecondary_compat(&self) -> Color32;
}
impl PaletteCompat for RustifyPalette {
    fn textSecondary_compat(&self) -> Color32 {
        self.text_secondary
    }
}
