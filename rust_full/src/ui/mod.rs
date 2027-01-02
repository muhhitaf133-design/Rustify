pub mod home_tab;
pub mod library_tab;
pub mod offline_tab;
pub mod player_view;
pub mod search_tab;
pub mod settings_view;
pub mod tools_tab;
pub mod widgets;

use crate::api::downloader::{self, DownloadProgress};
use crate::api::lyrics;
use crate::api::youtube::{self, SongItem};
use crate::audio_backend::{AudioController, AudioStatus};
use crate::frb_generated::StreamSink;
use crate::jni_bridge::{self, MediaAction};
use crate::models::{
    current_local_datetime_parts, format_ms, AppSettings, AppTab, CachedLyricsEntry, DownloadTaskState,
    LocalPlaylist, LyricLine, RepeatMode, Song, SubScreen, WrappedSummary, GENRES,
};
use crate::splash::SplashState;
use crate::storage::{AppStorage, VaultData};
use crate::theme::{
    alpha_blend, apply_font_style, with_alpha, AppFontStyle, ArtworkPaletteCache,
    RustifyPalette,
};
use eframe::egui::{
    self, Align, Color32, ColorImage, CornerRadius, Margin, RichText, ScrollArea, Stroke,
    TextureHandle, TextureOptions, Vec2,
};
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::runtime::Runtime;
use tokio::sync::mpsc::{self, UnboundedReceiver, UnboundedSender};

const LOGO_PNG: &[u8] = include_bytes!("../../../assets/images/logo_rustify.png");

pub enum UiEvent {
    DiscoverLoaded {
        genre: String,
        res: Result<Vec<Song>, String>,
    },
    SearchLoaded {
        res: Result<Vec<Song>, String>,
    },
    SuggestionsLoaded {
        query: String,
        list: Vec<String>,
    },
    StreamResolved {
        song: Song,
        generation: u64,
        res: Result<String, String>,
    },
    LyricsLoaded {
        video_id: String,
        res: Result<(Option<String>, Option<String>, String), String>,
    },
    RelatedLoaded {
        base_id: String,
        songs: Vec<Song>,
    },
    YoutubePlaylistImported {
        name: String,
        songs: Vec<Song>,
    },
    YoutubeImportFailed(String),
    LocalScanned(Result<Vec<Song>, String>),
    DownloadUpdate {
        song: Song,
        prog: DownloadProgress,
    },
    ThumbLoaded {
        url: String,
        song_id: Option<String>,
        image: ColorImage,
        rgba_16: Option<Vec<u8>>,
    },
    StatusNotice(String),
}

pub fn song_item_to_song(item: SongItem, vault: &VaultData, storage: &AppStorage) -> Song {
    let local_path = vault
        .songs
        .get(&item.id)
        .and_then(|s| s.local_path.clone())
        .or_else(|| storage.offline_path_for(&item.id));
    Song {
        id: item.id,
        title: item.title,
        artist: item.artist,
        album: item.album,
        thumbnail_url: item.thumbnail_url,
        duration_secs: item.duration_secs as i64,
        local_path,
    }
}

pub struct RustifyFullApp {
    pub rt: Arc<Runtime>,
    pub storage: Arc<AppStorage>,
    pub audio: Arc<AudioController>,
    pub vault: VaultData,
    pub settings: AppSettings,
    pub is_tv_device: bool,

    pub ev_tx: UnboundedSender<UiEvent>,
    ev_rx: UnboundedReceiver<UiEvent>,

    pub splash: SplashState,
    pub tab: AppTab,
    pub subscreen: SubScreen,
    pub offline_filter: usize, // 0 = Semua, 1 = Unduhan, 2 = Musik HP

    pub selected_genre: String,
    pub discover_loading: bool,
    pub discover_error: Option<String>,
    pub discover_songs: Vec<Song>,

    pub search_query: String,
    pub last_suggest_query: String,
    pub suggestions: Vec<String>,
    pub search_loading: bool,
    pub search_error: Option<String>,
    pub search_results: Vec<Song>,

    pub local_device_songs: Vec<Song>,
    pub scanning_local: bool,
    pub local_scan_error: Option<String>,

    pub queue: Vec<Song>,
    pub queue_index: usize,
    pub play_gen: u64,
    pub last_auto_next_gen: u64,
    pub shuffle_enabled: bool,
    pub repeat_mode: RepeatMode,
    pub sleep_deadline: Option<Instant>,
    pub dragging_seek_ms: Option<f32>,
    pub last_notif_key: String,
    pub last_stats_tick: Instant,
    pub last_interaction: Instant,
    pub ambient_dismissed_until: Instant,

    // Player & Karaoke Lyrics
    pub lyrics_mode: bool,
    pub lyrics_font_scale: f32,
    pub lyrics_loading: bool,
    pub lyrics_track_id: Option<String>,
    pub synced_lyrics: Vec<LyricLine>,
    pub plain_lyrics: Option<String>,
    pub lyrics_source: String,

    // Downloads
    pub active_downloads: HashMap<String, DownloadTaskState>,
    pub failed_downloads: Vec<(Song, String)>,

    // Images & Palette
    pub thumbs: HashMap<String, TextureHandle>,
    pub thumbs_loading: HashSet<String>,
    pub logo_tex: Option<TextureHandle>,
    pub artwork_palette: ArtworkPaletteCache,
    warmed_ids: HashSet<String>,

    // Modals / Popups
    pub notice: Option<(String, Instant)>,
    pub song_menu_target: Option<Song>,
    pub add_playlist_target: Option<Song>,
    pub show_create_playlist: bool,
    pub create_playlist_buf: String,
    pub show_import_yt: bool,
    pub import_yt_buf: String,
    pub importing_yt: bool,
    pub show_paste_json: bool,
    pub paste_json_buf: String,
    pub show_manual_lyrics: bool,
    pub manual_lyrics_buf: String,
    pub show_queue_modal: bool,
    pub show_sleep_modal: bool,
    pub show_error_detail: Option<String>,
    pub exporting_mp3: bool,

    pub busy_settings: bool,
    fonts_applied: Option<AppFontStyle>,
    safe_top_px: f32,
    safe_bottom_px: f32,
}

impl RustifyFullApp {
    pub fn new(
        cc: &eframe::CreationContext<'_>,
        rt: Arc<Runtime>,
        storage: Arc<AppStorage>,
        audio: Arc<AudioController>,
        is_tv_device: bool,
    ) -> Self {
        let vault = storage.load();
        let settings = vault.parsed_settings();
        let (ev_tx, ev_rx) = mpsc::unbounded_channel();

        if is_tv_device || settings.tv_mode_manual {
            jni_bridge::set_tv_orientation(true);
        }

        let doh = settings.doh_provider.clone();
        let ipv4 = settings.force_ipv4;
        rt.spawn(async move {
            let _ = youtube::set_network_config(doh, ipv4).await;
        });

        let speed = settings.playback_speed;
        audio.set_speed(speed);
        audio.set_volume(if settings.normalize { 0.88 } else { 1.0 });

        let mut app = Self {
            rt,
            storage,
            audio,
            vault,
            settings,
            is_tv_device,
            ev_tx,
            ev_rx,
            splash: SplashState::default(),
            tab: AppTab::Home,
            subscreen: SubScreen::None,
            offline_filter: 0,
            selected_genre: GENRES[0].to_string(),
            discover_loading: true,
            discover_error: None,
            discover_songs: Vec::new(),
            search_query: String::new(),
            last_suggest_query: String::new(),
            suggestions: Vec::new(),
            search_loading: false,
            search_error: None,
            search_results: Vec::new(),
            local_device_songs: Vec::new(),
            scanning_local: false,
            local_scan_error: None,
            queue: Vec::new(),
            queue_index: 0,
            play_gen: 0,
            last_auto_next_gen: 0,
            shuffle_enabled: false,
            repeat_mode: RepeatMode::Off,
            sleep_deadline: None,
            dragging_seek_ms: None,
            last_notif_key: String::new(),
            last_stats_tick: Instant::now(),
            last_interaction: Instant::now(),
            ambient_dismissed_until: Instant::now(),
            lyrics_mode: false,
            lyrics_font_scale: 1.0,
            lyrics_loading: false,
            lyrics_track_id: None,
            synced_lyrics: Vec::new(),
            plain_lyrics: None,
            lyrics_source: String::new(),
            active_downloads: HashMap::new(),
            failed_downloads: Vec::new(),
            thumbs: HashMap::new(),
            thumbs_loading: HashSet::new(),
            logo_tex: None,
            artwork_palette: ArtworkPaletteCache::default(),
            warmed_ids: HashSet::new(),
            notice: None,
            song_menu_target: None,
            add_playlist_target: None,
            show_create_playlist: false,
            create_playlist_buf: String::new(),
            show_import_yt: false,
            import_yt_buf: String::new(),
            importing_yt: false,
            show_paste_json: false,
            paste_json_buf: String::new(),
            show_manual_lyrics: false,
            manual_lyrics_buf: String::new(),
            show_queue_modal: false,
            show_sleep_modal: false,
            show_error_detail: None,
            exporting_mp3: false,
            busy_settings: false,
            fonts_applied: None,
            safe_top_px: if cfg!(target_os = "android") { 36.0 } else { 8.0 },
            safe_bottom_px: if cfg!(target_os = "android") { 16.0 } else { 6.0 },
        };

        app.ensure_font_and_logo(&cc.egui_ctx);
        app.load_discover(GENRES[0].to_string(), cc.egui_ctx.clone());
        app.scan_local_audio(false, cc.egui_ctx.clone());
        app
    }

