use crate::api::downloader::{self, DownloadProgress};
use crate::api::lyrics;
use crate::api::youtube::{self, SongItem};
use crate::audio_backend::AudioController;
use crate::frb_generated::StreamSink;
use crate::models::{
    format_ms, greeting_for_now, today_quote, AppTab, DohPreset, DownloadTaskState, ThemeAccent,
    Track,
};
use crate::storage::{AppStorage, LibraryState};
use eframe::egui::{
    self, Align, Color32, ColorImage, CornerRadius, FontData, FontDefinitions, FontFamily,
    FontId, Frame, Margin, RichText, ScrollArea, Sense, Stroke, TextureHandle, TextureOptions,
    Vec2,
};
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use tokio::runtime::Runtime;
use tokio::sync::mpsc::{self, UnboundedReceiver, UnboundedSender};

const FONT_REGULAR: &[u8] = include_bytes!("../../assets/fonts/GoogleSans-Regular.ttf");
const FONT_MEDIUM: &[u8] = include_bytes!("../../assets/fonts/GoogleSans-Medium.ttf");
const FONT_BOLD: &[u8] = include_bytes!("../../assets/fonts/GoogleSans-Bold.ttf");
const LOGO_PNG: &[u8] = include_bytes!("../../assets/images/logo_rustify.png");

const GENRES: &[&str] = &[
    "Top Hits Indonesia",
    "Pop Global Hits",
    "Indie Indonesia",
    "Lo-Fi Chill Beats",
    "Rock Alternatif",
    "K-Pop Hits",
    "Akustik Santai",
];

const TRENDING_QUERIES: &[&str] = &[
    "Alamak Rizky Febian",
    "About You The 1975",
    "Bernadya Satu Bulan",
    "Hindia Evaluasi",
    "Tulus Hati Hati di Jalan",
    "Lofi Study Beats",
];

pub enum UiEvent {
    DiscoverLoaded {
        genre: String,
        res: Result<Vec<Track>, String>,
    },
    SearchLoaded {
        res: Result<Vec<Track>, String>,
    },
    StreamResolved {
        track: Track,
        generation: u64,
        res: Result<String, String>,
    },
    LyricsLoaded {
        video_id: String,
        res: Result<(String, String), String>,
    },
    DownloadUpdate(DownloadProgress),
    ThumbLoaded {
        url: String,
        image: ColorImage,
    },
    StatusNotice(String),
}

fn song_item_to_track(item: SongItem, storage: &AppStorage) -> Track {
    let mins = item.duration_secs / 60;
    let secs = item.duration_secs % 60;
    Track {
        local_path: storage.offline_path_for(&item.id),
        id: item.id,
        title: item.title,
        artist: item.artist,
        duration: if item.duration_secs > 0 {
            format!("{mins}:{secs:02}")
        } else {
            "--:--".to_string()
        },
        duration_secs: item.duration_secs as i64,
        thumbnail: item.thumbnail_url,
    }
}

pub struct RustifyFullApp {
    rt: Arc<Runtime>,
    storage: Arc<AppStorage>,
    audio: Arc<AudioController>,
    lib: LibraryState,

    ev_tx: UnboundedSender<UiEvent>,
    ev_rx: UnboundedReceiver<UiEvent>,

    tab: AppTab,
    offline_filter: usize, // 0 = Unduhan, 1 = Favorit, 2 = Baru Diputar
    expanded_player: bool,
    show_lyrics_panel: bool,

    selected_genre: String,
    discover_loading: bool,
    discover_error: Option<String>,
    discover_tracks: Vec<Track>,

    search_query: String,
    search_loading: bool,
    search_error: Option<String>,
    search_results: Vec<Track>,

    queue: Vec<Track>,
    queue_index: usize,
    play_gen: u64,
    last_auto_next_gen: u64,
    repeat_one: bool,
    volume: f32,
    dragging_seek: Option<f32>,

    lyrics_loading: bool,
    lyrics_track_id: Option<String>,
    lyrics_text: Option<String>,
    lyrics_source: String,

    downloads: HashMap<String, DownloadTaskState>,
    thumbs: HashMap<String, TextureHandle>,
    thumbs_loading: HashSet<String>,
    logo_tex: Option<TextureHandle>,
    notice: Option<String>,

    fonts_configured: bool,
    safe_top_px: f32,
    safe_bottom_px: f32,
}

impl RustifyFullApp {
    pub fn new(
        cc: &eframe::CreationContext<'_>,
        rt: Arc<Runtime>,
        storage: Arc<AppStorage>,
        audio: Arc<AudioController>,
    ) -> Self {
        let lib = storage.load();
        let (ev_tx, ev_rx) = mpsc::unbounded_channel();

        // Apply saved DNS-over-HTTPS preference early.
        let doh_key = lib.doh.rust_key().to_string();
        rt.spawn(async move {
            let _ = youtube::set_network_config(doh_key, true).await;
        });

        let mut app = Self {
            rt,
            storage,
            audio,
            lib,
            ev_tx,
            ev_rx,
            tab: AppTab::Home,
            offline_filter: 0,
            expanded_player: false,
            show_lyrics_panel: false,
            selected_genre: GENRES[0].to_string(),
            discover_loading: true,
            discover_error: None,
            discover_tracks: Vec::new(),
            search_query: String::new(),
            search_loading: false,
            search_error: None,
            search_results: Vec::new(),
            queue: Vec::new(),
            queue_index: 0,
            play_gen: 0,
            last_auto_next_gen: 0,
            repeat_one: false,
            volume: 1.0,
            dragging_seek: None,
            lyrics_loading: false,
            lyrics_track_id: None,
            lyrics_text: None,
            lyrics_source: String::new(),
            downloads: HashMap::new(),
            thumbs: HashMap::new(),
            thumbs_loading: HashSet::new(),
            logo_tex: None,
            notice: None,
            fonts_configured: false,
            safe_top_px: if cfg!(target_os = "android") { 38.0 } else { 8.0 },
            safe_bottom_px: if cfg!(target_os = "android") { 18.0 } else { 6.0 },
        };

        app.configure_fonts_and_logo(&cc.egui_ctx);
        app.load_discover(GENRES[0].to_string(), cc.egui_ctx.clone());
        app
    }

    fn configure_fonts_and_logo(&mut self, ctx: &egui::Context) {
        if !self.fonts_configured {
            let mut fonts = FontDefinitions::default();
            fonts.font_data.insert(
                "google_regular".to_owned(),
                FontData::from_static(FONT_REGULAR).into(),
            );
            fonts.font_data.insert(
                "google_medium".to_owned(),
                FontData::from_static(FONT_MEDIUM).into(),
            );
            fonts.font_data.insert(
                "google_bold".to_owned(),
                FontData::from_static(FONT_BOLD).into(),
            );
            if let Some(prop) = fonts.families.get_mut(&FontFamily::Proportional) {
                prop.insert(0, "google_regular".to_owned());
                prop.insert(1, "google_medium".to_owned());
                prop.insert(2, "google_bold".to_owned());
            }
            ctx.set_fonts(fonts);
            self.fonts_configured = true;
        }

        if self.logo_tex.is_none() {
            if let Ok(img) = image::load_from_memory(LOGO_PNG) {
                let rgba = img.to_rgba8();
                let size = [rgba.width() as usize, rgba.height() as usize];
                let color_img = ColorImage::from_rgba_unmultiplied(size, rgba.as_raw());
                self.logo_tex = Some(ctx.load_texture(
                    "rustify_logo",
                    color_img,
                    TextureOptions::LINEAR,
                ));
            }
        }
    }

