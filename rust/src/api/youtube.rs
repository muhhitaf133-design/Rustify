use anyhow::{anyhow, Context, Result};
use futures_util::future::FusedFuture;
use futures_util::stream::FuturesUnordered;
use futures_util::{FutureExt, StreamExt};
use rustypipe::client::RustyPipe;
use rustypipe::model::TrackItem;
use serde_json::{json, Map, Value};
use std::collections::{HashMap, VecDeque};
use std::io::SeekFrom;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};
use tokio::fs::{self, OpenOptions};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncSeekExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{Mutex, Notify, OnceCell, RwLock};

static CLIENT: OnceLock<RustyPipe> = OnceLock::new();
static CACHE_ROOT: OnceLock<PathBuf> = OnceLock::new();
static VISITOR_DATA: OnceLock<RwLock<Option<String>>> = OnceLock::new();
static DYNAMIC_INVIDIOUS: OnceLock<RwLock<Option<Vec<String>>>> = OnceLock::new();
static LAST_GOOD_CLIENT: OnceLock<RwLock<Option<&'static str>>> = OnceLock::new();
static PROXY_PORT: OnceCell<u16> = OnceCell::const_new();
static PROXY_STREAMS: OnceLock<RwLock<HashMap<u64, Arc<TrackCacheState>>>> = OnceLock::new();
static PROXY_HLS_STREAMS: OnceLock<RwLock<HashMap<u64, Arc<HlsCacheState>>>> = OnceLock::new();
static IN_FLIGHT_RESOLVES: OnceLock<Mutex<HashMap<String, Arc<InFlightResolve>>>> = OnceLock::new();
static WARM_QUEUE: OnceLock<Mutex<VecDeque<String>>> = OnceLock::new();
static WARM_NOTIFY: OnceLock<Notify> = OnceLock::new();
static WARM_WORKER_STARTED: AtomicBool = AtomicBool::new(false);
static PROXY_COUNTER: AtomicU64 = AtomicU64::new(1);
static FOREGROUND_ACTIVE: AtomicUsize = AtomicUsize::new(0);

#[derive(Debug)]
pub(crate) struct InitialHeadStream {
    resp: reqwest::Response,
    stream_end: u64,
}

struct InFlightResolve {
    notify: Notify,
    result: Mutex<Option<std::result::Result<AudioStreamInfo, String>>>,
    promote_full: AtomicBool,
}

struct RunningFlagGuard<'a>(&'a AtomicBool);
impl Drop for RunningFlagGuard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release);
    }
}

struct ForegroundActiveGuard;
impl Drop for ForegroundActiveGuard {
    fn drop(&mut self) {
        FOREGROUND_ACTIVE.fetch_sub(1, Ordering::AcqRel);
    }
}

#[derive(Debug, Clone)]
pub(crate) struct ResolvedDirectStream {
    pub video_id: String,
    pub url: String,
    pub user_agent: String,
    pub client_label: String,
    pub mime: String,
    pub clean_mime: String,
    pub extension: String,
    pub bitrate: u32,
    pub itag: u64,
    pub total_len: u64,
    pub use_range_query: bool,
    pub head_bytes: Vec<u8>,
    pub initial_stream: Option<Arc<Mutex<Option<InitialHeadStream>>>>,
}

#[derive(Debug, Clone)]
pub(crate) struct HlsSegmentSpec {
    pub duration: f64,
    pub url: String,
    pub byte_range: Option<(u64, u64)>,
}

#[derive(Debug, Clone)]
pub(crate) struct ResolvedHlsStream {
    pub video_id: String,
    pub master_url: String,
    pub user_agent: String,
    pub client_label: String,
    pub init_map_url: Option<String>,
    pub init_map_range: Option<(u64, u64)>,
    pub init_map_bytes: Option<Vec<u8>>,
    pub first_seg_bytes: Vec<u8>,
    pub last_seg_bytes: Option<Vec<u8>>,
    pub segments: Vec<HlsSegmentSpec>,
    pub target_duration: u32,
    pub seg_ext: String,
}

#[derive(Debug, Clone)]
pub(crate) enum DownloadSource {
    Direct(ResolvedDirectStream),
    Hls(ResolvedHlsStream),
}

#[derive(Debug, Clone)]
struct StreamSourceInfo {
    url: String,
    user_agent: String,
    client_label: String,
    use_range_query: bool,
}

struct TrackCacheState {
    token_id: u64,
    video_id: String,
    cache_path: PathBuf,
    head_mem: Arc<Vec<u8>>,
    mime: String,
    clean_mime: String,
    extension: String,
    bitrate: u32,
    itag: u64,
    total_len: u64,
    created_at: Instant,
    downloaded: AtomicU64,
    completed: AtomicBool,
    failed: AtomicBool,
    cancelled: AtomicBool,
    target_full: AtomicBool,
    prefetch_running: AtomicBool,
    notify: Notify,
    source: RwLock<StreamSourceInfo>,
}

struct HlsCacheState {
    token_id: u64,
    video_id: String,
    dir_path: PathBuf,
    created_at: Instant,
    user_agent: RwLock<String>,
    init_map_url: RwLock<Option<String>>,
    init_map_range: RwLock<Option<(u64, u64)>>,
    segments: RwLock<Vec<HlsSegmentSpec>>,
    segment_count: usize,
    target_duration: u32,
    seg_ext: String,
    in_flight: Mutex<HashMap<usize, Arc<Notify>>>,
    refresh_lock: Mutex<()>,
    completed: AtomicBool,
    failed: AtomicBool,
    cancelled: AtomicBool,
    target_full: AtomicBool,
    prefetch_running: AtomicBool,
}

#[derive(Debug, Clone)]
pub struct SongItem {
    pub id: String,
    pub title: String,
    pub artist: String,
    pub album: Option<String>,
    pub thumbnail_url: String,
    pub duration_secs: u32,
}

#[derive(Debug, Clone)]
pub struct AudioStreamInfo {
    pub url: String,
    pub mime: String,
    pub bitrate: u32,
    pub extension: String,
    pub user_agent: String,
}

#[derive(Debug, Clone)]
pub struct PlaylistResult {
    pub name: String,
    pub tracks: Vec<SongItem>,
}

struct InnertubeClientCfg {
    label: &'static str,
    client_name: &'static str,
    client_version: &'static str,
    header_client_name: &'static str,
    user_agent: &'static str,
    device_make: Option<&'static str>,
    device_model: Option<&'static str>,
    os_name: &'static str,
    os_version: &'static str,
    android_sdk: Option<u32>,
    embed_url: Option<&'static str>,
    send_origin: bool,
    prefer_hls: bool,
}

const INNERTUBE_CLIENTS: &[InnertubeClientCfg] = &[
    InnertubeClientCfg {
        label: "ANDROID_VR_160",
        client_name: "ANDROID_VR",
        client_version: "1.60.19",
        header_client_name: "28",
        user_agent: "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        device_make: Some("Oculus"),
        device_model: Some("Quest 3"),
        os_name: "Android",
        os_version: "12L",
        android_sdk: Some(32),
        embed_url: None,
        send_origin: false,
        prefer_hls: false,
    },
    InnertubeClientCfg {
        label: "IOS_20",
        client_name: "IOS",
        client_version: "20.11.6",
        header_client_name: "5",
        user_agent: "com.google.ios.youtube/20.11.6 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        device_make: Some("Apple"),
        device_model: Some("iPhone16,2"),
        os_name: "iPhone",
        os_version: "18.3.2.22D82",
        android_sdk: None,
        embed_url: None,
        send_origin: false,
        prefer_hls: true,
    },
    InnertubeClientCfg {
        label: "IOS_MUSIC",
        client_name: "IOS_MUSIC",
        client_version: "8.05.2",
        header_client_name: "26",
        user_agent: "com.google.ios.youtubemusic/8.05.2 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        device_make: Some("Apple"),
        device_model: Some("iPhone16,2"),
        os_name: "iPhone",
        os_version: "18.3.2.22D82",
        android_sdk: None,
        embed_url: None,
        send_origin: false,
        prefer_hls: true,
    },
    InnertubeClientCfg {
        label: "TVHTML5",
        client_name: "TVHTML5",
        client_version: "7.20250923.13.00",
        header_client_name: "7",
        user_agent: "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version",
        device_make: None,
        device_model: None,
        os_name: "Linux",
        os_version: "",
        android_sdk: None,
        embed_url: None,
        send_origin: false,
        prefer_hls: false,
    },
    InnertubeClientCfg {
        label: "ANDROID_VR_165",
        client_name: "ANDROID_VR",
        client_version: "1.65.10",
        header_client_name: "28",
        user_agent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        device_make: Some("Oculus"),
        device_model: Some("Quest 3"),
        os_name: "Android",
        os_version: "12L",
        android_sdk: Some(32),
        embed_url: None,
        send_origin: false,
        prefer_hls: false,
    },
    InnertubeClientCfg {
        label: "WEB_EMBED",
        client_name: "WEB_EMBEDDED_PLAYER",
        client_version: "1.20250310.01.00",
        header_client_name: "56",
        user_agent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36",
        device_make: None,
        device_model: None,
        os_name: "Windows",
        os_version: "10.0",
        android_sdk: None,
        embed_url: Some("https://www.youtube.com/"),
        send_origin: true,
        prefer_hls: false,
    },
];

const PIPED_INSTANCES: &[&str] = &[
    "https://pipedapi.kavin.rocks",
    "https://pipedapi.adminforge.de",
    "https://api.piped.private.coffee",
    "https://pipedapi.leptons.xyz",
    "https://pipedapi.drgns.space",
];

const INVIDIOUS_FALLBACKS: &[&str] = &[
    "https://inv.nadeko.net",
    "https://yewtu.be",
    "https://invidious.nerdvpn.de",
    "https://invidious.f5.si",
    "https://iv.datura.network",
];

pub(crate) fn get_http_client() -> Result<reqwest::Client> {
    crate::net_dns::get_shared_http_client()
}

/// Configure In-App DNS-over-HTTPS (`auto`, `cloudflare`, `google`, `system`) and IPv4 priority.
pub async fn set_network_config(doh_provider: String, force_ipv4: bool) -> Result<()> {
    crate::net_dns::apply_network_settings(&doh_provider, force_ipv4).await?;
    {
        let mut vd = get_visitor_store().write().await;
        *vd = None;
    }
    {
        let mut inv = get_dynamic_invidious_store().write().await;
        *inv = None;
    }
    spawn_network_prewarm();
    Ok(())
}

/// Purge stale TCP sockets, DNS cache, visitorData, and failed stream states when switching Wi-Fi <-> Cellular.
pub async fn reset_network_session() -> Result<()> {
    crate::net_dns::reset_network_pool().await?;
    {
        let mut vd = get_visitor_store().write().await;
        *vd = None;
    }
    {
        let mut inv = get_dynamic_invidious_store().write().await;
        *inv = None;
    }
    spawn_network_prewarm();
    Ok(())
}

fn spawn_network_prewarm() {
    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn(async {
            let (_, _, _, _) = tokio::join!(
                ensure_local_proxy(),
                crate::net_dns::prewarm_host("youtubei.googleapis.com"),
                crate::net_dns::prewarm_host("music.youtube.com"),
                crate::net_dns::prewarm_host("i.ytimg.com"),
            );
            if let Ok(http) = get_http_client() {
                let _ = get_visitor_data(&http).await;
            }
        });
    }
}

fn get_proxy_store() -> &'static RwLock<HashMap<u64, Arc<TrackCacheState>>> {
    PROXY_STREAMS.get_or_init(|| RwLock::new(HashMap::new()))
}

fn get_hls_store() -> &'static RwLock<HashMap<u64, Arc<HlsCacheState>>> {
    PROXY_HLS_STREAMS.get_or_init(|| RwLock::new(HashMap::new()))
}

fn get_visitor_store() -> &'static RwLock<Option<String>> {
    VISITOR_DATA.get_or_init(|| RwLock::new(None))
}

fn get_dynamic_invidious_store() -> &'static RwLock<Option<Vec<String>>> {
    DYNAMIC_INVIDIOUS.get_or_init(|| RwLock::new(None))
}

fn get_last_good_client_store() -> &'static RwLock<Option<&'static str>> {
    LAST_GOOD_CLIENT.get_or_init(|| RwLock::new(None))
}

fn get_in_flight_resolve_store() -> &'static Mutex<HashMap<String, Arc<InFlightResolve>>> {
    IN_FLIGHT_RESOLVES.get_or_init(|| Mutex::new(HashMap::new()))
}

fn get_warm_queue_store() -> &'static Mutex<VecDeque<String>> {
    WARM_QUEUE.get_or_init(|| Mutex::new(VecDeque::new()))
}

fn get_warm_notify() -> &'static Notify {
    WARM_NOTIFY.get_or_init(Notify::new)
}

fn get_stream_cache_dir() -> PathBuf {
    CACHE_ROOT
        .get()
        .map(|p| p.join("stream_cache"))
        .unwrap_or_else(|| std::env::temp_dir().join("rustify_stream_cache"))
}

async fn get_visitor_data(http: &reqwest::Client) -> Option<String> {
    {
        let guard = get_visitor_store().read().await;
        if let Some(ref vd) = *guard {
            if !vd.is_empty() {
                return Some(vd.clone());
            }
        }
    }

    let primary = &INNERTUBE_CLIENTS[0];
    let payload = json!({
        "context": {
            "client": {
                "clientName": primary.client_name,
                "clientVersion": primary.client_version,
                "osName": primary.os_name,
                "osVersion": primary.os_version
            }
        }
    });

    let req_fut = http
        .post("https://youtubei.googleapis.com/youtubei/v1/visitor_id?prettyPrint=false")
        .header("User-Agent", primary.user_agent)
        .header("X-YouTube-Client-Name", primary.header_client_name)
        .header("X-YouTube-Client-Version", primary.client_version)
        .header("Content-Type", "application/json")
        .json(&payload)
        .send();

    if let Ok(Ok(resp)) = tokio::time::timeout(Duration::from_secs(4), req_fut).await {
        if resp.status().is_success() {
            if let Ok(val) = resp.json::<Value>().await {
                if let Some(vd) = val["responseContext"]["visitorData"].as_str() {
                    let trimmed = vd.trim();
                    if !trimmed.is_empty() {
                        let mut w = get_visitor_store().write().await;
                        *w = Some(trimmed.to_string());
                        return Some(trimmed.to_string());
                    }
                }
            }
        }
    }
    None
}