    pub fn is_tv_mode(&self) -> bool {
        self.is_tv_device || self.settings.tv_mode_manual
    }

    pub fn palette(&self) -> RustifyPalette {
        RustifyPalette::from_style(self.settings.theme_style)
    }

    pub fn live_tint(&self, p: &RustifyPalette) -> Color32 {
        self.artwork_palette.active_color.unwrap_or(p.accent)
    }

    pub fn current_song(&self) -> Option<&Song> {
        self.queue.get(self.queue_index)
    }

    pub fn wrapped_summary(&self) -> WrappedSummary {
        self.vault.wrapped_summary()
    }

    pub fn ensure_font_and_logo(&mut self, ctx: &egui::Context) {
        if self.fonts_applied != Some(self.settings.font_style) {
            apply_font_style(ctx, self.settings.font_style);
            self.fonts_applied = Some(self.settings.font_style);
        }
        if self.logo_tex.is_none() {
            if let Ok(img) = image::load_from_memory(LOGO_PNG) {
                let rgba = img.to_rgba8();
                let size = [rgba.width() as usize, rgba.height() as usize];
                let ci = ColorImage::from_rgba_unmultiplied(size, rgba.as_raw());
                self.logo_tex = Some(ctx.load_texture("rustify_logo", ci, TextureOptions::LINEAR));
            }
        }
    }

    pub fn set_notice(&mut self, msg: impl Into<String>) {
        self.notice = Some((msg.into(), Instant::now()));
    }

    pub fn save_settings_and_vault(&mut self) {
        self.vault.set_settings(&self.settings);
        self.storage.save_atomic(&self.vault);
    }

    pub fn is_favorite(&self, id: &str) -> bool {
        self.vault.favorites.iter().any(|x| x == id)
    }

    pub fn toggle_favorite(&mut self, song: &Song) {
        self.vault.upsert_song(song.clone());
        if let Some(pos) = self.vault.favorites.iter().position(|x| x == &song.id) {
            self.vault.favorites.remove(pos);
        } else {
            self.vault.favorites.insert(0, song.id.clone());
        }
        self.storage.save_atomic(&self.vault);
    }

    pub fn favorite_songs(&self) -> Vec<Song> {
        self.vault
            .favorites
            .iter()
            .filter_map(|id| self.find_song(id))
            .collect()
    }

    pub fn recent_songs(&self) -> Vec<Song> {
        self.vault
            .recent_songs
            .iter()
            .filter_map(|id| self.find_song(id))
            .collect()
    }

    pub fn downloaded_songs(&self) -> Vec<Song> {
        let mut out: Vec<Song> = self
            .vault
            .songs
            .values()
            .filter(|s| {
                !s.is_local_or_quran()
                    && (s
                        .local_path
                        .as_ref()
                        .map(|p| std::path::Path::new(p).exists())
                        .unwrap_or(false)
                        || self.storage.offline_path_for(&s.id).is_some())
            })
            .cloned()
            .collect();
        out.sort_by(|a, b| a.title.cmp(&b.title));
        out
    }

    pub fn all_offline_songs(&self) -> Vec<Song> {
        let mut out = self.downloaded_songs();
        let mut seen: HashSet<String> = out.iter().map(|s| s.id.clone()).collect();
        for ls in &self.local_device_songs {
            if seen.insert(ls.id.clone()) {
                out.push(ls.clone());
            }
        }
        out
    }

    pub fn find_song(&self, id: &str) -> Option<Song> {
        self.vault
            .songs
            .get(id)
            .cloned()
            .or_else(|| self.discover_songs.iter().find(|s| s.id == id).cloned())
            .or_else(|| self.search_results.iter().find(|s| s.id == id).cloned())
            .or_else(|| self.local_device_songs.iter().find(|s| s.id == id).cloned())
            .or_else(|| self.queue.iter().find(|s| s.id == id).cloned())
    }

    pub fn is_song_offline(&self, song: &Song) -> bool {
        if song.is_local_or_quran() {
            return true;
        }
        song.local_path
            .as_ref()
            .map(|p| std::path::Path::new(p).exists())
            .unwrap_or(false)
            || self.storage.offline_path_for(&song.id).is_some()
    }

    pub fn ordered_playlists(&self) -> Vec<LocalPlaylist> {
        let mut list: Vec<LocalPlaylist> = self.vault.playlists.values().cloned().collect();
        list.sort_by(|a, b| b.created_at_ms.cmp(&a.created_at_ms));
        list
    }

    pub fn warm_songs(&mut self, songs: &[Song]) {
        let candidates: Vec<String> = songs
            .iter()
            .filter(|s| !s.is_local_or_quran() && !self.is_song_offline(s))
            .take(5)
            .map(|s| s.id.clone())
            .collect();
        if self.warmed_ids.len() > 200 {
            self.warmed_ids.clear();
        }
        let ids: Vec<String> = candidates
            .into_iter()
            .filter(|id| self.warmed_ids.insert(id.clone()))
            .collect();
        if ids.is_empty() {
            return;
        }
        self.rt.spawn(async move {
            let _ = youtube::warm_audio_streams(ids).await;
        });
    }

    pub fn load_discover(&mut self, genre: String, ctx: egui::Context) {
        self.selected_genre = genre.clone();
        self.discover_loading = true;
        self.discover_error = None;
        let tx = self.ev_tx.clone();
        let vault_snap = self.vault.clone();
        let storage = self.storage.clone();
        self.rt.spawn(async move {
            let res = match youtube::search_music(genre.clone()).await {
                Ok(mut items) => {
                    if items.is_empty() {
                        if let Ok(fb) = youtube::search_music("music hits 2025".to_string()).await {
                            items = fb;
                        }
                    }
                    let songs: Vec<Song> = items
                        .into_iter()
                        .map(|it| song_item_to_song(it, &vault_snap, &storage))
                        .collect();
                    let warm_ids: Vec<String> =
                        songs.iter().take(5).map(|s| s.id.clone()).collect();
                    if !warm_ids.is_empty() {
                        tokio::spawn(async move {
                            let _ = youtube::warm_audio_streams(warm_ids).await;
                        });
                    }
                    Ok(songs)
                }
                Err(e) => Err(e.to_string()),
            };
            let _ = tx.send(UiEvent::DiscoverLoaded { genre, res });
            ctx.request_repaint();
        });
    }

    pub fn perform_search(&mut self, query: String, ctx: egui::Context) {
        let q = query.trim().to_string();
        if q.is_empty() {
            return;
        }
        self.search_query = q.clone();
        self.suggestions.clear();
        self.search_loading = true;
        self.search_error = None;

        self.vault.search_queries.retain(|x| x != &q);
        self.vault.search_queries.insert(0, q.clone());
        if self.vault.search_queries.len() > 14 {
            self.vault.search_queries.truncate(14);
        }
        self.storage.save_atomic(&self.vault);

        let tx = self.ev_tx.clone();
        let vault_snap = self.vault.clone();
        let storage = self.storage.clone();
        self.rt.spawn(async move {
            let res = youtube::search_music(q)
                .await
                .map(|items| {
                    items
                        .into_iter()
                        .map(|it| song_item_to_song(it, &vault_snap, &storage))
                        .collect()
                })
                .map_err(|e| e.to_string());
            let _ = tx.send(UiEvent::SearchLoaded { res });
            ctx.request_repaint();
        });
    }