    fn accent_color(&self) -> Color32 {
        let [r, g, b] = self.lib.accent.rgb();
        Color32::from_rgb(r, g, b)
    }

    fn apply_theme(&self, ctx: &egui::Context) {
        let mut visuals = egui::Visuals::dark();
        let bg = Color32::from_rgb(10, 11, 15);
        let surface = Color32::from_rgb(18, 20, 27);
        let raised = Color32::from_rgb(26, 29, 39);
        let accent = self.accent_color();

        visuals.panel_fill = bg;
        visuals.window_fill = surface;
        visuals.faint_bg_color = surface;
        visuals.extreme_bg_color = Color32::from_rgb(14, 16, 22);
        visuals.widgets.noninteractive.bg_fill = surface;
        visuals.widgets.noninteractive.bg_stroke = Stroke::new(1.0, Color32::from_rgb(35, 39, 52));
        visuals.widgets.inactive.bg_fill = raised;
        visuals.widgets.inactive.bg_stroke = Stroke::new(1.0, Color32::from_rgb(44, 49, 64));
        visuals.widgets.hovered.bg_fill = Color32::from_rgb(35, 40, 54);
        visuals.widgets.active.bg_fill = accent;
        visuals.selection.bg_fill = accent;
        visuals.selection.stroke = Stroke::new(1.0, Color32::WHITE);
        ctx.set_visuals(visuals);
    }

    fn current_track(&self) -> Option<&Track> {
        self.queue.get(self.queue_index)
    }

    fn load_discover(&mut self, genre: String, ctx: egui::Context) {
        self.selected_genre = genre.clone();
        self.discover_loading = true;
        self.discover_error = None;
        let tx = self.ev_tx.clone();
        let storage = self.storage.clone();
        self.rt.spawn(async move {
            let res = match youtube::search_music(genre.clone()).await {
                Ok(mut items) => {
                    if items.is_empty() {
                        if let Ok(fb) = youtube::search_music("Top Hits Indonesia".to_string()).await
                        {
                            items = fb;
                        }
                    }
                    let warm_ids: Vec<String> = items.iter().take(5).map(|i| i.id.clone()).collect();
                    if !warm_ids.is_empty() {
                        tokio::spawn(async move {
                            let _ = youtube::warm_audio_streams(warm_ids).await;
                        });
                    }
                    Ok(items
                        .into_iter()
                        .map(|it| song_item_to_track(it, &storage))
                        .collect())
                }
                Err(e) => Err(e.to_string()),
            };
            let _ = tx.send(UiEvent::DiscoverLoaded { genre, res });
            ctx.request_repaint();
        });
    }

    fn run_search(&mut self, query: String, ctx: egui::Context) {
        let q = query.trim().to_string();
        if q.is_empty() {
            return;
        }
        self.search_query = q.clone();
        self.search_loading = true;
        self.search_error = None;
        let tx = self.ev_tx.clone();
        let storage = self.storage.clone();
        self.rt.spawn(async move {
            let res = youtube::search_music(q)
                .await
                .map(|items| {
                    items
                        .into_iter()
                        .map(|it| song_item_to_track(it, &storage))
                        .collect()
                })
                .map_err(|e| e.to_string());
            let _ = tx.send(UiEvent::SearchLoaded { res });
            ctx.request_repaint();
        });
    }

    fn play_from_list(&mut self, list: &[Track], idx: usize, ctx: egui::Context) {
        if list.is_empty() || idx >= list.len() {
            return;
        }
        self.queue = list.to_vec();
        self.queue_index = idx;
        self.start_current_track(ctx);
    }