async fn get_healthy_invidious_list(http: &reqwest::Client) -> Vec<String> {
    {
        let guard = get_dynamic_invidious_store().read().await;
        if let Some(ref list) = *guard {
            if !list.is_empty() {
                return list.clone();
            }
        }
    }

    let mut urls: Vec<String> = Vec::new();
    let req_fut = http
        .get("https://api.invidious.io/instances.json?sort_by=health")
        .header("User-Agent", "Rustify/3.5 (Android)")
        .send();

    if let Ok(Ok(resp)) = tokio::time::timeout(Duration::from_secs(4), req_fut).await {
        if resp.status().is_success() {
            if let Ok(arr) = resp.json::<Vec<Value>>().await {
                for entry in arr {
                    if let Some(pair) = entry.as_array() {
                        if pair.len() >= 2 {
                            let info = &pair[1];
                            let is_https = info["type"].as_str() == Some("https");
                            let has_api = info["api"].as_bool() == Some(true);
                            if is_https && has_api {
                                if let Some(uri) = info["uri"].as_str() {
                                    let clean = uri.trim_end_matches('/').to_string();
                                    if clean.starts_with("https://") && !urls.contains(&clean) {
                                        urls.push(clean);
                                        if urls.len() >= 6 {
                                            break;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    for &fb in INVIDIOUS_FALLBACKS {
        let s = fb.to_string();
        if !urls.contains(&s) {
            urls.push(s);
        }
    }
    urls.truncate(12);

    let mut w = get_dynamic_invidious_store().write().await;
    *w = Some(urls.clone());
    urls
}

async fn ensure_local_proxy() -> Result<u16> {
    let port_ref = PROXY_PORT
        .get_or_try_init(|| async {
            let listener = TcpListener::bind("127.0.0.1:0")
                .await
                .context("Gagal membuka local audio proxy")?;
            let port = listener.local_addr()?.port();
            tokio::spawn(async move {
                loop {
                    if let Ok((socket, _)) = listener.accept().await {
                        let _ = socket.set_nodelay(true);
                        tokio::spawn(async move {
                            let _ = handle_proxy_connection(socket).await;
                        });
                    }
                }
            });
            Ok::<u16, anyhow::Error>(port)
        })
        .await?;
    Ok(*port_ref)
}

fn parse_range_header(val: &str, total_len: u64) -> Option<(u64, u64)> {
    let rest = val.trim().strip_prefix("bytes=")?;
    let first_range = rest.split(',').next()?.trim();
    let mut parts = first_range.splitn(2, '-');
    let start_str = parts.next()?.trim();
    let end_str = parts.next()?.trim();

    if start_str.is_empty() {
        let suffix: u64 = end_str.parse().ok()?;
        if suffix == 0 || total_len == 0 {
            return None;
        }
        let start = total_len.saturating_sub(suffix);
        return Some((start, total_len - 1));
    }

    let start: u64 = start_str.parse().ok()?;
    let end: u64 = if end_str.is_empty() {
        total_len.saturating_sub(1)
    } else {
        end_str.parse::<u64>().ok()?.min(total_len.saturating_sub(1))
    };
    Some((start, end))
}

pub(crate) async fn open_range_response(
    http: &reqwest::Client,
    url: &str,
    user_agent: &str,
    start: u64,
    end: u64,
    prefer_range_query: bool,
) -> Result<reqwest::Response> {
    let can_query_range = url.contains("googlevideo.com") && !url.contains("range=");
    let modes: [bool; 2] = if prefer_range_query && can_query_range {
        [true, false]
    } else if can_query_range {
        [false, true]
    } else {
        [false, false]
    };

    let mut last_err = String::from("gagal membuka stream");
    let mut tried_false = false;

    for use_query in modes {
        if !use_query && tried_false {
            continue;
        }
        if !use_query {
            tried_false = true;
        }

        let req = if use_query {
            let sep = if url.contains('?') { '&' } else { '?' };
            let ranged_url = format!("{}{}range={}-{}", url, sep, start, end);
            let mut r = http.get(&ranged_url);
            if !user_agent.is_empty() {
                r = r.header("User-Agent", user_agent);
            }
            r
        } else {
            let range_hdr = format!("bytes={}-{}", start, end);
            let mut r = http.get(url).header("Range", &range_hdr);
            if !user_agent.is_empty() {
                r = r.header("User-Agent", user_agent);
            }
            r
        };

        match tokio::time::timeout(Duration::from_secs(12), req.send()).await {
            Ok(Ok(resp)) => {
                let status = resp.status().as_u16();
                if use_query {
                    if status == 200 || status == 206 {
                        return Ok(resp);
                    }
                    last_err = format!("range query HTTP {}", status);
                } else {
                    if status == 206 || (start == 0 && status == 200) {
                        return Ok(resp);
                    }
                    last_err = format!("Range header HTTP {}", status);
                }
            }
            Ok(Err(e)) => {
                last_err = format!("network: {}", e);
            }
            Err(_) => {
                last_err = "koneksi timeout".to_string();
            }
        }
    }

    Err(anyhow!("{}", last_err))
}

pub(crate) async fn fetch_segment_bytes_retry(
    http: &reqwest::Client,
    url: &str,
    byte_range: Option<(u64, u64)>,
    user_agent: &str,
) -> Result<Vec<u8>> {
    let mut last_err = String::from("gagal memuat segmen");
    for attempt in 1..=4u32 {
        let mut req = http.get(url);
        if !user_agent.is_empty() {
            req = req.header("User-Agent", user_agent);
        }
        if let Some((start, end)) = byte_range {
            req = req.header("Range", format!("bytes={}-{}", start, end));
        }
        match tokio::time::timeout(Duration::from_secs(10), req.send()).await {
            Ok(Ok(resp)) if resp.status().is_success() || resp.status().as_u16() == 206 => {
                let status = resp.status().as_u16();
                match tokio::time::timeout(Duration::from_secs(12), resp.bytes()).await {
                    Ok(Ok(b)) if !b.is_empty() => {
                        if let Some((start, end)) = byte_range {
                            // If upstream ignored Range header and sent full 200, slice exact requested range
                            if status == 200 && (end as usize) < b.len() {
                                return Ok(b[start as usize..=end as usize].to_vec());
                            }
                        }
                        return Ok(b.to_vec());
                    }
                    Ok(Ok(_)) => last_err = "body kosong".to_string(),
                    Ok(Err(e)) => last_err = e.to_string(),
                    Err(_) => last_err = "read timeout".to_string(),
                }
            }
            Ok(Ok(resp)) => {
                let code = resp.status().as_u16();
                last_err = format!("HTTP {}", code);
                if matches!(code, 401 | 403 | 404 | 410) {
                    return Err(anyhow!("{}", last_err));
                }
            }
            Ok(Err(e)) => {
                last_err = e.to_string();
            }
            Err(_) => {
                last_err = "timeout".to_string();
            }
        }
        tokio::time::sleep(Duration::from_millis(180 * attempt as u64)).await;
    }
    Err(anyhow!("{}", last_err))
}

async fn fetch_text_retry(http: &reqwest::Client, url: &str, user_agent: &str) -> Result<String> {
    let mut last_err = String::from("gagal memuat manifest");
    for attempt in 1..=3u32 {
        let mut req = http.get(url);
        if !user_agent.is_empty() {
            req = req.header("User-Agent", user_agent);
        }
        match tokio::time::timeout(Duration::from_secs(6), req.send()).await {
            Ok(Ok(resp)) if resp.status().is_success() => {
                if let Ok(txt) = resp.text().await {
                    return Ok(txt);
                }
            }
            Ok(Ok(resp)) => {
                let code = resp.status().as_u16();
                last_err = format!("HTTP {}", code);
                if matches!(code, 401 | 403 | 404 | 410) {
                    return Err(anyhow!("{}", last_err));
                }
            }
            Ok(Err(e)) => {
                last_err = e.to_string();
            }
            Err(_) => {
                last_err = "timeout".to_string();
            }
        }
        tokio::time::sleep(Duration::from_millis(180 * attempt as u64)).await;
    }
    Err(anyhow!("{}", last_err))
}

// =========================================================================
// Local Rust HLS Audio-Only Proxy + In-Flight Deduplication + Auto-Refresh
// =========================================================================

async fn refresh_hls_manifest(state: &Arc<HlsCacheState>) -> Result<()> {
    let _guard = state.refresh_lock.lock().await;
    let (_, hls_opt, err) = resolve_stream_internal(&state.video_id, None, &[], true).await;
    let fresh = hls_opt.ok_or_else(|| anyhow!("gagal menyegarkan manifest HLS: {}", err))?;

    if fresh.segments.is_empty() {
        return Err(anyhow!("manifest HLS baru kosong"));
    }

    {
        let mut ua_w = state.user_agent.write().await;
        *ua_w = fresh.user_agent;
    }
    {
        let mut map_u = state.init_map_url.write().await;
        *map_u = fresh.init_map_url;
    }
    {
        let mut map_r = state.init_map_range.write().await;
        *map_r = fresh.init_map_range;
    }
    {
        let mut segs_w = state.segments.write().await;
        *segs_w = fresh.segments;
    }
    Ok(())
}

async fn load_or_fetch_hls_segment(state: &Arc<HlsCacheState>, seg_idx: usize) -> Result<Vec<u8>> {
    let seg_path = state.dir_path.join(format!("seg_{:05}.bin", seg_idx));

    // Fast path: already cached on disk
    if let Ok(bytes) = fs::read(&seg_path).await {
        if !bytes.is_empty() {
            return Ok(bytes);
        }
    }

    // Deduplicate concurrent fetches for the exact same segment (ExoPlayer vs prefetch worker)
    loop {
        let waiter_opt = {
            let mut map = state.in_flight.lock().await;
            if let Some(existing_notify) = map.get(&seg_idx) {
                Some(Arc::clone(existing_notify))
            } else {
                map.insert(seg_idx, Arc::new(Notify::new()));
                None
            }
        };

        if let Some(notify) = waiter_opt {
            let notified = notify.notified();
            tokio::pin!(notified);
            notified.as_mut().enable();
            if let Ok(bytes) = fs::read(&seg_path).await {
                if !bytes.is_empty() {
                    return Ok(bytes);
                }
            }
            let _ = tokio::time::timeout(Duration::from_secs(15), notified).await;
            if let Ok(bytes) = fs::read(&seg_path).await {
                if !bytes.is_empty() {
                    return Ok(bytes);
                }
            }
            continue;
        }
        break;
    }

    // We own the fetch slot for `seg_idx` — guarantee cleanup & wakeup on every return path
    let fetch_result = async {
        let http = get_http_client()?;

        for pass in 0..2u8 {
            let (seg_url, byte_range, ua) = {
                let segs = state.segments.read().await;
                let spec = segs
                    .get(seg_idx)
                    .ok_or_else(|| anyhow!("indeks segmen tidak valid"))?;
                let ua_str = state.user_agent.read().await.clone();
                (spec.url.clone(), spec.byte_range, ua_str)
            };

            match fetch_segment_bytes_retry(&http, &seg_url, byte_range, &ua).await {
                Ok(bytes) => {
                    let tmp_path = state.dir_path.join(format!(
                        "seg_{:05}.{}.tmp",
                        seg_idx,
                        PROXY_COUNTER.fetch_add(1, Ordering::Relaxed)
                    ));
                    if fs::write(&tmp_path, &bytes).await.is_ok() {
                        let _ = fs::rename(&tmp_path, &seg_path).await;
                    }
                    return Ok(bytes);
                }
                Err(e) => {
                    if pass == 0 {
                        // Refresh expired HLS manifest once before giving up!
                        let _ = refresh_hls_manifest(state).await;
                    } else {
                        return Err(e);
                    }
                }
            }
        }
        Err(anyhow!("gagal memuat segmen HLS"))
    }
    .await;

    let notify_opt = {
        let mut map = state.in_flight.lock().await;
        map.remove(&seg_idx)
    };
    if let Some(notify) = notify_opt {
        notify.notify_waiters();
    }

    fetch_result
}

async fn load_or_fetch_hls_map(state: &Arc<HlsCacheState>) -> Result<Vec<u8>> {
    let map_path = state.dir_path.join("init_map.bin");
    if let Ok(bytes) = fs::read(&map_path).await {
        if !bytes.is_empty() {
            return Ok(bytes);
        }
    }
    let map_url = state
        .init_map_url
        .read()
        .await
        .clone()
        .ok_or_else(|| anyhow!("tidak ada init map"))?;
    let map_range = *state.init_map_range.read().await;
    let ua = state.user_agent.read().await.clone();
    let http = get_http_client()?;
    let bytes = fetch_segment_bytes_retry(&http, &map_url, map_range, &ua).await?;
    let _ = fs::write(&map_path, &bytes).await;
    Ok(bytes)
}

async fn background_prefetch_hls(state: Arc<HlsCacheState>) {
    let _guard = RunningFlagGuard(&state.prefetch_running);
    if state.cancelled.load(Ordering::Acquire) {
        return;
    }

    if state.init_map_url.read().await.is_some() {
        let _ = load_or_fetch_hls_map(&state).await;
    }

    let total = state.segment_count;
    let next_idx = Arc::new(AtomicUsize::new(0));
    let any_failed = Arc::new(AtomicBool::new(false));
    let reached_end = Arc::new(AtomicBool::new(false));

    let mut handles = Vec::new();
    for _ in 0..3 {
        let st = Arc::clone(&state);
        let idx_counter = Arc::clone(&next_idx);
        let fail_flag = Arc::clone(&any_failed);
        let end_flag = Arc::clone(&reached_end);
        handles.push(tokio::spawn(async move {
            loop {
                if st.cancelled.load(Ordering::Acquire) {
                    break;
                }
                let full = st.target_full.load(Ordering::Acquire);
                let limit = if full { total } else { total.min(2) };
                let i = idx_counter.fetch_add(1, Ordering::Relaxed);
                if i >= limit {
                    if full || limit >= total {
                        end_flag.store(true, Ordering::Release);
                    }
                    break;
                }
                if load_or_fetch_hls_segment(&st, i).await.is_err() {
                    fail_flag.store(true, Ordering::Release);
                }
            }
        }));
    }

    for h in handles {
        let _ = h.await;
    }

    if !state.cancelled.load(Ordering::Acquire) {
        if any_failed.load(Ordering::Acquire) {
            state.failed.store(true, Ordering::Release);
        } else if reached_end.load(Ordering::Acquire) && state.target_full.load(Ordering::Acquire) {
            state.completed.store(true, Ordering::Release);
        }
    }
}

async fn register_hls_proxy_stream(
    resolved: ResolvedHlsStream,
    target_full: bool,
) -> Result<AudioStreamInfo> {
    let port = ensure_local_proxy().await?;
    let cache_dir = get_stream_cache_dir();
    let token_id = PROXY_COUNTER.fetch_add(1, Ordering::Relaxed);
    let hls_dir = cache_dir.join(format!("hls_{}", token_id));
    fs::create_dir_all(&hls_dir)
        .await
        .context("Gagal membuat folder cache HLS")?;

    // Save already-verified init map, first segment, and last segment immediately (zero duplicate download!)
    if let Some(ref map_bytes) = resolved.init_map_bytes {
        let _ = fs::write(hls_dir.join("init_map.bin"), map_bytes).await;
    }
    if !resolved.first_seg_bytes.is_empty() {
        let _ = fs::write(hls_dir.join("seg_00000.bin"), &resolved.first_seg_bytes).await;
    }
    let seg_count = resolved.segments.len();
    if seg_count > 1 {
        if let Some(ref last_bytes) = resolved.last_seg_bytes {
            if !last_bytes.is_empty() {
                let _ = fs::write(
                    hls_dir.join(format!("seg_{:05}.bin", seg_count - 1)),
                    last_bytes,
                )
                .await;
            }
        }
    }

    let spawn_bg = seg_count > 1;
    let state = Arc::new(HlsCacheState {
        token_id,
        video_id: resolved.video_id,
        dir_path: hls_dir,
        created_at: Instant::now(),
        user_agent: RwLock::new(resolved.user_agent),
        init_map_url: RwLock::new(resolved.init_map_url),
        init_map_range: RwLock::new(resolved.init_map_range),
        segments: RwLock::new(resolved.segments),
        segment_count: seg_count,
        target_duration: resolved.target_duration.max(4),
        seg_ext: resolved.seg_ext,
        in_flight: Mutex::new(HashMap::new()),
        refresh_lock: Mutex::new(()),
        completed: AtomicBool::new(seg_count <= 1),
        failed: AtomicBool::new(false),
        cancelled: AtomicBool::new(false),
        target_full: AtomicBool::new(target_full),
        prefetch_running: AtomicBool::new(spawn_bg),
    });

    {
        let mut map = get_hls_store().write().await;
        while map.len() >= 24 {
            if let Some(&oldest_key) = map.keys().min() {
                if let Some(removed) = map.remove(&oldest_key) {
                    removed.cancelled.store(true, Ordering::Release);
                    let _ = fs::remove_dir_all(&removed.dir_path).await;
                }
            } else {
                break;
            }
        }
        map.insert(token_id, Arc::clone(&state));
    }

    if spawn_bg {
        tokio::spawn(background_prefetch_hls(Arc::clone(&state)));
    }

    let local_m3u8 = format!("http://127.0.0.1:{}/hls/{}/index.m3u8", port, token_id);
    Ok(AudioStreamInfo {
        url: local_m3u8,
        mime: "application/x-mpegURL".to_string(),
        bitrate: 128000,
        extension: "m3u8".to_string(),
        user_agent: "Rustify/3.5".to_string(),
    })
}

async fn write_bytes_with_optional_range(
    socket: &mut TcpStream,
    method: &str,
    content_type: &str,
    bytes: &[u8],
    range_header: Option<&str>,
) -> Result<()> {
    let total = bytes.len() as u64;
    if total == 0 {
        let hdr = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            content_type
        );
        socket.write_all(hdr.as_bytes()).await?;
        let _ = socket.flush().await;
        return Ok(());
    }

    if let Some(rh) = range_header {
        if let Some((start, end)) = parse_range_header(rh, total) {
            if start < total && start <= end {
                let slice = &bytes[start as usize..=end as usize];
                let hdr = format!(
                    "HTTP/1.1 206 Partial Content\r\nContent-Type: {}\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\nContent-Range: bytes {}-{}/{}\r\nConnection: close\r\n\r\n",
                    content_type,
                    slice.len(),
                    start,
                    end,
                    total
                );
                socket.write_all(hdr.as_bytes()).await?;
                if !method.eq_ignore_ascii_case("HEAD") {
                    socket.write_all(slice).await?;
                }
                let _ = socket.flush().await;
                return Ok(());
            }
        }
    }

    let hdr = format!(
        "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        content_type, total
    );
    socket.write_all(hdr.as_bytes()).await?;
    if !method.eq_ignore_ascii_case("HEAD") {
        socket.write_all(bytes).await?;
    }
    let _ = socket.flush().await;
    Ok(())
}

async fn handle_hls_proxy_request(
    mut socket: TcpStream,
    method: &str,
    path: &str,
    range_header: Option<&str>,
) -> Result<()> {
    let clean_path = path.split('?').next().unwrap_or(path);
    let parts: Vec<&str> = clean_path.trim_start_matches('/').split('/').collect();
    if parts.len() < 3 || parts[0] != "hls" {
        let _ = socket
            .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            .await;
        return Ok(());
    }

    let token_id: u64 = match parts[1].parse() {
        Ok(id) => id,
        Err(_) => {
            let _ = socket
                .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                .await;
            return Ok(());
        }
    };

    let state = {
        let map = get_hls_store().read().await;
        match map.get(&token_id).cloned() {
            Some(s) => s,
            None => {
                let _ = socket
                    .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                    .await;
                return Ok(());
            }
        }
    };

    let resource = parts[2];

    if resource == "index.m3u8" {
        let port = PROXY_PORT.get().copied().unwrap_or(80);
        let has_map = state.init_map_url.read().await.is_some();
        let segs_snapshot = state.segments.read().await.clone();

        let mut m3u8 = String::with_capacity(segs_snapshot.len() * 80 + 256);
        m3u8.push_str("#EXTM3U\n");
        m3u8.push_str("#EXT-X-VERSION:7\n");
        m3u8.push_str(&format!("#EXT-X-TARGETDURATION:{}\n", state.target_duration));
        m3u8.push_str("#EXT-X-MEDIA-SEQUENCE:0\n");
        m3u8.push_str("#EXT-X-PLAYLIST-TYPE:VOD\n");
        if has_map {
            m3u8.push_str(&format!(
                "#EXT-X-MAP:URI=\"http://127.0.0.1:{}/hls/{}/map.m4s\"\n",
                port, token_id
            ));
        }
        for (i, seg) in segs_snapshot.iter().enumerate() {
            m3u8.push_str(&format!("#EXTINF:{:.3},\n", seg.duration));
            m3u8.push_str(&format!(
                "http://127.0.0.1:{}/hls/{}/seg_{}.{}\n",
                port, token_id, i, state.seg_ext
            ));
        }
        m3u8.push_str("#EXT-X-ENDLIST\n");

        return write_bytes_with_optional_range(
            &mut socket,
            method,
            "application/vnd.apple.mpegurl",
            m3u8.as_bytes(),
            None,
        )
        .await;
    }

    if resource.starts_with("map.") {
        match load_or_fetch_hls_map(&state).await {
            Ok(bytes) => {
                return write_bytes_with_optional_range(
                    &mut socket,
                    method,
                    "audio/mp4",
                    &bytes,
                    range_header,
                )
                .await;
            }
            Err(_) => {
                let _ = socket
                    .write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                    .await;
            }
        }
        return Ok(());
    }

    if let Some(rest) = resource.strip_prefix("seg_") {
        let idx_str = rest.split('.').next().unwrap_or("");
        if let Ok(seg_idx) = idx_str.parse::<usize>() {
            match load_or_fetch_hls_segment(&state, seg_idx).await {
                Ok(bytes) => {
                    let ct = match state.seg_ext.as_str() {
                        "m4s" | "m4a" => "audio/mp4",
                        "aac" => "audio/aac",
                        _ => "video/mp2t",
                    };
                    return write_bytes_with_optional_range(
                        &mut socket,
                        method,
                        ct,
                        &bytes,
                        range_header,
                    )
                    .await;
                }
                Err(_) => {
                    let _ = socket
                        .write_all(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                        .await;
                    return Ok(());
                }
            }
        }
    }

    let _ = socket
        .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        .await;
    Ok(())
}

// =========================================================================
// Direct Progressive Disk-Cache Local Proxy
// =========================================================================

async fn background_prefetch_track(
    state: Arc<TrackCacheState>,
    mut initial_stream: Option<InitialHeadStream>,
) {
    let _running_guard = RunningFlagGuard(&state.prefetch_running);
    if state.cancelled.load(Ordering::Acquire) {
        return;
    }

    let http = match get_http_client() {
        Ok(c) => c,
        Err(_) => {
            state.failed.store(true, Ordering::Release);
            state.notify.notify_waiters();
            return;
        }
    };

    if state.cache_path.parent().is_some() {
        if let Some(parent) = state.cache_path.parent() {
            let _ = fs::create_dir_all(parent).await;
        }
    }

    let mut file = match OpenOptions::new()
        .create(true)
        .write(true)
        .open(&state.cache_path)
        .await
    {
        Ok(f) => f,
        Err(_) => {
            state.failed.store(true, Ordering::Release);
            state.notify.notify_waiters();
            return;
        }
    };

    let mem_len = state.head_mem.len() as u64;
    let file_len = file.metadata().await.map(|m| m.len()).unwrap_or(0);
    if file_len < mem_len && !state.head_mem.is_empty() {
        if file.seek(SeekFrom::Start(0)).await.is_err()
            || file.write_all(&state.head_mem).await.is_err()
        {
            state.failed.store(true, Ordering::Release);
            state.notify.notify_waiters();
            return;
        }
    }

    let mut cursor = state.downloaded.load(Ordering::Acquire).max(mem_len);
    if file.seek(SeekFrom::Start(cursor)).await.is_err() {
        state.failed.store(true, Ordering::Release);
        state.notify.notify_waiters();
        return;
    }

    if let Some(mut init) = initial_stream.take() {
        let end_target = init.stream_end.min(state.total_len.saturating_sub(1));
        while cursor <= end_target && !state.cancelled.load(Ordering::Acquire) {
            match tokio::time::timeout(Duration::from_secs(8), init.resp.chunk()).await {
                Ok(Ok(Some(bytes))) => {
                    if bytes.is_empty() {
                        continue;
                    }
                    let need = (end_target - cursor + 1) as usize;
                    let take = bytes.len().min(need);
                    if file.write_all(&bytes[..take]).await.is_err() {
                        state.failed.store(true, Ordering::Release);
                        state.notify.notify_waiters();
                        return;
                    }
                    cursor += take as u64;
                    state.downloaded.store(cursor, Ordering::Release);
                    state.notify.notify_waiters();
                    if !state.target_full.load(Ordering::Acquire) && cursor >= 262_144 {
                        break;
                    }
                }
                _ => break,
            }
        }
        let _ = file.flush().await;
    }

    if state.cancelled.load(Ordering::Acquire) {
        return;
    }
    if cursor >= state.total_len {
        state.completed.store(true, Ordering::Release);
        state.notify.notify_waiters();
        return;
    }
    if !state.target_full.load(Ordering::Acquire) {
        return;
    }

    let mut failed_clients: Vec<String> = Vec::new();
    let chunk_size: u64 = 262_144;

    while cursor < state.total_len {
        if state.cancelled.load(Ordering::Acquire) {
            return;
        }
        if !state.target_full.load(Ordering::Acquire) && cursor >= 262_144 {
            return;
        }

        let chunk_end = (cursor + chunk_size - 1).min(state.total_len - 1);
        let mut chunk_ok = false;

        for attempt in 1..=6u32 {
            if state.cancelled.load(Ordering::Acquire) {
                return;
            }
            let src = state.source.read().await.clone();

            match open_range_response(
                &http,
                &src.url,
                &src.user_agent,
                cursor,
                chunk_end,
                src.use_range_query,
            )
            .await
            {
                Ok(resp) => {
                    let mut byte_stream = resp.bytes_stream();
                    let mut got_any = false;
                    let mut stream_broken = false;

                    while cursor <= chunk_end {
                        if state.cancelled.load(Ordering::Acquire) {
                            return;
                        }
                        match tokio::time::timeout(Duration::from_secs(10), byte_stream.next())
                            .await
                        {
                            Ok(Some(Ok(bytes))) => {
                                if bytes.is_empty() {
                                    continue;
                                }
                                let need = (chunk_end - cursor + 1) as usize;
                                let take = bytes.len().min(need);
                                if file.write_all(&bytes[..take]).await.is_err() {
                                    state.failed.store(true, Ordering::Release);
                                    state.notify.notify_waiters();
                                    return;
                                }
                                cursor += take as u64;
                                got_any = true;
                                state.downloaded.store(cursor, Ordering::Release);
                                state.notify.notify_waiters();
                            }
                            Ok(Some(Err(_))) => {
                                stream_broken = true;
                                break;
                            }
                            Ok(None) => break,
                            Err(_) => {
                                stream_broken = true;
                                break;
                            }
                        }
                    }

                    let _ = file.flush().await;
                    if cursor > chunk_end || (got_any && !stream_broken) {
                        chunk_ok = true;
                        break;
                    }
                }
                Err(_) => {}
            }

            if attempt >= 2 {
                let current_label = state.source.read().await.client_label.clone();
                if !failed_clients.contains(&current_label) {
                    failed_clients.push(current_label);
                }

                let skip_slice: &[String] = if attempt <= 4 { &failed_clients } else { &[] };
                if let Ok(fresh) =
                    resolve_direct_stream(&state.video_id, Some(state.itag), skip_slice).await
                {
                    if fresh.total_len == state.total_len {
                        let mut w = state.source.write().await;
                        *w = StreamSourceInfo {
                            url: fresh.url,
                            user_agent: fresh.user_agent,
                            client_label: fresh.client_label,
                            use_range_query: fresh.use_range_query,
                        };
                    }
                }
            }

            tokio::time::sleep(Duration::from_millis(250 * attempt as u64)).await;
        }

        if !chunk_ok {
            state.failed.store(true, Ordering::Release);
            state.notify.notify_waiters();
            return;
        }
    }

    let _ = file.flush().await;
    state.completed.store(true, Ordering::Release);
    state.notify.notify_waiters();
}

async fn stream_direct_range_to_socket(
    http: &reqwest::Client,
    state: &Arc<TrackCacheState>,
    socket: &mut TcpStream,
    start: u64,
    end: u64,
) -> Result<u64> {
    let mut cursor = start;
    let chunk_size: u64 = 131_072;
    let mut failed_clients: Vec<String> = Vec::new();

    while cursor <= end {
        if state.downloaded.load(Ordering::Acquire) > cursor {
            return Ok(cursor);
        }

        let chunk_end = (cursor + chunk_size - 1).min(end);
        let mut ok = false;

        for attempt in 1..=4u32 {
            let src = state.source.read().await.clone();
            if let Ok(resp) = open_range_response(
                &http,
                &src.url,
                &src.user_agent,
                cursor,
                chunk_end,
                src.use_range_query,
            )
            .await
            {
                let mut byte_stream = resp.bytes_stream();
                let mut got_any = false;
                while cursor <= chunk_end {
                    match tokio::time::timeout(Duration::from_secs(10), byte_stream.next()).await {
                        Ok(Some(Ok(bytes))) => {
                            if bytes.is_empty() {
                                continue;
                            }
                            let need = (chunk_end - cursor + 1) as usize;
                            let take = bytes.len().min(need);
                            if socket.write_all(&bytes[..take]).await.is_err() {
                                return Ok(cursor);
                            }
                            cursor += take as u64;
                            got_any = true;
                        }
                        Ok(None) => break,
                        _ => break,
                    }
                }
                if cursor > chunk_end || got_any {
                    ok = true;
                    break;
                }
            }

            if attempt >= 2 {
                let lbl = state.source.read().await.client_label.clone();
                if !failed_clients.contains(&lbl) {
                    failed_clients.push(lbl);
                }
                let skip_slice: &[String] = if attempt <= 3 { &failed_clients } else { &[] };
                if let Ok(fresh) =
                    resolve_direct_stream(&state.video_id, Some(state.itag), skip_slice).await
                {
                    if fresh.total_len == state.total_len {
                        let mut w = state.source.write().await;
                        *w = StreamSourceInfo {
                            url: fresh.url,
                            user_agent: fresh.user_agent,
                            client_label: fresh.client_label,
                            use_range_query: fresh.use_range_query,
                        };
                    }
                }
            }
            tokio::time::sleep(Duration::from_millis(200 * attempt as u64)).await;
        }

        if !ok {
            return Err(anyhow!("gagal streaming range langsung"));
        }
    }

    Ok(cursor)
}

async fn handle_proxy_connection(mut socket: TcpStream) -> Result<()> {
    let (method, path, range_header) = {
        let mut reader = BufReader::new(&mut socket);
        let mut req_line = String::new();
        if reader.read_line(&mut req_line).await? == 0 {
            return Ok(());
        }
        let mut parts = req_line.split_whitespace();
        let method = parts.next().unwrap_or("GET").to_string();
        let path = parts.next().unwrap_or("/").to_string();

        let mut range_hdr: Option<String> = None;
        loop {
            let mut line = String::new();
            let n = reader.read_line(&mut line).await?;
            if n == 0 || line == "\r\n" || line == "\n" {
                break;
            }
            if let Some((k, v)) = line.split_once(':') {
                if k.trim().eq_ignore_ascii_case("range") {
                    range_hdr = Some(v.trim().to_string());
                }
            }
        }
        (method, path, range_hdr)
    };

    if path.starts_with("/hls/") {
        return handle_hls_proxy_request(socket, &method, &path, range_header.as_deref()).await;
    }

    let token_str = path
        .trim_start_matches("/stream/")
        .split('?')
        .next()
        .unwrap_or("")
        .split('.')
        .next()
        .unwrap_or("");

    let token_id: u64 = match token_str.parse() {
        Ok(id) => id,
        Err(_) => {
            let _ = socket
                .write_all(
                    b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                )
                .await;
            return Ok(());
        }
    };

    let state = {
        let map = get_proxy_store().read().await;
        match map.get(&token_id).cloned() {
            Some(s) => s,
            None => {
                let _ = socket
                    .write_all(
                        b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    )
                    .await;
                return Ok(());
            }
        }
    };

    let http = get_http_client()?;

    if state.total_len == 0 {
        let src = state.source.read().await.clone();
        let mut req = http.get(&src.url);
        if !src.user_agent.is_empty() {
            req = req.header("User-Agent", &src.user_agent);
        }
        let resp = req.send().await?;
        if !(resp.status().is_success() || resp.status().as_u16() == 206) {
            let _ = socket
                .write_all(
                    b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                )
                .await;
            return Ok(());
        }
        let header = format!(
            "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nConnection: close\r\n\r\n",
            state.clean_mime
        );
        socket.write_all(header.as_bytes()).await?;
        if method.eq_ignore_ascii_case("HEAD") {
            let _ = socket.flush().await;
            return Ok(());
        }
        let mut byte_stream = resp.bytes_stream();
        while let Some(chunk_res) = byte_stream.next().await {
            let bytes = chunk_res?;
            if socket.write_all(&bytes).await.is_err() {
                return Ok(());
            }
        }
        let _ = socket.flush().await;
        return Ok(());
    }

    let (start, end, is_partial) = match range_header {
        Some(ref rh) => match parse_range_header(rh, state.total_len) {
            Some((s, e)) if s < state.total_len && s <= e => (s, e, true),
            _ => {
                let resp_416 = format!(
                    "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    state.total_len
                );
                let _ = socket.write_all(resp_416.as_bytes()).await;
                return Ok(());
            }
        },
        None => (0, state.total_len - 1, false),
    };

    let content_len = end - start + 1;
    let header = if is_partial {
        format!(
            "HTTP/1.1 206 Partial Content\r\nContent-Type: {}\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\nContent-Range: bytes {}-{}/{}\r\nConnection: close\r\n\r\n",
            state.clean_mime, content_len, start, end, state.total_len
        )
    } else {
        format!(
            "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nAccept-Ranges: bytes\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            state.clean_mime, content_len
        )
    };

    socket.write_all(header.as_bytes()).await?;
    if method.eq_ignore_ascii_case("HEAD") {
        let _ = socket.flush().await;
        return Ok(());
    }

    let mut file_reader: Option<fs::File> = None;
    let mut cursor = start;
    let mut read_buf = vec![0u8; 32_768];
    let mut wait_cycles: u32 = 0;

    while cursor <= end {
        let mem_len = state.head_mem.len() as u64;
        if cursor < mem_len {
            wait_cycles = 0;
            let slice_end = (mem_len - 1).min(end) as usize;
            let slice = &state.head_mem[cursor as usize..=slice_end];
            if socket.write_all(slice).await.is_err() {
                return Ok(());
            }
            cursor = (slice_end as u64) + 1;
            continue;
        }

        let avail = state.downloaded.load(Ordering::Acquire);

        if cursor < avail {
            wait_cycles = 0;
            if file_reader.is_none() {
                match fs::File::open(&state.cache_path).await {
                    Ok(f) => file_reader = Some(f),
                    Err(_) => {
                        match stream_direct_range_to_socket(&http, &state, &mut socket, cursor, end)
                            .await
                        {
                            Ok(new_cursor) => {
                                if new_cursor <= cursor {
                                    return Ok(());
                                }
                                cursor = new_cursor;
                                continue;
                            }
                            Err(_) => return Ok(()),
                        }
                    }
                }
            }
            if let Some(ref mut fr) = file_reader {
                let to_read = (avail - cursor)
                    .min(end - cursor + 1)
                    .min(read_buf.len() as u64) as usize;
                fr.seek(SeekFrom::Start(cursor)).await?;
                let n = fr.read(&mut read_buf[..to_read]).await?;
                if n == 0 {
                    tokio::time::sleep(Duration::from_millis(15)).await;
                    continue;
                }
                if socket.write_all(&read_buf[..n]).await.is_err() {
                    return Ok(());
                }
                cursor += n as u64;
                continue;
            }
        }

        let bg_failed = state.failed.load(Ordering::Acquire);
        let bg_done = state.completed.load(Ordering::Acquire);
        let far_ahead = cursor > avail.saturating_add(65_536);

        if bg_failed || bg_done || far_ahead || wait_cycles >= 10 {
            wait_cycles = 0;
            match stream_direct_range_to_socket(&http, &state, &mut socket, cursor, end).await {
                Ok(new_cursor) => {
                    if new_cursor <= cursor {
                        return Ok(());
                    }
                    cursor = new_cursor;
                    continue;
                }
                Err(_) => return Ok(()),
            }
        }

        wait_cycles += 1;
        let notified = state.notify.notified();
        tokio::pin!(notified);
        notified.as_mut().enable();
        if state.downloaded.load(Ordering::Acquire) > cursor {
            continue;
        }
        let _ = tokio::time::timeout(Duration::from_millis(60), notified).await;
    }

    let _ = socket.flush().await;
    Ok(())
}

async fn prune_old_stream_cache(keep_max: usize) {
    let active_paths: std::collections::HashSet<PathBuf> = {
        let map = get_proxy_store().read().await;
        map.values().map(|s| s.cache_path.clone()).collect()
    };

    let cache_dir = get_stream_cache_dir();
    let mut entries = match fs::read_dir(&cache_dir).await {
        Ok(e) => e,
        Err(_) => return,
    };

    let mut files: Vec<(std::time::SystemTime, PathBuf)> = Vec::new();
    while let Ok(Some(entry)) = entries.next_entry().await {
        let path = entry.path();
        if active_paths.contains(&path) {
            continue;
        }
        if let Ok(meta) = entry.metadata().await {
            if meta.is_file() {
                let mtime = meta.modified().unwrap_or(std::time::UNIX_EPOCH);
                files.push((mtime, path));
            }
        }
    }

    if files.len() <= keep_max {
        return;
    }
    files.sort_by_key(|(t, _)| *t);
    let to_remove = files.len() - keep_max;
    for (_, path) in files.into_iter().take(to_remove) {
        let _ = fs::remove_file(path).await;
    }
}

async fn register_proxy_stream(
    resolved: ResolvedDirectStream,
    target_full: bool,
) -> Result<AudioStreamInfo> {
    let port = ensure_local_proxy().await?;
    let cache_dir = get_stream_cache_dir();

    let token_id = PROXY_COUNTER.fetch_add(1, Ordering::Relaxed);
    let cache_path = cache_dir.join(format!("track_{}.{}", token_id, resolved.extension));

    let safe_ua = if resolved.user_agent.is_empty() {
        "Rustify/3.5".to_string()
    } else {
        resolved.user_agent.clone()
    };

    let head_mem = Arc::new(resolved.head_bytes);
    let initial_downloaded = head_mem.len() as u64;
    let is_already_complete =
        resolved.total_len > 0 && initial_downloaded >= resolved.total_len;

    let initial_stream = if let Some(slot) = resolved.initial_stream {
        slot.lock().await.take()
    } else {
        None
    };

    let should_spawn = resolved.total_len > 0
        && !is_already_complete
        && (target_full || initial_stream.is_some());

    let state = Arc::new(TrackCacheState {
        token_id,
        video_id: resolved.video_id,
        cache_path: cache_path.clone(),
        head_mem: Arc::clone(&head_mem),
        mime: resolved.mime.clone(),
        clean_mime: resolved.clean_mime,
        extension: resolved.extension.clone(),
        bitrate: resolved.bitrate,
        itag: resolved.itag,
        total_len: resolved.total_len,
        created_at: Instant::now(),
        downloaded: AtomicU64::new(initial_downloaded),
        completed: AtomicBool::new(is_already_complete),
        failed: AtomicBool::new(false),
        cancelled: AtomicBool::new(false),
        target_full: AtomicBool::new(target_full),
        prefetch_running: AtomicBool::new(should_spawn),
        notify: Notify::new(),
        source: RwLock::new(StreamSourceInfo {
            url: resolved.url,
            user_agent: resolved.user_agent,
            client_label: resolved.client_label,
            use_range_query: resolved.use_range_query,
        }),
    });

    {
        let mut map = get_proxy_store().write().await;
        while map.len() >= 48 {
            if let Some(&oldest_key) = map.keys().min() {
                if let Some(removed) = map.remove(&oldest_key) {
                    removed.cancelled.store(true, Ordering::Release);
                    let _ = fs::remove_file(&removed.cache_path).await;
                }
            } else {
                break;
            }
        }
        map.insert(token_id, Arc::clone(&state));
    }

    if should_spawn {
        tokio::spawn(background_prefetch_track(Arc::clone(&state), initial_stream));
    } else if !head_mem.is_empty() {
        tokio::spawn(async move {
            if let Some(parent) = cache_path.parent() {
                let _ = fs::create_dir_all(parent).await;
            }
            let _ = fs::write(&cache_path, &*head_mem).await;
        });
    }
    tokio::spawn(prune_old_stream_cache(32));

    let local_url = format!(
        "http://127.0.0.1:{}/stream/{}.{}",
        port, token_id, resolved.extension
    );
    Ok(AudioStreamInfo {
        url: local_url,
        mime: resolved.mime,
        bitrate: resolved.bitrate,
        extension: resolved.extension,
        user_agent: safe_ua,
    })
}

pub(crate) async fn try_copy_completed_cache(
    video_id: &str,
    save_dir: &Path,
) -> Option<(PathBuf, u64)> {
    let direct_candidate = {
        let map = get_proxy_store().read().await;
        map.values()
            .find(|s| s.video_id == video_id && s.completed.load(Ordering::Acquire))
            .cloned()
    };

    if let Some(state) = direct_candidate {
        if state.cache_path.exists() {
            if let Ok(meta) = fs::metadata(&state.cache_path).await {
                if meta.len() >= 4096 && (state.total_len == 0 || meta.len() >= state.total_len) {
                    if fs::create_dir_all(save_dir).await.is_ok() {
                        let final_path = save_dir.join(format!("{}.{}", video_id, state.extension));
                        if fs::copy(&state.cache_path, &final_path).await.is_ok() {
                            return Some((final_path, meta.len()));
                        }
                    }
                }
            }
        }
    }

    let hls_candidate = {
        let map = get_hls_store().read().await;
        map.values()
            .find(|s| s.video_id == video_id && s.completed.load(Ordering::Acquire))
            .cloned()
    };

    if let Some(hls) = hls_candidate {
        if fs::create_dir_all(save_dir).await.is_ok() {
            let has_map = hls.init_map_url.read().await.is_some();
            let ext = if has_map || hls.seg_ext == "m4s" {
                "m4a"
            } else {
                hls.seg_ext.as_str()
            };
            let part_path = save_dir.join(format!("{}.{}.merge", video_id, ext));
            let final_path = save_dir.join(format!("{}.{}", video_id, ext));
            if let Ok(mut out) = fs::File::create(&part_path).await {
                let mut total: u64 = 0;
                let mut ok = true;
                if has_map {
                    if let Ok(mb) = fs::read(hls.dir_path.join("init_map.bin")).await {
                        if out.write_all(&mb).await.is_ok() {
                            total += mb.len() as u64;
                        } else {
                            ok = false;
                        }
                    }
                }
                if ok {
                    for i in 0..hls.segment_count {
                        match fs::read(hls.dir_path.join(format!("seg_{:05}.bin", i))).await {
                            Ok(sb) if !sb.is_empty() => {
                                if out.write_all(&sb).await.is_ok() {
                                    total += sb.len() as u64;
                                } else {
                                    ok = false;
                                    break;
                                }
                            }
                            _ => {
                                ok = false;
                                break;
                            }
                        }
                    }
                }
                let _ = out.flush().await;
                drop(out);
                if ok && total >= 4096 && fs::rename(&part_path, &final_path).await.is_ok() {
                    return Some((final_path, total));
                }
                let _ = fs::remove_file(&part_path).await;
            }
        }
    }

    None
}

pub async fn invalidate_stream_cache(video_id: String) -> Result<()> {
    let removed_files: Vec<PathBuf> = {
        let mut map = get_proxy_store().write().await;
        let keys: Vec<u64> = map
            .iter()
            .filter(|(_, s)| s.video_id == video_id)
            .map(|(&k, _)| k)
            .collect();
        let mut paths = Vec::new();
        for k in keys {
            if let Some(st) = map.remove(&k) {
                st.cancelled.store(true, Ordering::Release);
                paths.push(st.cache_path.clone());
            }
        }
        paths
    };
    for p in removed_files {
        let _ = fs::remove_file(p).await;
    }

    let removed_dirs: Vec<PathBuf> = {
        let mut map = get_hls_store().write().await;
        let keys: Vec<u64> = map
            .iter()
            .filter(|(_, s)| s.video_id == video_id)
            .map(|(&k, _)| k)
            .collect();
        let mut dirs = Vec::new();
        for k in keys {
            if let Some(st) = map.remove(&k) {
                st.cancelled.store(true, Ordering::Release);
                dirs.push(st.dir_path.clone());
            }
        }
        dirs
    };
    for d in removed_dirs {
        let _ = fs::remove_dir_all(d).await;
    }

    Ok(())
}

pub fn init_youtube_client(cache_dir: String) -> Result<()> {
    let _ = CACHE_ROOT.set(PathBuf::from(&cache_dir));
    if CLIENT.get().is_some() {
        return Ok(());
    }
    let rp = RustyPipe::builder()
        .storage_dir(cache_dir)
        .build()
        .context("Gagal menginisialisasi RustyPipe client")?;
    let _ = CLIENT.set(rp);
    Ok(())
}

pub(crate) fn get_client() -> Result<&'static RustyPipe> {
    CLIENT
        .get()
        .ok_or_else(|| anyhow!("RustyPipe belum diinisialisasi. Panggil init_youtube_client dulu."))
}

pub(crate) fn map_track(track: TrackItem) -> SongItem {
    let artist = if track.artists.is_empty() {
        "Unknown Artist".to_string()
    } else {
        track
            .artists
            .into_iter()
            .map(|a| a.name)
            .collect::<Vec<_>>()
            .join(", ")
    };

    let thumbnail_url = track
        .cover
        .into_iter()
        .max_by_key(|c| c.width)
        .map(|c| hd_image(c.url))
        .unwrap_or_else(|| format!("https://i.ytimg.com/vi/{}/hqdefault.jpg", track.id));

    SongItem {
        id: track.id,
        title: track.name,
        artist,
        album: track.album.map(|a| a.name),
        thumbnail_url,
        duration_secs: track.duration.unwrap_or(0),
    }
}

pub async fn search_music(query: String) -> Result<Vec<SongItem>> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }

    let rp = get_client()?;
    let results = rp
        .query()
        .music_search_tracks(trimmed)
        .await
        .context("Pencarian YouTube Music gagal")?;

    let songs = results.items.items.into_iter().map(map_track).collect();
    Ok(songs)
}

/// Lagu serupa (radio YouTube Music) untuk putar otomatis.
pub async fn get_related_tracks(video_id: String) -> Result<Vec<SongItem>> {
    let rp = get_client()?;
    let radio = rp
        .query()
        .music_radio_track(&video_id)
        .await
        .context("Gagal memuat lagu serupa")?;
    Ok(radio.items.into_iter().map(map_track).collect())
}

pub async fn get_search_suggestions(query: String) -> Result<Vec<String>> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }

    let rp = get_client()?;
    let suggestions = rp
        .query()
        .search_suggestion(trimmed)
        .await
        .unwrap_or_default();
    Ok(suggestions)
}

fn extension_from_mime(mime: &str) -> String {
    if mime.contains("mp4") || mime.contains("m4a") {
        "m4a".to_string()
    } else if mime.contains("webm") {
        "webm".to_string()
    } else {
        "m4a".to_string()
    }
}

fn clean_mime_type(mime: &str) -> &'static str {
    if mime.contains("mp4") || mime.contains("m4a") {
        "audio/mp4"
    } else if mime.contains("webm") {
        "audio/webm"
    } else {
        "audio/mp4"
    }
}

fn codec_priority(mime: &str, itag: u64, preferred_itag: Option<u64>) -> Option<u32> {
    if !mime.starts_with("audio/") {
        return None;
    }
    if mime.contains("ec-3")
        || mime.contains("ac-3")
        || mime.contains("ac-4")
        || mime.contains("iamf")
    {
        return None;
    }
    if let Some(pref) = preferred_itag {
        if pref > 0 && itag == pref {
            return Some(500);
        }
    }
    match itag {
        140 => Some(100),
        141 => Some(95),
        251 => Some(90),
        250 => Some(85),
        139 => Some(80),
        249 => Some(75),
        _ => {
            if mime.contains("mp4a") {
                Some(70)
            } else if mime.contains("opus") {
                Some(65)
            } else if mime.contains("mp4") || mime.contains("webm") {
                Some(50)
            } else {
                None
            }
        }
    }
}

// =========================================================================
// HLS Manifest Parser (with #EXT-X-BYTERANGE) + First & Last Verification
// =========================================================================

fn extract_m3u8_attr(line: &str, key: &str) -> Option<String> {
    let needle = format!("{}=\"", key);
    let start = line.find(&needle)? + needle.len();
    let rest = &line[start..];
    let end = rest.find('"')?;
    let val = rest[..end].trim();
    if val.is_empty() {
        None
    } else {
        Some(val.to_string())
    }
}

fn extract_m3u8_num(line: &str, key: &str) -> Option<u64> {
    let needle = format!("{}=", key);
    let start = line.find(&needle)? + needle.len();
    let rest = &line[start..];
    let token = rest.split(',').next()?.trim().trim_matches('"');
    token.parse::<u64>().ok()
}

fn parse_hls_byterange(spec: &str, prev_end: Option<u64>) -> Option<(u64, u64)> {
    let cleaned = spec.trim().trim_matches('"');
    let mut parts = cleaned.splitn(2, '@');
    let length: u64 = parts.next()?.trim().parse().ok()?;
    if length == 0 {
        return None;
    }
    let offset: u64 = match parts.next() {
        Some(off_str) => off_str.trim().parse().ok()?,
        None => prev_end.map(|e| e + 1).unwrap_or(0),
    };
    Some((offset, offset + length - 1))
}

fn resolve_relative_url(base_url: &str, target: &str) -> String {
    let t = target.trim();
    if t.starts_with("http://") || t.starts_with("https://") {
        return t.to_string();
    }
    if t.starts_with("//") {
        return format!("https:{}", t);
    }
    if t.starts_with('/') {
        if let Some(scheme_end) = base_url.find("://") {
            let after_scheme = &base_url[scheme_end + 3..];
            if let Some(host_end) = after_scheme.find('/') {
                let origin = &base_url[..scheme_end + 3 + host_end];
                return format!("{}{}", origin, t);
            }
        }
        return format!("{}{}", base_url.trim_end_matches('/'), t);
    }
    let clean_base = base_url.split('?').next().unwrap_or(base_url);
    if let Some(slash_idx) = clean_base.rfind('/') {
        format!("{}{}", &clean_base[..=slash_idx], t)
    } else {
        format!("{}/{}", clean_base, t)
    }
}

fn select_best_hls_audio_playlist(master_m3u8: &str, base_url: &str) -> Option<String> {
    let mut audio_candidates: Vec<(i32, String)> = Vec::new();
    for raw_line in master_m3u8.lines() {
        let line = raw_line.trim();
        if line.starts_with("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            if let Some(uri) = extract_m3u8_attr(line, "URI") {
                let mut score: i32 = 10;
                if line.contains("DEFAULT=YES") {
                    score += 50;
                }
                if uri.contains("/itag/234/") || line.contains("GROUP-ID=\"234\"") {
                    score += 40;
                } else if uri.contains("/itag/140/") || line.contains("GROUP-ID=\"140\"") {
                    score += 45;
                } else if uri.contains("/itag/233/") || line.contains("GROUP-ID=\"233\"") {
                    score += 15;
                }
                audio_candidates.push((score, resolve_relative_url(base_url, &uri)));
            }
        }
    }

    if !audio_candidates.is_empty() {
        audio_candidates.sort_by(|a, b| b.0.cmp(&a.0));
        return Some(audio_candidates.remove(0).1);
    }

    let mut muxed: Vec<(u64, String)> = Vec::new();
    let lines: Vec<&str> = master_m3u8.lines().collect();
    for i in 0..lines.len() {
        let line = lines[i].trim();
        if line.starts_with("#EXT-X-STREAM-INF:") {
            let bw = extract_m3u8_num(line, "BANDWIDTH").unwrap_or(u64::MAX);
            for next in lines.iter().skip(i + 1) {
                let cand = next.trim();
                if !cand.is_empty() && !cand.starts_with('#') {
                    muxed.push((bw, resolve_relative_url(base_url, cand)));
                    break;
                }
            }
        }
    }
    muxed.sort_by_key(|(bw, _)| *bw);
    muxed.into_iter().next().map(|(_, u)| u)
}

fn detect_hls_seg_ext(sample: &[u8], has_init_map: bool) -> &'static str {
    if has_init_map
        || (sample.len() >= 8
            && (&sample[4..8] == b"ftyp" || &sample[4..8] == b"styp" || &sample[4..8] == b"moof"))
    {
        "m4s"
    } else if sample.first() == Some(&0x47) {
        "ts"
    } else if sample.starts_with(b"ID3")
        || (sample.len() >= 2 && sample[0] == 0xFF && (sample[1] & 0xF0) == 0xF0)
    {
        "aac"
    } else {
        "ts"
    }
}

async fn resolve_and_verify_hls(
    http: &reqwest::Client,
    video_id: &str,
    master_url: &str,
    user_agent: &str,
    client_label: &str,
) -> Result<ResolvedHlsStream> {
    let master_text = fetch_text_retry(http, master_url, user_agent).await?;
    if !master_text.contains("#EXTM3U") {
        return Err(anyhow!("HLS bukan M3U8"));
    }

    let media_url = if master_text.contains("#EXTINF:") {
        master_url.to_string()
    } else {
        select_best_hls_audio_playlist(&master_text, master_url)
            .ok_or_else(|| anyhow!("HLS tanpa track audio"))?
    };

    let media_text = if media_url == master_url {
        master_text
    } else {
        fetch_text_retry(http, &media_url, user_agent).await?
    };

    let mut init_map_url: Option<String> = None;
    let mut init_map_range: Option<(u64, u64)> = None;
    let mut segments: Vec<HlsSegmentSpec> = Vec::new();
    let mut target_duration: u32 = 6;
    let mut pending_dur: f64 = 5.0;
    let mut pending_range: Option<(u64, u64)> = None;
    let mut last_range_end: Option<u64> = None;

    for raw_line in media_text.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(rest) = line.strip_prefix("#EXT-X-TARGETDURATION:") {
            if let Ok(td) = rest.trim().parse::<u32>() {
                target_duration = td.max(2);
            }
            continue;
        }
        if line.starts_with("#EXT-X-MAP:") {
            if let Some(uri) = extract_m3u8_attr(line, "URI") {
                init_map_url = Some(resolve_relative_url(&media_url, &uri));
            }
            if let Some(br_attr) = extract_m3u8_attr(line, "BYTERANGE") {
                init_map_range = parse_hls_byterange(&br_attr, None);
            }
            continue;
        }
        if let Some(rest) = line.strip_prefix("#EXT-X-BYTERANGE:") {
            if let Some((s, e)) = parse_hls_byterange(rest, last_range_end) {
                pending_range = Some((s, e));
                last_range_end = Some(e);
            }
            continue;
        }
        if let Some(rest) = line.strip_prefix("#EXTINF:") {
            let num_str = rest.split(',').next().unwrap_or("5.0").trim();
            if let Ok(d) = num_str.parse::<f64>() {
                if d > 0.0 {
                    pending_dur = d;
                }
            }
            continue;
        }
        if line.starts_with('#') {
            continue;
        }
        segments.push(HlsSegmentSpec {
            duration: pending_dur,
            url: resolve_relative_url(&media_url, line),
            byte_range: pending_range.take(),
        });
    }

    if segments.is_empty() {
        return Err(anyhow!("HLS segmen kosong"));
    }

    // Verify FIRST segment and init map concurrently in 1 RTT without blocking on tail segment.
    let first_fut = async {
        let seg = fetch_segment_bytes_retry(
            http,
            &segments[0].url,
            segments[0].byte_range,
            user_agent,
        )
        .await
        .context("HLS segmen pertama 403")?;
        if seg.len() < 128 {
            return Err(anyhow!("HLS segmen pertama kosong"));
        }
        Ok(seg)
    };

    let map_fut = async {
        if let Some(ref map_u) = init_map_url {
            Ok(Some(
                fetch_segment_bytes_retry(http, map_u, init_map_range, user_agent).await?,
            ))
        } else {
            Ok(None)
        }
    };

    let (first_seg, init_map_bytes) = tokio::try_join!(first_fut, map_fut)?;

    let seg_ext = detect_hls_seg_ext(&first_seg, init_map_url.is_some()).to_string();

    Ok(ResolvedHlsStream {
        video_id: video_id.to_string(),
        master_url: master_url.to_string(),
        user_agent: user_agent.to_string(),
        client_label: client_label.to_string(),
        init_map_url,
        init_map_range,
        init_map_bytes,
        first_seg_bytes: first_seg,
        last_seg_bytes: None,
        segments,
        target_duration,
        seg_ext,
    })
}

// =========================================================================
// Direct Stream Probe (Concurrent Head + Tail Verification + Live Handoff)
// =========================================================================

struct ProbeOutcome {
    total_len: u64,
    head_bytes: Vec<u8>,
    use_range_query: bool,
    initial_stream: Option<Arc<Mutex<Option<InitialHeadStream>>>>,
}

async fn verify_tail_range(
    http: &reqwest::Client,
    url: &str,
    user_agent: &str,
    total_len: u64,
) -> Result<bool> {
    let tail_start = total_len.saturating_sub(1024);
    let tail_end = total_len - 1;
    let range_hdr = format!("bytes={}-{}", tail_start, tail_end);

    let hdr_fut = async {
        let mut req = http.get(url).header("Range", &range_hdr);
        if !user_agent.is_empty() {
            req = req.header("User-Agent", user_agent);
        }
        let mut resp = req.send().await?;
        if resp.status().as_u16() != 206 {
            return Err(anyhow!("tail HTTP {}", resp.status().as_u16()));
        }
        let mut got = 0usize;
        while let Some(c) = resp.chunk().await? {
            got += c.len();
        }
        if got < 64 {
            return Err(anyhow!("tail kosong"));
        }
        Ok(())
    };

    if let Ok(Ok(())) = tokio::time::timeout(Duration::from_millis(2800), hdr_fut).await {
        return Ok(false);
    }

    if url.contains("googlevideo.com") && !url.contains("range=") {
        let sep = if url.contains('?') { '&' } else { '?' };
        let ranged_url = format!("{}{}range={}-{}", url, sep, tail_start, tail_end);
        let qry_fut = async {
            let mut req = http.get(&ranged_url);
            if !user_agent.is_empty() {
                req = req.header("User-Agent", user_agent);
            }
            let mut resp = req.send().await?;
            let st = resp.status().as_u16();
            if st != 200 && st != 206 {
                return Err(anyhow!("tail query HTTP {}", st));
            }
            let mut got = 0usize;
            while let Some(c) = resp.chunk().await? {
                got += c.len();
            }
            if got < 64 {
                return Err(anyhow!("tail query kosong"));
            }
            Ok(())
        };

        if let Ok(Ok(())) = tokio::time::timeout(Duration::from_millis(2800), qry_fut).await {
            return Ok(true);
        }
    }

    Err(anyhow!("tail 403"))
}

async fn probe_stream_url_strict(
    http: &reqwest::Client,
    url: &str,
    user_agent: &str,
    fallback_len: u64,
    initial_chunk_bytes: u64,
    verify_tail: bool,
) -> Result<ProbeOutcome> {
    let req_end = initial_chunk_bytes.max(16_384).saturating_sub(1);
    let head_target = (initial_chunk_bytes as usize).clamp(16_384, 65_536);
    let range_hdr = format!("bytes=0-{}", req_end);

    let head_fut = async {
        let mut req = http.get(url).header("Range", &range_hdr);
        if !user_agent.is_empty() {
            req = req.header("User-Agent", user_agent);
        }
        let mut resp = req.send().await.context("koneksi probe gagal")?;

        let status = resp.status();
        if !(status.is_success() || status.as_u16() == 206) {
            return Err(anyhow!("HTTP {}", status.as_u16()));
        }

        if let Some(ct) = resp.headers().get("content-type") {
            if let Ok(ct_str) = ct.to_str() {
                if ct_str.contains("text/html") || ct_str.contains("application/json") {
                    return Err(anyhow!("bukan audio ({})", ct_str));
                }
            }
        }

        let mut total_len = fallback_len;
        if let Some(cr) = resp.headers().get("content-range") {
            if let Ok(cr_str) = cr.to_str() {
                if let Some(total_str) = cr_str.rsplit('/').next() {
                    if let Ok(parsed) = total_str.trim().parse::<u64>() {
                        if parsed > 0 {
                            total_len = parsed;
                        }
                    }
                }
            }
        } else if status.as_u16() == 200 {
            if let Some(cl) = resp.content_length() {
                if cl > 0 {
                    total_len = cl;
                }
            }
        }

        let mut head: Vec<u8> = Vec::with_capacity(head_target);
        let mut eof = false;
        loop {
            match resp.chunk().await.context("gagal baca byte probe")? {
                Some(chunk) => {
                    if chunk.is_empty() {
                        continue;
                    }
                    head.extend_from_slice(&chunk);
                    if head.len() >= head_target {
                        break;
                    }
                }
                None => {
                    eof = true;
                    break;
                }
            }
        }

        if head.len() < 32 {
            return Err(anyhow!("body kosong ({}B)", head.len()));
        }

        let is_mp4 = head.len() >= 8 && &head[4..8] == b"ftyp";
        let is_webm = head.starts_with(&[0x1A, 0x45, 0xDF, 0xA3]);
        let is_ogg = head.starts_with(b"OggS");
        if !(is_mp4 || is_webm || is_ogg) {
            return Err(anyhow!("header container tidak valid"));
        }

        let stream_end = if status.as_u16() == 200 && total_len > 0 {
            total_len - 1
        } else if total_len > 0 {
            req_end.min(total_len - 1)
        } else {
            req_end
        };

        let initial_stream = if !eof && (head.len() as u64) <= stream_end {
            Some(Arc::new(Mutex::new(Some(InitialHeadStream {
                resp,
                stream_end,
            }))))
        } else {
            None
        };

        Ok((total_len, head, initial_stream))
    };

    let timed_head = async {
        match tokio::time::timeout(Duration::from_millis(3200), head_fut).await {
            Ok(res) => res,
            Err(_) => Err(anyhow!("head probe timeout")),
        }
    };

    if !verify_tail {
        let (total_len, head, initial_stream) = timed_head.await?;
        return Ok(ProbeOutcome {
            total_len,
            head_bytes: head,
            use_range_query: false,
            initial_stream,
        });
    }

    if fallback_len > 65_536 {
        let ((total_len, head, initial_stream), use_range_query) = tokio::try_join!(
            timed_head,
            verify_tail_range(http, url, user_agent, fallback_len)
        )?;
        return Ok(ProbeOutcome {
            total_len,
            head_bytes: head,
            use_range_query,
            initial_stream,
        });
    }

    let (total_len, head, initial_stream) = timed_head.await?;
    let use_range_query = if total_len > 65_536 {
        verify_tail_range(http, url, user_agent, total_len).await?
    } else {
        false
    };

    Ok(ProbeOutcome {
        total_len,
        head_bytes: head,
        use_range_query,
        initial_stream,
    })
}

struct InnertubeResult {
    verified_stream: Option<ResolvedDirectStream>,
    verified_hls: Option<ResolvedHlsStream>,
    err_msg: String,
}

async fn try_innertube_client(
    http: &reqwest::Client,
    video_id: &str,
    cfg: &InnertubeClientCfg,
    preferred_itag: Option<u64>,
    visitor_data: Option<&str>,
    allow_hls: bool,
    initial_chunk_bytes: u64,
    verify_tail: bool,
) -> InnertubeResult {
    let make_err = |msg: String| InnertubeResult {
        verified_stream: None,
        verified_hls: None,
        err_msg: msg,
    };

    let mut client_obj = Map::new();
    client_obj.insert("clientName".to_string(), json!(cfg.client_name));
    client_obj.insert("clientVersion".to_string(), json!(cfg.client_version));
    client_obj.insert("osName".to_string(), json!(cfg.os_name));
    if !cfg.os_version.is_empty() {
        client_obj.insert("osVersion".to_string(), json!(cfg.os_version));
    }
    if let Some(make) = cfg.device_make {
        client_obj.insert("deviceMake".to_string(), json!(make));
    }
    if let Some(model) = cfg.device_model {
        client_obj.insert("deviceModel".to_string(), json!(model));
    }
    if let Some(sdk) = cfg.android_sdk {
        client_obj.insert("androidSdkVersion".to_string(), json!(sdk));
    }
    if let Some(vd) = visitor_data {
        client_obj.insert("visitorData".to_string(), json!(vd));
    }

    let mut context_obj = Map::new();
    context_obj.insert("client".to_string(), Value::Object(client_obj));
    if let Some(embed) = cfg.embed_url {
        context_obj.insert("thirdParty".to_string(), json!({ "embedUrl": embed }));
    }

    let payload = json!({
        "videoId": video_id,
        "context": Value::Object(context_obj),
        "contentCheckOk": true,
        "racyCheckOk": true
    });

    let mut req = http
        .post("https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false")
        .header("User-Agent", cfg.user_agent)
        .header("X-YouTube-Client-Name", cfg.header_client_name)
        .header("X-YouTube-Client-Version", cfg.client_version)
        .header("Content-Type", "application/json");
    if cfg.send_origin {
        req = req
            .header("Origin", "https://www.youtube.com")
            .header("Referer", format!("https://www.youtube.com/embed/{}", video_id));
    }
    if let Some(vd) = visitor_data {
        req = req.header("X-Goog-Visitor-Id", vd);
    }

    let resp =
        match tokio::time::timeout(Duration::from_millis(3200), req.json(&payload).send()).await {
            Ok(Ok(r)) => r,
            Ok(Err(e)) => return make_err(format!("request gagal: {}", e)),
            Err(_) => return make_err("Innertube timeout".to_string()),
        };

    if !resp.status().is_success() {
        return make_err(format!("Innertube HTTP {}", resp.status().as_u16()));
    }

    let data: Value = match resp.json().await {
        Ok(v) => v,
        Err(_) => return make_err("JSON Innertube tidak valid".to_string()),
    };

    let play_status = data["playabilityStatus"]["status"].as_str().unwrap_or("");
    if play_status != "OK" {
        let reason = data["playabilityStatus"]["reason"]
            .as_str()
            .unwrap_or(play_status);
        return make_err(format!("status {}", reason));
    }

    let hls_master_url = data["streamingData"]["hlsManifestUrl"]
        .as_str()
        .filter(|u| !u.is_empty())
        .map(|u| u.to_string());

    // On iOS clients, check HLS FIRST (fast & avoids pointless tail-403 adaptive probes!)
    let mut hls_err: Option<String> = None;
    if cfg.prefer_hls && allow_hls {
        if let Some(ref master_url) = hls_master_url {
            match resolve_and_verify_hls(http, video_id, master_url, cfg.user_agent, cfg.label)
                .await
            {
                Ok(hls) => {
                    return InnertubeResult {
                        verified_stream: None,
                        verified_hls: Some(hls),
                        err_msg: String::new(),
                    };
                }
                Err(e) => {
                    hls_err = Some(e.to_string());
                }
            }
        }
    }

    let mut candidates: Vec<(bool, u32, u32, u64, u64, String, String)> = Vec::new();
    if let Some(formats) = data["streamingData"]["adaptiveFormats"].as_array() {
        for fmt in formats {
            let url = match fmt["url"].as_str() {
                Some(u) if !u.is_empty() => u,
                _ => continue,
            };
            let mime = fmt["mimeType"].as_str().unwrap_or("");
            let itag = fmt["itag"].as_u64().unwrap_or(0);
            let prio = match codec_priority(mime, itag, preferred_itag) {
                Some(p) => p,
                None => continue,
            };
            let bitrate = fmt["bitrate"].as_u64().unwrap_or(0) as u32;
            let content_len = fmt["contentLength"]
                .as_str()
                .and_then(|s| s.parse::<u64>().ok())
                .or_else(|| fmt["contentLength"].as_u64())
                .unwrap_or(0);
            let is_default_track = fmt["audioTrack"]["audioIsDefault"].as_bool().unwrap_or(true);
            candidates.push((
                is_default_track,
                prio,
                bitrate,
                itag,
                content_len,
                url.to_string(),
                mime.to_string(),
            ));
        }
    }

    candidates.sort_by(|a, b| {
        b.0.cmp(&a.0)
            .then_with(|| b.1.cmp(&a.1))
            .then_with(|| b.2.cmp(&a.2))
    });

    let mut last_err = if candidates.is_empty() {
        "tidak ada direct audio URL".to_string()
    } else {
        "probe gagal".to_string()
    };

    let mut top = candidates.into_iter().take(2);
    if let Some((_, _, bitrate0, itag0, len0, url0, mime0)) = top.next() {
        let probe0 = async move {
            let outcome = probe_stream_url_strict(
                http,
                &url0,
                cfg.user_agent,
                len0,
                initial_chunk_bytes,
                verify_tail,
            )
            .await?;
            Ok::<ResolvedDirectStream, anyhow::Error>(ResolvedDirectStream {
                video_id: video_id.to_string(),
                url: url0,
                user_agent: cfg.user_agent.to_string(),
                client_label: cfg.label.to_string(),
                clean_mime: clean_mime_type(&mime0).to_string(),
                extension: extension_from_mime(&mime0),
                mime: mime0,
                bitrate: bitrate0,
                itag: itag0,
                total_len: outcome.total_len,
                use_range_query: outcome.use_range_query,
                head_bytes: outcome.head_bytes,
                initial_stream: outcome.initial_stream,
            })
        }
        .boxed();

        if let Some((_, _, bitrate1, itag1, len1, url1, mime1)) = top.next() {
            let mut fut0 = probe0;
            let mut done0 = false;
            tokio::select! {
                res0 = &mut fut0 => {
                    done0 = true;
                    match res0 {
                        Ok(stream) => {
                            return InnertubeResult {
                                verified_stream: Some(stream),
                                verified_hls: None,
                                err_msg: String::new(),
                            };
                        }
                        Err(e) => {
                            last_err = e.to_string();
                        }
                    }
                }
                _ = tokio::time::sleep(Duration::from_millis(120)) => {}
            }

            let fut1 = async move {
                let outcome = probe_stream_url_strict(
                    http,
                    &url1,
                    cfg.user_agent,
                    len1,
                    initial_chunk_bytes,
                    verify_tail,
                )
                .await?;
                Ok::<ResolvedDirectStream, anyhow::Error>(ResolvedDirectStream {
                    video_id: video_id.to_string(),
                    url: url1,
                    user_agent: cfg.user_agent.to_string(),
                    client_label: cfg.label.to_string(),
                    clean_mime: clean_mime_type(&mime1).to_string(),
                    extension: extension_from_mime(&mime1),
                    mime: mime1,
                    bitrate: bitrate1,
                    itag: itag1,
                    total_len: outcome.total_len,
                    use_range_query: outcome.use_range_query,
                    head_bytes: outcome.head_bytes,
                    initial_stream: outcome.initial_stream,
                })
            }
            .boxed();

            if done0 {
                match fut1.await {
                    Ok(stream) => {
                        return InnertubeResult {
                            verified_stream: Some(stream),
                            verified_hls: None,
                            err_msg: String::new(),
                        };
                    }
                    Err(e) => last_err = e.to_string(),
                }
            } else {
                let mut race = FuturesUnordered::new();
                race.push(fut0);
                race.push(fut1);
                while let Some(res) = race.next().await {
                    match res {
                        Ok(stream) => {
                            return InnertubeResult {
                                verified_stream: Some(stream),
                                verified_hls: None,
                                err_msg: String::new(),
                            };
                        }
                        Err(e) => last_err = e.to_string(),
                    }
                }
            }
        } else {
            match probe0.await {
                Ok(stream) => {
                    return InnertubeResult {
                        verified_stream: Some(stream),
                        verified_hls: None,
                        err_msg: String::new(),
                    };
                }
                Err(e) => last_err = e.to_string(),
            }
        }
    }

    // For non-prefer_hls clients that also returned an HLS manifest, check HLS as backup
    if !cfg.prefer_hls && allow_hls {
        if let Some(ref master_url) = hls_master_url {
            if let Ok(hls) =
                resolve_and_verify_hls(http, video_id, master_url, cfg.user_agent, cfg.label).await
            {
                return InnertubeResult {
                    verified_stream: None,
                    verified_hls: Some(hls),
                    err_msg: String::new(),
                };
            }
        }
    }

    if let Some(he) = hls_err {
        last_err = format!("{} / HLS: {}", last_err, he);
    }

    make_err(last_err)
}

async fn try_one_piped(
    http: &reqwest::Client,
    base: &str,
    video_id: &str,
    verify_tail: bool,
) -> Option<ResolvedDirectStream> {
    let ua = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/133.0.0.0 Mobile Safari/537.36";
    let api_url = format!("{}/streams/{}", base, video_id);
    let resp = tokio::time::timeout(
        Duration::from_secs(4),
        http.get(&api_url).header("User-Agent", ua).send(),
    )
    .await
    .ok()?
    .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let data: Value = resp.json().await.ok()?;
    let mut candidates: Vec<(u32, u32, u64, String, String)> = Vec::new();
    if let Some(streams) = data["audioStreams"].as_array() {
        for s in streams {
            let url = match s["url"].as_str() {
                Some(u) if !u.is_empty() => u,
                _ => continue,
            };
            let mime = s["mimeType"].as_str().unwrap_or("audio/mp4");
            let itag = s["itag"].as_u64().unwrap_or(0);
            let prio = match codec_priority(mime, itag, None) {
                Some(p) => p,
                None => continue,
            };
            let bitrate = s["bitrate"].as_u64().unwrap_or(0) as u32;
            let content_len = s["contentLength"].as_u64().unwrap_or(0);
            candidates.push((prio, bitrate, content_len, url.to_string(), mime.to_string()));
        }
    }
    candidates.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));
    for (_, bitrate, content_len, url, mime) in candidates.into_iter().take(2) {
        if let Ok(outcome) =
            probe_stream_url_strict(http, &url, ua, content_len, 262_144, verify_tail).await
        {
            return Some(ResolvedDirectStream {
                video_id: video_id.to_string(),
                url,
                user_agent: ua.to_string(),
                client_label: format!("PIPED:{}", base),
                clean_mime: clean_mime_type(&mime).to_string(),
                extension: extension_from_mime(&mime),
                mime,
                bitrate,
                itag: 0,
                total_len: outcome.total_len,
                use_range_query: outcome.use_range_query,
                head_bytes: outcome.head_bytes,
                initial_stream: outcome.initial_stream,
            });
        }
    }
    None
}

