use eframe::egui::{self, Color32, FontData, FontDefinitions, FontFamily, Stroke};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum AppThemeStyle {
    #[serde(rename = "liquidGlass")]
    LiquidGlass,
    #[serde(rename = "iosDark")]
    IosDark,
    #[serde(rename = "iosLight")]
    IosLight,
    #[serde(rename = "obsidianViolet")]
    ObsidianViolet,
    #[serde(rename = "ocean")]
    Ocean,
    #[serde(rename = "emerald")]
    Emerald,
    #[serde(rename = "rose")]
    Rose,
    #[serde(rename = "sunset")]
    Sunset,
    #[serde(rename = "amoled")]
    Amoled,
}

impl Default for AppThemeStyle {
    fn default() -> Self {
        Self::ObsidianViolet
    }
}

impl AppThemeStyle {
    pub fn from_name(name: &str) -> Self {
        match name {
            "liquidGlass" => Self::LiquidGlass,
            "iosDark" => Self::IosDark,
            "iosLight" => Self::IosLight,
            "obsidianViolet" => Self::ObsidianViolet,
            "ocean" => Self::Ocean,
            "emerald" => Self::Emerald,
            "rose" => Self::Rose,
            "sunset" => Self::Sunset,
            "amoled" => Self::Amoled,
            _ => Self::ObsidianViolet,
        }
    }

    pub fn as_name(self) -> &'static str {
        match self {
            Self::LiquidGlass => "liquidGlass",
            Self::IosDark => "iosDark",
            Self::IosLight => "iosLight",
            Self::ObsidianViolet => "obsidianViolet",
            Self::Ocean => "ocean",
            Self::Emerald => "emerald",
            Self::Rose => "rose",
            Self::Sunset => "sunset",
            Self::Amoled => "amoled",
        }
    }

    pub fn display_name(self) -> &'static str {
        match self {
            Self::ObsidianViolet => "Obsidian",
            Self::Amoled => "AMOLED",
            Self::Ocean => "Biru Laut",
            Self::Emerald => "Zamrud",
            Self::Rose => "Mawar",
            Self::Sunset => "Senja",
            Self::LiquidGlass => "Liquid Glass",
            Self::IosDark => "Gelap Klasik",
            Self::IosLight => "Terang",
        }
    }

    pub const SETTINGS_ORDER: [(Self, &'static str, Color32, Color32); 9] = [
        (Self::ObsidianViolet, "Obsidian", Color32::from_rgb(0x0A, 0x0B, 0x0E), Color32::from_rgb(0x8B, 0x5C, 0xF6)),
        (Self::Amoled, "AMOLED", Color32::from_rgb(0x00, 0x00, 0x00), Color32::from_rgb(0xA8, 0x55, 0xF7)),
        (Self::Ocean, "Biru Laut", Color32::from_rgb(0x06, 0x0B, 0x14), Color32::from_rgb(0x3B, 0x82, 0xF6)),
        (Self::Emerald, "Zamrud", Color32::from_rgb(0x06, 0x11, 0x0D), Color32::from_rgb(0x10, 0xB9, 0x81)),
        (Self::Rose, "Mawar", Color32::from_rgb(0x12, 0x07, 0x0D), Color32::from_rgb(0xEC, 0x48, 0x99)),
        (Self::Sunset, "Senja", Color32::from_rgb(0x13, 0x0B, 0x06), Color32::from_rgb(0xF9, 0x73, 0x16)),
        (Self::LiquidGlass, "Liquid Glass", Color32::from_rgb(0x0F, 0x17, 0x2A), Color32::from_rgb(0x38, 0xBD, 0xF8)),
        (Self::IosDark, "Gelap Klasik", Color32::from_rgb(0x11, 0x12, 0x15), Color32::from_rgb(0xFA, 0x2D, 0x48)),
        (Self::IosLight, "Terang", Color32::from_rgb(0xF5, 0xF5, 0xF7), Color32::from_rgb(0xFA, 0x2D, 0x48)),
    ];
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum AppFontStyle {
    #[serde(rename = "googleSans")]
    GoogleSans,
    #[serde(rename = "plusJakarta")]
    PlusJakarta,
    #[serde(rename = "system")]
    System,
}

impl Default for AppFontStyle {
    fn default() -> Self {
        Self::GoogleSans
    }
}

impl AppFontStyle {
    pub const ALL: [Self; 3] = [Self::GoogleSans, Self::PlusJakarta, Self::System];

    pub fn from_name(name: &str) -> Self {
        match name {
            "plusJakarta" => Self::PlusJakarta,
            "system" => Self::System,
            _ => Self::GoogleSans,
        }
    }

    pub fn as_name(self) -> &'static str {
        match self {
            Self::GoogleSans => "googleSans",
            Self::PlusJakarta => "plusJakarta",
            Self::System => "system",
        }
    }

    pub fn display_name(self) -> &'static str {
        match self {
            Self::GoogleSans => "Google Sans",
            Self::PlusJakarta => "Plus Jakarta Sans",
            Self::System => "Sistem Android",
        }
    }

    pub fn subtitle(self) -> &'static str {
        match self {
            Self::GoogleSans => "Bawaan • Presisi & bersih",
            Self::PlusJakarta => "Editorial modern",
            Self::System => "Default perangkat",
        }
    }
}

