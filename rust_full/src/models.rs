use crate::theme::{AppFontStyle, AppThemeStyle};
use eframe::egui::Color32;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Song {
    pub id: String,
    pub title: String,
    pub artist: String,
    #[serde(default)]
    pub album: Option<String>,
    #[serde(rename = "thumbnailUrl", default)]
    pub thumbnail_url: String,
    #[serde(rename = "durationSecs", default)]
    pub duration_secs: i64,
    #[serde(rename = "localPath", default)]
    pub local_path: Option<String>,
}

impl Song {
    pub fn is_local_or_quran(&self) -> bool {
        self.id.starts_with("local_") || self.id.starts_with("quran_")
    }

    pub fn formatted_duration(&self) -> String {
        if self.duration_secs <= 0 {
            return "--:--".to_string();
        }
        let h = self.duration_secs / 3600;
        let m = (self.duration_secs % 3600) / 60;
        let s = self.duration_secs % 60;
        if h > 0 {
            format!("{h}:{m:02}:{s:02}")
        } else {
            format!("{m}:{s:02}")
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LocalPlaylist {
    pub id: String,
    pub name: String,
    #[serde(rename = "songIds", default)]
    pub song_ids: Vec<String>,
    #[serde(rename = "createdAtMs", default)]
    pub created_at_ms: i64,
    #[serde(rename = "coverUrl", default)]
    pub cover_url: Option<String>,
    #[serde(default = "default_playlist_source")]
    pub source: String,
}

fn default_playlist_source() -> String {
    "local".to_string()
}

#[derive(Debug, Clone)]
pub struct LyricLine {
    pub timestamp_ms: i64,
    pub text: String,
}

impl LyricLine {
    pub fn parse_lrc(raw_lrc: &str) -> Vec<Self> {
        let mut lines = Vec::new();
        for raw_line in raw_lrc.lines() {
            let trimmed = raw_line.trim();
            if !trimmed.starts_with('[') {
                continue;
            }
            if let Some(close) = trimmed.find(']') {
                let tag = &trimmed[1..close];
                let text = trimmed[close + 1..].trim();
                if text.is_empty() {
                    continue;
                }
                if let Some((min_s, rest)) = tag.split_once(':') {
                    let Ok(mins) = min_s.parse::<i64>() else {
                        continue;
                    };
                    let (secs_s, frac_s) = rest.split_once('.').unwrap_or((rest, "0"));
                    let Ok(secs) = secs_s.parse::<i64>() else {
                        continue;
                    };
                    let millis = if frac_s.len() == 2 {
                        frac_s.parse::<i64>().unwrap_or(0) * 10
                    } else {
                        let padded = format!("{frac_s:0<3}");
                        padded[..3].parse::<i64>().unwrap_or(0)
                    };
                    lines.push(LyricLine {
                        timestamp_ms: (mins * 60 + secs) * 1000 + millis,
                        text: text.to_string(),
                    });
                }
            }
        }
        lines.sort_by_key(|l| l.timestamp_ms);
        lines
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct CachedLyricsEntry {
    #[serde(rename = "syncedLyrics", default)]
    pub synced_lyrics: Option<String>,
    #[serde(rename = "plainLyrics", default)]
    pub plain_lyrics: Option<String>,
    #[serde(default)]
    pub source: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppTab {
    Home,
    Search,
    Collection,
    Offline,
    Tools,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RepeatMode {
    Off,
    All,
    One,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SubScreen {
    None,
    Settings,
    Player,
    PlaylistDetail { is_favorites: bool, playlist_idx: usize },
    Artist { name_idx: usize },
}

#[derive(Debug, Clone)]
pub struct MoodCategory {
    pub title: &'static str,
    pub subtitle: &'static str,
    pub query: &'static str,
    pub color: Color32,
}

pub const EXPLORE_CATEGORIES: [MoodCategory; 8] = [
    MoodCategory {
        title: "Pop Indonesia",
        subtitle: "Hits tanah air",
        query: "Pop Indonesia Terbaru",
        color: Color32::from_rgb(0x7C, 0x3A, 0xED),
    },
    MoodCategory {
        title: "Galau & Akustik",
        subtitle: "Lagu tenang malam",
        query: "Lagu Galau Akustik Indonesia",
        color: Color32::from_rgb(0x25, 0x63, 0xEB),
    },
    MoodCategory {
        title: "Indie & Folk",
        subtitle: "Hindia, Nadin, Fourtwnty",
        query: "Indie Indonesia Chill",
        color: Color32::from_rgb(0x05, 0x96, 0x69),
    },
    MoodCategory {
        title: "Lo-Fi Beats",
        subtitle: "Fokus tanpa vokal",
        query: "Lofi Hip Hop Beats",
        color: Color32::from_rgb(0xD9, 0x77, 0x06),
    },
    MoodCategory {
        title: "Rock & Alt",
        subtitle: "The 1975, Arctic Monkeys",
        query: "Alternative Rock Hits",
        color: Color32::from_rgb(0xDC, 0x26, 0x26),
    },
    MoodCategory {
        title: "R&B Malam",
        subtitle: "Smooth & soulful",
        query: "R&B Chill Hits",
        color: Color32::from_rgb(0x93, 0x33, 0xEA),
    },
    MoodCategory {
        title: "K-Pop Hits",
        subtitle: "Chart Korea terbaru",
        query: "K-Pop Top Hits",
        color: Color32::from_rgb(0xEC, 0x48, 0x99),
    },
    MoodCategory {
        title: "Workout & EDM",
        subtitle: "Energi penuh",
        query: "EDM Workout Hits",
        color: Color32::from_rgb(0x08, 0x91, 0xB2),
    },
];

pub const GENRES: [&str; 8] = [
    "Top Hits Indonesia",
    "Pop Global Hits",
    "Indie Indonesia",
    "Lo-Fi Chill Beats",
    "Rock Alternatif",
    "R&B & Soul",
    "K-Pop Hits",
    "Akustik Santai",
];

pub const POPULAR_ARTISTS: [&str; 8] = [
    "Rizky Febian",
    "Tulus",
    "Bernadya",
    "Hindia",
    "The 1975",
    "Nadin Amizah",
    "Billie Eilish",
    "Arctic Monkeys",
];

pub const TRENDING_SEARCHES: [&str; 6] = [
    "Alamak Rizky Febian",
    "About You The 1975",
    "Bernadya Satu Bulan",
    "Hindia Evaluasi",
    "Tulus Hati Hati di Jalan",
    "Lofi Study Beats",
];

pub const DAILY_QUOTES: [(&str, &str); 14] = [
    ("Musik mulai di mana kata-kata berhenti.", "Hans Christian Andersen"),
    ("Satu lagu yang tepat bisa mengubah suasana satu hari.", "Anonim"),
    ("Pelan-pelan saja, yang penting tetap berjalan.", "Anonim"),
    ("Tanpa musik, hidup terasa seperti sebuah kesalahan.", "Friedrich Nietzsche"),
    ("Dengarkan baik-baik; sering kali ketenangan ada di jeda antar nada.", "Anonim"),
    ("Hari yang berat tetap pantas ditutup dengan lagu yang lembut.", "Anonim"),
    ("Hal kecil yang dilakukan konsisten jauh lebih kuat dari niat besar sesaat.", "Anonim"),
    ("Setiap orang punya ritmenya sendiri, tidak perlu terburu-buru.", "Anonim"),
    ("Nada yang sederhana paling lama tinggal di ingatan.", "Anonim"),
    ("Istirahat juga bagian dari kemajuan.", "Anonim"),
    ("Biar suara yang bekerja saat pikiran sedang penuh.", "Anonim"),
    ("Mulai dari yang ada, lakukan dengan tenang.", "Anonim"),
    ("Lagu lama selalu tahu cara membawa pulang perasaan.", "Anonim"),
    ("Fokus pada langkah hari ini; sisanya menyusul.", "Anonim"),
];

pub fn current_local_datetime_parts() -> (i64, u32, u32, u32, u32) {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
        + 8 * 3600; // WITA / Indonesia standard central time
    let days = secs.div_euclid(86_400);
    let sec_of_day = secs.rem_euclid(86_400);
    let hour = (sec_of_day / 3600) as u32;
    let minute = ((sec_of_day % 3600) / 60) as u32;

    // Civil date algorithm (Howard Hinnant)
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = y + if m <= 2 { 1 } else { 0 };
    (year, m as u32, d as u32, hour, minute)
}

pub fn today_ymd() -> String {
    let (y, m, d, _, _) = current_local_datetime_parts();
    format!("{y:04}-{m:02}-{d:02}")
}

pub fn greeting_for_now() -> &'static str {
    let (_, _, _, hour, _) = current_local_datetime_parts();
    if hour < 11 {
        "Selamat Pagi"
    } else if hour < 15 {
        "Selamat Siang"
    } else if hour < 18 {
        "Selamat Sore"
    } else {
        "Selamat Malam"
    }
}

pub fn today_quote() -> (&'static str, &'static str) {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
        + 8 * 3600;
    let days = (secs / 86_400) as usize;
    DAILY_QUOTES[days % DAILY_QUOTES.len()]
}

pub fn format_ms(ms: i64) -> String {
    if ms <= 0 {
        return "0:00".to_string();
    }
    let total = ms / 1000;
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    if h > 0 {
        format!("{h}:{m:02}:{s:02}")
    } else {
        format!("{m}:{s:02}")
    }
}

#[derive(Debug, Clone)]
pub struct DownloadTaskState {
    pub song: Song,
    pub progress: f32,
    pub is_done: bool,
    pub error: Option<String>,
}

#[derive(Debug, Clone)]
pub struct AppSettings {
    pub theme_style: AppThemeStyle,
    pub font_style: AppFontStyle,
    pub doh_provider: String,
    pub force_ipv4: bool,
    pub tv_mode_manual: bool,
    pub autoplay: bool,
    pub normalize: bool,
    pub fade: bool,
    pub ambient: bool,
    pub playback_speed: f32,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            theme_style: AppThemeStyle::ObsidianViolet,
            font_style: AppFontStyle::GoogleSans,
            doh_provider: "auto".to_string(),
            force_ipv4: true,
            tv_mode_manual: false,
            autoplay: true,
            normalize: true,
            fade: true,
            ambient: true,
            playback_speed: 1.0,
        }
    }
}

impl AppSettings {
    pub fn to_json_map(&self) -> HashMap<String, serde_json::Value> {
        let mut map = HashMap::new();
        map.insert("theme_style".into(), serde_json::json!(self.theme_style.as_name()));
        map.insert("font_style".into(), serde_json::json!(self.font_style.as_name()));
        map.insert("doh_provider".into(), serde_json::json!(self.doh_provider));
        map.insert("force_ipv4".into(), serde_json::json!(self.force_ipv4));
        map.insert("tv_mode_manual".into(), serde_json::json!(self.tv_mode_manual));
        map.insert("autoplay".into(), serde_json::json!(self.autoplay));
        map.insert("normalize".into(), serde_json::json!(self.normalize));
        map.insert("fade".into(), serde_json::json!(self.fade));
        map.insert("ambient".into(), serde_json::json!(self.ambient));
        map.insert("playback_speed".into(), serde_json::json!(self.playback_speed));
        map
    }

    pub fn from_json_map(map: &serde_json::Map<String, serde_json::Value>) -> Self {
        let mut s = Self::default();
        if let Some(v) = map.get("theme_style").and_then(|v| v.as_str()) {
            s.theme_style = AppThemeStyle::from_name(v);
        }
        if let Some(v) = map.get("font_style").and_then(|v| v.as_str()) {
            s.font_style = AppFontStyle::from_name(v);
        }
        if let Some(v) = map.get("doh_provider").and_then(|v| v.as_str()) {
            s.doh_provider = v.to_string();
        }
        if let Some(v) = map.get("force_ipv4").and_then(|v| v.as_bool()) {
            s.force_ipv4 = v;
        }
        if let Some(v) = map.get("tv_mode_manual").and_then(|v| v.as_bool()) {
            s.tv_mode_manual = v;
        }
        if let Some(v) = map.get("autoplay").and_then(|v| v.as_bool()) {
            s.autoplay = v;
        }
        if let Some(v) = map.get("normalize").and_then(|v| v.as_bool()) {
            s.normalize = v;
        }
        if let Some(v) = map.get("fade").and_then(|v| v.as_bool()) {
            s.fade = v;
        }
        if let Some(v) = map.get("ambient").and_then(|v| v.as_bool()) {
            s.ambient = v;
        }
        if let Some(v) = map.get("playback_speed").and_then(|v| v.as_f64()) {
            s.playback_speed = (v as f32).clamp(0.5, 2.0);
        }
        s
    }
}

#[derive(Debug, Clone, Default)]
pub struct WrappedSummary {
    pub total_minutes: u64,
    pub total_plays: u64,
    pub current_streak: u32,
}

pub fn compute_wrapped_summary(raw_stats: &serde_json::Map<String, serde_json::Value>) -> WrappedSummary {
    let total_seconds = raw_stats
        .get("total_seconds")
        .and_then(|v| v.as_u64())
        .unwrap_or(0);
    let total_plays = raw_stats
        .get("total_plays")
        .and_then(|v| v.as_u64())
        .unwrap_or(0);
    let days: HashSet<String> = raw_stats
        .get("active_days")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|x| x.as_str().map(str::to_string))
                .collect()
        })
        .unwrap_or_default();

    let current_streak = compute_streak(&days);
    WrappedSummary {
        total_minutes: total_seconds / 60,
        total_plays,
        current_streak,
    }
}

fn compute_streak(days: &HashSet<String>) -> u32 {
    if days.is_empty() {
        return 0;
    }
    let secs_now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
        + 8 * 3600;
    let base_day = secs_now.div_euclid(86_400);
    let day_str = |d_offset: i64| -> String {
        let secs = (base_day - d_offset) * 86_400;
        let days_unix = secs.div_euclid(86_400);
        let z = days_unix + 719_468;
        let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
        let doe = (z - era * 146_097) as u64;
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
        let y = yoe as i64 + era * 400;
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
        let mp = (5 * doy + 2) / 153;
        let d = doy - (153 * mp + 2) / 5 + 1;
        let m = if mp < 10 { mp + 3 } else { mp - 9 };
        let year = y + if m <= 2 { 1 } else { 0 };
        format!("{year:04}-{m:02}-{d:02}")
    };

    let mut streak = 0u32;
    let start_offset = if days.contains(&day_str(0)) { 0 } else if days.contains(&day_str(1)) { 1 } else { return 0; };
    for i in start_offset..3650 {
        if days.contains(&day_str(i)) {
            streak += 1;
        } else {
            break;
        }
    }
    streak
}