async fn try_one_invidious(
    http: &reqwest::Client,
    base: &str,
    video_id: &str,
    verify_tail: bool,
) -> Option<ResolvedDirectStream> {
    let ua = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 Chrome/133.0.0.0 Mobile Safari/537.36";
    let api_url = format!("{}/api/v1/videos/{}?fields=adaptiveFormats", base, video_id);
    let resp = tokio::time::timeout(
        Duration::from_secs(4),
        http.get(&api_url).header("User-Agent", ua).send(),
    )
    .await
    .ok()?
    .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let data: Value = resp.json().await.ok()?;
    let mut candidates: Vec<(u32, u32, u64, u64, String, String)> = Vec::new();
    if let Some(formats) = data["adaptiveFormats"].as_array() {
        for f in formats {
            let mime = f["type"].as_str().unwrap_or("");
            let itag = f["itag"]
                .as_str()
                .and_then(|s| s.parse::<u64>().ok())
                .or_else(|| f["itag"].as_u64())
                .unwrap_or(0);
            let prio = match codec_priority(mime, itag, None) {
                Some(p) => p,
                None => continue,
            };
            let bitrate = f["bitrate"]
                .as_str()
                .and_then(|s| s.parse::<u32>().ok())
                .or_else(|| f["bitrate"].as_u64().map(|v| v as u32))
                .unwrap_or(0);
            let content_len = f["clen"]
                .as_str()
                .and_then(|s| s.parse::<u64>().ok())
                .or_else(|| f["clen"].as_u64())
                .unwrap_or(0);
            let proxied_url = if itag > 0 {
                format!("{}/latest_version?id={}&itag={}&local=true", base, video_id, itag)
            } else {
                match f["url"].as_str() {
                    Some(u) if !u.is_empty() => u.to_string(),
                    _ => continue,
                }
            };
            candidates.push((prio, bitrate, itag, content_len, proxied_url, mime.to_string()));
        }
    }
    candidates.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));
    for (_, bitrate, itag, content_len, url, mime) in candidates.into_iter().take(2) {
        if let Ok(outcome) =
            probe_stream_url_strict(http, &url, ua, content_len, 262_144, verify_tail).await
        {
            return Some(ResolvedDirectStream {
                video_id: video_id.to_string(),
                url,
                user_agent: ua.to_string(),
                client_label: format!("INVIDIOUS:{}", base),
                clean_mime: clean_mime_type(&mime).to_string(),
                extension: extension_from_mime(&mime),
                mime,
                bitrate,
                itag,
                total_len: outcome.total_len,
                use_range_query: outcome.use_range_query,
                head_bytes: outcome.head_bytes,
                initial_stream: outcome.initial_stream,
            });
        }
    }
    None
}