#[derive(Debug, Clone)]
pub struct RustifyPalette {
    pub style: AppThemeStyle,
    pub is_light: bool,
    pub is_liquid_glass: bool,
    pub is_ios: bool,
    pub bg: Color32,
    pub bg_top: Color32,
    pub surface: Color32,
    pub surface_elevated: Color32,
    pub surface_glass: Color32,
    pub accent: Color32,
    pub accent_deep: Color32,
    pub accent_glow: Color32,
    pub text_primary: Color32,
    pub text_secondary: Color32,
    pub border: Color32,
    pub nav_bg: Color32,
}

pub const SPOTIFY_GREEN: Color32 = Color32::from_rgb(0x1D, 0xB9, 0x54);

pub fn lerp_color(a: Color32, b: Color32, t: f32) -> Color32 {
    let t = t.clamp(0.0, 1.0);
    let r = (a.r() as f32 + (b.r() as f32 - a.r() as f32) * t).round() as u8;
    let g = (a.g() as f32 + (b.g() as f32 - a.g() as f32) * t).round() as u8;
    let bl = (a.b() as f32 + (b.b() as f32 - a.b() as f32) * t).round() as u8;
    let al = (a.a() as f32 + (b.a() as f32 - a.a() as f32) * t).round() as u8;
    Color32::from_rgba_unmultiplied(r, g, bl, al)
}

pub fn with_alpha(c: Color32, alpha: f32) -> Color32 {
    let a = (alpha.clamp(0.0, 1.0) * 255.0).round() as u8;
    Color32::from_rgba_unmultiplied(c.r(), c.g(), c.b(), a)
}

pub fn alpha_blend(fg: Color32, bg: Color32) -> Color32 {
    let a = fg.a() as f32 / 255.0;
    lerp_color(bg, Color32::from_rgb(fg.r(), fg.g(), fg.b()), a)
}