    pub fn request_suggestions(&mut self, query: String, ctx: egui::Context) {
        let trimmed = query.trim().to_string();
        if trimmed.is_empty() {
            self.suggestions.clear();
            self.last_suggest_query.clear();
            return;
        }
        if trimmed == self.last_suggest_query {
            return;
        }
        self.last_suggest_query = trimmed.clone();
        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            tokio::time::sleep(Duration::from_millis(220)).await;
            if let Ok(list) = youtube::get_search_suggestions(trimmed.clone()).await {
                let _ = tx.send(UiEvent::SuggestionsLoaded {
                    query: trimmed,
                    list,
                });
                ctx.request_repaint();
            }
        });
    }

    pub fn quick_play_mix(&mut self, query: String, label: String, ctx: egui::Context) {
        self.set_notice(format!("Memuat mix \"{label}\"..."));
        let tx = self.ev_tx.clone();
        let vault_snap = self.vault.clone();
        let storage = self.storage.clone();
        self.rt.spawn(async move {
            match youtube::search_music(query).await {
                Ok(items) if !items.is_empty() => {
                    let songs: Vec<Song> = items
                        .into_iter()
                        .map(|it| song_item_to_song(it, &vault_snap, &storage))
                        .collect();
                    let _ = tx.send(UiEvent::RelatedLoaded {
                        base_id: "__MIX_REPLACE__".to_string(),
                        songs,
                    });
                }
                Ok(_) => {
                    let _ = tx.send(UiEvent::StatusNotice(
                        "Tidak ditemukan lagu untuk mix ini.".to_string(),
                    ));
                }
                Err(e) => {
                    let _ = tx.send(UiEvent::StatusNotice(format!("Gagal memuat mix: {e}")));
                }
            }
            ctx.request_repaint();
        });
    }

    pub fn start_radio(&mut self, seed: Song, ctx: egui::Context) {
        self.set_notice(format!("Menyiapkan radio dari \"{}\"...", seed.title));
        self.play_songs(vec![seed.clone()], 0, ctx.clone());
        let tx = self.ev_tx.clone();
        let vault_snap = self.vault.clone();
        let storage = self.storage.clone();
        let seed_id = seed.id.clone();
        self.rt.spawn(async move {
            if let Ok(items) = youtube::get_related_tracks(seed_id.clone()).await {
                let songs: Vec<Song> = items
                    .into_iter()
                    .map(|it| song_item_to_song(it, &vault_snap, &storage))
                    .collect();
                let _ = tx.send(UiEvent::RelatedLoaded {
                    base_id: seed_id,
                    songs,
                });
                ctx.request_repaint();
            }
        });
    }

    pub fn play_songs(&mut self, songs: Vec<Song>, initial_index: usize, ctx: egui::Context) {
        if songs.is_empty() {
            return;
        }
        self.queue = songs;
        self.queue_index = initial_index.min(self.queue.len() - 1);
        self.start_current_song(ctx);
    }

    pub fn add_to_queue(&mut self, song: Song, play_next: bool) {
        self.vault.upsert_song(song.clone());
        if self.queue.is_empty() {
            self.queue.push(song);
            self.queue_index = 0;
            return;
        }
        if play_next {
            let pos = (self.queue_index + 1).min(self.queue.len());
            self.queue.insert(pos, song.clone());
            self.set_notice(format!("\"{}\" akan diputar berikutnya.", song.title));
        } else {
            self.queue.push(song.clone());
            self.set_notice(format!("\"{}\" ditambahkan ke antrean.", song.title));
        }
    }

    pub fn start_current_song(&mut self, ctx: egui::Context) {
        let Some(mut song) = self.current_song().cloned() else {
            return;
        };
        self.play_gen += 1;
        let generation = self.play_gen;
        self.dragging_seek_ms = None;

        // Refresh local path if already offline on disk
        if !song.is_local_or_quran() {
            if let Some(p) = self.storage.offline_path_for(&song.id) {
                song.local_path = Some(p.clone());
                self.queue[self.queue_index].local_path = Some(p);
            }
        }

        self.vault.record_play(&song);
        self.storage.save_atomic(&self.vault);

        // Update artwork palette from cache or trigger thumb fetch
        if self.artwork_palette.get_cached(&song.id).is_none() && !song.thumbnail_url.is_empty() {
            let _ = self.ensure_thumb(&song.thumbnail_url, Some(&song.id), ctx.clone());
        } else if song.thumbnail_url.is_empty() {
            self.artwork_palette.clear_active();
        }

        // Warm next song in queue
        if let Some(next_s) = self.queue.get(self.queue_index + 1) {
            if !next_s.is_local_or_quran() && !self.is_song_offline(next_s) {
                let nid = next_s.id.clone();
                self.rt.spawn(async move {
                    let _ = youtube::warm_audio_streams(vec![nid]).await;
                });
            }
        }

        // Auto load cached/online lyrics
        self.load_lyrics_for_song(&song, false, ctx.clone());

        // Offline local or content:// URI plays immediately without network
        if let Some(local) = song
            .local_path
            .as_ref()
            .filter(|p| p.starts_with("content://") || std::path::Path::new(p).exists())
        {
            self.audio.play_url(local.clone(), generation);
            ctx.request_repaint();
            return;
        }

        if let Ok(mut st) = self.audio.status.lock() {
            st.is_loading = true;
            st.is_playing = false;
            st.active_gen = generation;
            st.position_ms = 0;
            st.duration_ms = song.duration_secs.max(0) * 1000;
            st.error = None;
        }

        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let res = if let Some(cached) = youtube::get_cached_audio_stream(song.id.clone()).await
            {
                Ok(cached.url)
            } else {
                youtube::get_audio_stream(song.id.clone())
                    .await
                    .map(|info| info.url)
                    .map_err(|e| e.to_string())
            };
            let _ = tx.send(UiEvent::StreamResolved {
                song,
                generation,
                res,
            });
            ctx.request_repaint();
        });
    }

    pub fn skip_to_next(&mut self, ctx: egui::Context) {
        if self.queue.is_empty() {
            return;
        }
        if self.shuffle_enabled && self.queue.len() > 1 {
            let seed = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|d| d.subsec_nanos() as usize)
                .unwrap_or(1);
            let mut next_i = seed % self.queue.len();
            if next_i == self.queue_index {
                next_i = (next_i + 1) % self.queue.len();
            }
            self.queue_index = next_i;
            self.start_current_song(ctx);
            return;
        }

        if self.queue_index + 1 < self.queue.len() {
            self.queue_index += 1;
            self.start_current_song(ctx);
        } else if self.repeat_mode == RepeatMode::All {
            self.queue_index = 0;
            self.start_current_song(ctx);
        } else if self.settings.autoplay {
            if let Some(cur) = self.current_song().filter(|s| !s.is_local_or_quran()).cloned() {
                let tx = self.ev_tx.clone();
                let vault_snap = self.vault.clone();
                let storage = self.storage.clone();
                let bid = cur.id.clone();
                self.set_notice("Mencari lagu serupa...");
                self.rt.spawn(async move {
                    if let Ok(items) = youtube::get_related_tracks(bid.clone()).await {
                        let songs: Vec<Song> = items
                            .into_iter()
                            .map(|it| song_item_to_song(it, &vault_snap, &storage))
                            .collect();
                        let _ = tx.send(UiEvent::RelatedLoaded {
                            base_id: bid,
                            songs,
                        });
                        ctx.request_repaint();
                    }
                });
            }
        }
    }

    pub fn skip_to_previous(&mut self, status: &AudioStatus, ctx: egui::Context) {
        if self.queue.is_empty() {
            return;
        }
        if status.position_ms > 4000 {
            self.audio.seek_ms(0);
            return;
        }
        if self.queue_index > 0 {
            self.queue_index -= 1;
            self.start_current_song(ctx);
        } else {
            self.audio.seek_ms(0);
        }
    }

    pub fn cycle_repeat_mode(&mut self) {
        self.repeat_mode = match self.repeat_mode {
            RepeatMode::Off => RepeatMode::All,
            RepeatMode::All => RepeatMode::One,
            RepeatMode::One => RepeatMode::Off,
        };
    }

    pub fn load_lyrics_for_song(&mut self, song: &Song, force_refresh: bool, ctx: egui::Context) {
        self.lyrics_track_id = Some(song.id.clone());
        self.synced_lyrics.clear();
        self.plain_lyrics = None;
        self.lyrics_source.clear();

        if !force_refresh {
            if let Some(cached) = self.vault.lyrics_cache.get(&song.id) {
                if let Some(synced) = &cached.synced_lyrics {
                    self.synced_lyrics = LyricLine::parse_lrc(synced);
                }
                self.plain_lyrics = cached.plain_lyrics.clone();
                self.lyrics_source = if cached.source.is_empty() {
                    "Cache Offline".to_string()
                } else {
                    cached.source.clone()
                };
                self.lyrics_loading = false;
                return;
            }
        }

        if song.id.starts_with("quran_") {
            self.lyrics_loading = false;
            return;
        }

        self.lyrics_loading = true;
        let vid = song.id.clone();
        let title = song.title.clone();
        let artist = song.artist.clone();
        let dur = song.duration_secs.max(0) as u32;
        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let res = lyrics::fetch_lyrics(vid.clone(), title, artist, dur)
                .await
                .map(|d| (d.synced_lyrics, d.plain_lyrics, d.source))
                .map_err(|e| e.to_string());
            let _ = tx.send(UiEvent::LyricsLoaded { video_id: vid, res });
            ctx.request_repaint();
        });
    }

    pub fn search_lyrics_manual(&mut self, query: String, ctx: egui::Context) {
        let Some(song) = self.current_song().cloned() else {
            return;
        };
        self.lyrics_loading = true;
        self.lyrics_track_id = Some(song.id.clone());
        let vid = song.id.clone();
        let dur = song.duration_secs.max(0) as u32;
        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let res = lyrics::search_lyrics_manual(query, dur)
                .await
                .map(|d| (d.synced_lyrics, d.plain_lyrics, d.source))
                .map_err(|e| e.to_string());
            let _ = tx.send(UiEvent::LyricsLoaded { video_id: vid, res });
            ctx.request_repaint();
        });
    }

    pub fn active_lyric_index(&self, pos_ms: i64) -> Option<usize> {
        if self.synced_lyrics.is_empty() {
            return None;
        }
        let mut active = None;
        for (i, line) in self.synced_lyrics.iter().enumerate() {
            if line.timestamp_ms <= pos_ms + 250 {
                active = Some(i);
            } else {
                break;
            }
        }
        active
    }

    pub fn start_download(&mut self, song: Song, ctx: egui::Context) {
        if song.is_local_or_quran() || self.is_song_offline(&song) {
            self.set_notice(format!("'{}' sudah tersedia offline.", song.title));
            return;
        }
        if self.active_downloads.contains_key(&song.id) {
            return;
        }
        self.failed_downloads.retain(|(s, _)| s.id != song.id);
        self.vault.upsert_song(song.clone());
        self.active_downloads.insert(
            song.id.clone(),
            DownloadTaskState {
                song: song.clone(),
                progress: 0.01,
                is_done: false,
                error: None,
            },
        );
        self.set_notice(format!("Mengunduh \"{}\" di latar belakang...", song.title));
        jni_bridge::update_download_notification(&song.title, 1, self.active_downloads.len() as i32);

        let save_dir = self.storage.offline_dir.to_string_lossy().to_string();
        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let (dl_tx, mut dl_rx) = mpsc::unbounded_channel::<DownloadProgress>();
            let tx_fwd = tx.clone();
            let song_fwd = song.clone();
            let ctx_fwd = ctx.clone();
            tokio::spawn(async move {
                while let Some(prog) = dl_rx.recv().await {
                    let _ = tx_fwd.send(UiEvent::DownloadUpdate {
                        song: song_fwd.clone(),
                        prog,
                    });
                    ctx_fwd.request_repaint();
                }
            });
            let sink = StreamSink::new(dl_tx);
            let _ = downloader::download_audio(song.id.clone(), save_dir, sink).await;
        });
    }

    pub fn scan_local_audio(&mut self, interactive: bool, ctx: egui::Context) {
        if self.scanning_local {
            return;
        }
        if interactive {
            jni_bridge::request_media_permissions();
        }
        self.scanning_local = true;
        self.local_scan_error = None;
        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let res = tokio::task::spawn_blocking(jni_bridge::scan_local_audio)
                .await
                .unwrap_or_else(|e| Err(e.to_string()));
            let _ = tx.send(UiEvent::LocalScanned(res));
            ctx.request_repaint();
        });
    }

    pub fn export_mp3_songs(&mut self, songs: Vec<Song>, folder: String, ctx: egui::Context) {
        let list: Vec<Song> = songs.into_iter().filter(|s| !s.is_local_or_quran()).collect();
        if list.is_empty() {
            self.set_notice("Tidak ada lagu online untuk diekspor ke MP3.");
            return;
        }
        if self.exporting_mp3 {
            self.set_notice("Ekspor MP3 lain masih berjalan.");
            return;
        }
        self.exporting_mp3 = true;
        self.set_notice(format!("Mengekspor {} lagu ke Music/Rustify...", list.len()));
        let tx = self.ev_tx.clone();
        let storage = self.storage.clone();
        let safe_folder = folder
            .chars()
            .filter(|c| c.is_alphanumeric() || *c == ' ' || *c == '-' || *c == '_')
            .collect::<String>()
            .trim()
            .to_string();

        self.rt.spawn(async move {
            let mut saved = 0usize;
            let mut last_err: Option<String> = None;
            let temp_dir = storage.cache_dir.join("mp3_export_tmp");
            let _ = std::fs::create_dir_all(&temp_dir);

            for (i, song) in list.iter().enumerate() {
                let _ = tx.send(UiEvent::StatusNotice(format!(
                    "Ekspor MP3 {}/{}: {}",
                    i + 1,
                    list.len(),
                    song.title
                )));
                ctx.request_repaint();

                let mut source_path = song
                    .local_path
                    .clone()
                    .filter(|p| std::path::Path::new(p).exists())
                    .or_else(|| storage.offline_path_for(&song.id));

                if source_path.is_none() {
                    let (dl_tx, mut dl_rx) = mpsc::unbounded_channel::<DownloadProgress>();
                    let sid = song.id.clone();
                    let tmp_str = temp_dir.to_string_lossy().to_string();
                    let sink = StreamSink::new(dl_tx);
                    let dl_handle = tokio::spawn(async move {
                        let _ = downloader::download_audio(sid, tmp_str, sink).await;
                    });
                    while let Some(p) = dl_rx.recv().await {
                        if let Some(e) = p.error {
                            last_err = Some(e);
                        }
                        if p.is_done {
                            source_path = p.file_path;
                        }
                    }
                    let _ = dl_handle.await;
                }

                let Some(src) = source_path else {
                    if last_err.is_none() {
                        last_err = Some("Gagal mengunduh sumber audio".to_string());
                    }
                    continue;
                };

                let pcm_path = temp_dir.join(format!("{}.pcm", song.id));
                let mp3_path = temp_dir.join(format!("{}.mp3", song.id));
                let pcm_s = pcm_path.to_string_lossy().to_string();
                let mp3_s = mp3_path.to_string_lossy().to_string();

                let src_c = src.clone();
                let pcm_c = pcm_s.clone();
                match tokio::task::spawn_blocking(move || jni_bridge::decode_to_pcm(&src_c, &pcm_c))
                    .await
                {
                    Ok(Ok((rate, ch))) => {
                        match downloader::encode_mp3(
                            pcm_s.clone(),
                            mp3_s.clone(),
                            rate,
                            ch as u32,
                            song.title.clone(),
                            song.artist.clone(),
                        )
                        .await
                        {
                            Ok(_) => {
                                let clean_name: String = format!("{} - {}", song.artist, song.title)
                                    .chars()
                                    .map(|c| if "\\/:*?\"<>|".contains(c) { ' ' } else { c })
                                    .take(80)
                                    .collect();
                                let fname = format!("{}.mp3", clean_name.trim());
                                let folder_c = safe_folder.clone();
                                match tokio::task::spawn_blocking(move || {
                                    jni_bridge::save_to_music(&mp3_s, &fname, &folder_c)
                                })
                                .await
                                {
                                    Ok(Ok(_)) => saved += 1,
                                    Ok(Err(e)) => last_err = Some(e),
                                    Err(e) => last_err = Some(e.to_string()),
                                }
                            }
                            Err(e) => last_err = Some(e.to_string()),
                        }
                    }
                    Ok(Err(e)) => last_err = Some(e),
                    Err(e) => last_err = Some(e.to_string()),
                }

                let _ = std::fs::remove_file(&pcm_path);
                let _ = std::fs::remove_file(&mp3_path);
            }

            let msg = if saved == 0 {
                format!(
                    "Gagal menyimpan MP3: {}",
                    last_err.unwrap_or_else(|| "Tidak diketahui".to_string())
                )
            } else {
                format!("{saved} dari {} lagu tersimpan di folder Music/Rustify", list.len())
            };
            let _ = tx.send(UiEvent::StatusNotice(msg));
            let _ = tx.send(UiEvent::LocalScanned(Ok(Vec::new())));
            ctx.request_repaint();
        });
    }

    pub fn import_youtube_playlist(&mut self, url_or_id: String, ctx: egui::Context) {
        let trimmed = url_or_id.trim().to_string();
        if trimmed.is_empty() {
            return;
        }
        self.importing_yt = true;
        let tx = self.ev_tx.clone();
        let vault_snap = self.vault.clone();
        let storage = self.storage.clone();
        self.rt.spawn(async move {
            match youtube::get_playlist_tracks(trimmed).await {
                Ok(res) => {
                    let songs: Vec<Song> = res
                        .tracks
                        .into_iter()
                        .map(|it| song_item_to_song(it, &vault_snap, &storage))
                        .collect();
                    let _ = tx.send(UiEvent::YoutubePlaylistImported {
                        name: res.name,
                        songs,
                    });
                }
                Err(e) => {
                    let _ = tx.send(UiEvent::YoutubeImportFailed(e.to_string()));
                }
            }
            ctx.request_repaint();
        });
    }

    pub fn ensure_thumb(
        &mut self,
        url: &str,
        song_id: Option<&str>,
        ctx: egui::Context,
    ) -> Option<TextureHandle> {
        if url.is_empty() {
            return self.logo_tex.clone();
        }
        if let Some(tex) = self.thumbs.get(url) {
            return Some(tex.clone());
        }
        if !self.thumbs_loading.contains(url) && self.thumbs_loading.len() < 32 {
            self.thumbs_loading.insert(url.to_string());
            let u = url.to_string();
            let sid = song_id.map(str::to_string);
            let tx = self.ev_tx.clone();
            self.rt.spawn(async move {
                if let Ok(c) = reqwest::Client::builder()
                    .timeout(Duration::from_secs(7))
                    .build()
                {
                    if let Ok(resp) = c.get(&u).send().await {
                        if let Ok(bytes) = resp.bytes().await {
                            if let Ok(img) = image::load_from_memory(&bytes) {
                                let thumb = img.thumbnail(320, 320).to_rgba8();
                                let size = [thumb.width() as usize, thumb.height() as usize];
                                let rgba_16 = sid.as_ref().map(|_| {
                                    img.resize_exact(16, 16, image::imageops::FilterType::Triangle)
                                        .to_rgba8()
                                        .into_raw()
                                });
                                let ci = ColorImage::from_rgba_unmultiplied(size, thumb.as_raw());
                                let _ = tx.send(UiEvent::ThumbLoaded {
                                    url: u,
                                    song_id: sid,
                                    image: ci,
                                    rgba_16,
                                });
                                ctx.request_repaint();
                                return;
                            }
                        }
                    }
                }
            });
        }
        self.logo_tex.clone()
    }

    fn drain_events(&mut self, ctx: &egui::Context) {
        while let Ok(ev) = self.ev_rx.try_recv() {
            match ev {
                UiEvent::DiscoverLoaded { genre, res } => {
                    if genre == self.selected_genre {
                        self.discover_loading = false;
                        match res {
                            Ok(songs) => {
                                for s in &songs {
                                    self.vault.upsert_song(s.clone());
                                }
                                self.discover_songs = songs;
                                self.discover_error = None;
                            }
                            Err(e) => self.discover_error = Some(e),
                        }
                    }
                }
                UiEvent::SearchLoaded { res } => {
                    self.search_loading = false;
                    match res {
                        Ok(songs) => {
                            for s in &songs {
                                self.vault.upsert_song(s.clone());
                            }
                            self.search_results = songs;
                            self.search_error = None;
                        }
                        Err(e) => self.search_error = Some(e),
                    }
                }
                UiEvent::SuggestionsLoaded { query, list } => {
                    if query == self.search_query.trim() && !self.search_loading {
                        self.suggestions = list;
                    }
                }
                UiEvent::StreamResolved {
                    song,
                    generation,
                    res,
                } => {
                    if generation != self.play_gen {
                        continue;
                    }
                    match res {
                        Ok(url) => self.audio.play_url(url, generation),
                        Err(e) => {
                            if let Ok(mut st) = self.audio.status.lock() {
                                st.is_loading = false;
                                st.error = Some(format!("Gagal memuat '{}': {e}", song.title));
                            }
                            self.set_notice(format!("Gagal memutar '{}': {e}", song.title));
                        }
                    }
                }
                UiEvent::LyricsLoaded { video_id, res } => {
                    if self.lyrics_track_id.as_deref() == Some(video_id.as_str()) {
                        self.lyrics_loading = false;
                        match res {
                            Ok((synced, plain, source)) => {
                                if let Some(ref s) = synced {
                                    self.synced_lyrics = LyricLine::parse_lrc(s);
                                } else {
                                    self.synced_lyrics.clear();
                                }
                                self.plain_lyrics = plain.clone();
                                self.lyrics_source = source.clone();
                                if synced.is_some() || plain.is_some() {
                                    self.vault.lyrics_cache.insert(
                                        video_id,
                                        CachedLyricsEntry {
                                            synced_lyrics: synced,
                                            plain_lyrics: plain,
                                            source,
                                        },
                                    );
                                    self.storage.save_atomic(&self.vault);
                                }
                            }
                            Err(e) => {
                                self.set_notice(format!("Gagal memuat lirik: {e}"));
                            }
                        }
                    }
                }
                UiEvent::RelatedLoaded { base_id, songs } => {
                    if base_id == "__MIX_REPLACE__" {
                        if !songs.is_empty() {
                            self.play_songs(songs, 0, ctx.clone());
                        }
                    } else if !songs.is_empty() {
                        let was_end = self.queue_index + 1 >= self.queue.len();
                        let existing: HashSet<String> =
                            self.queue.iter().map(|s| s.id.clone()).collect();
                        let fresh: Vec<Song> = songs
                            .into_iter()
                            .filter(|s| !existing.contains(&s.id))
                            .collect();
                        if !fresh.is_empty() {
                            for s in &fresh {
                                self.vault.upsert_song(s.clone());
                            }
                            self.queue.extend(fresh);
                            if was_end && self.queue_index + 1 < self.queue.len() {
                                self.queue_index += 1;
                                self.start_current_song(ctx.clone());
                            }
                        }
                    }
                }
                UiEvent::YoutubePlaylistImported { name, songs } => {
                    self.importing_yt = false;
                    self.show_import_yt = false;
                    self.import_yt_buf.clear();
                    if songs.is_empty() {
                        self.set_notice("Playlist YouTube kosong atau tidak ditemukan.");
                    } else {
                        let mut ids = Vec::new();
                        let mut cover = None;
                        for s in songs {
                            if cover.is_none() && !s.thumbnail_url.is_empty() {
                                cover = Some(s.thumbnail_url.clone());
                            }
                            ids.push(s.id.clone());
                            self.vault.upsert_song(s);
                        }
                        let now_ms = SystemTime::now()
                            .duration_since(UNIX_EPOCH)
                            .map(|d| d.as_millis() as i64)
                            .unwrap_or(0);
                        let pid = format!("yt_{now_ms}");
                        self.vault.playlists.insert(
                            pid.clone(),
                            LocalPlaylist {
                                id: pid,
                                name: name.clone(),
                                song_ids: ids.clone(),
                                created_at_ms: now_ms,
                                cover_url: cover,
                                source: "youtube".to_string(),
                            },
                        );
                        self.storage.save_atomic(&self.vault);
                        self.set_notice(format!("Berhasil impor '{name}' ({} lagu).", ids.len()));
                    }
                }
                UiEvent::YoutubeImportFailed(err) => {
                    self.importing_yt = false;
                    self.set_notice(format!("Gagal impor YouTube: {err}"));
                }
                UiEvent::LocalScanned(res) => {
                    self.scanning_local = false;
                    if self.exporting_mp3 {
                        self.exporting_mp3 = false;
                        // Trigger fresh rescan of MediaStore after MP3 export finished
                        if let Ok(list) = res.as_ref() {
                            if list.is_empty() {
                                self.scan_local_audio(false, ctx.clone());
                                continue;
                            }
                        }
                    }
                    match res {
                        Ok(list) => {
                            for s in &list {
                                self.vault.upsert_song(s.clone());
                            }
                            self.local_device_songs = list;
                        }
                        Err(e) => {
                            self.local_scan_error = Some(e);
                        }
                    }
                }
                UiEvent::DownloadUpdate { song, prog } => {
                    let vid = prog.video_id.clone();
                    if let Some(err) = prog.error.clone() {
                        self.active_downloads.remove(&vid);
                        self.failed_downloads.retain(|(s, _)| s.id != vid);
                        self.failed_downloads.insert(0, (song, err));
                    } else if prog.is_done {
                        self.active_downloads.remove(&vid);
                        if let Some(fp) = prog.file_path {
                            let mut saved_song = song;
                            saved_song.local_path = Some(fp.clone());
                            self.vault.upsert_song(saved_song);
                            self.storage.save_atomic(&self.vault);
                            for list in [
                                &mut self.discover_songs,
                                &mut self.search_results,
                                &mut self.queue,
                            ] {
                                for s in list.iter_mut() {
                                    if s.id == vid {
                                        s.local_path = Some(fp.clone());
                                    }
                                }
                            }
                            self.set_notice("Unduhan offline selesai disimpan.");
                        }
                    } else {
                        self.active_downloads.insert(
                            vid,
                            DownloadTaskState {
                                song: song.clone(),
                                progress: prog.progress as f32,
                                is_done: false,
                                error: None,
                            },
                        );
                    }

                    if self.active_downloads.is_empty() {
                        jni_bridge::stop_download_notification();
                    } else {
                        let pct = (prog.progress * 100.0).clamp(1.0, 99.0) as i32;
                        jni_bridge::update_download_notification(
                            &prog.video_id,
                            pct,
                            self.active_downloads.len() as i32,
                        );
                    }
                }
                UiEvent::ThumbLoaded {
                    url,
                    song_id,
                    image,
                    rgba_16,
                } => {
                    self.thumbs_loading.remove(&url);
                    if self.thumbs.len() > 110 {
                        self.thumbs.clear();
                    }
                    let tex = ctx.load_texture(&url, image, TextureOptions::LINEAR);
                    self.thumbs.insert(url, tex);
                    if let (Some(sid), Some(rgba)) = (song_id, rgba_16) {
                        self.artwork_palette.extract_and_store(&sid, &rgba);
                    }
                }
                UiEvent::StatusNotice(msg) => {
                    self.set_notice(msg);
                }
            }
        }
    }

    fn process_media_actions(&mut self, status: &AudioStatus, ctx: &egui::Context) {
        for act in jni_bridge::drain_media_actions() {
            match act {
                MediaAction::PlayPause => self.audio.toggle_pause(),
                MediaAction::Next => self.skip_to_next(ctx.clone()),
                MediaAction::Previous => self.skip_to_previous(status, ctx.clone()),
                MediaAction::Stop => self.audio.stop(),
            }
        }
    }
}