/// Daftar Piped terbaru ditambah cadangan tetap.
async fn get_piped_list(http: &reqwest::Client) -> Vec<String> {
    static LIST: OnceCell<Vec<String>> = OnceCell::const_new();
    let fetched = LIST
        .get_or_try_init(|| async {
            let req = http.get("https://piped-instances.kavin.rocks/").send();
            let resp = tokio::time::timeout(Duration::from_secs(4), req).await??;
            let arr: Vec<Value> = resp.error_for_status()?.json().await?;
            let urls: Vec<String> = arr
                .iter()
                .filter_map(|e| e["api_url"].as_str())
                .map(|u| u.trim_end_matches('/').to_string())
                .filter(|u| u.starts_with("https://"))
                .take(8)
                .collect();
            anyhow::ensure!(!urls.is_empty(), "daftar kosong");
            Ok::<_, anyhow::Error>(urls)
        })
        .await;
    let mut urls = fetched.cloned().unwrap_or_default();
    for fb in PIPED_INSTANCES {
        if !urls.iter().any(|u| u == fb) {
            urls.push(fb.to_string());
        }
    }
    urls
}

async fn try_third_party_proxies_concurrent(
    http: &reqwest::Client,
    video_id: &str,
    verify_tail: bool,
) -> Option<ResolvedDirectStream> {
    let (inv_list, piped_list) =
        tokio::join!(get_healthy_invidious_list(http), get_piped_list(http));
    let mut tasks = FuturesUnordered::new();
    for base in &piped_list {
        tasks.push(try_one_piped(http, base, video_id, verify_tail).left_future());
    }
    for base in &inv_list {
        tasks.push(try_one_invidious(http, base, video_id, verify_tail).right_future());
    }
    // Berhenti pada server pertama yang berhasil, tidak menunggu yang lambat.
    let first = async {
        while let Some(item) = tasks.next().await {
            if item.is_some() {
                return item;
            }
        }
        None
    };
    tokio::time::timeout(Duration::from_secs(16), first)
        .await
        .ok()
        .flatten()
}