impl RustifyPalette {
    fn tinted(style: AppThemeStyle, accent: Color32, deep: Color32, glow: Color32, black: bool) -> Self {
        let base = Color32::from_rgb(0x0B, 0x0C, 0x10);
        let mix = |t: f32| lerp_color(base, accent, if black { t * 0.45 } else { t });
        let bg = if black {
            Color32::BLACK
        } else {
            Color32::from_rgb(0x0A, 0x0B, 0x0F)
        };
        Self {
            style,
            is_light: false,
            is_liquid_glass: false,
            is_ios: false,
            bg,
            bg_top: if black { Color32::from_rgb(0x09, 0x09, 0x0C) } else { mix(0.16) },
            surface: mix(0.06),
            surface_elevated: mix(0.10),
            surface_glass: mix(0.14),
            accent,
            accent_deep: deep,
            accent_glow: glow,
            text_primary: Color32::from_rgb(0xF5, 0xF6, 0xFA),
            text_secondary: Color32::from_rgb(0x9E, 0xA2, 0xB0),
            border: Color32::from_rgba_unmultiplied(255, 255, 255, 23),
            nav_bg: Color32::from_rgba_unmultiplied(0x10, 0x11, 0x16, 0xED),
        }
    }

    pub fn from_style(style: AppThemeStyle) -> Self {
        match style {
            AppThemeStyle::Ocean => Self::tinted(
                style,
                Color32::from_rgb(0x3B, 0x82, 0xF6),
                Color32::from_rgb(0x1D, 0x4E, 0xD8),
                Color32::from_rgb(0x93, 0xC5, 0xFD),
                false,
            ),
            AppThemeStyle::Emerald => Self::tinted(
                style,
                Color32::from_rgb(0x1D, 0xB9, 0x54),
                Color32::from_rgb(0x0F, 0x7A, 0x38),
                Color32::from_rgb(0x6E, 0xE7, 0xB7),
                false,
            ),
            AppThemeStyle::Rose => Self::tinted(
                style,
                Color32::from_rgb(0xEC, 0x48, 0x99),
                Color32::from_rgb(0xBE, 0x18, 0x5D),
                Color32::from_rgb(0xF9, 0xA8, 0xD4),
                false,
            ),
            AppThemeStyle::Sunset => Self::tinted(
                style,
                Color32::from_rgb(0xF9, 0x73, 0x16),
                Color32::from_rgb(0xC2, 0x41, 0x0C),
                Color32::from_rgb(0xFD, 0xBA, 0x74),
                false,
            ),
            AppThemeStyle::Amoled => Self::tinted(
                style,
                Color32::from_rgb(0xA8, 0x55, 0xF7),
                Color32::from_rgb(0x7E, 0x22, 0xCE),
                Color32::from_rgb(0xD8, 0xB4, 0xFE),
                true,
            ),
            AppThemeStyle::LiquidGlass => Self {
                style,
                is_light: false,
                is_liquid_glass: true,
                is_ios: false,
                bg: Color32::from_rgb(0x09, 0x0A, 0x0F),
                bg_top: Color32::from_rgb(0x18, 0x14, 0x2C),
                surface: Color32::from_rgb(0x14, 0x15, 0x1D),
                surface_elevated: Color32::from_rgb(0x1B, 0x1D, 0x27),
                surface_glass: Color32::from_rgb(0x23, 0x26, 0x34),
                accent: Color32::from_rgb(0x8B, 0x5C, 0xF6),
                accent_deep: Color32::from_rgb(0x4F, 0x46, 0xE5),
                accent_glow: Color32::from_rgb(0xC4, 0xB5, 0xFD),
                text_primary: Color32::from_rgb(0xF8, 0xFA, 0xFC),
                text_secondary: Color32::from_rgb(0xA3, 0xAA, 0xBF),
                border: Color32::from_rgba_unmultiplied(255, 255, 255, 31),
                nav_bg: Color32::from_rgba_unmultiplied(0x11, 0x12, 0x1A, 0xEB),
            },
            AppThemeStyle::IosDark => Self {
                style,
                is_light: false,
                is_liquid_glass: false,
                is_ios: true,
                bg: Color32::BLACK,
                bg_top: Color32::from_rgb(0x18, 0x0A, 0x0E),
                surface: Color32::from_rgb(0x16, 0x16, 0x18),
                surface_elevated: Color32::from_rgb(0x1F, 0x1F, 0x23),
                surface_glass: Color32::from_rgb(0x28, 0x28, 0x2D),
                accent: Color32::from_rgb(0xFA, 0x2D, 0x48),
                accent_deep: Color32::from_rgb(0xD6, 0x1E, 0x39),
                accent_glow: Color32::from_rgb(0xFF, 0x64, 0x7F),
                text_primary: Color32::WHITE,
                text_secondary: Color32::from_rgb(0x98, 0x98, 0x9F),
                border: Color32::from_rgba_unmultiplied(255, 255, 255, 24),
                nav_bg: Color32::from_rgba_unmultiplied(0x12, 0x12, 0x14, 0xEC),
            },
            AppThemeStyle::IosLight => Self {
                style,
                is_light: true,
                is_liquid_glass: false,
                is_ios: true,
                bg: Color32::from_rgb(0xF4, 0xF5, 0xF8),
                bg_top: Color32::from_rgb(0xF8, 0xEE, 0xF2),
                surface: Color32::WHITE,
                surface_elevated: Color32::from_rgb(0xEB, 0xEC, 0xEF),
                surface_glass: Color32::from_rgb(0xF8, 0xF9, 0xFC),
                accent: Color32::from_rgb(0xFA, 0x2D, 0x48),
                accent_deep: Color32::from_rgb(0xD6, 0x1E, 0x39),
                accent_glow: Color32::from_rgb(0xFA, 0x2D, 0x48),
                text_primary: Color32::from_rgb(0x11, 0x12, 0x16),
                text_secondary: Color32::from_rgb(0x5F, 0x62, 0x6E),
                border: Color32::from_rgba_unmultiplied(0, 0, 0, 22),
                nav_bg: Color32::from_rgba_unmultiplied(255, 255, 255, 0xEE),
            },
            AppThemeStyle::ObsidianViolet => Self {
                style,
                is_light: false,
                is_liquid_glass: false,
                is_ios: false,
                bg: Color32::from_rgb(0x0A, 0x0B, 0x0E),
                bg_top: Color32::from_rgb(0x15, 0x12, 0x26),
                surface: Color32::from_rgb(0x14, 0x15, 0x1B),
                surface_elevated: Color32::from_rgb(0x1B, 0x1C, 0x24),
                surface_glass: Color32::from_rgb(0x23, 0x25, 0x30),
                accent: Color32::from_rgb(0x8B, 0x5C, 0xF6),
                accent_deep: Color32::from_rgb(0x6D, 0x28, 0xD9),
                accent_glow: Color32::from_rgb(0xC4, 0xA7, 0xFF),
                text_primary: Color32::from_rgb(0xF5, 0xF6, 0xFA),
                text_secondary: Color32::from_rgb(0x9E, 0xA2, 0xB0),
                border: Color32::from_rgba_unmultiplied(255, 255, 255, 23),
                nav_bg: Color32::from_rgba_unmultiplied(0x10, 0x11, 0x16, 0xEC),
            },
        }
    }