    fn start_current_track(&mut self, ctx: egui::Context) {
        let Some(track) = self.current_track().cloned() else {
            return;
        };
        self.play_gen += 1;
        let generation = self.play_gen;
        self.dragging_seek = None;
        self.lyrics_track_id = Some(track.id.clone());
        self.lyrics_text = None;
        self.lyrics_source.clear();

        // Update recent plays
        self.lib.recent.retain(|t| t.id != track.id);
        self.lib.recent.insert(0, track.clone());
        if self.lib.recent.len() > 30 {
            self.lib.recent.truncate(30);
        }
        self.storage.save(&self.lib);

        // Warm next track in background
        if let Some(next_t) = self.queue.get(self.queue_index + 1) {
            let nid = next_t.id.clone();
            self.rt.spawn(async move {
                let _ = youtube::warm_audio_streams(vec![nid]).await;
            });
        }

        // Fetch lyrics if lyrics panel is open
        if self.show_lyrics_panel {
            self.request_lyrics(&track, ctx.clone());
        }

        // Offline local path plays directly with 0 network latency
        if let Some(local) = track
            .local_path
            .as_ref()
            .filter(|p| std::path::Path::new(p).exists())
        {
            self.audio.play_url(local.clone(), generation);
            ctx.request_repaint();
            return;
        }
        if let Some(found) = self.storage.offline_path_for(&track.id) {
            self.audio.play_url(found, generation);
            ctx.request_repaint();
            return;
        }

        // Mark loading immediately while Rust proxy resolves
        if let Ok(mut st) = self.audio.status.lock() {
            st.is_loading = true;
            st.is_playing = false;
            st.active_gen = generation;
            st.position_ms = 0;
            st.duration_ms = track.duration_secs * 1000;
            st.error = None;
        }

        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let res = if let Some(cached) = youtube::get_cached_audio_stream(track.id.clone()).await
            {
                Ok(cached.url)
            } else {
                youtube::get_audio_stream(track.id.clone())
                    .await
                    .map(|info| info.url)
                    .map_err(|e| e.to_string())
            };
            let _ = tx.send(UiEvent::StreamResolved {
                track,
                generation,
                res,
            });
            ctx.request_repaint();
        });
    }

    fn request_lyrics(&mut self, track: &Track, ctx: egui::Context) {
        self.lyrics_loading = true;
        self.lyrics_track_id = Some(track.id.clone());
        let tid = track.id.clone();
        let title = track.title.clone();
        let artist = track.artist.clone();
        let dur = track.duration_secs.max(0) as u32;
        let tx = self.ev_tx.clone();
        self.rt.spawn(async move {
            let res = lyrics::fetch_lyrics(tid.clone(), title, artist, dur)
                .await
                .map(|d| {
                    let body = d
                        .synced_lyrics
                        .or(d.plain_lyrics)
                        .unwrap_or_else(|| "Lirik belum tersedia untuk lagu ini.".to_string());
                    (body, d.source)
                })
                .map_err(|e| e.to_string());
            let _ = tx.send(UiEvent::LyricsLoaded { video_id: tid, res });
            ctx.request_repaint();
        });
    }

    fn start_download(&mut self, track: Track, ctx: egui::Context) {
        if self.storage.offline_path_for(&track.id).is_some() {
            self.notice = Some(format!("'{}' sudah tersimpan offline.", track.title));
            return;
        }
        self.downloads.insert(
            track.id.clone(),
            DownloadTaskState {
                video_id: track.id.clone(),
                progress: 0.01,
                is_done: false,
                error: None,
            },
        );
        let save_dir = self.storage.offline_dir.to_string_lossy().to_string();
        let tx = self.ev_tx.clone();
        let ctx_dl = ctx.clone();
        self.rt.spawn(async move {
            let (dl_tx, mut dl_rx) = mpsc::unbounded_channel::<DownloadProgress>();
            let tx_fwd = tx.clone();
            let ctx_fwd = ctx_dl.clone();
            tokio::spawn(async move {
                while let Some(prog) = dl_rx.recv().await {
                    let _ = tx_fwd.send(UiEvent::DownloadUpdate(prog));
                    ctx_fwd.request_repaint();
                }
            });
            let sink = StreamSink::new(dl_tx);
            let _ = downloader::download_audio(track.id.clone(), save_dir, sink).await;
        });
    }

    fn toggle_favorite(&mut self, id: &str) {
        if let Some(pos) = self.lib.favorite_ids.iter().position(|x| x == id) {
            self.lib.favorite_ids.remove(pos);
        } else {
            self.lib.favorite_ids.push(id.to_string());
        }
        self.storage.save(&self.lib);
    }

    fn is_favorite(&self, id: &str) -> bool {
        self.lib.favorite_ids.iter().any(|x| x == id)
    }

    fn ensure_thumb(&mut self, url: &str, ctx: &egui::Context) -> Option<TextureHandle> {
        if url.is_empty() {
            return self.logo_tex.clone();
        }
        if let Some(tex) = self.thumbs.get(url) {
            return Some(tex.clone());
        }
        if !self.thumbs_loading.contains(url) && self.thumbs_loading.len() < 24 {
            self.thumbs_loading.insert(url.to_string());
            let u = url.to_string();
            let tx = self.ev_tx.clone();
            let ctx_bg = ctx.clone();
            self.rt.spawn(async move {
                let client = reqwest::Client::builder()
                    .timeout(std::time::Duration::from_secs(6))
                    .build();
                if let Ok(c) = client {
                    if let Ok(resp) = c.get(&u).send().await {
                        if let Ok(bytes) = resp.bytes().await {
                            if let Ok(img) = image::load_from_memory(&bytes) {
                                let thumb = img.thumbnail(140, 140).to_rgba8();
                                let size = [thumb.width() as usize, thumb.height() as usize];
                                let ci = ColorImage::from_rgba_unmultiplied(size, thumb.as_raw());
                                let _ = tx.send(UiEvent::ThumbLoaded { url: u, image: ci });
                                ctx_bg.request_repaint();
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
                            Ok(tracks) => {
                                self.discover_tracks = tracks;
                                self.discover_error = None;
                            }
                            Err(e) => self.discover_error = Some(e),
                        }
                    }
                }
                UiEvent::SearchLoaded { res } => {
                    self.search_loading = false;
                    match res {
                        Ok(tracks) => {
                            self.search_results = tracks;
                            self.search_error = None;
                        }
                        Err(e) => self.search_error = Some(e),
                    }
                }
                UiEvent::StreamResolved {
                    track,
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
                                st.error = Some(format!("Gagal memuat '{}': {e}", track.title));
                            }
                            self.notice = Some(format!("Gagal memutar '{}': {e}", track.title));
                        }
                    }
                }
                UiEvent::LyricsLoaded { video_id, res } => {
                    if self.lyrics_track_id.as_deref() == Some(video_id.as_str()) {
                        self.lyrics_loading = false;
                        match res {
                            Ok((text, src)) => {
                                self.lyrics_text = Some(text);
                                self.lyrics_source = src;
                            }
                            Err(e) => {
                                self.lyrics_text = Some(format!("Gagal memuat lirik: {e}"));
                            }
                        }
                    }
                }
                UiEvent::DownloadUpdate(prog) => {
                    let vid = prog.video_id.clone();
                    if prog.is_done {
                        if let Some(fp) = prog.file_path.clone() {
                            if let Some(mut t) = self
                                .discover_tracks
                                .iter()
                                .chain(self.search_results.iter())
                                .chain(self.queue.iter())
                                .find(|x| x.id == vid)
                                .cloned()
                            {
                                t.local_path = Some(fp.clone());
                                self.lib.downloaded.retain(|d| d.id != vid);
                                self.lib.downloaded.insert(0, t);
                                self.storage.save(&self.lib);
                            }
                            for list in [
                                &mut self.discover_tracks,
                                &mut self.search_results,
                                &mut self.queue,
                            ] {
                                for item in list.iter_mut() {
                                    if item.id == vid {
                                        item.local_path = Some(fp.clone());
                                    }
                                }
                            }
                            self.notice = Some("Lagu berhasil disimpan offline.".to_string());
                        }
                    }
                    self.downloads.insert(
                        vid,
                        DownloadTaskState {
                            video_id: prog.video_id,
                            progress: prog.progress as f32,
                            is_done: prog.is_done,
                            error: prog.error,
                        },
                    );
                }
                UiEvent::ThumbLoaded { url, image } => {
                    self.thumbs_loading.remove(&url);
                    if self.thumbs.len() > 80 {
                        self.thumbs.clear();
                    }
                    let tex = ctx.load_texture(&url, image, TextureOptions::LINEAR);
                    self.thumbs.insert(url, tex);
                }
                UiEvent::StatusNotice(msg) => {
                    self.notice = Some(msg);
                }
            }
        }
    }
}

impl eframe::App for RustifyFullApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.apply_theme(ctx);
        self.drain_events(ctx);

        let status = self.audio.snapshot();
        if status.completed_gen == self.play_gen
            && status.completed_gen > 0
            && self.last_auto_next_gen < status.completed_gen
        {
            self.last_auto_next_gen = status.completed_gen;
            if self.repeat_one {
                self.start_current_track(ctx.clone());
            } else if self.queue_index + 1 < self.queue.len() {
                self.queue_index += 1;
                self.start_current_track(ctx.clone());
            }
        }

        if status.is_playing || status.is_loading {
            ctx.request_repaint_after(std::time::Duration::from_millis(350));
        }

        let accent = self.accent_color();
        let has_current = self.current_track().is_some();

        // Bottom Navigation + Mini Player
        egui::TopBottomPanel::bottom("bottom_chrome")
            .frame(
                Frame::new()
                    .fill(Color32::from_rgb(13, 15, 21))
                    .stroke(Stroke::new(0.75_f32, Color32::from_rgb(35, 39, 52)))
                    .inner_margin(Margin {
                        left: 12,
                        right: 12,
                        top: 8,
                        bottom: self.safe_bottom_px as i8,
                    }),
            )
            .show(ctx, |ui| {
                if has_current && !self.expanded_player {
                    self.render_mini_player(ui, ctx, &status, accent);
                    ui.add_space(6.0);
                }
                self.render_tab_bar(ui, accent);
            });

        egui::CentralPanel::default()
            .frame(
                Frame::new()
                    .fill(Color32::from_rgb(10, 11, 15))
                    .inner_margin(Margin {
                        left: 14,
                        right: 14,
                        top: self.safe_top_px as i8,
                        bottom: 8,
                    }),
            )
            .show(ctx, |ui| {
                if let Some(msg) = self.notice.clone() {
                    Frame::new()
                        .fill(Color32::from_rgb(24, 28, 38))
                        .stroke(Stroke::new(0.75_f32, accent.gamma_multiply(0.6)))
                        .corner_radius(CornerRadius::same(10))
                        .inner_margin(Margin::symmetric(12, 8))
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    RichText::new(&msg)
                                        .size(12.5)
                                        .color(Color32::from_rgb(228, 232, 240)),
                                );
                                ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                    if ui.small_button("Tutup").clicked() {
                                        self.notice = None;
                                    }
                                });
                            });
                        });
                    ui.add_space(8.0);
                }

                if self.expanded_player {
                    self.render_full_player(ui, ctx, &status, accent);
                    return;
                }

                match self.tab {
                    AppTab::Home => self.render_home_tab(ui, ctx, accent),
                    AppTab::Search => self.render_search_tab(ui, ctx, accent),
                    AppTab::Offline => self.render_offline_tab(ui, ctx, accent),
                    AppTab::Settings => self.render_settings_tab(ui, ctx, accent),
                }
            });
    }
}