async fn try_rustypipe_client(
    http: &reqwest::Client,
    video_id: &str,
    verify_tail: bool,
) -> Result<ResolvedDirectStream> {
    let rp = get_client()?;
    let player = rp.query().player(video_id).await.context("query gagal")?;
    if player.audio_streams.is_empty() {
        return Err(anyhow!("stream kosong"));
    }

    let mut streams = player.audio_streams;
    streams.sort_by(|a, b| {
        let a_p = codec_priority(&a.mime, 0, None).unwrap_or(0);
        let b_p = codec_priority(&b.mime, 0, None).unwrap_or(0);
        b_p.cmp(&a_p).then_with(|| b.bitrate.cmp(&a.bitrate))
    });

    let fallback_uas = [
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/133.0.0.0 Mobile Safari/537.36",
        "",
    ];
    let mut last_err = String::from("semua stream ditolak");

    for s in streams.iter().take(2) {
        for ua in fallback_uas {
            match probe_stream_url_strict(http, &s.url, ua, 0, 262_144, verify_tail).await {
                Ok(outcome) => {
                    return Ok(ResolvedDirectStream {
                        video_id: video_id.to_string(),
                        url: s.url.clone(),
                        user_agent: ua.to_string(),
                        client_label: "RUSTYPIPE".to_string(),
                        clean_mime: clean_mime_type(&s.mime).to_string(),
                        extension: extension_from_mime(&s.mime),
                        mime: s.mime.clone(),
                        bitrate: s.bitrate,
                        itag: 0,
                        total_len: outcome.total_len,
                        use_range_query: outcome.use_range_query,
                        head_bytes: outcome.head_bytes,
                        initial_stream: outcome.initial_stream,
                    });
                }
                Err(e) => {
                    last_err = e.to_string();
                }
            }
        }
    }

    Err(anyhow!("{}", last_err))
}