impl eframe::App for RustifyFullApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        // 1. Geometric Logo Splash Animation on launch
        if self.splash.render(ctx) {
            return;
        }

        // Track user pointer/key activity for Ambient TV screensaver
        if ctx.input(|i| i.pointer.any_pressed() || !i.keys_down.is_empty()) {
            self.last_interaction = Instant::now();
        }

        self.ensure_font_and_logo(ctx);
        let p = self.palette();
        p.apply_to_egui(ctx);
        self.drain_events(ctx);

        let status = self.audio.snapshot();
        self.process_media_actions(&status, ctx);

        // Sleep timer check
        if let Some(dl) = self.sleep_deadline {
            if Instant::now() >= dl {
                self.sleep_deadline = None;
                self.audio.set_paused(true);
                self.set_notice("Sleep timer selesai — musik dijeda.");
            }
        }

        // Track completion -> Repeat One / Auto-Next / Auto-Similar
        if status.completed_gen == self.play_gen
            && status.completed_gen > 0
            && self.last_auto_next_gen < status.completed_gen
        {
            self.last_auto_next_gen = status.completed_gen;
            if self.repeat_mode == RepeatMode::One {
                self.start_current_song(ctx.clone());
            } else {
                self.skip_to_next(ctx.clone());
            }
        }

        // Listening seconds tracking for Wrapped
        if status.is_playing && self.last_stats_tick.elapsed() >= Duration::from_secs(5) {
            let secs = self.last_stats_tick.elapsed().as_secs().min(10);
            self.last_stats_tick = Instant::now();
            self.vault.record_listening_seconds(secs);
        } else if !status.is_playing {
            self.last_stats_tick = Instant::now();
        }

        // Sync Media Notification state cleanly
        if let Some(cur) = self.current_song().cloned() {
            let key = format!("{}|{}|{}", cur.id, cur.title, status.is_playing);
            if key != self.last_notif_key {
                self.last_notif_key = key;
                jni_bridge::update_media_notification(&cur.title, &cur.artist, status.is_playing);
            }
        } else if !self.last_notif_key.is_empty() {
            self.last_notif_key.clear();
            jni_bridge::clear_media_notification();
        }

        // Keyboard / TV Remote Back / Media Keys
        if ctx.input(|i| i.key_pressed(egui::Key::Escape)) {
            if self.show_queue_modal {
                self.show_queue_modal = false;
            } else if self.show_sleep_modal {
                self.show_sleep_modal = false;
            } else if self.subscreen != SubScreen::None {
                self.subscreen = SubScreen::None;
            }
        }

        // Toast expiration after 5s
        if let Some((_, ts)) = &self.notice {
            if ts.elapsed() > Duration::from_secs(5) {
                self.notice = None;
            }
        }

        if status.is_playing || status.is_loading || !self.active_downloads.is_empty() {
            ctx.request_repaint_after(Duration::from_millis(260));
        }

        // Fullscreen Player Screen overrides chrome (matching Flutter MaterialPageRoute)
        if matches!(self.subscreen, SubScreen::Player) {
            player_view::render(self, ctx, &status, &p);
            self.render_modals(ctx, &p);
            return;
        }

        // Fullscreen Settings Screen overrides main tabs (matching Flutter MaterialPageRoute)
        if matches!(self.subscreen, SubScreen::Settings) {
            settings_view::render(self, ctx, &p);
            self.render_modals(ctx, &p);
            return;
        }

        let live_tint = self.live_tint(&p);
        let screen_w = ctx.screen_rect().width();
        let is_wide = screen_w >= 820.0 || self.is_tv_mode();

        // Ambient TV Screensaver after 60s idle while playing
        if self.is_tv_mode()
            && self.settings.ambient
            && status.is_playing
            && self.last_interaction.elapsed() >= Duration::from_secs(60)
            && Instant::now() >= self.ambient_dismissed_until
        {
            if let Some(cur) = self.current_song().cloned() {
                if self.render_ambient_screensaver(ctx, &cur, live_tint) {
                    return;
                }
            }
        }

        // Desktop/TV Landscape Sidebar Rail
        if is_wide {
            egui::SidePanel::left("tv_rail")
                .exact_width(214.0)
                .frame(
                    egui::Frame::new()
                        .fill(alpha_blend(p.nav_bg, p.bg))
                        .stroke(Stroke::new(0.75_f32, alpha_blend(p.border, p.surface)))
                        .inner_margin(Margin::symmetric(12, 18)),
                )
                .show(ctx, |ui| {
                    ui.horizontal(|ui| {
                        if let Some(logo) = &self.logo_tex {
                            ui.add(
                                egui::Image::new(logo)
                                    .fit_to_exact_size(Vec2::splat(30.0))
                                    .corner_radius(CornerRadius::same(8)),
                            );
                        }
                        ui.label(RichText::new("Rustify").size(20.0).strong().color(p.text_primary));
                    });
                    ui.add_space(18.0);
                    for (t, icon, lbl) in [
                        (AppTab::Home, "⌂", "Beranda"),
                        (AppTab::Search, "🔍", "Cari"),
                        (AppTab::Collection, "♫", "Koleksi"),
                        (AppTab::Offline, "↓", "Offline"),
                        (AppTab::Tools, "▦", "Tools"),
                    ] {
                        let active = self.tab == t && self.subscreen == SubScreen::None;
                        if ui
                            .add_sized(
                                [ui.available_width(), 44.0],
                                egui::Button::new(
                                    RichText::new(format!("{icon}   {lbl}"))
                                        .size(14.5)
                                        .strong()
                                        .color(if active { p.text_primary } else { p.text_secondary }),
                                )
                                .fill(if active {
                                    with_alpha(live_tint, 0.20)
                                } else {
                                    Color32::TRANSPARENT
                                })
                                .stroke(Stroke::NONE)
                                .corner_radius(CornerRadius::same(12)),
                            )
                            .clicked()
                        {
                            self.subscreen = SubScreen::None;
                            self.tab = t;
                        }
                        ui.add_space(4.0);
                    }
                    ui.with_layout(egui::Layout::bottom_up(Align::LEFT), |ui| {
                        if ui
                            .add_sized(
                                [ui.available_width(), 42.0],
                                egui::Button::new(
                                    RichText::new("⚙   Pengaturan").size(14.0).color(p.text_secondary),
                                )
                                .fill(Color32::TRANSPARENT)
                                .corner_radius(CornerRadius::same(12)),
                            )
                            .clicked()
                        {
                            self.subscreen = SubScreen::Settings;
                        }
                    });
                });
        }

        // Bottom Navigation + Floating MiniPlayer
        let has_current = self.current_song().is_some();
        if !is_wide || has_current {
            egui::TopBottomPanel::bottom("bottom_shell")
                .frame(
                    egui::Frame::new()
                        .fill(if is_wide { Color32::TRANSPARENT } else { alpha_blend(p.nav_bg, p.bg) })
                        .stroke(if is_wide {
                            Stroke::NONE
                        } else {
                            Stroke::new(0.75_f32, alpha_blend(p.border, p.surface))
                        })
                        .inner_margin(Margin {
                            left: 0,
                            right: 0,
                            top: 4,
                            bottom: if is_wide { 8 } else { self.safe_bottom_px as i8 },
                        }),
                )
                .show(ctx, |ui| {
                    if let Some(song) = self.current_song().cloned() {
                        let thumb = self.ensure_thumb(&song.thumbnail_url, Some(&song.id), ctx.clone());
                        let is_fav = self.is_favorite(&song.id);
                        ui.add_space(2.0);
                        ui.horizontal(|ui| {
                            ui.add_space(12.0);
                            ui.allocate_ui(Vec2::new((ui.available_width() - 12.0).max(100.0), 66.0), |ui| {
                                match widgets::render_mini_player(
                                    ui,
                                    &song,
                                    thumb.as_ref(),
                                    status.is_playing,
                                    status.is_loading,
                                    status.position_ms,
                                    status.duration_ms.max(song.duration_secs * 1000),
                                    status.error.as_deref(),
                                    is_fav,
                                    live_tint,
                                    &p,
                                ) {
                                    widgets::MiniPlayerAction::OpenFullPlayer => {
                                        self.subscreen = SubScreen::Player;
                                    }
                                    widgets::MiniPlayerAction::ToggleFav => {
                                        self.toggle_favorite(&song);
                                    }
                                    widgets::MiniPlayerAction::TogglePlayPause => {
                                        if status.error.is_some() {
                                            self.start_current_song(ctx.clone());
                                        } else {
                                            self.audio.toggle_pause();
                                        }
                                    }
                                    widgets::MiniPlayerAction::Next => {
                                        self.skip_to_next(ctx.clone());
                                    }
                                    widgets::MiniPlayerAction::None => {}
                                }
                            });
                        });
                        if !is_wide {
                            ui.add_space(4.0);
                        }
                    }

                    if !is_wide {
                        self.render_mobile_bottom_nav(ui, live_tint, &p);
                    }
                });
        }

        // Main Content Panel with dynamic top mood tint gradient
        egui::CentralPanel::default()
            .frame(
                egui::Frame::new()
                    .fill(p.bg)
                    .inner_margin(Margin {
                        left: 16,
                        right: 16,
                        top: self.safe_top_px as i8,
                        bottom: 4,
                    }),
            )
            .show(ctx, |ui| {
                // Soft top mood ambient wash identical to AmbientBackdrop in home_screen.dart
                let top_rect = egui::Rect::from_min_size(
                    ctx.screen_rect().min,
                    Vec2::new(ctx.screen_rect().width(), 190.0),
                );
                ui.painter().rect_filled(
                    top_rect,
                    0.0_f32,
                    with_alpha(live_tint, if p.is_light { 0.05 } else { 0.10 }),
                );

                // Notice Snackbar Banner
                if let Some((msg, _)) = self.notice.clone() {
                    egui::Frame::new()
                        .fill(p.surface_elevated)
                        .stroke(Stroke::new(0.8_f32, with_alpha(p.accent, 0.55)))
                        .corner_radius(CornerRadius::same(12))
                        .inner_margin(Margin::symmetric(12, 8))
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.add(
                                    egui::Label::new(
                                        RichText::new(&msg).size(12.5).color(p.text_primary),
                                    )
                                    .wrap(),
                                );
                                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                    if ui.small_button("Tutup").clicked() {
                                        self.notice = None;
                                    }
                                });
                            });
                        });
                    ui.add_space(6.0);
                }

                match self.subscreen {
                    SubScreen::PlaylistDetail {
                        is_favorites,
                        playlist_idx,
                    } => {
                        library_tab::render_playlist_detail(
                            self,
                            ui,
                            ctx,
                            &status,
                            &p,
                            is_favorites,
                            playlist_idx,
                        );
                    }
                    SubScreen::Artist { name_idx } => {
                        search_tab::render_artist_detail(self, ui, ctx, &status, &p, name_idx);
                    }
                    SubScreen::None => match self.tab {
                        AppTab::Home => home_tab::render(self, ui, ctx, &status, &p),
                        AppTab::Search => search_tab::render(self, ui, ctx, &status, &p),
                        AppTab::Collection => library_tab::render(self, ui, ctx, &p),
                        AppTab::Offline => offline_tab::render(self, ui, ctx, &status, &p),
                        AppTab::Tools => tools_tab::render(self, ui, ctx, &p),
                    },
                    SubScreen::Player | SubScreen::Settings => {}
                }
            });

        self.render_modals(ctx, &p);
    }
}