impl RustifyFullApp {
    fn render_tab_bar(&mut self, ui: &mut egui::Ui, accent: Color32) {
        let tabs = [
            (AppTab::Home, "Beranda"),
            (AppTab::Search, "Cari"),
            (AppTab::Offline, "Offline"),
            (AppTab::Settings, "Setelan"),
        ];
        ui.columns(4, |cols| {
            for (i, (tab, label)) in tabs.iter().enumerate() {
                let selected = self.tab == *tab && !self.expanded_player;
                let col = &mut cols[i];
                col.vertical_centered(|ui| {
                    let resp = ui.add_sized(
                        [ui.available_width(), 38.0],
                        egui::Button::new(
                            RichText::new(*label)
                                .size(13.0)
                                .strong()
                                .color(if selected {
                                    Color32::WHITE
                                } else {
                                    Color32::from_rgb(138, 146, 166)
                                }),
                        )
                        .fill(if selected {
                            accent.gamma_multiply(0.24)
                        } else {
                            Color32::TRANSPARENT
                        })
                        .stroke(if selected {
                            Stroke::new(0.75_f32, accent.gamma_multiply(0.7))
                        } else {
                            Stroke::NONE
                        })
                        .corner_radius(CornerRadius::same(10)),
                    );
                    if resp.clicked() {
                        self.expanded_player = false;
                        self.tab = *tab;
                    }
                });
            }
        });
    }