    pub fn apply_to_egui(&self, ctx: &egui::Context) {
        let mut v = if self.is_light {
            egui::Visuals::light()
        } else {
            egui::Visuals::dark()
        };
        let border_solid = alpha_blend(self.border, self.surface);
        v.panel_fill = self.bg;
        v.window_fill = self.surface_elevated;
        v.faint_bg_color = self.surface;
        v.extreme_bg_color = if self.is_light { self.surface_elevated } else { self.bg };
        v.override_text_color = Some(self.text_primary);
        v.widgets.noninteractive.bg_fill = self.surface_elevated;
        v.widgets.noninteractive.fg_stroke = Stroke::new(1.0_f32, self.text_primary);
        v.widgets.noninteractive.bg_stroke = Stroke::new(0.75_f32, border_solid);
        v.widgets.inactive.bg_fill = self.surface_elevated;
        v.widgets.inactive.fg_stroke = Stroke::new(1.0_f32, self.text_primary);
        v.widgets.inactive.bg_stroke = Stroke::new(0.75_f32, border_solid);
        v.widgets.hovered.bg_fill = lerp_color(self.surface_elevated, self.accent, 0.14);
        v.widgets.hovered.fg_stroke = Stroke::new(1.0_f32, self.text_primary);
        v.widgets.active.bg_fill = self.accent;
        v.widgets.active.fg_stroke = Stroke::new(1.0_f32, Color32::WHITE);
        v.selection.bg_fill = self.accent;
        v.selection.stroke = Stroke::new(1.0_f32, Color32::WHITE);
        ctx.set_visuals(v);
    }
}