impl RustifyFullApp {
    fn render_mobile_bottom_nav(&mut self, ui: &mut egui::Ui, active_col: Color32, p: &RustifyPalette) {
        let items = [
            (AppTab::Home, "⌂", "Beranda"),
            (AppTab::Search, "🔍", "Cari"),
            (AppTab::Collection, "♫", "Koleksi"),
            (AppTab::Offline, "↓", "Offline"),
            (AppTab::Tools, "▦", "Tools"),
        ];
        ui.columns(5, |cols| {
            for (i, (tab, icon, label)) in items.iter().enumerate() {
                let selected = self.tab == *tab && self.subscreen == SubScreen::None;
                let col = &mut cols[i];
                col.vertical_centered(|ui| {
                    let pill_fill = if selected {
                        with_alpha(active_col, if p.is_light { 0.15 } else { 0.22 })
                    } else {
                        Color32::TRANSPARENT
                    };
                    let fg = if selected { p.text_primary } else { p.text_secondary };
                    let resp = ui.add_sized(
                        [ui.available_width() - 4.0, 44.0],
                        egui::Button::new(RichText::new(format!("{icon}\n{label}")).size(11.5).strong().color(fg))
                            .fill(pill_fill)
                            .stroke(Stroke::NONE)
                            .corner_radius(CornerRadius::same(14)),
                    );
                    if resp.clicked() {
                        self.subscreen = SubScreen::None;
                        self.tab = *tab;
                    }
                });
            }
        });
    }

