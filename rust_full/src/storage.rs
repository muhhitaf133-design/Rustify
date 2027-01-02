use crate::models::{DohPreset, ThemeAccent, Track};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LibraryState {
    #[serde(default)]
    pub downloaded: Vec<Track>,
    #[serde(default)]
    pub favorite_ids: Vec<String>,
    #[serde(default)]
    pub recent: Vec<Track>,
    #[serde(default = "default_accent")]
    pub accent: ThemeAccent,
    #[serde(default = "default_doh")]
    pub doh: DohPreset,
}

fn default_accent() -> ThemeAccent {
    ThemeAccent::Violet
}

fn default_doh() -> DohPreset {
    DohPreset::Auto
}

impl Default for LibraryState {
    fn default() -> Self {
        Self {
            downloaded: Vec::new(),
            favorite_ids: Vec::new(),
            recent: Vec::new(),
            accent: default_accent(),
            doh: default_doh(),
        }
    }
}

pub struct AppStorage {
    pub data_dir: PathBuf,
    pub offline_dir: PathBuf,
    pub cache_dir: PathBuf,
    state_file: PathBuf,
}

impl AppStorage {
    pub fn new(base_dir: PathBuf) -> Self {
        let offline_dir = base_dir.join("offline_music");
        let cache_dir = base_dir.join("stream_cache");
        let _ = fs::create_dir_all(&offline_dir);
        let _ = fs::create_dir_all(&cache_dir);
        let state_file = base_dir.join("rustify_full_state.json");
        Self {
            data_dir: base_dir,
            offline_dir,
            cache_dir,
            state_file,
        }
    }

    pub fn load(&self) -> LibraryState {
        let mut state = match fs::read_to_string(&self.state_file) {
            Ok(raw) => serde_json::from_str::<LibraryState>(&raw).unwrap_or_default(),
            Err(_) => LibraryState::default(),
        };

        // Prune downloaded entries whose file no longer exists on disk.
        state.downloaded.retain(|t| {
            t.local_path
                .as_ref()
                .map(|p| Path::new(p).exists())
                .unwrap_or(false)
        });

        // Recover orphan audio files inside offline_dir if metadata was missing.
        let mut known_paths: HashSet<String> = state
            .downloaded
            .iter()
            .filter_map(|t| t.local_path.clone())
            .collect();

        if let Ok(entries) = fs::read_dir(&self.offline_dir) {
            for entry in entries.flatten() {
                let path = entry.path();
                if !path.is_file() {
                    continue;
                }
                let ext = path
                    .extension()
                    .and_then(|e| e.to_str())
                    .unwrap_or("")
                    .to_ascii_lowercase();
                if !matches!(ext.as_str(), "mp3" | "m4a" | "webm" | "ogg" | "aac") {
                    continue;
                }
                let p_str = path.to_string_lossy().to_string();
                if known_paths.contains(&p_str) {
                    continue;
                }
                known_paths.insert(p_str.clone());
                let stem = path
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .unwrap_or("offline_track")
                    .to_string();
                state.downloaded.push(Track {
                    id: stem.clone(),
                    title: stem,
                    artist: "Offline Rustify".to_string(),
                    duration: "--:--".to_string(),
                    duration_secs: 0,
                    thumbnail: String::new(),
                    local_path: Some(p_str),
                });
            }
        }

        state
    }

    pub fn save(&self, state: &LibraryState) {
        if let Ok(json) = serde_json::to_string_pretty(state) {
            let tmp = self.state_file.with_extension("json.tmp");
            if fs::write(&tmp, json).is_ok() {
                let _ = fs::rename(&tmp, &self.state_file);
            }
        }
    }

    pub fn offline_path_for(&self, video_id: &str) -> Option<String> {
        for ext in ["m4a", "mp3", "webm", "ogg", "aac"] {
            let p = self.offline_dir.join(format!("{video_id}.{ext}"));
            if p.exists() {
                return Some(p.to_string_lossy().to_string());
            }
        }
        None
    }
}