pub(crate) async fn resolve_direct_stream(
    video_id: &str,
    preferred_itag: Option<u64>,
    skip_clients: &[String],
) -> Result<ResolvedDirectStream> {
    let (direct, _, err) =
        resolve_stream_internal(video_id, preferred_itag, skip_clients, false).await;
    direct.ok_or_else(|| anyhow!("{}", err))
}

pub(crate) async fn reset_visitor_data() {
    *get_visitor_store().write().await = None;
}

pub(crate) async fn resolve_download_source(
    video_id: &str,
    skip_clients: &[String],
) -> Result<DownloadSource> {
    let (direct, hls, err) = resolve_stream_internal(video_id, None, skip_clients, true).await;
    if let Some(d) = direct {
        return Ok(DownloadSource::Direct(d));
    }
    if let Some(h) = hls {
        return Ok(DownloadSource::Hls(h));
    }
    Err(anyhow!("{}", err))
}

async fn resolve_stream_internal(
    video_id: &str,
    preferred_itag: Option<u64>,
    skip_clients: &[String],
    allow_hls: bool,
) -> (
    Option<ResolvedDirectStream>,
    Option<ResolvedHlsStream>,
    String,
) {
    resolve_stream_internal_sized(video_id, preferred_itag, skip_clients, allow_hls, 262_144, true)
        .await
}