    fn render_ambient_screensaver(
        &mut self,
        ctx: &egui::Context,
        song: &Song,
        live_tint: Color32,
    ) -> bool {
        let mut clicked = false;
        let thumb = self.ensure_thumb(&song.thumbnail_url, Some(&song.id), ctx.clone());
        let (_, _, _, hh, mm) = current_local_datetime_parts();
        egui::CentralPanel::default()
            .frame(egui::Frame::new().fill(Color32::from_rgb(5, 6, 9)))
            .show(ctx, |ui| {
                let full_rect = ui.available_rect_before_wrap();
                if ui.interact(full_rect, egui::Id::new("ambient_tap"), egui::Sense::click()).clicked() {
                    clicked = true;
                }
                ui.vertical_centered(|ui| {
                    ui.add_space(40.0);
                    ui.label(
                        RichText::new(format!("{hh:02}:{mm:02}"))
                            .size(56.0)
                            .strong()
                            .color(Color32::WHITE),
                    );
                    ui.add_space(20.0);
                    if let Some(tex) = thumb {
                        ui.add(
                            egui::Image::new(&tex)
                                .fit_to_exact_size(Vec2::splat(200.0))
                                .corner_radius(CornerRadius::same(24)),
                        );
                    }
                    ui.add_space(16.0);
                    ui.label(RichText::new(&song.title).size(20.0).strong().color(Color32::WHITE));
                    ui.label(RichText::new(&song.artist).size(14.0).color(live_tint));
                    ui.add_space(18.0);
                    ui.label(
                        RichText::new("Sentuh layar untuk kembali")
                            .size(12.0)
                            .color(Color32::from_gray(130)),
                    );
                });
            });
        if clicked {
            self.last_interaction = Instant::now();
            self.ambient_dismissed_until = Instant::now() + Duration::from_secs(5);
        }
        !clicked
    }

