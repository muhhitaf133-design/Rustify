use eframe::egui::{self, Color32, FontId, Pos2, Rect, Shape, Stroke};
use std::time::Instant;

fn ease_out_cubic(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    1.0 - (1.0 - t).powi(3)
}

fn part(v: f32, from: f32, to: f32) -> f32 {
    if v <= from {
        0.0
    } else if v >= to {
        1.0
    } else {
        ease_out_cubic((v - from) / (to - from))
    }
}

pub struct SplashState {
    started: Instant,
    pub finished: bool,
}

impl Default for SplashState {
    fn default() -> Self {
        Self {
            started: Instant::now(),
            finished: false,
        }
    }
}

impl SplashState {
    pub fn render(&mut self, ctx: &egui::Context) -> bool {
        if self.finished {
            return false;
        }
        let elapsed_ms = self.started.elapsed().as_millis() as f32;
        if elapsed_ms >= 2100.0 {
            self.finished = true;
            return false;
        }

        let v = (elapsed_ms / 1700.0).clamp(0.0, 1.0);
        let stem = part(v, 0.0, 0.30);
        let bowl = part(v, 0.18, 0.52);
        let fold = part(v, 0.40, 0.62);

        egui::CentralPanel::default()
            .frame(egui::Frame::new().fill(Color32::from_rgb(0x0B, 0x08, 0x13)))
            .show(ctx, |ui| {
                let avail = ui.available_rect_before_wrap();
                let cx = avail.center().x;
                let cy = avail.center().y - 16.0;

                // Paint 112x128 geometric R scaled from original coordinates (x: 115..396, y: 96..415)
                let size_w = 112.0_f32;
                let size_h = 128.0_f32;
                let sx = size_w / 281.0;
                let sy = size_h / 319.0;
                let ox = cx - size_w * 0.5;
                let oy = cy - size_h * 0.5 - 12.0;
                let pt = |x: f32, y: f32| Pos2::new(ox + (x - 115.0) * sx, oy + (y - 96.0) * sy);

                let painter = ui.painter();

                // 1. Left stem (#C4A7FF)
                let stem_top = 415.0 - 319.0 * stem;
                let stem_rect = Rect::from_two_pos(pt(115.0, stem_top), pt(197.0, 415.0));
                painter.rect_filled(stem_rect, 0.0_f32, Color32::from_rgb(0xC4, 0xA7, 0xFF));

                // 2. Curved R body (#8B5CF6) revealed progressively by bowl
                if bowl > 0.01 {
                    let clip = Rect::from_two_pos(
                        pt(197.0, 96.0),
                        pt(197.0 + 199.0 * bowl, 415.0),
                    );
                    let clipped = painter.with_clip_rect(clip);
                    let mut pts = vec![pt(197.0, 96.0), pt(272.0, 96.0)];
                    // Cubic (348,96), (392,144), (392,212)
                    sample_cubic(pt(272.0, 96.0), pt(348.0, 96.0), pt(392.0, 144.0), pt(392.0, 212.0), &mut pts);
                    // Cubic (392,264), (366,300), (321,317)
                    sample_cubic(pt(392.0, 212.0), pt(392.0, 264.0), pt(366.0, 300.0), pt(321.0, 317.0), &mut pts);
                    pts.push(pt(396.0, 415.0));
                    pts.push(pt(298.0, 415.0));
                    pts.push(pt(235.0, 329.0));
                    pts.push(pt(197.0, 329.0));
                    pts.push(pt(197.0, 254.0));
                    pts.push(pt(266.0, 254.0));
                    sample_cubic(pt(266.0, 254.0), pt(294.0, 254.0), pt(308.0, 236.0), pt(308.0, 212.0), &mut pts);
                    sample_cubic(pt(308.0, 212.0), pt(308.0, 188.0), pt(294.0, 172.0), pt(266.0, 172.0), &mut pts);
                    pts.push(pt(197.0, 172.0));
                    clipped.add(Shape::convex_polygon(
                        pts.clone(),
                        Color32::from_rgb(0x8B, 0x5C, 0xF6),
                        Stroke::NONE,
                    ));
                    // Inner counter hole fill so dark background shows inside the bowl
                    let mut hole = vec![pt(197.0, 172.0), pt(266.0, 172.0)];
                    sample_cubic(pt(266.0, 172.0), pt(294.0, 172.0), pt(308.0, 188.0), pt(308.0, 212.0), &mut hole);
                    sample_cubic(pt(308.0, 212.0), pt(308.0, 236.0), pt(294.0, 254.0), pt(266.0, 254.0), &mut hole);
                    hole.push(pt(197.0, 254.0));
                    clipped.add(Shape::convex_polygon(
                        hole,
                        Color32::from_rgb(0x0B, 0x08, 0x13),
                        Stroke::NONE,
                    ));
                }

                // 3. Geometric fold facet (#6D28D9)
                if fold > 0.01 {
                    let a = (fold * 255.0).round() as u8;
                    let fold_pts = vec![
                        pt(115.0, 110.0),
                        pt(197.0, 185.0),
                        pt(197.0, 254.0),
                        pt(115.0, 329.0),
                    ];
                    painter.add(Shape::convex_polygon(
                        fold_pts,
                        Color32::from_rgba_unmultiplied(0x6D, 0x28, 0xD9, a),
                        Stroke::NONE,
                    ));
                }

                // 4. Per-letter rising fade reveal: "Rustify"
                let letters = ["R", "u", "s", "t", "i", "f", "y"];
                let start_x = cx - 56.0;
                let base_y = oy + size_h + 24.0;
                let mut cursor_x = start_x;
                for (i, ch) in letters.iter().enumerate() {
                    let t = part(v, 0.42 + i as f32 * 0.05, 0.62 + i as f32 * 0.05);
                    let a = (t * 255.0).round() as u8;
                    let dy = 10.0 * (1.0 - t);
                    let galley = painter.layout_no_wrap(
                        (*ch).to_string(),
                        FontId::proportional(30.0),
                        Color32::from_rgba_unmultiplied(255, 255, 255, a),
                    );
                    let adv = galley.size().x + 0.5;
                    painter.galley(Pos2::new(cursor_x, base_y + dy), galley, Color32::WHITE);
                    cursor_x += adv;
                }

                // 5. "M U S I C" tracked subtitle
                let m_t = part(v, 0.78, 1.0);
                if m_t > 0.01 {
                    let a = (m_t * 255.0).round() as u8;
                    let col = Color32::from_rgba_unmultiplied(0xC4, 0xA7, 0xFF, a);
                    ui.painter().text(
                        Pos2::new(cx, base_y + 44.0),
                        egui::Align2::CENTER_CENTER,
                        "M  U  S  I  C",
                        FontId::proportional(11.5),
                        col,
                    );
                }
            });

        ctx.request_repaint_after(std::time::Duration::from_millis(16));
        true
    }
}

fn sample_cubic(p0: Pos2, p1: Pos2, p2: Pos2, p3: Pos2, out: &mut Vec<Pos2>) {
    for step in 1..=10 {
        let t = step as f32 / 10.0;
        let u = 1.0 - t;
        let x = u * u * u * p0.x + 3.0 * u * u * t * p1.x + 3.0 * u * t * t * p2.x + t * t * t * p3.x;
        let y = u * u * u * p0.y + 3.0 * u * u * t * p1.y + 3.0 * u * t * t * p2.y + t * t * t * p3.y;
        out.push(Pos2::new(x, y));
    }
}