async fn resolve_stream_internal_sized(
    video_id: &str,
    preferred_itag: Option<u64>,
    skip_clients: &[String],
    allow_hls: bool,
    initial_chunk_bytes: u64,
    verify_tail: bool,
) -> (
    Option<ResolvedDirectStream>,
    Option<ResolvedHlsStream>,
    String,
) {
    let http = match get_http_client() {
        Ok(c) => c,
        Err(e) => return (None, None, e.to_string()),
    };

    // Never block startup on cold visitorData: use cached immediately or refresh in background.
    let visitor_data = {
        let guard = get_visitor_store().read().await;
        guard.clone().filter(|v| !v.is_empty())
    };
    if visitor_data.is_none() {
        let http_bg = http.clone();
        if let Ok(handle) = tokio::runtime::Handle::try_current() {
            handle.spawn(async move {
                let _ = get_visitor_data(&http_bg).await;
            });
        }
    }
    let vd_ref = visitor_data.as_deref();
    let mut errors: Vec<String> = Vec::new();

    // 1. Order Innertube clients with LAST_GOOD_CLIENT first, fast hedge backups (100-220ms).
    let last_good = *get_last_good_client_store().read().await;
    let mut clients: Vec<&InnertubeClientCfg> = Vec::with_capacity(INNERTUBE_CLIENTS.len());
    if let Some(lg) = last_good {
        if let Some(cfg) = INNERTUBE_CLIENTS.iter().find(|c| c.label == lg) {
            if !skip_clients.iter().any(|s| s == cfg.label) {
                clients.push(cfg);
            }
        }
    }
    for cfg in INNERTUBE_CLIENTS {
        if !skip_clients.iter().any(|s| s == cfg.label)
            && !clients.iter().any(|c| c.label == cfg.label)
        {
            clients.push(cfg);
        }
    }

    if !clients.is_empty() {
        let primary_cfg = clients[0];
        let mut primary_fut = Box::pin(try_innertube_client(
            &http,
            video_id,
            primary_cfg,
            preferred_itag,
            vd_ref,
            allow_hls,
            initial_chunk_bytes,
            verify_tail,
        ));
        let mut primary_done = false;
        let hedge_ms = if last_good.is_some() { 220 } else { 100 };

        tokio::select! {
            res = &mut primary_fut => {
                primary_done = true;
                if let Some(verified) = res.verified_stream {
                    *get_last_good_client_store().write().await = Some(primary_cfg.label);
                    return (Some(verified), None, String::new());
                }
                if let Some(verified_hls) = res.verified_hls {
                    *get_last_good_client_store().write().await = Some(primary_cfg.label);
                    return (None, Some(verified_hls), String::new());
                }
                errors.push(format!("{}: {}", primary_cfg.label, res.err_msg));
            }
            _ = tokio::time::sleep(Duration::from_millis(hedge_ms)) => {}
        }

        if clients.len() > 1 || !primary_done {
            let mut race = FuturesUnordered::new();
            if !primary_done {
                race.push(async move { (primary_cfg.label, primary_fut.await) }.boxed());
            }
            for &cfg in clients.iter().skip(1) {
                let http_c = http.clone();
                let vid = video_id.to_string();
                let vd_owned = visitor_data.clone();
                race.push(
                    async move {
                        let r = try_innertube_client(
                            &http_c,
                            &vid,
                            cfg,
                            preferred_itag,
                            vd_owned.as_deref(),
                            allow_hls,
                            initial_chunk_bytes,
                            verify_tail,
                        )
                        .await;
                        (cfg.label, r)
                    }
                    .boxed(),
                );
            }

            while let Some((label, res)) = race.next().await {
                if let Some(verified) = res.verified_stream {
                    *get_last_good_client_store().write().await = Some(label);
                    return (Some(verified), None, String::new());
                }
                if let Some(verified_hls) = res.verified_hls {
                    *get_last_good_client_store().write().await = Some(label);
                    return (None, Some(verified_hls), String::new());
                }
                errors.push(format!("{}: {}", label, res.err_msg));
            }
        }
    }

    // 2. Race RustyPipe + Invidious/Piped concurrently if Innertube clients all failed
    let allow_rp = !skip_clients.iter().any(|c| c == "RUSTYPIPE");
    let allow_proxy = !skip_clients
        .iter()
        .any(|c| c.starts_with("PIPED") || c.starts_with("INVIDIOUS"));

    match (allow_rp, allow_proxy) {
        (true, true) => {
            let mut rp_fut = Box::pin(try_rustypipe_client(&http, video_id, verify_tail)).fuse();
            let mut px_fut =
                Box::pin(try_third_party_proxies_concurrent(&http, video_id, verify_tail)).fuse();
            loop {
                tokio::select! {
                    rp_res = &mut rp_fut, if !rp_fut.is_terminated() => {
                        match rp_res {
                            Ok(v) => return (Some(v), None, String::new()),
                            Err(e) => errors.push(format!("RUSTYPIPE: {}", e)),
                        }
                    }
                    px_res = &mut px_fut, if !px_fut.is_terminated() => {
                        if let Some(resolved) = px_res {
                            return (Some(resolved), None, String::new());
                        }
                        errors.push("PROXY_API: gagal".to_string());
                    }
                    else => break,
                }
            }
        }
        (true, false) => match try_rustypipe_client(&http, video_id, verify_tail).await {
            Ok(v) => return (Some(v), None, String::new()),
            Err(e) => errors.push(format!("RUSTYPIPE: {}", e)),
        },
        (false, true) => {
            if let Some(resolved) =
                try_third_party_proxies_concurrent(&http, video_id, verify_tail).await
            {
                return (Some(resolved), None, String::new());
            }
            errors.push("PROXY_API: gagal".to_string());
        }
        (false, false) => {}
    }

    (
        None,
        None,
        format!("Gagal menemukan stream audio penuh ({})", errors.join(" | ")),
    )
}

async fn find_cached_stream(
    video_id: &str,
    port: u16,
    promote_full: bool,
) -> Option<AudioStreamInfo> {
    let existing_direct = {
        let map = get_proxy_store().read().await;
        map.values()
            .filter(|s| {
                s.video_id == video_id
                    && !s.failed.load(Ordering::Acquire)
                    && !s.cancelled.load(Ordering::Acquire)
                    && s.downloaded.load(Ordering::Acquire) > 0
                    && (!s.head_mem.is_empty() || s.cache_path.exists())
                    && (s.completed.load(Ordering::Acquire)
                        || s.created_at.elapsed() < Duration::from_secs(1800))
            })
            .max_by_key(|s| (s.completed.load(Ordering::Acquire), s.token_id))
            .cloned()
    };

    if let Some(state) = existing_direct {
        if promote_full {
            state.target_full.store(true, Ordering::Release);
            if !state.completed.load(Ordering::Acquire)
                && state
                    .prefetch_running
                    .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
                    .is_ok()
            {
                tokio::spawn(background_prefetch_track(Arc::clone(&state), None));
            }
        }
        let local_url = format!(
            "http://127.0.0.1:{}/stream/{}.{}",
            port, state.token_id, state.extension
        );
        return Some(AudioStreamInfo {
            url: local_url,
            mime: state.mime.clone(),
            bitrate: state.bitrate,
            extension: state.extension.clone(),
            user_agent: "Rustify/3.5".to_string(),
        });
    }

    let existing_hls = {
        let map = get_hls_store().read().await;
        map.values()
            .filter(|s| {
                s.video_id == video_id
                    && !s.failed.load(Ordering::Acquire)
                    && !s.cancelled.load(Ordering::Acquire)
                    && s.dir_path.exists()
                    && (s.completed.load(Ordering::Acquire)
                        || s.created_at.elapsed() < Duration::from_secs(1800))
            })
            .max_by_key(|s| (s.completed.load(Ordering::Acquire), s.token_id))
            .cloned()
    };

    if let Some(hls) = existing_hls {
        if promote_full {
            hls.target_full.store(true, Ordering::Release);
            if !hls.completed.load(Ordering::Acquire)
                && hls.segment_count > 1
                && hls
                    .prefetch_running
                    .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
                    .is_ok()
            {
                tokio::spawn(background_prefetch_hls(Arc::clone(&hls)));
            }
        }
        let local_m3u8 = format!("http://127.0.0.1:{}/hls/{}/index.m3u8", port, hls.token_id);
        return Some(AudioStreamInfo {
            url: local_m3u8,
            mime: "application/x-mpegURL".to_string(),
            bitrate: 128000,
            extension: "m3u8".to_string(),
            user_agent: "Rustify/3.5".to_string(),
        });
    }

    None
}

async fn resolve_or_reuse_stream(video_id: String, target_full: bool) -> Result<AudioStreamInfo> {
    let port = ensure_local_proxy().await?;
    if let Some(cached) = find_cached_stream(&video_id, port, target_full).await {
        return Ok(cached);
    }

    enum Role {
        Owner(Arc<InFlightResolve>),
        Waiter(Arc<InFlightResolve>),
    }

    let role = {
        let mut inflight = get_in_flight_resolve_store().lock().await;
        if let Some(existing) = inflight.get(&video_id) {
            if target_full {
                existing.promote_full.store(true, Ordering::Release);
            }
            Role::Waiter(Arc::clone(existing))
        } else {
            let entry = Arc::new(InFlightResolve {
                notify: Notify::new(),
                result: Mutex::new(None),
                promote_full: AtomicBool::new(target_full),
            });
            inflight.insert(video_id.clone(), Arc::clone(&entry));
            Role::Owner(entry)
        }
    };

    let entry = match role {
        Role::Waiter(existing) => {
            loop {
                let notified = existing.notify.notified();
                tokio::pin!(notified);
                notified.as_mut().enable();
                if let Some(res) = existing.result.lock().await.clone() {
                    if res.is_ok() && target_full {
                        if let Some(promoted) = find_cached_stream(&video_id, port, true).await {
                            return Ok(promoted);
                        }
                    }
                    return res.map_err(|e| anyhow!("{}", e));
                }
                notified.await;
            }
        }
        Role::Owner(entry) => entry,
    };

    let _fg_guard = if target_full {
        FOREGROUND_ACTIVE.fetch_add(1, Ordering::AcqRel);
        Some(ForegroundActiveGuard)
    } else {
        None
    };

    let resolve_res: Result<AudioStreamInfo> = async {
        let initial_bytes = if target_full { 262_144 } else { 131_072 };
        let (direct, hls, err) = resolve_stream_internal_sized(
            &video_id,
            None,
            &[],
            true,
            initial_bytes,
            false,
        )
        .await;
        let wants_full = target_full || entry.promote_full.load(Ordering::Acquire);
        if let Some(resolved) = direct {
            return register_proxy_stream(resolved, wants_full).await;
        }
        if let Some(hls_stream) = hls {
            return register_hls_proxy_stream(hls_stream, wants_full).await;
        }
        Err(anyhow!("{}", err))
    }
    .await;

    let stored = match &resolve_res {
        Ok(info) => Ok(info.clone()),
        Err(e) => Err(e.to_string()),
    };
    {
        *entry.result.lock().await = Some(stored);
    }
    {
        let mut inflight = get_in_flight_resolve_store().lock().await;
        inflight.remove(&video_id);
    }
    entry.notify.notify_waiters();

    resolve_res
}

pub async fn get_cached_audio_stream(video_id: String) -> Option<AudioStreamInfo> {
    let port = PROXY_PORT.get().copied()?;
    let trimmed = video_id.trim();
    if trimmed.is_empty() {
        return None;
    }
    find_cached_stream(trimmed, port, true).await
}

pub async fn get_audio_stream(video_id: String) -> Result<AudioStreamInfo> {
    resolve_or_reuse_stream(video_id, true).await
}

#[derive(Debug, Clone)]
pub struct YoutubeLiveStream {
    pub video_id: String,
    pub title: String,
    pub hls_url: Option<String>,
    pub user_agent: String,
    pub is_live: bool,
}

fn unescape_yt_url(raw: &str) -> String {
    raw.replace("\\u0026", "&")
        .replace("\\/", "/")
        .replace("&amp;", "&")
}

fn extract_quoted_value_after(haystack: &str, needle: &str) -> Option<String> {
    let idx = haystack.find(needle)?;
    let rest = &haystack[idx + needle.len()..];
    let end = rest.find('"')?;
    Some(unescape_yt_url(&rest[..end]))
}

