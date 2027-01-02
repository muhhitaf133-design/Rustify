use crate::models::{
    compute_wrapped_summary, today_ymd, AppSettings, CachedLyricsEntry, LocalPlaylist, Song,
    WrappedSummary,
};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct VaultData {
    #[serde(default)]
    pub schema: String,
    #[serde(rename = "exportedAt", default)]
    pub exported_at: String,
    #[serde(default)]
    pub songs: HashMap<String, Song>,
    #[serde(default)]
    pub favorites: Vec<String>,
    #[serde(default)]
    pub playlists: HashMap<String, LocalPlaylist>,
    #[serde(rename = "recentSongs", default)]
    pub recent_songs: Vec<String>,
    #[serde(rename = "searchQueries", default)]
    pub search_queries: Vec<String>,
    #[serde(rename = "detectedHistory", default)]
    pub detected_history: Vec<serde_json::Value>,
    #[serde(default)]
    pub settings: serde_json::Map<String, serde_json::Value>,
    #[serde(rename = "wrappedStats", default)]
    pub wrapped_stats: serde_json::Map<String, serde_json::Value>,
    #[serde(rename = "lyricsCache", default)]
    pub lyrics_cache: HashMap<String, CachedLyricsEntry>,
}

impl VaultData {
    pub fn parsed_settings(&self) -> AppSettings {
        AppSettings::from_json_map(&self.settings)
    }

    pub fn set_settings(&mut self, s: &AppSettings) {
        for (k, v) in s.to_json_map() {
            self.settings.insert(k, v);
        }
    }

    pub fn wrapped_summary(&self) -> WrappedSummary {
        compute_wrapped_summary(&self.wrapped_stats)
    }

    pub fn record_play(&mut self, song: &Song) {
        self.upsert_song(song.clone());
        self.recent_songs.retain(|id| id != &song.id);
        self.recent_songs.insert(0, song.id.clone());
        if self.recent_songs.len() > 60 {
            self.recent_songs.truncate(60);
        }

        let prev_plays = self
            .wrapped_stats
            .get("total_plays")
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        self.wrapped_stats
            .insert("total_plays".into(), serde_json::json!(prev_plays + 1));

        let day = today_ymd();
        let mut days: Vec<String> = self
            .wrapped_stats
            .get("active_days")
            .and_then(|v| v.as_array())
            .map(|a| a.iter().filter_map(|x| x.as_str().map(str::to_string)).collect())
            .unwrap_or_default();
        if !days.contains(&day) {
            days.push(day);
        }
        self.wrapped_stats
            .insert("active_days".into(), serde_json::json!(days));
    }

    pub fn record_listening_seconds(&mut self, secs: u64) {
        if secs == 0 {
            return;
        }
        let prev = self
            .wrapped_stats
            .get("total_seconds")
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        self.wrapped_stats
            .insert("total_seconds".into(), serde_json::json!(prev + secs));
    }

    pub fn upsert_song(&mut self, mut song: Song) {
        if let Some(existing) = self.songs.get(&song.id) {
            if song.local_path.is_none() {
                song.local_path = existing.local_path.clone();
            }
            if song.thumbnail_url.is_empty() {
                song.thumbnail_url = existing.thumbnail_url.clone();
            }
        }
        self.songs.insert(song.id.clone(), song);
    }
}

pub struct AppStorage {
    pub data_dir: PathBuf,
    pub offline_dir: PathBuf,
    pub cache_dir: PathBuf,
    primary_backup: PathBuf,
    secondary_backup: PathBuf,
}

impl AppStorage {
    pub fn new(base_dir: PathBuf) -> Self {
        let offline_dir = base_dir.join("offline_music");
        let cache_dir = base_dir.join("stream_cache");
        let vault_dir = base_dir.join("rustify_vault");
        let _ = fs::create_dir_all(&offline_dir);
        let _ = fs::create_dir_all(&cache_dir);
        let _ = fs::create_dir_all(&vault_dir);
        Self {
            data_dir: base_dir,
            offline_dir,
            cache_dir,
            primary_backup: vault_dir.join("rustify_state_backup.json"),
            secondary_backup: vault_dir.join("rustify_state_backup.bak"),
        }
    }