    fn render_modals(&mut self, ctx: &egui::Context, p: &RustifyPalette) {
        // 1. Song Quick Actions Menu (matching SongTile bottom sheet)
        if let Some(song) = self.song_menu_target.clone() {
            let mut close = false;
            egui::Window::new(format!("{} ", song.title))
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 40.0).clamp(240.0, 380.0))
                .show(ctx, |ui| {
                    ui.label(RichText::new(&song.artist).size(12.0).color(p.text_secondary));
                    ui.add_space(10.0);
                    for (lbl, act_id) in [
                        ("Putar Sekarang", 0),
                        ("Putar Berikutnya", 1),
                        ("Tambah ke Antrean", 2),
                        ("Tambah ke Playlist", 3),
                        (if self.is_favorite(&song.id) { "Hapus dari Favorit" } else { "Tambah ke Favorit" }, 4),
                        ("Unduh Offline", 5),
                        ("Ekspor ke MP3 (Music/Rustify)", 6),
                        ("Tutup", 99),
                    ] {
                        if ui
                            .add_sized(
                                [ui.available_width(), 38.0],
                                egui::Button::new(RichText::new(lbl).size(13.5).color(p.text_primary))
                                    .fill(p.surface)
                                    .corner_radius(CornerRadius::same(10)),
                            )
                            .clicked()
                        {
                            close = true;
                            match act_id {
                                0 => self.play_songs(vec![song.clone()], 0, ctx.clone()),
                                1 => self.add_to_queue(song.clone(), true),
                                2 => self.add_to_queue(song.clone(), false),
                                3 => self.add_playlist_target = Some(song.clone()),
                                4 => self.toggle_favorite(&song),
                                5 => self.start_download(song.clone(), ctx.clone()),
                                6 => self.export_mp3_songs(vec![song.clone()], String::new(), ctx.clone()),
                                _ => {}
                            }
                        }
                        ui.add_space(4.0);
                    }
                });
            if close {
                self.song_menu_target = None;
            }
        }

        // 2. Add Song to Playlist Dialog
        if let Some(song) = self.add_playlist_target.clone() {
            let playlists = self.ordered_playlists();
            let mut close = false;
            egui::Window::new("Tambah ke Playlist")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 40.0).clamp(240.0, 380.0))
                .show(ctx, |ui| {
                    ui.label(RichText::new(&song.title).size(13.0).strong().color(p.text_primary));
                    ui.add_space(8.0);
                    if playlists.is_empty() {
                        ui.label(
                            RichText::new("Belum ada playlist. Buat playlist dulu di tab Koleksi.")
                                .size(12.5)
                                .color(p.text_secondary),
                        );
                    } else {
                        for pl in playlists {
                            if ui
                                .add_sized(
                                    [ui.available_width(), 38.0],
                                    egui::Button::new(format!("{} ({} lagu)", pl.name, pl.song_ids.len()))
                                        .fill(p.surface)
                                        .corner_radius(CornerRadius::same(10)),
                                )
                                .clicked()
                            {
                                self.vault.upsert_song(song.clone());
                                if let Some(target_pl) = self.vault.playlists.get_mut(&pl.id) {
                                    if !target_pl.song_ids.contains(&song.id) {
                                        target_pl.song_ids.push(song.id.clone());
                                    }
                                    if target_pl.cover_url.is_none() && !song.thumbnail_url.is_empty() {
                                        target_pl.cover_url = Some(song.thumbnail_url.clone());
                                    }
                                }
                                self.storage.save_atomic(&self.vault);
                                self.set_notice(format!("Ditambahkan ke '{}'.", pl.name));
                                close = true;
                            }
                            ui.add_space(4.0);
                        }
                    }
                    ui.add_space(6.0);
                    if ui.button("Tutup").clicked() {
                        close = true;
                    }
                });
            if close {
                self.add_playlist_target = None;
            }
        }

        // 3. Create Playlist Dialog
        if self.show_create_playlist {
            let mut close = false;
            egui::Window::new("Buat Playlist Baru")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 40.0).clamp(240.0, 380.0))
                .show(ctx, |ui| {
                    ui.add(
                        egui::TextEdit::singleline(&mut self.create_playlist_buf)
                            .hint_text("Nama playlist baru...")
                            .desired_width(ui.available_width()),
                    );
                    ui.add_space(10.0);
                    ui.horizontal(|ui| {
                        if ui.button("Batal").clicked() {
                            close = true;
                        }
                        if ui
                            .add(egui::Button::new("Buat").fill(p.accent))
                            .clicked()
                            && !self.create_playlist_buf.trim().is_empty()
                        {
                            let now_ms = SystemTime::now()
                                .duration_since(UNIX_EPOCH)
                                .map(|d| d.as_millis() as i64)
                                .unwrap_or(0);
                            let id = format!("pl_{now_ms}");
                            let name = self.create_playlist_buf.trim().to_string();
                            self.vault.playlists.insert(
                                id.clone(),
                                LocalPlaylist {
                                    id,
                                    name: name.clone(),
                                    song_ids: Vec::new(),
                                    created_at_ms: now_ms,
                                    cover_url: None,
                                    source: "local".to_string(),
                                },
                            );
                            self.storage.save_atomic(&self.vault);
                            self.create_playlist_buf.clear();
                            self.set_notice(format!("Playlist '{name}' dibuat."));
                            close = true;
                        }
                    });
                });
            if close {
                self.show_create_playlist = false;
            }
        }

        // 4. Import YouTube Playlist Dialog
        if self.show_import_yt {
            let mut close = false;
            let mut start_imp: Option<String> = None;
            egui::Window::new("Impor Playlist YouTube")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 40.0).clamp(240.0, 380.0))
                .show(ctx, |ui| {
                    ui.add(
                        egui::TextEdit::singleline(&mut self.import_yt_buf)
                            .hint_text("Tempel link atau ID playlist YouTube...")
                            .desired_width(ui.available_width()),
                    );
                    ui.add_space(10.0);
                    ui.horizontal(|ui| {
                        if ui.button("Batal").clicked() {
                            close = true;
                        }
                        if self.importing_yt {
                            ui.spinner();
                        } else if ui.add(egui::Button::new("Impor").fill(p.accent)).clicked() {
                            start_imp = Some(self.import_yt_buf.clone());
                        }
                    });
                });
            if let Some(u) = start_imp {
                self.import_youtube_playlist(u, ctx.clone());
            }
            if close {
                self.show_import_yt = false;
            }
        }

        // 5. Paste JSON Backup Dialog
        if self.show_paste_json {
            let mut close = false;
            egui::Window::new("Tempel JSON Cadangan")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 36.0).clamp(250.0, 400.0))
                .show(ctx, |ui| {
                    ui.horizontal(|ui| {
                        if ui.small_button("Tempel dari Clipboard").clicked() {
                            if let Ok(clip) = jni_bridge::get_clipboard() {
                                self.paste_json_buf = clip;
                            }
                        }
                    });
                    ui.add_space(6.0);
                    ScrollArea::vertical().max_height(150.0).show(ui, |ui| {
                        ui.add(
                            egui::TextEdit::multiline(&mut self.paste_json_buf)
                                .hint_text("Tempel isi Rustify_Backup_Data.json...")
                                .desired_rows(5)
                                .desired_width(ui.available_width()),
                        );
                    });
                    ui.add_space(10.0);
                    ui.horizontal(|ui| {
                        if ui.button("Batal").clicked() {
                            close = true;
                        }
                        if ui.add(egui::Button::new("Pulihkan").fill(p.accent)).clicked() {
                            match self.storage.merge_backup_json(&mut self.vault, &self.paste_json_buf) {
                                Ok((pls, favs, songs)) => {
                                    self.settings = self.vault.parsed_settings();
                                    self.set_notice(format!(
                                        "Dipulihkan: {pls} playlist, {favs} favorit, {songs} lagu."
                                    ));
                                    close = true;
                                }
                                Err(e) => self.set_notice(e),
                            }
                        }
                    });
                });
            if close {
                self.show_paste_json = false;
            }
        }

        // 6. Manual Lyrics Search Dialog
        if self.show_manual_lyrics {
            let mut close = false;
            let mut run_q: Option<String> = None;
            egui::Window::new("Cari Lirik Manual")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 40.0).clamp(240.0, 380.0))
                .show(ctx, |ui| {
                    ui.add(
                        egui::TextEdit::singleline(&mut self.manual_lyrics_buf)
                            .hint_text("Judul lagu & artis...")
                            .desired_width(ui.available_width()),
                    );
                    ui.add_space(10.0);
                    ui.horizontal(|ui| {
                        if ui.button("Batal").clicked() {
                            close = true;
                        }
                        if ui.add(egui::Button::new("Cari").fill(p.accent)).clicked() {
                            run_q = Some(self.manual_lyrics_buf.clone());
                            close = true;
                        }
                    });
                });
            if let Some(q) = run_q {
                self.search_lyrics_manual(q, ctx.clone());
            }
            if close {
                self.show_manual_lyrics = false;
            }
        }

        // 7. Sleep Timer Sheet
        if self.show_sleep_modal {
            let mut close = false;
            egui::Window::new("Sleep Timer")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_BOTTOM, [0.0, -32.0])
                .max_width((ctx.screen_rect().width() - 32.0).clamp(260.0, 420.0))
                .show(ctx, |ui| {
                    for (lbl, mins) in [
                        ("Matikan Timer", None),
                        ("15 Menit", Some(15u64)),
                        ("30 Menit", Some(30)),
                        ("45 Menit", Some(45)),
                        ("60 Menit", Some(60)),
                    ] {
                        if ui
                            .add_sized(
                                [ui.available_width(), 38.0],
                                egui::Button::new(lbl).fill(p.surface).corner_radius(CornerRadius::same(10)),
                            )
                            .clicked()
                        {
                            self.sleep_deadline = mins.map(|m| Instant::now() + Duration::from_secs(m * 60));
                            self.set_notice(match mins {
                                None => "Sleep timer dimatikan".to_string(),
                                Some(m) => format!("Musik berhenti otomatis dalam {m} Menit"),
                            });
                            close = true;
                        }
                        ui.add_space(4.0);
                    }
                    if ui.button("Tutup").clicked() {
                        close = true;
                    }
                });
            if close {
                self.show_sleep_modal = false;
            }
        }

        // 8. Queue Sheet (with reorder, play next, remove)
        if self.show_queue_modal {
            let mut close = false;
            let mut skip_to: Option<usize> = None;
            let mut move_pair: Option<(usize, usize)> = None;
            let mut remove_idx: Option<usize> = None;
            egui::Window::new(format!("Antrean Putar ({} lagu)", self.queue.len()))
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_BOTTOM, [0.0, -24.0])
                .max_width((ctx.screen_rect().width() - 28.0).clamp(270.0, 460.0))
                .show(ctx, |ui| {
                    ScrollArea::vertical().max_height(320.0).show(ui, |ui| {
                        for (idx, item) in self.queue.iter().enumerate() {
                            let is_cur = idx == self.queue_index;
                            ui.horizontal(|ui| {
                                if ui
                                    .add_sized(
                                        [(ui.available_width() - 96.0).max(90.0), 40.0],
                                        egui::Button::new(
                                            RichText::new(format!("{}. {} — {}", idx + 1, item.title, item.artist))
                                                .size(12.5)
                                                .color(if is_cur { p.accent } else { p.text_primary }),
                                        )
                                        .fill(if is_cur { with_alpha(p.accent, 0.14) } else { p.surface })
                                        .corner_radius(CornerRadius::same(10)),
                                    )
                                    .clicked()
                                {
                                    skip_to = Some(idx);
                                    close = true;
                                }
                                if idx > 0 && ui.small_button("↑").clicked() {
                                    move_pair = Some((idx, idx - 1));
                                }
                                if idx + 1 < self.queue.len() && ui.small_button("↓").clicked() {
                                    move_pair = Some((idx, idx + 1));
                                }
                                if !is_cur && ui.small_button("✕").clicked() {
                                    remove_idx = Some(idx);
                                }
                            });
                            ui.add_space(4.0);
                        }
                    });
                    ui.add_space(6.0);
                    if ui.button("Tutup").clicked() {
                        close = true;
                    }
                });
            if let Some((a, b)) = move_pair {
                self.queue.swap(a, b);
                if self.queue_index == a {
                    self.queue_index = b;
                } else if self.queue_index == b {
                    self.queue_index = a;
                }
            }
            if let Some(ri) = remove_idx {
                if ri < self.queue.len() && ri != self.queue_index {
                    self.queue.remove(ri);
                    if ri < self.queue_index {
                        self.queue_index -= 1;
                    }
                }
            }
            if let Some(si) = skip_to {
                self.queue_index = si;
                self.start_current_song(ctx.clone());
            }
            if close {
                self.show_queue_modal = false;
            }
        }

        // 9. Error Detail Dialog
        if let Some(err) = self.show_error_detail.clone() {
            let mut close = false;
            egui::Window::new("Detail Error Pemutaran")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, [0.0, 0.0])
                .max_width((ctx.screen_rect().width() - 40.0).clamp(240.0, 380.0))
                .show(ctx, |ui| {
                    ScrollArea::vertical().max_height(180.0).show(ui, |ui| {
                        ui.label(RichText::new(&err).size(12.5).color(p.text_secondary));
                    });
                    ui.add_space(10.0);
                    ui.horizontal(|ui| {
                        if ui.button("Salin Log").clicked() {
                            let _ = jni_bridge::set_clipboard(&err);
                            self.set_notice("Log error disalin ke clipboard");
                            close = true;
                        }
                        if ui.add(egui::Button::new("Tutup").fill(p.accent)).clicked() {
                            close = true;
                        }
                    });
                });
            if close {
                self.show_error_detail = None;
            }
        }

        let _ = format_ms(0);
    }
}