fn extract_live_video_id_from_html(html: &str) -> Option<String> {
    for pat in [
        "<link rel=\"canonical\" href=\"https://www.youtube.com/watch?v=",
        "\"videoDetails\":{\"videoId\":\"",
        "\"videoId\":\"",
    ] {
        if let Some(val) = extract_quoted_value_after(html, pat) {
            let clean: String = val
                .chars()
                .take_while(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
                .collect();
            if clean.len() == 11 {
                return Some(clean);
            }
        }
    }
    None
}

pub async fn fetch_tv_text(
    url: String,
    referer: Option<String>,
    user_agent: Option<String>,
) -> Result<String> {
    let http = get_http_client()?;
    let ua = user_agent
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36");
    let mut req = http
        .get(url.trim())
        .header("User-Agent", ua)
        .header("Accept-Language", "id-ID,id;q=0.9,en-US;q=0.8");
    if let Some(r) = referer.as_deref().filter(|s| !s.trim().is_empty()) {
        req = req.header("Referer", r);
    }
    let resp = tokio::time::timeout(Duration::from_secs(7), req.send())
        .await
        .context("HTTP timeout")?
        .context("HTTP request failed")?;
    let status = resp.status();
    if !status.is_success() {
        return Err(anyhow!("HTTP {}", status.as_u16()));
    }
    let body = tokio::time::timeout(Duration::from_secs(10), resp.text())
        .await
        .context("Body timeout")?
        .context("Read text failed")?;
    Ok(body)
}

async fn try_innertube_live_hls(
    http: &reqwest::Client,
    video_id: &str,
    cfg: &InnertubeClientCfg,
) -> Option<(String, String)> {
    let mut client_obj = Map::new();
    client_obj.insert("clientName".to_string(), json!(cfg.client_name));
    client_obj.insert("clientVersion".to_string(), json!(cfg.client_version));
    client_obj.insert("osName".to_string(), json!(cfg.os_name));
    if !cfg.os_version.is_empty() {
        client_obj.insert("osVersion".to_string(), json!(cfg.os_version));
    }
    if let Some(make) = cfg.device_make {
        client_obj.insert("deviceMake".to_string(), json!(make));
    }
    if let Some(model) = cfg.device_model {
        client_obj.insert("deviceModel".to_string(), json!(model));
    }
    if let Some(sdk) = cfg.android_sdk {
        client_obj.insert("androidSdkVersion".to_string(), json!(sdk));
    }

    let mut context_obj = Map::new();
    context_obj.insert("client".to_string(), Value::Object(client_obj));
    if let Some(embed) = cfg.embed_url {
        context_obj.insert("thirdParty".to_string(), json!({ "embedUrl": embed }));
    }

    let payload = json!({
        "videoId": video_id,
        "context": Value::Object(context_obj),
        "contentCheckOk": true,
        "racyCheckOk": true
    });

    let mut req = http
        .post("https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false")
        .header("User-Agent", cfg.user_agent)
        .header("X-YouTube-Client-Name", cfg.header_client_name)
        .header("X-YouTube-Client-Version", cfg.client_version)
        .header("Content-Type", "application/json");
    if cfg.send_origin {
        req = req
            .header("Origin", "https://www.youtube.com")
            .header("Referer", format!("https://www.youtube.com/embed/{}", video_id));
    }

    let resp = tokio::time::timeout(Duration::from_millis(3200), req.json(&payload).send())
        .await
        .ok()?
        .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let data: Value = resp.json().await.ok()?;
    if data["playabilityStatus"]["status"].as_str() != Some("OK") {
        return None;
    }

    if let Some(hls) = data["streamingData"]["hlsManifestUrl"]
        .as_str()
        .filter(|u| u.starts_with("http"))
    {
        return Some((hls.to_string(), cfg.user_agent.to_string()));
    }

    if let Some(formats) = data["streamingData"]["formats"].as_array() {
        for f in formats {
            let mime = f["mimeType"].as_str().unwrap_or("");
            if mime.starts_with("video/mp4") {
                if let Some(u) = f["url"].as_str().filter(|s| s.starts_with("http")) {
                    return Some((u.to_string(), cfg.user_agent.to_string()));
                }
            }
        }
    }
    None
}

pub async fn resolve_youtube_live_stream(
    channel_or_url: String,
) -> Result<Option<YoutubeLiveStream>> {
    let trimmed = channel_or_url.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }

    let http = get_http_client()?;
    let desktop_ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36";

    let mut video_id = if trimmed.len() == 11
        && trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
    {
        Some(trimmed.to_string())
    } else {
        None
    };
    let mut title = String::new();
    let mut is_live = false;
    let mut html_hls: Option<String> = None;

    if video_id.is_none() {
        let resp = tokio::time::timeout(
            Duration::from_secs(6),
            http.get(trimmed)
                .header("User-Agent", desktop_ua)
                .header("Accept-Language", "id-ID,id;q=0.9,en;q=0.8")
                .send(),
        )
        .await
        .context("YouTube Live timeout")?
        .context("Gagal membuka halaman live")?;

        if resp.status().is_success() {
            let html = tokio::time::timeout(Duration::from_secs(6), resp.text())
                .await
                .unwrap_or(Ok(String::new()))
                .unwrap_or_default();
            is_live = html.contains("\"isLive\":true");
            video_id = extract_live_video_id_from_html(&html);
            if let Some(t) = extract_quoted_value_after(&html, "\"title\":\"") {
                title = t;
            }
            if let Some(h) = extract_quoted_value_after(&html, "\"hlsManifestUrl\":\"") {
                if h.starts_with("http") {
                    html_hls = Some(h);
                }
            }
            if trimmed.contains("/live") && !is_live && html_hls.is_none() {
                return Ok(None);
            }
        }
    }

    let Some(vid) = video_id else {
        return Ok(None);
    };

    if let Some(ref manifest) = html_hls {
        if let Ok(Ok(r)) = tokio::time::timeout(
            Duration::from_millis(2500),
            http.get(manifest).header("User-Agent", desktop_ua).send(),
        )
        .await
        {
            if r.status().is_success() {
                return Ok(Some(YoutubeLiveStream {
                    video_id: vid,
                    title,
                    hls_url: Some(manifest.clone()),
                    user_agent: desktop_ua.to_string(),
                    is_live: true,
                }));
            }
        }
    }

    // Try iOS / Android VR / Embed Innertube clients concurrently for native HLS URL
    let mut futs = FuturesUnordered::new();
    for cfg in INNERTUBE_CLIENTS {
        if matches!(cfg.label, "IOS_20" | "ANDROID_VR_160" | "WEB_EMBED") {
            let v = vid.clone();
            let client = &http;
            futs.push(async move { try_innertube_live_hls(client, &v, cfg).await });
        }
    }

    while let Some(res) = futs.next().await {
        if let Some((hls, ua)) = res {
            return Ok(Some(YoutubeLiveStream {
                video_id: vid,
                title,
                hls_url: Some(hls),
                user_agent: ua,
                is_live: true,
            }));
        }
    }

    Ok(Some(YoutubeLiveStream {
        video_id: vid,
        title,
        hls_url: None,
        user_agent: desktop_ua.to_string(),
        is_live,
    }))
}

pub async fn warm_audio_stream(video_id: String) -> Result<()> {
    let trimmed = video_id.trim().to_string();
    if trimmed.is_empty() {
        return Ok(());
    }
    let _ = resolve_or_reuse_stream(trimmed, false).await;
    Ok(())
}

fn ensure_warm_worker_started() {
    if WARM_WORKER_STARTED
        .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
        .is_err()
    {
        return;
    }
    if let Ok(handle) = tokio::runtime::Handle::try_current() {
        handle.spawn(async move {
            let mut active = FuturesUnordered::new();
            let notify = get_warm_notify();

            loop {
                while active.len() < 3 && FOREGROUND_ACTIVE.load(Ordering::Acquire) == 0 {
                    let next_id = {
                        let mut q = get_warm_queue_store().lock().await;
                        q.pop_front()
                    };
                    let Some(id) = next_id else { break };

                    if let Ok(port) = ensure_local_proxy().await {
                        if find_cached_stream(&id, port, false).await.is_some() {
                            continue;
                        }
                    }
                    let already_inflight = {
                        let map = get_in_flight_resolve_store().lock().await;
                        map.contains_key(&id)
                    };
                    if already_inflight {
                        continue;
                    }
                    active.push(async move {
                        let _ = resolve_or_reuse_stream(id, false).await;
                    });
                }

                if !active.is_empty() {
                    let _ = active.next().await;
                    continue;
                }

                if FOREGROUND_ACTIVE.load(Ordering::Acquire) > 0 {
                    let has_more = !get_warm_queue_store().lock().await.is_empty();
                    if has_more {
                        tokio::time::sleep(Duration::from_millis(60)).await;
                        continue;
                    }
                }

                let notified = notify.notified();
                tokio::pin!(notified);
                notified.as_mut().enable();
                if !get_warm_queue_store().lock().await.is_empty() {
                    continue;
                }
                notified.await;
            }
        });
    } else {
        WARM_WORKER_STARTED.store(false, Ordering::Release);
    }
}

pub async fn warm_audio_streams(video_ids: Vec<String>) -> Result<()> {
    let mut unique = Vec::new();
    for id in video_ids {
        let t = id.trim().to_string();
        if !t.is_empty() && !unique.contains(&t) {
            unique.push(t);
            if unique.len() >= 12 {
                break;
            }
        }
    }
    if unique.is_empty() {
        return Ok(());
    }

    {
        let mut q = get_warm_queue_store().lock().await;
        for id in unique.into_iter().rev() {
            q.retain(|existing| existing != &id);
            q.push_front(id);
        }
        while q.len() > 28 {
            q.pop_back();
        }
    }

    ensure_warm_worker_started();
    get_warm_notify().notify_waiters();
    Ok(())
}

pub async fn get_playlist_tracks(playlist_input: String) -> Result<PlaylistResult> {
    let playlist_id = extract_playlist_id(&playlist_input)
        .ok_or_else(|| anyhow!("ID atau URL playlist YouTube tidak valid"))?;

    let rp = get_client()?;
    let playlist = rp
        .query()
        .music_playlist(&playlist_id)
        .await
        .with_context(|| format!("Gagal memuat playlist {}", playlist_id))?;

    let tracks = playlist.tracks.items.into_iter().map(map_track).collect();
    Ok(PlaylistResult {
        name: playlist.name,
        tracks,
    })
}

fn extract_playlist_id(input: &str) -> Option<String> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }

    if let Some(pos) = trimmed.find("list=") {
        let rest = &trimmed[pos + 5..];
        let id = rest.split('&').next().unwrap_or("").trim();
        if !id.is_empty() {
            return Some(id.to_string());
        }
    }

    if !trimmed.contains('/') && !trimmed.contains(' ') {
        return Some(trimmed.to_string());
    }

    None
}

#[derive(Debug, Clone)]
pub struct ArtistInfo {
    pub id: String,
    pub name: String,
    pub image_url: String,
}

#[derive(Debug, Clone)]
pub struct AlbumInfo {
    pub id: String,
    pub name: String,
    pub cover_url: String,
    pub year: u32,
}

#[derive(Debug, Clone)]
pub struct ArtistPage {
    pub name: String,
    pub image_url: String,
    pub tracks: Vec<SongItem>,
    pub albums: Vec<AlbumInfo>,
    pub similar: Vec<ArtistInfo>,
}

fn map_artist(a: rustypipe::model::ArtistItem) -> ArtistInfo {
    ArtistInfo {
        id: a.id,
        name: a.name,
        image_url: a
            .avatar
            .into_iter()
            .max_by_key(|t| t.width)
            .map(|t| hd_image(t.url))
            .unwrap_or_default(),
    }
}

pub async fn search_artists(query: String) -> Result<Vec<ArtistInfo>> {
    let res = get_client()?
        .query()
        .music_search_artists(query.trim())
        .await
        .context("Pencarian artis gagal")?;
    Ok(res.items.items.into_iter().take(10).map(map_artist).collect())
}

pub async fn get_artist_page(artist_id: String) -> Result<ArtistPage> {
    let rp = get_client()?;
    let artist = rp
        .query()
        .music_artist(&artist_id, true)
        .await
        .context("Gagal memuat artis")?;
    // Halaman artis hanya berisi beberapa lagu; daftar lengkapnya ada di playlist.
    let mut tracks = artist.tracks;
    if let Some(id) = artist.tracks_playlist_id.as_deref() {
        if let Ok(list) = rp.query().music_playlist(id).await {
            if list.tracks.items.len() > tracks.len() {
                tracks = list.tracks.items;
            }
        }
    }
    let mut albums: Vec<AlbumInfo> = artist
        .albums
        .into_iter()
        .map(|a| AlbumInfo {
            id: a.id,
            name: a.name,
            cover_url: a
                .cover
                .into_iter()
                .max_by_key(|t| t.width)
                .map(|t| hd_image(t.url))
                .unwrap_or_default(),
            year: a.year.map(u32::from).unwrap_or(0),
        })
        .collect();
    albums.sort_by(|a, b| b.year.cmp(&a.year));
    Ok(ArtistPage {
        name: artist.name,
        image_url: artist
            .header_image
            .into_iter()
            .max_by_key(|t| t.width)
            .map(|t| hd_image(t.url))
            .unwrap_or_default(),
        tracks: tracks.into_iter().map(map_track).collect(),
        albums,
        similar: artist.similar_artists.into_iter().map(map_artist).collect(),
    })
}

pub async fn get_album_tracks(album_id: String) -> Result<Vec<SongItem>> {
    let album = get_client()?
        .query()
        .music_album(&album_id)
        .await
        .context("Gagal memuat album")?;
    let cover = album
        .cover
        .into_iter()
        .max_by_key(|t| t.width)
        .map(|t| hd_image(t.url));
    let artist = album
        .artists
        .into_iter()
        .map(|a| a.name)
        .collect::<Vec<_>>()
        .join(", ");
    let name = album.name;
    Ok(album
        .tracks
        .into_iter()
        .map(|t| {
            let no_artist = t.artists.is_empty();
            let mut song = map_track(t);
            // Lagu di album sering tanpa sampul dan nama artis sendiri.
            if let Some(url) = &cover {
                song.thumbnail_url = url.clone();
            }
            if no_artist && !artist.is_empty() {
                song.artist = artist.clone();
            }
            song.album = Some(name.clone());
            song
        })
        .collect())
}

/// Kekerasan lagu (dB di atas acuan) untuk menyamakan volume. 0 = tidak diketahui.
pub async fn get_loudness(video_id: String) -> Result<f64> {
    use rustypipe::client::ClientType;
    let player = get_client()?
        .query()
        .player_from_clients(&video_id, &[ClientType::Desktop, ClientType::Tv])
        .await
        .context("Gagal membaca kekerasan lagu")?;
    Ok(player
        .audio_streams
        .iter()
        .find_map(|s| s.loudness_db)
        .map(f64::from)
        .unwrap_or(0.0))
}

/// Gambar Google membawa ukuran di ujung URL; minta versi 544 piksel.
fn hd_image(url: String) -> String {
    if !(url.contains("googleusercontent.com") || url.contains("ggpht.com")) {
        return url;
    }
    match url.rsplit_once('=') {
        Some((base, size)) if size.starts_with('w') => format!("{base}=w544-h544-l90-rj"),
        Some((base, size)) if size.starts_with('s') => format!("{base}=s544"),
        _ => url,
    }
}

#[cfg(test)]
mod image_tests {
    #[test]
    fn hd() {
        let f = |s: &str| super::hd_image(s.to_string());
        assert_eq!(f("https://lh3.googleusercontent.com/a=w60-h60-l90-rj"), "https://lh3.googleusercontent.com/a=w544-h544-l90-rj");
        assert_eq!(f("https://yt3.ggpht.com/a=s88-c"), "https://yt3.ggpht.com/a=s544");
        assert_eq!(f("https://i.ytimg.com/vi/x/hq.jpg?a=1"), "https://i.ytimg.com/vi/x/hq.jpg?a=1");
    }

    #[test]
    fn tv_live_extract() {
        let sample = r#"<html><link rel="canonical" href="https://www.youtube.com/watch?v=MhqUkrFbP9U"><script>var x={"isLive":true,"hlsManifestUrl":"https:\/\/manifest.googlevideo.com\/api\/manifest\/hls_variant\/a\u0026b=1"};</script></html>"#;
        assert_eq!(
            super::extract_live_video_id_from_html(sample).as_deref(),
            Some("MhqUkrFbP9U")
        );
        assert_eq!(
            super::extract_quoted_value_after(sample, "\"hlsManifestUrl\":\"").as_deref(),
            Some("https://manifest.googlevideo.com/api/manifest/hls_variant/a&b=1")
        );
    }
}