const GOOGLE_REGULAR: &[u8] = include_bytes!("../../assets/fonts/GoogleSans-Regular.ttf");
const GOOGLE_MEDIUM: &[u8] = include_bytes!("../../assets/fonts/GoogleSans-Medium.ttf");
const GOOGLE_BOLD: &[u8] = include_bytes!("../../assets/fonts/GoogleSans-Bold.ttf");
const JAKARTA_REGULAR: &[u8] = include_bytes!("../../assets/fonts/PlusJakartaSans-Regular.ttf");
const JAKARTA_MEDIUM: &[u8] = include_bytes!("../../assets/fonts/PlusJakartaSans-Medium.ttf");
const JAKARTA_BOLD: &[u8] = include_bytes!("../../assets/fonts/PlusJakartaSans-Bold.ttf");

pub fn apply_font_style(ctx: &egui::Context, style: AppFontStyle) {
    let mut fonts = FontDefinitions::default();
    match style {
        AppFontStyle::GoogleSans => {
            fonts.font_data.insert("g_reg".to_owned(), FontData::from_static(GOOGLE_REGULAR).into());
            fonts.font_data.insert("g_med".to_owned(), FontData::from_static(GOOGLE_MEDIUM).into());
            fonts.font_data.insert("g_bold".to_owned(), FontData::from_static(GOOGLE_BOLD).into());
            if let Some(prop) = fonts.families.get_mut(&FontFamily::Proportional) {
                prop.insert(0, "g_reg".to_owned());
                prop.insert(1, "g_med".to_owned());
                prop.insert(2, "g_bold".to_owned());
            }
        }
        AppFontStyle::PlusJakarta => {
            fonts.font_data.insert("j_reg".to_owned(), FontData::from_static(JAKARTA_REGULAR).into());
            fonts.font_data.insert("j_med".to_owned(), FontData::from_static(JAKARTA_MEDIUM).into());
            fonts.font_data.insert("j_bold".to_owned(), FontData::from_static(JAKARTA_BOLD).into());
            if let Some(prop) = fonts.families.get_mut(&FontFamily::Proportional) {
                prop.insert(0, "j_reg".to_owned());
                prop.insert(1, "j_med".to_owned());
                prop.insert(2, "j_bold".to_owned());
            }
        }
        AppFontStyle::System => {}
    }
    ctx.set_fonts(fonts);
}

#[derive(Default)]
pub struct ArtworkPaletteCache {
    pub active_color: Option<Color32>,
    last_song_id: String,
    cache: HashMap<String, Color32>,
}

impl ArtworkPaletteCache {
    pub fn clear_active(&mut self) {
        self.last_song_id.clear();
        self.active_color = None;
    }

    pub fn get_cached(&mut self, song_id: &str) -> Option<Color32> {
        self.last_song_id = song_id.to_string();
        if let Some(col) = self.cache.get(song_id).copied() {
            self.active_color = Some(col);
            return Some(col);
        }
        self.active_color = None;
        None
    }

    pub fn extract_and_store(&mut self, song_id: &str, rgba: &[u8]) -> Option<Color32> {
        let col = extract_dominant_color(rgba)?;
        if self.cache.len() > 64 {
            self.cache.clear();
        }
        self.cache.insert(song_id.to_string(), col);
        if self.last_song_id == song_id {
            self.active_color = Some(col);
        }
        Some(col)
    }
}