    pub fn load(&self) -> VaultData {
        let mut vault = VaultData::default();
        for cand in [&self.primary_backup, &self.secondary_backup] {
            if let Ok(raw) = fs::read_to_string(cand) {
                if !raw.trim().is_empty() {
                    if let Ok(parsed) = serde_json::from_str::<VaultData>(&raw) {
                        vault = parsed;
                        break;
                    }
                }
            }
        }

        // Remove stale local_path entries whose file disappeared on disk.
        let offline_paths = self.scan_offline_files();
        for song in vault.songs.values_mut() {
            if let Some(p) = &song.local_path {
                if !p.starts_with("content://") && !Path::new(p).exists() {
                    song.local_path = None;
                }
            }
            if song.local_path.is_none() {
                if let Some(found) = offline_paths.get(&song.id) {
                    song.local_path = Some(found.clone());
                }
            }
        }

        // Recover orphan downloaded audio files not yet indexed in songs map.
        for (id, path) in offline_paths {
            if let Some(existing) = vault.songs.get_mut(&id) {
                existing.local_path = Some(path);
            } else {
                vault.songs.insert(
                    id.clone(),
                    Song {
                        id: id.clone(),
                        title: id,
                        artist: "Offline Rustify".to_string(),
                        album: Some("Rustify Offline".to_string()),
                        thumbnail_url: String::new(),
                        duration_secs: 0,
                        local_path: Some(path),
                    },
                );
            }
        }

        vault
    }

    fn scan_offline_files(&self) -> HashMap<String, String> {
        let mut map = HashMap::new();
        if let Ok(entries) = fs::read_dir(&self.offline_dir) {
            for entry in entries.flatten() {
                let p = entry.path();
                if !p.is_file() {
                    continue;
                }
                let ext = p
                    .extension()
                    .and_then(|e| e.to_str())
                    .unwrap_or("")
                    .to_ascii_lowercase();
                if !matches!(ext.as_str(), "mp3" | "m4a" | "webm" | "ogg" | "aac") {
                    continue;
                }
                if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                    map.insert(stem.to_string(), p.to_string_lossy().to_string());
                }
            }
        }
        map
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

    pub fn offline_storage_bytes(&self) -> u64 {
        let mut total = 0_u64;
        if let Ok(entries) = fs::read_dir(&self.offline_dir) {
            for entry in entries.flatten() {
                if let Ok(meta) = entry.metadata() {
                    if meta.is_file() {
                        total += meta.len();
                    }
                }
            }
        }
        total
    }

    pub fn export_full_backup_json(&self, vault: &VaultData) -> String {
        let mut snap = vault.clone();
        snap.schema = "rustify_backup_v5".to_string();
        let secs = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        snap.exported_at = format!("epoch-{secs}");
        serde_json::to_string_pretty(&snap).unwrap_or_else(|_| "{}".to_string())
    }

    pub fn save_atomic(&self, vault: &VaultData) {
        let json = self.export_full_backup_json(vault);
        let tmp = self.primary_backup.with_extension("json.tmp");
        if fs::write(&tmp, &json).is_ok() {
            let _ = fs::rename(&tmp, &self.primary_backup);
        }
        let _ = fs::write(&self.secondary_backup, &json);
    }

    pub fn merge_backup_json(
        &self,
        vault: &mut VaultData,
        raw_json: &str,
    ) -> Result<(usize, usize, usize), String> {
        let incoming: VaultData =
            serde_json::from_str(raw_json).map_err(|e| format!("Format JSON tidak valid: {e}"))?;

        let mut songs_n = 0usize;
        for (id, song) in incoming.songs {
            vault.upsert_song(song);
            if !id.is_empty() {
                songs_n += 1;
            }
        }

        let mut fav_set: HashSet<String> = vault.favorites.iter().cloned().collect();
        for fid in incoming.favorites {
            if fav_set.insert(fid.clone()) {
                vault.favorites.push(fid);
            }
        }
        let favs_n = vault.favorites.len();

        let mut pls_n = 0usize;
        for (pid, pl) in incoming.playlists {
            vault.playlists.insert(pid, pl);
            pls_n += 1;
        }

        if !incoming.recent_songs.is_empty() {
            let mut seen: HashSet<String> = vault.recent_songs.iter().cloned().collect();
            for rid in incoming.recent_songs {
                if seen.insert(rid.clone()) {
                    vault.recent_songs.push(rid);
                }
            }
        }

        if !incoming.search_queries.is_empty() {
            let mut seen: HashSet<String> = vault.search_queries.iter().cloned().collect();
            for q in incoming.search_queries {
                if seen.insert(q.clone()) {
                    vault.search_queries.push(q);
                }
            }
        }

        for (k, v) in incoming.settings {
            vault.settings.insert(k, v);
        }
        for (k, v) in incoming.wrapped_stats {
            vault.wrapped_stats.insert(k, v);
        }
        for (k, v) in incoming.lyrics_cache {
            vault.lyrics_cache.insert(k, v);
        }

        self.save_atomic(vault);
        Ok((pls_n, favs_n, songs_n))
    }
}
