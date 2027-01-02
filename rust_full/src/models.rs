use serde::{Deserialize, Serialize};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Track {
    pub id: String,
    pub title: String,
    pub artist: String,
    pub duration: String,
    pub duration_secs: i64,
    pub thumbnail: String,
    #[serde(default)]
    pub local_path: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppTab {
    Home,
    Search,
    Offline,
    Settings,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ThemeAccent {
    Violet,
    Emerald,
    Cobalt,
    Rose,
    Amber,
}

impl ThemeAccent {
    pub const ALL: [ThemeAccent; 5] = [
        ThemeAccent::Violet,
        ThemeAccent::Emerald,
        ThemeAccent::Cobalt,
        ThemeAccent::Rose,
        ThemeAccent::Amber,
    ];

    pub fn label(self) -> &'static str {
        match self {
            ThemeAccent::Violet => "Obsidian Violet",
            ThemeAccent::Emerald => "Emerald",
            ThemeAccent::Cobalt => "Cobalt Blue",
            ThemeAccent::Rose => "Crimson Rose",
            ThemeAccent::Amber => "Warm Amber",
        }
    }

    pub fn rgb(self) -> [u8; 3] {
        match self {
            ThemeAccent::Violet => [139, 92, 246],
            ThemeAccent::Emerald => [16, 185, 129],
            ThemeAccent::Cobalt => [59, 130, 246],
            ThemeAccent::Rose => [244, 63, 94],
            ThemeAccent::Amber => [245, 158, 11],
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum DohPreset {
    Auto,
    Cloudflare,
    Google,
    System,
}

impl DohPreset {
    pub const ALL: [DohPreset; 4] = [
        DohPreset::Auto,
        DohPreset::Cloudflare,
        DohPreset::Google,
        DohPreset::System,
    ];

    pub fn label(self) -> &'static str {
        match self {
            DohPreset::Auto => "Auto",
            DohPreset::Cloudflare => "1.1.1.1",
            DohPreset::Google => "8.8.8.8",
            DohPreset::System => "Sistem",
        }
    }

    pub fn rust_key(self) -> &'static str {
        match self {
            DohPreset::Auto => "auto",
            DohPreset::Cloudflare => "cloudflare",
            DohPreset::Google => "google",
            DohPreset::System => "system",
        }
    }
}

#[derive(Debug, Clone)]
pub struct DownloadTaskState {
    pub video_id: String,
    pub progress: f32,
    pub is_done: bool,
    pub error: Option<String>,
}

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

pub fn greeting_for_now() -> &'static str {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    // WITA (UTC+8) / WIB (UTC+7) approximate local hour
    let local_hour = ((secs / 3600) + 8) % 24;
    if local_hour < 11 {
        "Selamat Pagi"
    } else if local_hour < 15 {
        "Selamat Siang"
    } else if local_hour < 18 {
        "Selamat Sore"
    } else {
        "Selamat Malam"
    }
}

pub fn today_quote() -> (&'static str, &'static str) {
    let days = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| (d.as_secs() + 8 * 3600) / 86_400)
        .unwrap_or(0) as usize;
    DAILY_QUOTES[days % DAILY_QUOTES.len()]
}

pub fn format_ms(ms: i64) -> String {
    if ms <= 0 {
        return "0:00".to_string();
    }
    let total = ms / 1000;
    let m = total / 60;
    let s = total % 60;
    format!("{m}:{s:02}")
}