fn rgb_to_hsl(r: u8, g: u8, b: u8) -> (f32, f32, f32) {
    let rf = r as f32 / 255.0;
    let gf = g as f32 / 255.0;
    let bf = b as f32 / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    let l = (max + min) * 0.5;
    if (max - min).abs() < 1e-5 {
        return (0.0, 0.0, l);
    }
    let d = max - min;
    let s = if l > 0.5 { d / (2.0 - max - min) } else { d / (max + min) };
    let h = if (max - rf).abs() < 1e-5 {
        ((gf - bf) / d) + if gf < bf { 6.0 } else { 0.0 }
    } else if (max - gf).abs() < 1e-5 {
        (bf - rf) / d + 2.0
    } else {
        (rf - gf) / d + 4.0
    };
    (h / 6.0, s, l)
}

fn hsl_to_rgb(h: f32, s: f32, l: f32) -> Color32 {
    if s <= 1e-5 {
        let v = (l * 255.0).round().clamp(0.0, 255.0) as u8;
        return Color32::from_rgb(v, v, v);
    }
    let q = if l < 0.5 { l * (1.0 + s) } else { l + s - l * s };
    let p = 2.0 * l - q;
    let hue2rgb = |mut t: f32| {
        if t < 0.0 {
            t += 1.0;
        }
        if t > 1.0 {
            t -= 1.0;
        }
        if t < 1.0 / 6.0 {
            return p + (q - p) * 6.0 * t;
        }
        if t < 0.5 {
            return q;
        }
        if t < 2.0 / 3.0 {
            return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
        }
        p
    };
    let r = (hue2rgb(h + 1.0 / 3.0) * 255.0).round().clamp(0.0, 255.0) as u8;
    let g = (hue2rgb(h) * 255.0).round().clamp(0.0, 255.0) as u8;
    let b = (hue2rgb(h - 1.0 / 3.0) * 255.0).round().clamp(0.0, 255.0) as u8;
    Color32::from_rgb(r, g, b)
}

pub fn extract_dominant_color(rgba: &[u8]) -> Option<Color32> {
    let mut best_score = -1.0_f32;
    let mut best_color: Option<Color32> = None;
    let (mut r_sum, mut g_sum, mut b_sum, mut w_sum) = (0.0_f32, 0.0_f32, 0.0_f32, 0.0_f32);

    for chunk in rgba.chunks_exact(4) {
        if chunk[3] < 180 {
            continue;
        }
        let (_, sat, lum) = rgb_to_hsl(chunk[0], chunk[1], chunk[2]);
        if lum < 0.08 || lum > 0.90 {
            continue;
        }
        let w = 0.25 + sat * 1.4;
        r_sum += chunk[0] as f32 * w;
        g_sum += chunk[1] as f32 * w;
        b_sum += chunk[2] as f32 * w;
        w_sum += w;

        let score = sat * (1.0 - (lum - 0.5).abs());
        if score > best_score {
            best_score = score;
            best_color = Some(Color32::from_rgb(chunk[0], chunk[1], chunk[2]));
        }
    }

    let mut chosen = best_color?;
    if w_sum > 0.0 {
        let avg = Color32::from_rgb(
            (r_sum / w_sum).round().clamp(0.0, 255.0) as u8,
            (g_sum / w_sum).round().clamp(0.0, 255.0) as u8,
            (b_sum / w_sum).round().clamp(0.0, 255.0) as u8,
        );
        chosen = lerp_color(avg, chosen, 0.68);
    }

    let (h, s, l) = rgb_to_hsl(chosen.r(), chosen.g(), chosen.b());
    Some(hsl_to_rgb(h, s.clamp(0.32, 0.72), l.clamp(0.28, 0.46)))
}
