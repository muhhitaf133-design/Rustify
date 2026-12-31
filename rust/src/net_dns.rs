use anyhow::{anyhow, Context, Result};
use futures_util::stream::FuturesUnordered;
use futures_util::StreamExt;
use reqwest::dns::{Addrs, Name, Resolve, Resolving};
use serde_json::Value;
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};
use tokio::sync::{Mutex, Notify, RwLock};

type BoxError = Box<dyn std::error::Error + Send + Sync>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum DohProvider {
    Auto,       // Cloudflare 1.1.1.1 -> Google 8.8.8.8 -> System
    Cloudflare, // 1.1.1.1 -> 1.0.0.1 -> 8.8.8.8 -> System
    Google,     // 8.8.8.8 -> 8.8.4.4 -> 1.1.1.1 -> System
    System,     // OS DNS only
}

impl DohProvider {
    pub(crate) fn from_str(s: &str) -> Self {
        match s.trim().to_ascii_lowercase().as_str() {
            "cloudflare" | "1.1.1.1" => Self::Cloudflare,
            "google" | "8.8.8.8" => Self::Google,
            "system" | "off" | "none" => Self::System,
            _ => Self::Auto,
        }
    }
}

struct DnsCacheEntry {
    expires_at: Instant,
    ips: Vec<IpAddr>,
}

pub(crate) struct RustifyDnsResolver {
    provider: std::sync::RwLock<DohProvider>,
    force_ipv4: AtomicBool,
    cache: RwLock<HashMap<String, DnsCacheEntry>>,
    in_flight: Mutex<HashMap<String, Arc<Notify>>>,
    doh_http: OnceLock<reqwest::Client>,
}

impl RustifyDnsResolver {
    fn new() -> Self {
        Self {
            provider: std::sync::RwLock::new(DohProvider::Auto),
            force_ipv4: AtomicBool::new(true),
            cache: RwLock::new(HashMap::new()),
            in_flight: Mutex::new(HashMap::new()),
            doh_http: OnceLock::new(),
        }
    }

    fn get_doh_http(&self) -> Option<&reqwest::Client> {
        if let Some(c) = self.doh_http.get() {
            return Some(c);
        }
        let built = reqwest::Client::builder()
            .connect_timeout(Duration::from_millis(1600))
            .timeout(Duration::from_millis(2000))
            .pool_idle_timeout(Duration::from_secs(45))
            .build()
            .ok()?;
        let _ = self.doh_http.set(built);
        self.doh_http.get()
    }

    fn current_provider(&self) -> DohProvider {
        self.provider
            .read()
            .map(|g| *g)
            .unwrap_or(DohProvider::Auto)
    }

    fn is_force_ipv4(&self) -> bool {
        self.force_ipv4.load(Ordering::Acquire)
    }

    async fn clear_cache(&self) {
        let mut map = self.cache.write().await;
        map.clear();
    }

    async fn query_doh_endpoint(
        http: &reqwest::Client,
        url: String,
        expected_type: u64,
    ) -> Option<Vec<IpAddr>> {
        let resp = http
            .get(&url)
            .header("Accept", "application/dns-json")
            .header("User-Agent", "Rustify/3.5")
            .send()
            .await
            .ok()?;

        if !resp.status().is_success() {
            return None;
        }

        let json: Value = resp.json().await.ok()?;
        if json["Status"].as_u64().unwrap_or(1) != 0 {
            return None;
        }

        let mut ips = Vec::new();
        if let Some(answers) = json["Answer"].as_array() {
            for ans in answers {
                if ans["type"].as_u64() == Some(expected_type) {
                    if let Some(data_str) = ans["data"].as_str() {
                        if let Ok(ip) = data_str.trim().parse::<IpAddr>() {
                            if !ips.contains(&ip) {
                                ips.push(ip);
                            }
                        }
                    }
                }
            }
        }

        if ips.is_empty() {
            None
        } else {
            Some(ips)
        }
    }