    fn render_mini_player(
        &mut self,
        ui: &mut egui::Ui,
        ctx: &egui::Context,
        status: &crate::audio_backend::AudioStatus,
        accent: Color32,
    ) {
        let Some(track) = self.current_track().cloned() else {
            return;
        };
        let thumb = self.ensure_thumb(&track.thumbnail, ctx);
        Frame::new()
            .fill(Color32::from_rgb(20, 23, 31))
            .stroke(Stroke::new(0.75_f32, Color32::from_rgb(42, 47, 62)))
            .corner_radius(CornerRadius::same(12))
            .inner_margin(Margin::symmetric(10, 8))
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    if let Some(tex) = thumb {
                        ui.add(
                            egui::Image::new(&tex)
                                .fit_to_exact_size(Vec2::splat(40.0))
                                .corner_radius(CornerRadius::same(8)),
                        );
                    }
                    let info_resp = ui
                        .allocate_ui_with_layout(
                            Vec2::new((ui.available_width() - 96.0).max(80.0), 40.0),
                            egui::Layout::top_down(Align::LEFT),
                            |ui| {
                                ui.add(
                                    egui::Label::new(
                                        RichText::new(&track.title)
                                            .size(13.5)
                                            .strong()
                                            .color(Color32::WHITE),
                                    )
                                    .truncate(),
                                );
                                let sub = if status.is_loading {
                                    "Memuat stream...".to_string()
                                } else {
                                    track.artist.clone()
                                };
                                ui.add(
                                    egui::Label::new(
                                        RichText::new(sub)
                                            .size(11.5)
                                            .color(Color32::from_rgb(156, 163, 180)),
                                    )
                                    .truncate(),
                                );
                            },
                        )
                        .response
                        .interact(Sense::click());
                    if info_resp.clicked() {
                        self.expanded_player = true;
                    }

                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        if ui
                            .add_sized(
                                [36.0, 36.0],
                                egui::Button::new(RichText::new(">>").size(12.5).strong())
                                    .fill(Color32::from_rgb(30, 34, 46))
                                    .corner_radius(CornerRadius::same(18)),
                            )
                            .clicked()
                            && self.queue_index + 1 < self.queue.len()
                        {
                            self.queue_index += 1;
                            self.start_current_track(ctx.clone());
                        }
                        let play_lbl = if status.is_loading {
                            "..."
                        } else if status.is_playing {
                            "||"
                        } else {
                            ">"
                        };
                        if ui
                            .add_sized(
                                [40.0, 36.0],
                                egui::Button::new(
                                    RichText::new(play_lbl)
                                        .size(13.0)
                                        .strong()
                                        .color(Color32::WHITE),
                                )
                                .fill(accent)
                                .corner_radius(CornerRadius::same(18)),
                            )
                            .clicked()
                            && !status.is_loading
                        {
                            self.audio.toggle_pause();
                        }
                    });
                });

                if status.duration_ms > 0 {
                    let frac =
                        (status.position_ms as f32 / status.duration_ms as f32).clamp(0.0, 1.0);
                    let (rect, _) = ui.allocate_exact_size(
                        Vec2::new(ui.available_width(), 3.0),
                        Sense::hover(),
                    );
                    ui.painter().rect_filled(
                        rect,
                        CornerRadius::same(2),
                        Color32::from_rgb(38, 43, 56),
                    );
                    let mut filled = rect;
                    filled.set_width(rect.width() * frac);
                    ui.painter().rect_filled(filled, CornerRadius::same(2), accent);
                }
            });
    }

    fn render_home_tab(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, accent: Color32) {
        // Editorial greeting + quote
        ui.horizontal(|ui| {
            ui.vertical(|ui| {
                ui.label(
                    RichText::new(greeting_for_now())
                        .size(25.0)
                        .strong()
                        .color(Color32::WHITE),
                );
            });
            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                Frame::new()
                    .fill(accent.gamma_multiply(0.18))
                    .stroke(Stroke::new(0.75_f32, accent.gamma_multiply(0.55)))
                    .corner_radius(CornerRadius::same(99))
                    .inner_margin(Margin::symmetric(10, 4))
                    .show(ui, |ui| {
                        ui.label(
                            RichText::new("FULL RUST")
                                .size(10.5)
                                .strong()
                                .color(Color32::WHITE),
                        );
                    });
            });
        });
        ui.add_space(6.0);

        let (q_text, q_author) = today_quote();
        Frame::new()
            .fill(Color32::TRANSPARENT)
            .inner_margin(Margin {
                left: 10,
                right: 4,
                top: 2,
                bottom: 2,
            })
            .show(ui, |ui| {
                let rect = ui.available_rect_before_wrap();
                ui.painter().line_segment(
                    [rect.left_top(), egui::pos2(rect.left(), rect.top() + 30.0)],
                    Stroke::new(2.0_f32, accent),
                );
                ui.label(
                    RichText::new(format!("“{q_text}” — {q_author}"))
                        .size(12.5)
                        .italics()
                        .color(Color32::from_rgb(165, 173, 192)),
                );
            });

        ui.add_space(10.0);

        // Genre pills
        let mut next_genre: Option<String> = None;
        ScrollArea::horizontal()
            .id_salt("genre_scroll")
            .show(ui, |ui| {
                ui.horizontal(|ui| {
                    for g in GENRES {
                        let active = self.selected_genre == *g;
                        let resp = ui.add(
                            egui::Button::new(
                                RichText::new(*g)
                                    .size(12.5)
                                    .strong()
                                    .color(if active {
                                        Color32::from_rgb(14, 16, 22)
                                    } else {
                                        Color32::from_rgb(208, 214, 226)
                                    }),
                            )
                            .fill(if active {
                                Color32::WHITE
                            } else {
                                Color32::from_rgb(20, 23, 31)
                            })
                            .stroke(Stroke::new(0.75_f32, Color32::from_rgb(42, 47, 62)))
                            .corner_radius(CornerRadius::same(99))
                            .min_size(Vec2::new(0.0, 34.0)),
                        );
                        if resp.clicked() && !active {
                            next_genre = Some((*g).to_string());
                        }
                    }
                });
            });
        if let Some(g) = next_genre {
            self.load_discover(g, ctx.clone());
        }

        ui.add_space(10.0);

        if self.discover_loading {
            ui.centered_and_justified(|ui| {
                ui.horizontal(|ui| {
                    ui.spinner();
                    ui.label(
                        RichText::new("Memuat daftar lagu...")
                            .size(13.5)
                            .color(Color32::from_rgb(160, 168, 186)),
                    );
                });
            });
            return;
        }

        if let Some(err) = self.discover_error.clone() {
            ui.vertical_centered(|ui| {
                ui.add_space(24.0);
                ui.label(
                    RichText::new(format!("Gagal memuat: {err}"))
                        .size(13.0)
                        .color(Color32::from_rgb(248, 113, 113)),
                );
                ui.add_space(8.0);
                if ui.button("Coba lagi").clicked() {
                    let g = self.selected_genre.clone();
                    self.load_discover(g, ctx.clone());
                }
            });
            return;
        }

        let tracks = self.discover_tracks.clone();
        self.render_track_list(ui, ctx, &tracks, "discover_list", accent, false);
    }

    fn render_search_tab(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, accent: Color32) {
        ui.label(
            RichText::new("Cari Musik")
                .size(22.0)
                .strong()
                .color(Color32::WHITE),
        );
        ui.add_space(8.0);

        let mut trigger_search = false;
        ui.horizontal(|ui| {
            let te = ui.add_sized(
                [(ui.available_width() - 82.0).max(120.0), 42.0],
                egui::TextEdit::singleline(&mut self.search_query)
                    .hint_text("Judul lagu atau artis...")
                    .font(FontId::proportional(14.5)),
            );
            if te.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter)) {
                trigger_search = true;
            }
            if ui
                .add_sized(
                    [74.0, 42.0],
                    egui::Button::new(RichText::new("Cari").size(13.5).strong().color(Color32::WHITE))
                        .fill(accent)
                        .corner_radius(CornerRadius::same(10)),
                )
                .clicked()
            {
                trigger_search = true;
            }
        });
        if trigger_search {
            let q = self.search_query.clone();
            self.run_search(q, ctx.clone());
        }

        ui.add_space(10.0);

        if self.search_loading {
            ui.centered_and_justified(|ui| {
                ui.spinner();
            });
            return;
        }

        if let Some(err) = self.search_error.clone() {
            ui.label(
                RichText::new(format!("Error: {err}"))
                    .size(13.0)
                    .color(Color32::from_rgb(248, 113, 113)),
            );
            return;
        }

        if self.search_results.is_empty() {
            ui.label(
                RichText::new("Pencarian Populer")
                    .size(13.5)
                    .strong()
                    .color(Color32::from_rgb(168, 176, 194)),
            );
            ui.add_space(8.0);
            let mut pick: Option<String> = None;
            ui.horizontal_wrapped(|ui| {
                for t in TRENDING_QUERIES {
                    if ui
                        .add(
                            egui::Button::new(RichText::new(*t).size(12.5))
                                .fill(Color32::from_rgb(22, 25, 34))
                                .stroke(Stroke::new(0.75_f32, Color32::from_rgb(44, 49, 64)))
                                .corner_radius(CornerRadius::same(99))
                                .min_size(Vec2::new(0.0, 34.0)),
                        )
                        .clicked()
                    {
                        pick = Some((*t).to_string());
                    }
                }
            });
            if let Some(q) = pick {
                self.run_search(q, ctx.clone());
            }
            return;
        }

        let results = self.search_results.clone();
        self.render_track_list(ui, ctx, &results, "search_list", accent, false);
    }

    fn render_offline_tab(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, accent: Color32) {
        ui.label(
            RichText::new("Koleksi & Offline")
                .size(22.0)
                .strong()
                .color(Color32::WHITE),
        );
        ui.add_space(8.0);

        ui.horizontal(|ui| {
            for (idx, lbl) in [(0, "Unduhan"), (1, "Favorit"), (2, "Baru Diputar")] {
                let active = self.offline_filter == idx;
                if ui
                    .add(
                        egui::Button::new(
                            RichText::new(lbl)
                                .size(12.5)
                                .strong()
                                .color(if active {
                                    Color32::from_rgb(14, 16, 22)
                                } else {
                                    Color32::from_rgb(208, 214, 226)
                                }),
                        )
                        .fill(if active {
                            Color32::WHITE
                        } else {
                            Color32::from_rgb(20, 23, 31)
                        })
                        .corner_radius(CornerRadius::same(99))
                        .min_size(Vec2::new(0.0, 32.0)),
                    )
                    .clicked()
                {
                    self.offline_filter = idx;
                }
            }
        });
        ui.add_space(10.0);

        let tracks: Vec<Track> = match self.offline_filter {
            0 => self.lib.downloaded.clone(),
            1 => {
                let mut pool: Vec<Track> = self
                    .lib
                    .downloaded
                    .iter()
                    .chain(self.lib.recent.iter())
                    .chain(self.discover_tracks.iter())
                    .filter(|t| self.is_favorite(&t.id))
                    .cloned()
                    .collect();
                let mut seen = HashSet::new();
                pool.retain(|t| seen.insert(t.id.clone()));
                pool
            }
            _ => self.lib.recent.clone(),
        };

        if tracks.is_empty() {
            ui.add_space(32.0);
            ui.vertical_centered(|ui| {
                ui.label(
                    RichText::new("Belum ada lagu di daftar ini.")
                        .size(14.0)
                        .color(Color32::from_rgb(142, 150, 170)),
                );
                ui.add_space(4.0);
                ui.label(
                    RichText::new("Tekan tombol Unduh di daftar lagu untuk menyimpan offline.")
                        .size(12.0)
                        .color(Color32::from_rgb(108, 116, 134)),
                );
            });
            return;
        }

        self.render_track_list(
            ui,
            ctx,
            &tracks,
            "offline_list",
            accent,
            self.offline_filter == 0,
        );
    }

    fn render_settings_tab(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, _accent: Color32) {
        ScrollArea::vertical().id_salt("settings_scroll").show(ui, |ui| {
            ui.label(
                RichText::new("Pengaturan")
                    .size(22.0)
                    .strong()
                    .color(Color32::WHITE),
            );
            ui.add_space(12.0);

            // Engine Card
            Frame::new()
                .fill(Color32::from_rgb(18, 20, 27))
                .stroke(Stroke::new(0.75_f32, Color32::from_rgb(35, 39, 52)))
                .corner_radius(CornerRadius::same(14))
                .inner_margin(Margin::same(14))
                .show(ui, |ui| {
                    ui.horizontal(|ui| {
                        if let Some(logo) = &self.logo_tex {
                            ui.add(
                                egui::Image::new(logo)
                                    .fit_to_exact_size(Vec2::splat(38.0))
                                    .corner_radius(CornerRadius::same(10)),
                            );
                        }
                        ui.vertical(|ui| {
                            ui.label(
                                RichText::new("Rustify • Full Rust Edition")
                                    .size(15.0)
                                    .strong()
                                    .color(Color32::WHITE),
                            );
                            ui.label(
                                RichText::new("100% Pure Rust (egui + rustypipe + JNI MediaPlayer)")
                                    .size(12.0)
                                    .color(Color32::from_rgb(148, 156, 174)),
                            );
                        });
                    });
                });

            ui.add_space(14.0);
            ui.label(
                RichText::new("WARNA AKSEN")
                    .size(11.0)
                    .strong()
                    .color(Color32::from_rgb(132, 140, 158)),
            );
            ui.add_space(6.0);

            Frame::new()
                .fill(Color32::from_rgb(18, 20, 27))
                .stroke(Stroke::new(0.75_f32, Color32::from_rgb(35, 39, 52)))
                .corner_radius(CornerRadius::same(14))
                .inner_margin(Margin::same(12))
                .show(ui, |ui| {
                    ui.horizontal_wrapped(|ui| {
                        for item in ThemeAccent::ALL {
                            let [r, g, b] = item.rgb();
                            let c = Color32::from_rgb(r, g, b);
                            let selected = self.lib.accent == item;
                            if ui
                                .add(
                                    egui::Button::new(
                                        RichText::new(item.label())
                                            .size(12.5)
                                            .color(Color32::WHITE),
                                    )
                                    .fill(if selected {
                                        c.gamma_multiply(0.32)
                                    } else {
                                        Color32::from_rgb(26, 29, 39)
                                    })
                                    .stroke(Stroke::new(
                                        if selected { 1.5_f32 } else { 0.75_f32 },
                                        if selected { c } else { Color32::from_rgb(44, 49, 64) },
                                    ))
                                    .corner_radius(CornerRadius::same(10))
                                    .min_size(Vec2::new(0.0, 36.0)),
                                )
                                .clicked()
                            {
                                self.lib.accent = item;
                                self.storage.save(&self.lib);
                            }
                        }
                    });
                });

            ui.add_space(14.0);
            ui.label(
                RichText::new("JARINGAN & DNS (DOH)")
                    .size(11.0)
                    .strong()
                    .color(Color32::from_rgb(132, 140, 158)),
            );
            ui.add_space(6.0);

            Frame::new()
                .fill(Color32::from_rgb(18, 20, 27))
                .stroke(Stroke::new(0.75_f32, Color32::from_rgb(35, 39, 52)))
                .corner_radius(CornerRadius::same(14))
                .inner_margin(Margin::same(12))
                .show(ui, |ui| {
                    ui.columns(4, |cols| {
                        for (i, preset) in DohPreset::ALL.iter().enumerate() {
                            let active = self.lib.doh == *preset;
                            if cols[i]
                                .add_sized(
                                    [cols[i].available_width(), 34.0],
                                    egui::Button::new(
                                        RichText::new(preset.label())
                                            .size(12.0)
                                            .strong()
                                            .color(if active {
                                                Color32::from_rgb(14, 16, 22)
                                            } else {
                                                Color32::WHITE
                                            }),
                                    )
                                    .fill(if active {
                                        Color32::WHITE
                                    } else {
                                        Color32::from_rgb(26, 29, 39)
                                    })
                                    .corner_radius(CornerRadius::same(8)),
                                )
                                .clicked()
                            {
                                self.lib.doh = *preset;
                                self.storage.save(&self.lib);
                                let key = preset.rust_key().to_string();
                                let tx = self.ev_tx.clone();
                                let ctx_c = ctx.clone();
                                self.rt.spawn(async move {
                                    let _ = youtube::set_network_config(key, true).await;
                                    let _ = tx.send(UiEvent::StatusNotice(
                                        "Konfigurasi DNS diperbarui.".to_string(),
                                    ));
                                    ctx_c.request_repaint();
                                });
                            }
                        }
                    });
                    ui.add_space(8.0);
                    if ui
                        .add_sized(
                            [ui.available_width(), 38.0],
                            egui::Button::new(
                                RichText::new("Segarkan Sesi Jaringan")
                                    .size(13.0)
                                    .color(Color32::WHITE),
                            )
                            .fill(Color32::from_rgb(26, 29, 39))
                            .corner_radius(CornerRadius::same(10)),
                        )
                        .clicked()
                    {
                        let tx = self.ev_tx.clone();
                        let ctx_c = ctx.clone();
                        self.rt.spawn(async move {
                            let _ = youtube::reset_network_session().await;
                            let _ = tx.send(UiEvent::StatusNotice(
                                "Sesi jaringan & DNS disegarkan.".to_string(),
                            ));
                            ctx_c.request_repaint();
                        });
                    }
                });

            ui.add_space(14.0);
            ui.label(
                RichText::new("PENYIMPANAN")
                    .size(11.0)
                    .strong()
                    .color(Color32::from_rgb(132, 140, 158)),
            );
            ui.add_space(6.0);

            Frame::new()
                .fill(Color32::from_rgb(18, 20, 27))
                .stroke(Stroke::new(0.75_f32, Color32::from_rgb(35, 39, 52)))
                .corner_radius(CornerRadius::same(14))
                .inner_margin(Margin::same(12))
                .show(ui, |ui| {
                    ui.label(
                        RichText::new(format!(
                            "Lagu tersimpan offline: {}  •  Favorit: {}",
                            self.lib.downloaded.len(),
                            self.lib.favorite_ids.len()
                        ))
                        .size(12.5)
                        .color(Color32::from_rgb(186, 194, 210)),
                    );
                    ui.add_space(8.0);
                    if ui
                        .add_sized(
                            [ui.available_width(), 38.0],
                            egui::Button::new(
                                RichText::new("Bersihkan Cache Streaming")
                                    .size(13.0)
                                    .color(Color32::from_rgb(248, 113, 113)),
                            )
                            .fill(Color32::from_rgb(34, 22, 26))
                            .corner_radius(CornerRadius::same(10)),
                        )
                        .clicked()
                    {
                        let cache_dir = self.storage.cache_dir.clone();
                        let tx = self.ev_tx.clone();
                        let ctx_c = ctx.clone();
                        self.rt.spawn(async move {
                            let _ = std::fs::remove_dir_all(&cache_dir);
                            let _ = std::fs::create_dir_all(&cache_dir);
                            let _ = tx.send(UiEvent::StatusNotice(
                                "Cache streaming berhasil dibersihkan.".to_string(),
                            ));
                            ctx_c.request_repaint();
                        });
                    }
                });
        });
    }

    fn render_track_list(
        &mut self,
        ui: &mut egui::Ui,
        ctx: &egui::Context,
        tracks: &[Track],
        salt: &str,
        accent: Color32,
        allow_delete_offline: bool,
    ) {
        let mut play_idx: Option<usize> = None;
        let mut dl_track: Option<Track> = None;
        let mut fav_id: Option<String> = None;
        let mut del_id: Option<String> = None;
        let active_id = self.current_track().map(|t| t.id.clone());

        ScrollArea::vertical().id_salt(salt).show(ui, |ui| {
            for (i, t) in tracks.iter().enumerate() {
                let is_active = active_id.as_deref() == Some(t.id.as_str());
                let is_offline = t.local_path.is_some()
                    || self.storage.offline_path_for(&t.id).is_some();
                let dl_state = self.downloads.get(&t.id).cloned();
                let thumb = self.ensure_thumb(&t.thumbnail, ctx);

                Frame::new()
                    .fill(if is_active {
                        accent.gamma_multiply(0.14)
                    } else {
                        Color32::from_rgb(16, 18, 25)
                    })
                    .stroke(Stroke::new(
                        0.75_f32,
                        if is_active {
                            accent.gamma_multiply(0.6)
                        } else {
                            Color32::from_rgb(30, 34, 46)
                        },
                    ))
                    .corner_radius(CornerRadius::same(12))
                    .inner_margin(Margin::symmetric(10, 8))
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            if let Some(tex) = thumb {
                                ui.add(
                                    egui::Image::new(&tex)
                                        .fit_to_exact_size(Vec2::splat(46.0))
                                        .corner_radius(CornerRadius::same(8)),
                                );
                            }
                            let row_resp = ui
                                .allocate_ui_with_layout(
                                    Vec2::new((ui.available_width() - 96.0).max(90.0), 46.0),
                                    egui::Layout::top_down(Align::LEFT),
                                    |ui| {
                                        ui.add(
                                            egui::Label::new(
                                                RichText::new(&t.title)
                                                    .size(13.8)
                                                    .strong()
                                                    .color(if is_active {
                                                        accent
                                                    } else {
                                                        Color32::WHITE
                                                    }),
                                            )
                                            .truncate(),
                                        );
                                        let meta = if is_offline {
                                            format!("{} • {} • Offline", t.artist, t.duration)
                                        } else {
                                            format!("{} • {}", t.artist, t.duration)
                                        };
                                        ui.add(
                                            egui::Label::new(
                                                RichText::new(meta)
                                                    .size(11.5)
                                                    .color(Color32::from_rgb(148, 156, 174)),
                                            )
                                            .truncate(),
                                        );
                                    },
                                )
                                .response
                                .interact(Sense::click());

                            if row_resp.clicked() {
                                play_idx = Some(i);
                            }

                            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                                if allow_delete_offline {
                                    if ui
                                        .add_sized(
                                            [36.0, 36.0],
                                            egui::Button::new(
                                                RichText::new("X")
                                                    .size(12.0)
                                                    .color(Color32::from_rgb(248, 113, 113)),
                                            )
                                            .fill(Color32::from_rgb(36, 22, 26))
                                            .corner_radius(CornerRadius::same(10)),
                                        )
                                        .clicked()
                                    {
                                        del_id = Some(t.id.clone());
                                    }
                                } else if is_offline {
                                    Frame::new()
                                        .fill(Color32::from_rgb(18, 46, 36))
                                        .corner_radius(CornerRadius::same(8))
                                        .inner_margin(Margin::symmetric(8, 5))
                                        .show(ui, |ui| {
                                            ui.label(
                                                RichText::new("OK")
                                                    .size(11.0)
                                                    .strong()
                                                    .color(Color32::from_rgb(52, 211, 153)),
                                            );
                                        });
                                } else if let Some(ds) = dl_state.filter(|d| !d.is_done && d.error.is_none()) {
                                    let pct = (ds.progress * 100.0).clamp(1.0, 99.0) as i32;
                                    ui.label(
                                        RichText::new(format!("{pct}%"))
                                            .size(11.5)
                                            .strong()
                                            .color(accent),
                                    );
                                } else if ui
                                    .add_sized(
                                        [36.0, 36.0],
                                        egui::Button::new(RichText::new("DL").size(11.0).strong())
                                            .fill(Color32::from_rgb(26, 30, 42))
                                            .corner_radius(CornerRadius::same(10)),
                                    )
                                    .clicked()
                                {
                                    dl_track = Some(t.clone());
                                }

                                let fav = self.is_favorite(&t.id);
                                if ui
                                    .add_sized(
                                        [36.0, 36.0],
                                        egui::Button::new(
                                            RichText::new(if fav { "★" } else { "☆" })
                                                .size(14.0)
                                                .color(if fav {
                                                    accent
                                                } else {
                                                    Color32::from_rgb(148, 156, 174)
                                                }),
                                        )
                                        .fill(Color32::TRANSPARENT)
                                        .stroke(Stroke::NONE),
                                    )
                                    .clicked()
                                {
                                    fav_id = Some(t.id.clone());
                                }
                            });
                        });
                    });
                ui.add_space(6.0);
            }
        });

        if let Some(i) = play_idx {
            self.play_from_list(tracks, i, ctx.clone());
        }
        if let Some(t) = dl_track {
            self.start_download(t, ctx.clone());
        }
        if let Some(id) = fav_id {
            self.toggle_favorite(&id);
        }
        if let Some(id) = del_id {
            if let Some(pos) = self.lib.downloaded.iter().position(|x| x.id == id) {
                if let Some(path) = self.lib.downloaded[pos].local_path.as_ref() {
                    let _ = std::fs::remove_file(path);
                }
                self.lib.downloaded.remove(pos);
                self.storage.save(&self.lib);
                self.notice = Some("Lagu offline dihapus.".to_string());
            }
        }
    }

    fn render_full_player(
        &mut self,
        ui: &mut egui::Ui,
        ctx: &egui::Context,
        status: &crate::audio_backend::AudioStatus,
        accent: Color32,
    ) {
        let Some(track) = self.current_track().cloned() else {
            self.expanded_player = false;
            return;
        };

        ui.horizontal(|ui| {
            if ui
                .add_sized(
                    [84.0, 36.0],
                    egui::Button::new(RichText::new("< Kembali").size(13.0))
                        .fill(Color32::from_rgb(24, 27, 37))
                        .corner_radius(CornerRadius::same(10)),
                )
                .clicked()
            {
                self.expanded_player = false;
            }
            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                if ui
                    .add_sized(
                        [78.0, 36.0],
                        egui::Button::new(
                            RichText::new(if self.show_lyrics_panel { "Sampul" } else { "Lirik" })
                                .size(12.5)
                                .strong(),
                        )
                        .fill(if self.show_lyrics_panel {
                            accent
                        } else {
                            Color32::from_rgb(24, 27, 37)
                        })
                        .corner_radius(CornerRadius::same(10)),
                    )
                    .clicked()
                {
                    self.show_lyrics_panel = !self.show_lyrics_panel;
                    if self.show_lyrics_panel && self.lyrics_text.is_none() {
                        self.request_lyrics(&track, ctx.clone());
                    }
                }
            });
        });
        ui.add_space(12.0);

        if self.show_lyrics_panel {
            Frame::new()
                .fill(Color32::from_rgb(16, 18, 25))
                .stroke(Stroke::new(0.75_f32, Color32::from_rgb(35, 39, 52)))
                .corner_radius(CornerRadius::same(14))
                .inner_margin(Margin::same(14))
                .show(ui, |ui| {
                    ui.set_min_height((ui.available_height() - 210.0).max(160.0));
                    if self.lyrics_loading {
                        ui.centered_and_justified(|ui| {
                            ui.spinner();
                        });
                    } else {
                        ScrollArea::vertical().id_salt("lyrics_scroll").show(ui, |ui| {
                            let body = self
                                .lyrics_text
                                .as_deref()
                                .unwrap_or("Ketuk untuk memuat lirik...");
                            ui.label(
                                RichText::new(body)
                                    .size(15.0)
                                    .color(Color32::from_rgb(225, 230, 240)),
                            );
                        });
                    }
                });
        } else {
            let thumb = self.ensure_thumb(&track.thumbnail, ctx);
            ui.vertical_centered(|ui| {
                let art_sz = ui.available_width().min(250.0);
                if let Some(tex) = thumb {
                    ui.add(
                        egui::Image::new(&tex)
                            .fit_to_exact_size(Vec2::splat(art_sz))
                            .corner_radius(CornerRadius::same(18)),
                    );
                }
            });
        }

        ui.add_space(14.0);
        ui.label(
            RichText::new(&track.title)
                .size(19.0)
                .strong()
                .color(Color32::WHITE),
        );
        ui.label(
            RichText::new(&track.artist)
                .size(13.5)
                .color(Color32::from_rgb(152, 160, 178)),
        );
        ui.add_space(12.0);

        let dur_ms = status.duration_ms.max(track.duration_secs * 1000).max(1);
        let cur_ms = self
            .dragging_seek
            .map(|p| p as i64)
            .unwrap_or(status.position_ms)
            .clamp(0, dur_ms);
        let mut pos_f = cur_ms as f32;
        let slider_resp = ui.add_sized(
            [ui.available_width(), 24.0],
            egui::Slider::new(&mut pos_f, 0.0..=(dur_ms as f32)).show_value(false),
        );
        if slider_resp.dragged() {
            self.dragging_seek = Some(pos_f);
        }
        if slider_resp.drag_stopped() {
            self.audio.seek_ms(pos_f as i64);
            self.dragging_seek = None;
        }
        ui.horizontal(|ui| {
            ui.label(
                RichText::new(format_ms(cur_ms))
                    .size(11.5)
                    .color(Color32::from_rgb(148, 156, 174)),
            );
            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                ui.label(
                    RichText::new(format_ms(dur_ms))
                        .size(11.5)
                        .color(Color32::from_rgb(148, 156, 174)),
                );
            });
        });

        ui.add_space(10.0);
        ui.horizontal(|ui| {
            let fav = self.is_favorite(&track.id);
            if ui
                .add_sized(
                    [44.0, 44.0],
                    egui::Button::new(
                        RichText::new(if fav { "★" } else { "☆" })
                            .size(17.0)
                            .color(if fav { accent } else { Color32::WHITE }),
                    )
                    .fill(Color32::from_rgb(24, 27, 37))
                    .corner_radius(CornerRadius::same(22)),
                )
                .clicked()
            {
                self.toggle_favorite(&track.id);
            }

            ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                if ui
                    .add_sized(
                        [44.0, 44.0],
                        egui::Button::new(RichText::new("DL").size(12.0).strong())
                            .fill(Color32::from_rgb(24, 27, 37))
                            .corner_radius(CornerRadius::same(22)),
                    )
                    .clicked()
                {
                    self.start_download(track.clone(), ctx.clone());
                }

                if ui
                    .add_sized(
                        [44.0, 44.0],
                        egui::Button::new(
                            RichText::new(if self.repeat_one { "1x" } else { "Rpt" })
                                .size(11.5)
                                .strong(),
                        )
                        .fill(if self.repeat_one {
                            accent
                        } else {
                            Color32::from_rgb(24, 27, 37)
                        })
                        .corner_radius(CornerRadius::same(22)),
                    )
                    .clicked()
                {
                    self.repeat_one = !self.repeat_one;
                }
            });
        });

        ui.add_space(8.0);
        ui.columns(3, |cols| {
            if cols[0]
                .add_sized(
                    [cols[0].available_width(), 52.0],
                    egui::Button::new(RichText::new("<< Prev").size(14.0).strong())
                        .fill(Color32::from_rgb(24, 27, 37))
                        .corner_radius(CornerRadius::same(14)),
                )
                .clicked()
                && self.queue_index > 0
            {
                self.queue_index -= 1;
                self.start_current_track(ctx.clone());
            }

            let center_lbl = if status.is_loading {
                "Memuat..."
            } else if status.is_playing {
                "Jeda"
            } else {
                "Putar"
            };
            if cols[1]
                .add_sized(
                    [cols[1].available_width(), 52.0],
                    egui::Button::new(
                        RichText::new(center_lbl)
                            .size(15.0)
                            .strong()
                            .color(Color32::WHITE),
                    )
                    .fill(accent)
                    .corner_radius(CornerRadius::same(14)),
                )
                .clicked()
                && !status.is_loading
            {
                self.audio.toggle_pause();
            }

            if cols[2]
                .add_sized(
                    [cols[2].available_width(), 52.0],
                    egui::Button::new(RichText::new("Next >>").size(14.0).strong())
                        .fill(Color32::from_rgb(24, 27, 37))
                        .corner_radius(CornerRadius::same(14)),
                )
                .clicked()
                && self.queue_index + 1 < self.queue.len()
            {
                self.queue_index += 1;
                self.start_current_track(ctx.clone());
            }
        });

        ui.add_space(10.0);
        let mut vol = self.volume;
        ui.horizontal(|ui| {
            ui.label(
                RichText::new("Volume")
                    .size(12.0)
                    .color(Color32::from_rgb(148, 156, 174)),
            );
            if ui.add(egui::Slider::new(&mut vol, 0.0..=1.0).show_value(false)).changed() {
                self.volume = vol;
                self.audio.set_volume(vol);
            }
        });
    }
}