    async fn resolve_via_doh(
        &self,
        host: &str,
        provider: DohProvider,
        force_ipv4: bool,
    ) -> Option<Vec<IpAddr>> {
        let http = self.get_doh_http()?;
        let endpoints: &[&str] = match provider {
            DohProvider::Auto => &[
                "https://1.1.1.1/dns-query",
                "https://8.8.8.8/resolve",
                "https://1.0.0.1/dns-query",
            ],
            DohProvider::Cloudflare => &[
                "https://1.1.1.1/dns-query",
                "https://1.0.0.1/dns-query",
                "https://8.8.8.8/resolve",
            ],
            DohProvider::Google => &[
                "https://8.8.8.8/resolve",
                "https://8.8.4.4/resolve",
                "https://1.1.1.1/dns-query",
            ],
            DohProvider::System => return None,
        };

        // Race IPv4 (Type A = 1) endpoints concurrently so blocked/slow DoH adds zero lag.
        {
            let mut tasks = FuturesUnordered::new();
            for base in endpoints {
                let url = format!("{}?name={}&type=A", base, host);
                tasks.push(Self::query_doh_endpoint(http, url, 1));
            }
            while let Some(res) = tasks.next().await {
                if let Some(v4s) = res {
                    return Some(v4s);
                }
            }
        }

        // Only query IPv6 (Type AAAA = 28) if IPv4 returned nothing (and force_ipv4 is false).
        if !force_ipv4 {
            let mut tasks = FuturesUnordered::new();
            for base in endpoints {
                let url = format!("{}?name={}&type=AAAA", base, host);
                tasks.push(Self::query_doh_endpoint(http, url, 28));
            }
            while let Some(res) = tasks.next().await {
                if let Some(v6s) = res {
                    return Some(v6s);
                }
            }
        }

        None
    }

    async fn resolve_via_system(host: &str, force_ipv4: bool) -> Result<Vec<IpAddr>, BoxError> {
        let resolved: Vec<SocketAddr> = tokio::net::lookup_host((host, 0))
            .await
            .map_err(|e| Box::new(e) as BoxError)?
            .collect();

        let mut v4s = Vec::new();
        let mut v6s = Vec::new();
        for sa in resolved {
            match sa.ip() {
                IpAddr::V4(ip) => {
                    let addr = IpAddr::V4(ip);
                    if !v4s.contains(&addr) {
                        v4s.push(addr);
                    }
                }
                IpAddr::V6(ip) => {
                    let addr = IpAddr::V6(ip);
                    if !v6s.contains(&addr) {
                        v6s.push(addr);
                    }
                }
            }
        }

        if force_ipv4 && !v4s.is_empty() {
            return Ok(v4s);
        }

        let mut combined = v4s;
        combined.extend(v6s);
        if combined.is_empty() {
            return Err(Box::new(std::io::Error::new(
                std::io::ErrorKind::NotFound,
                format!("DNS tidak menemukan host {}", host),
            )));
        }
        Ok(combined)
    }

    async fn resolve_host_ips(&self, host: &str) -> Result<Vec<IpAddr>, BoxError> {
        if host.eq_ignore_ascii_case("localhost") {
            return Ok(vec![IpAddr::V4(Ipv4Addr::LOCALHOST)]);
        }
        if let Ok(ip) = host.parse::<IpAddr>() {
            return Ok(vec![ip]);
        }

        let provider = self.current_provider();
        let force_ipv4 = self.is_force_ipv4();
        let cache_key = format!(
            "{}:{:?}:{}",
            host.to_ascii_lowercase(),
            provider,
            if force_ipv4 { "4" } else { "6" }
        );

        loop {
            {
                let map = self.cache.read().await;
                if let Some(entry) = map.get(&cache_key) {
                    if Instant::now() < entry.expires_at && !entry.ips.is_empty() {
                        return Ok(entry.ips.clone());
                    }
                }
            }

            let waiter = {
                let mut inflight = self.in_flight.lock().await;
                if let Some(existing) = inflight.get(&cache_key) {
                    Some(Arc::clone(existing))
                } else {
                    inflight.insert(cache_key.clone(), Arc::new(Notify::new()));
                    None
                }
            };

            if let Some(notify) = waiter {
                let notified = notify.notified();
                tokio::pin!(notified);
                notified.as_mut().enable();
                {
                    let map = self.cache.read().await;
                    if let Some(entry) = map.get(&cache_key) {
                        if Instant::now() < entry.expires_at && !entry.ips.is_empty() {
                            return Ok(entry.ips.clone());
                        }
                    }
                }
                let _ = tokio::time::timeout(Duration::from_secs(2), notified).await;
                let map = self.cache.read().await;
                if let Some(entry) = map.get(&cache_key) {
                    if Instant::now() < entry.expires_at && !entry.ips.is_empty() {
                        return Ok(entry.ips.clone());
                    }
                }
                continue;
            }
            break;
        }

        let lookup_res = async {
            let ips = match provider {
                DohProvider::Auto => {
                    let mut doh_fut = Box::pin(self.resolve_via_doh(host, provider, force_ipv4));
                    tokio::select! {
                        doh_res = &mut doh_fut => {
                            if let Some(doh_ips) = doh_res {
                                doh_ips
                            } else {
                                Self::resolve_via_system(host, force_ipv4).await?
                            }
                        }
                        _ = tokio::time::sleep(Duration::from_millis(80)) => {
                            let mut sys_fut = Box::pin(Self::resolve_via_system(host, force_ipv4));
                            tokio::select! {
                                doh_res = &mut doh_fut => {
                                    if let Some(doh_ips) = doh_res {
                                        doh_ips
                                    } else {
                                        sys_fut.await?
                                    }
                                }
                                sys_res = &mut sys_fut => {
                                    match sys_res {
                                        Ok(sys_ips) => sys_ips,
                                        Err(sys_err) => {
                                            if let Some(doh_ips) = doh_fut.await {
                                                doh_ips
                                            } else {
                                                return Err(sys_err);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                DohProvider::Cloudflare | DohProvider::Google => {
                    if let Some(doh_ips) = self.resolve_via_doh(host, provider, force_ipv4).await {
                        doh_ips
                    } else {
                        Self::resolve_via_system(host, force_ipv4).await?
                    }
                }
                DohProvider::System => Self::resolve_via_system(host, force_ipv4).await?,
            };

            {
                let mut map = self.cache.write().await;
                if map.len() > 160 {
                    map.clear();
                }
                map.insert(
                    cache_key.clone(),
                    DnsCacheEntry {
                        expires_at: Instant::now() + Duration::from_secs(300),
                        ips: ips.clone(),
                    },
                );
            }
            Ok::<Vec<IpAddr>, BoxError>(ips)
        }
        .await;

        let notify_opt = {
            let mut inflight = self.in_flight.lock().await;
            inflight.remove(&cache_key)
        };
        if let Some(notify) = notify_opt {
            notify.notify_waiters();
        }

        lookup_res
    }
}

static SHARED_RESOLVER: OnceLock<Arc<RustifyDnsResolver>> = OnceLock::new();
static SHARED_HTTP: OnceLock<std::sync::RwLock<Option<reqwest::Client>>> = OnceLock::new();

pub(crate) fn shared_resolver() -> Arc<RustifyDnsResolver> {
    Arc::clone(SHARED_RESOLVER.get_or_init(|| Arc::new(RustifyDnsResolver::new())))
}

impl Resolve for RustifyDnsResolver {
    fn resolve(&self, name: Name) -> Resolving {
        let host = name.as_str().to_string();
        let resolver = shared_resolver();
        Box::pin(async move {
            let ips = resolver.resolve_host_ips(&host).await?;
            let addrs: Vec<SocketAddr> = ips.into_iter().map(|ip| SocketAddr::new(ip, 0)).collect();
            Ok(Box::new(addrs.into_iter()) as Addrs)
        })
    }
}

fn http_slot() -> &'static std::sync::RwLock<Option<reqwest::Client>> {
    SHARED_HTTP.get_or_init(|| std::sync::RwLock::new(None))
}

pub(crate) fn build_custom_client(
    timeout_secs: Option<u64>,
    user_agent: Option<&str>,
) -> Result<reqwest::Client> {
    let mut builder = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(6))
        .pool_idle_timeout(Duration::from_secs(60))
        .pool_max_idle_per_host(6)
        .tcp_nodelay(true)
        .dns_resolver(shared_resolver());

    if let Some(t) = timeout_secs {
        builder = builder.timeout(Duration::from_secs(t));
    }
    if let Some(ua) = user_agent {
        builder = builder.user_agent(ua);
    }

    builder.build().context("Gagal membuat HTTP client dengan In-App DNS")
}

pub(crate) async fn prewarm_host(host: &str) {
    let resolver = shared_resolver();
    let _ = resolver.resolve_host_ips(host).await;
}

pub(crate) fn get_shared_http_client() -> Result<reqwest::Client> {
    if let Ok(guard) = http_slot().read() {
        if let Some(ref c) = *guard {
            return Ok(c.clone());
        }
    }

    let built = build_custom_client(None, None)?;
    if let Ok(mut guard) = http_slot().write() {
        *guard = Some(built.clone());
    }
    Ok(built)
}

pub(crate) async fn apply_network_settings(doh_provider: &str, force_ipv4: bool) -> Result<()> {
    let resolver = shared_resolver();
    if let Ok(mut p) = resolver.provider.write() {
        *p = DohProvider::from_str(doh_provider);
    }
    resolver.force_ipv4.store(force_ipv4, Ordering::Release);
    reset_network_pool().await
}

pub(crate) async fn reset_network_pool() -> Result<()> {
    let resolver = shared_resolver();
    resolver.clear_cache().await;

    let fresh = build_custom_client(None, None)?;
    if let Ok(mut guard) = http_slot().write() {
        *guard = Some(fresh);
    } else {
        return Err(anyhow!("Gagal menyegarkan pool HTTP"));
    }
    Ok(())
}
