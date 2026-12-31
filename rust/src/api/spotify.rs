use crate::api::youtube::{get_client, map_track, SongItem};
use crate::frb_generated::StreamSink;
use anyhow::{anyhow, Context, Result};
use futures_util::stream::{self, StreamExt};
use serde_json::Value;
use std::collections::BTreeMap;

#[derive(Debug, Clone)]
pub struct SpotifyImportProgress {
    pub stage: String,
    pub message: String,
    pub playlist_name: String,
    pub cover_url: Option<String>,
    pub processed: u32,
    pub total: u32,
    pub matched_count: u32,
    pub failed_count: u32,
    pub is_done: bool,
    pub error: Option<String>,
    pub songs: Vec<SongItem>,
    /// Sejajar dengan `songs`: kunci lagu Spotify asalnya.
    pub song_keys: Vec<String>,
    /// Seluruh isi playlist Spotify sesuai urutan, termasuk yang dilewati.
    pub all_keys: Vec<String>,
}

#[derive(Debug, Clone)]
struct RawSpotifyTrack {
    title: String,
    artist: String,
    duration_secs: u32,
}

#[derive(Debug, Clone)]
struct ParsedSpotifyCollection {
    name: String,
    cover_url: Option<String>,
    tracks: Vec<RawSpotifyTrack>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SpotifyKind {
    Playlist,
    Album,
    Track,
}

pub async fn import_spotify_url(
    url: String,
    optional_bearer_token: Option<String>,
    skip_keys: Vec<String>,
    sink: StreamSink<SpotifyImportProgress>,
) -> Result<()> {
    if let Err(err) = run_spotify_import(&url, optional_bearer_token.as_deref(), &skip_keys, &sink).await {
        let _ = sink.add(SpotifyImportProgress {
            stage: "error".to_string(),
            message: err.to_string(),
            playlist_name: String::new(),
            cover_url: None,
            processed: 0,
            total: 0,
            matched_count: 0,
            failed_count: 0,
            is_done: false,
            error: Some(err.to_string()),
            songs: Vec::new(),
            song_keys: Vec::new(),
            all_keys: Vec::new(),
        });
    }
    Ok(())
}

async fn run_spotify_import(
    raw_input: &str,
    bearer_token: Option<&str>,
    skip_keys: &[String],
    sink: &StreamSink<SpotifyImportProgress>,
) -> Result<()> {
    let _ = sink.add(SpotifyImportProgress {
        stage: "fetching".to_string(),
        message: "Mengambil daftar lagu dari tautan Spotify...".to_string(),
        playlist_name: String::new(),
        cover_url: None,
        processed: 0,
        total: 0,
        matched_count: 0,
        failed_count: 0,
        is_done: false,
        error: None,
        songs: Vec::new(),
            song_keys: Vec::new(),
            all_keys: Vec::new(),
    });

    let http = crate::net_dns::build_custom_client(
        Some(20),
        Some("Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Mobile Safari/537.36"),
    )?;

    let token_clean = bearer_token.map(str::trim).filter(|t| !t.is_empty());

    let collection = if raw_input.contains("/collection/tracks") {
        let token = token_clean.ok_or_else(|| anyhow!("Lagu yang Disukai butuh login Spotify"))?;
        fetch_liked_songs(&http, token).await?
    } else {
        let (kind, id) = resolve_spotify_target(&http, raw_input).await?;
        match (token_clean, kind) {
            (Some(token), SpotifyKind::Playlist) => {
                match fetch_playlist_via_web_api(&http, &id, token).await {
                    Ok(c) if !c.tracks.is_empty() => c,
                    // Playlist orang lain: isinya hanya bisa dibaca lewat halaman publik.
                    _ => fetch_via_spotify_embed(&http, kind, &id).await?,
                }
            }
            _ => fetch_via_spotify_embed(&http, kind, &id).await?,
        }
    };

    if collection.tracks.is_empty() {
        return Err(anyhow!(
            "Tidak ada lagu ditemukan. Pastikan playlist Spotify bersifat Publik (bukan Privat)."
        ));
    }

    let all_keys: Vec<String> = collection.tracks.iter().map(track_key).collect();
    let skip: std::collections::HashSet<&String> = skip_keys.iter().collect();
    let pending: Vec<RawSpotifyTrack> = collection
        .tracks
        .into_iter()
        .filter(|t| !skip.contains(&track_key(t)))
        .collect();
    let total = pending.len() as u32;
    let playlist_name = if collection.name.trim().is_empty() {
        "Spotify Import".to_string()
    } else {
        collection.name.clone()
    };

    let _ = sink.add(SpotifyImportProgress {
        stage: "matching".to_string(),
        message: format!(
            "Ditemukan {} lagu di \"{}\". Mencocokkan ke YouTube Music...",
            total, playlist_name
        ),
        playlist_name: playlist_name.clone(),
        cover_url: collection.cover_url.clone(),
        processed: 0,
        total,
        matched_count: 0,
        failed_count: 0,
        is_done: false,
        error: None,
        songs: Vec::new(),
            song_keys: Vec::new(),
            all_keys: Vec::new(),
    });

    let rp = get_client()?;
    let indexed_tracks: Vec<(usize, RawSpotifyTrack)> =
        pending.into_iter().enumerate().collect();

    let mut ordered_results: BTreeMap<usize, (String, SongItem)> = BTreeMap::new();
    let mut processed: u32 = 0;
    let mut matched_count: u32 = 0;
    let mut failed_count: u32 = 0;

    let mut match_stream = stream::iter(indexed_tracks)
        .map(|(idx, raw)| async move {
            let matched = match_track_on_ytm(rp, &raw).await;
            let key = track_key(&raw);
            (idx, raw.title, key, matched)
        })
        .buffer_unordered(3);

    while let Some((idx, track_title, key, maybe_song)) = match_stream.next().await {
        processed += 1;
        match maybe_song {
            Some(song) => {
                matched_count += 1;
                ordered_results.insert(idx, (key, song));
            }
            None => {
                failed_count += 1;
            }
        }

        let _ = sink.add(SpotifyImportProgress {
            stage: "matching".to_string(),
            message: format!("Mencocokkan ({}/{}): {}", processed, total, track_title),
            playlist_name: playlist_name.clone(),
            cover_url: collection.cover_url.clone(),
            processed,
            total,
            matched_count,
            failed_count,
            is_done: false,
            error: None,
            songs: Vec::new(),
            song_keys: Vec::new(),
            all_keys: Vec::new(),
        });
    }

    let (song_keys, final_songs): (Vec<String>, Vec<SongItem>) =
        ordered_results.into_values().unzip();
    if final_songs.is_empty() && total > 0 {
        return Err(anyhow!(
            "Semua lagu gagal dicocokkan di YouTube Music. Coba periksa koneksi internetmu."
        ));
    }

    let _ = sink.add(SpotifyImportProgress {
        stage: "done".to_string(),
        message: format!(
            "Selesai! {} dari {} lagu berhasil diimpor ke \"{}\".",
            final_songs.len(),
            total,
            playlist_name
        ),
        playlist_name,
        cover_url: collection.cover_url,
        processed: total,
        total,
        matched_count,
        failed_count,
        is_done: true,
        error: None,
        songs: final_songs,
        song_keys,
        all_keys,
    });

    Ok(())
}

fn track_key(t: &RawSpotifyTrack) -> String {
    format!("{}|{}", t.title.to_lowercase(), t.artist.to_lowercase())
}

async fn resolve_spotify_target(
    http: &reqwest::Client,
    raw_input: &str,
) -> Result<(SpotifyKind, String)> {
    let trimmed = raw_input.trim();
    if trimmed.is_empty() {
        return Err(anyhow!("Tautan Spotify tidak boleh kosong"));
    }

    if let Some(rest) = trimmed.strip_prefix("spotify:") {
        let parts: Vec<&str> = rest.split(':').collect();
        if parts.len() >= 2 {
            let kind = match parts[0] {
                "playlist" => SpotifyKind::Playlist,
                "album" => SpotifyKind::Album,
                "track" => SpotifyKind::Track,
                _ => return Err(anyhow!("Format URI Spotify tidak didukung")),
            };
            let id = parts[1].trim().to_string();
            if !id.is_empty() {
                return Ok((kind, id));
            }
        }
    }

    let mut url_to_parse = trimmed.to_string();
    if trimmed.contains("spotify.link") || trimmed.contains("spoti.fi") {
        let resp = http
            .get(trimmed)
            .send()
            .await
            .context("Gagal membuka short link Spotify")?;
        url_to_parse = resp.url().as_str().to_string();
    }

    let clean_path = url_to_parse.split('?').next().unwrap_or(&url_to_parse);
    let segments: Vec<&str> = clean_path.split('/').filter(|s| !s.is_empty()).collect();

    for i in 0..segments.len() {
        if i + 1 < segments.len() {
            let id = segments[i + 1].trim();
            if !id.is_empty() {
                match segments[i] {
                    "playlist" => return Ok((SpotifyKind::Playlist, id.to_string())),
                    "album" => return Ok((SpotifyKind::Album, id.to_string())),
                    "track" => return Ok((SpotifyKind::Track, id.to_string())),
                    _ => {}
                }
            }
        }
    }

    Err(anyhow!(
        "URL Spotify tidak dikenali. Gunakan tautan playlist, album, atau lagu dari open.spotify.com."
    ))
}

async fn fetch_via_spotify_embed(
    http: &reqwest::Client,
    kind: SpotifyKind,
    id: &str,
) -> Result<ParsedSpotifyCollection> {
    let segment = match kind {
        SpotifyKind::Playlist => "playlist",
        SpotifyKind::Album => "album",
        SpotifyKind::Track => "track",
    };

    let embed_url = format!("https://open.spotify.com/embed/{}/{}", segment, id);
    let resp = http
        .get(&embed_url)
        .send()
        .await
        .context("Gagal menghubungi halaman Spotify")?;

    if !resp.status().is_success() {
        return Err(anyhow!(
            "Spotify mengembalikan HTTP {}. Pastikan playlist bersifat Publik.",
            resp.status()
        ));
    }

    let html = resp
        .text()
        .await
        .context("Gagal membaca respons HTML Spotify")?;

    let json_str = extract_next_data_json(&html)
        .ok_or_else(|| anyhow!("Gagal membaca data playlist dari Spotify (struktur halaman tidak ditemukan)"))?;

    let root: Value = serde_json::from_str(json_str)
        .context("Gagal mem-parsing JSON metadata Spotify")?;

    let entity = &root["props"]["pageProps"]["state"]["data"]["entity"];
    if entity.is_null() {
        return Err(anyhow!(
            "Data playlist kosong. Pastikan tautan Spotify valid dan bersifat Publik."
        ));
    }

    let name = entity["name"]
        .as_str()
        .or_else(|| entity["title"].as_str())
        .unwrap_or("Spotify Playlist")
        .trim()
        .to_string();

    let cover_url = entity["coverArt"]["sources"]
        .as_array()
        .and_then(|arr| arr.first())
        .and_then(|src| src["url"].as_str())
        .or_else(|| {
            entity["visualIdentity"]["image"]
                .as_array()
                .and_then(|arr| arr.first())
                .and_then(|src| src["url"].as_str())
        })
        .map(|s| s.to_string());

    let mut tracks = Vec::new();

    if kind == SpotifyKind::Track {
        let title = clean_spotify_text(entity["name"].as_str().unwrap_or(&name));
        let artist = entity["artists"]
            .as_array()
            .map(|arr| {
                arr.iter()
                    .filter_map(|a| a["name"].as_str())
                    .collect::<Vec<_>>()
                    .join(", ")
            })
            .unwrap_or_default();
        let duration_secs = (entity["duration"].as_u64().unwrap_or(0) / 1000) as u32;
        if !title.is_empty() {
            tracks.push(RawSpotifyTrack {
                title,
                artist: clean_spotify_text(&artist),
                duration_secs,
            });
        }
    } else if let Some(track_list) = entity["trackList"].as_array() {
        for item in track_list {
            let title = clean_spotify_text(item["title"].as_str().unwrap_or(""));
            let artist = clean_spotify_text(item["subtitle"].as_str().unwrap_or(""));
            let duration_secs = (item["duration"].as_u64().unwrap_or(0) / 1000) as u32;
            if !title.is_empty() {
                tracks.push(RawSpotifyTrack {
                    title,
                    artist,
                    duration_secs,
                });
            }
        }
    }

    Ok(ParsedSpotifyCollection {
        name,
        cover_url,
        tracks,
    })
}

async fn web_api_get(http: &reqwest::Client, url: &str, token: &str) -> Result<Value> {
    let resp = http
        .get(url)
        .bearer_auth(token)
        .send()
        .await
        .context("Gagal menghubungi Spotify Web API")?;
    if !resp.status().is_success() {
        return Err(anyhow!("Spotify Web API menolak (HTTP {})", resp.status()));
    }
    Ok(resp.json().await?)
}

/// Ikuti semua halaman. Gagal di tengah dianggap gagal agar playlist tidak terpotong.
async fn web_api_tracks(
    http: &reqwest::Client,
    first_url: String,
    token: &str,
) -> Result<Vec<RawSpotifyTrack>> {
    let mut tracks = Vec::new();
    let mut next = Some(first_url);
    let mut pages = 0;
    while let Some(url) = next {
        if pages >= 40 {
            break;
        }
        pages += 1;
        let page = web_api_get(http, &url, token).await?;
        collect_web_api_tracks(&page["items"], &mut tracks);
        next = page["next"].as_str().map(|s| s.to_string());
    }
    Ok(tracks)
}

async fn fetch_playlist_via_web_api(
    http: &reqwest::Client,
    playlist_id: &str,
    token: &str,
) -> Result<ParsedSpotifyCollection> {
    let base = format!("https://api.spotify.com/v1/playlists/{}", playlist_id);
    let meta = web_api_get(http, &base, token).await?;
    let tracks = web_api_tracks(http, format!("{}/items?limit=50", base), token).await?;
    Ok(ParsedSpotifyCollection {
        name: meta["name"].as_str().unwrap_or("Spotify Playlist").to_string(),
        cover_url: meta["images"][0]["url"].as_str().map(|s| s.to_string()),
        tracks,
    })
}

async fn fetch_liked_songs(
    http: &reqwest::Client,
    token: &str,
) -> Result<ParsedSpotifyCollection> {
    let url = "https://api.spotify.com/v1/me/tracks?limit=50".to_string();
    Ok(ParsedSpotifyCollection {
        name: "Lagu yang Disukai".to_string(),
        cover_url: None,
        tracks: web_api_tracks(http, url, token).await?,
    })
}

fn collect_web_api_tracks(items_val: &Value, out: &mut Vec<RawSpotifyTrack>) {
    if let Some(items) = items_val.as_array() {
        for entry in items {
            // API baru memakai "item", yang lama "track".
            let track = if entry["item"].is_object() {
                &entry["item"]
            } else {
                &entry["track"]
            };
            if !track.is_object() {
                continue;
            }
            let title = clean_spotify_text(track["name"].as_str().unwrap_or(""));
            if title.is_empty() {
                continue;
            }
            let artist = track["artists"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|a| a["name"].as_str())
                        .collect::<Vec<_>>()
                        .join(", ")
                })
                .unwrap_or_default();
            let duration_secs = (track["duration_ms"].as_u64().unwrap_or(0) / 1000) as u32;
            out.push(RawSpotifyTrack {
                title,
                artist: clean_spotify_text(&artist),
                duration_secs,
            });
        }
    }
}

fn extract_next_data_json(html: &str) -> Option<&str> {
    let marker = "id=\"__NEXT_DATA__\"";
    let start_idx = html.find(marker)?;
    let after_marker = &html[start_idx..];
    let json_start_rel = after_marker.find('>')? + 1;
    let json_slice = &after_marker[json_start_rel..];
    let json_end_rel = json_slice.find("</script>")?;
    Some(json_slice[..json_end_rel].trim())
}

fn clean_spotify_text(input: &str) -> String {
    input.replace('\u{00a0}', " ").trim().to_string()
}

async fn match_track_on_ytm(
    rp: &'static rustypipe::client::RustyPipe,
    raw: &RawSpotifyTrack,
) -> Option<SongItem> {
    let query = if raw.artist.is_empty() {
        raw.title.clone()
    } else {
        format!("{} {}", raw.title, raw.artist)
    };

    // Sekali coba ulang: saat impor puluhan lagu, sebagian pencarian bisa gagal sesaat.
    let results = match rp.query().music_search_tracks(&query).await {
        Ok(r) => r,
        Err(_) => {
            tokio::time::sleep(std::time::Duration::from_millis(900)).await;
            rp.query().music_search_tracks(&query).await.ok()?
        }
    };
    let candidates = results.items.items;
    if candidates.is_empty() {
        return None;
    }

    // Lebih baik dilewati daripada salah lagu.
    let best = candidates
        .into_iter()
        .take(10)
        .enumerate()
        .filter_map(|(pos, track)| {
            let artists: Vec<&str> = track.artists.iter().map(|a| a.name.as_str()).collect();
            let score = match_score(
                &raw.title,
                &raw.artist,
                raw.duration_secs,
                &track.name,
                &artists,
                track.duration,
            )?;
            Some((score, std::cmp::Reverse(pos), track))
        })
        .max_by_key(|(score, pos, _)| (*score, *pos))?
        .2;

    Some(map_track(best))
}

/// Huruf dan angka saja, dipisah satu spasi.
fn plain(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .map(|c| if c.is_alphanumeric() { c } else { ' ' })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

/// Judul tanpa keterangan dalam kurung dan setelah " - ".
fn core_title(s: &str) -> String {
    let mut depth = 0;
    let mut out = String::new();
    for c in s.chars() {
        match c {
            '(' | '[' => depth += 1,
            ')' | ']' => depth -= 1,
            _ if depth <= 0 => out.push(c),
            _ => {}
        }
    }
    let core = plain(out.split(" - ").next().unwrap_or(&out));
    if core.is_empty() {
        plain(s)
    } else {
        core
    }
}

fn has_words(hay: &str, needle: &str) -> bool {
    !needle.is_empty() && format!(" {hay} ").contains(&format!(" {needle} "))
}

/// None berarti kandidat ini bukan lagu yang dicari.
fn match_score(
    title: &str,
    artist: &str,
    secs: u32,
    cand_title: &str,
    cand_artists: &[&str],
    cand_secs: Option<u32>,
) -> Option<i32> {
    let (want, got) = (core_title(title), core_title(cand_title));
    let mut score = if want == got {
        10
    } else if has_words(&got, &want) || has_words(&want, &got) {
        6
    } else {
        return None;
    };

    let wanted_artists: Vec<String> = artist.split(',').map(plain).collect();
    let artist_ok = cand_artists.iter().map(|a| plain(a)).any(|c| {
        wanted_artists
            .iter()
            .any(|w| has_words(&c, w) || has_words(w, &c))
    });
    if artist_ok {
        score += 8;
    }

    let diff = match cand_secs {
        Some(d) if secs > 0 => Some(d.abs_diff(secs)),
        _ => None,
    };
    score += match diff {
        Some(0..=3) => 5,
        Some(4..=8) => 3,
        Some(9..=20) => 1,
        Some(d) if d > 45 => -6,
        _ => 0,
    };
    // Artis berbeda hanya diterima bila judul sama persis dan durasi pas.
    if !artist_ok && !(want == got && diff.map_or(false, |d| d <= 3)) {
        return None;
    }

    let (full, full_cand) = (plain(title), plain(cand_title));
    for word in [
        "remix", "live", "cover", "karaoke", "instrumental", "acoustic", "sped up",
        "slowed", "reverb", "nightcore",
    ] {
        if has_words(&full, word) != has_words(&full_cand, word) {
            score -= 7;
        }
    }
    (score >= 8).then_some(score)
}

#[cfg(test)]
mod tests {
    use super::match_score;

    #[test]
    fn matching() {
        let s = |t, a: &[&str], d| match_score("Hati-Hati di Jalan", "Tulus", 242, t, a, Some(d));
        assert!(s("Hati-Hati di Jalan", &["Tulus"], 242).is_some());
        assert!(s("Lagu Lain", &["Tulus"], 242).is_none());
        assert!(s("Hati-Hati di Jalan", &["Orang Lain"], 260).is_none());
        assert!(s("Hati-Hati di Jalan", &["Tulus"], 242) > s("Hati-Hati di Jalan (Live)", &["Tulus"], 242));
        assert!(match_score("Yellow - Remastered", "Coldplay", 266, "Yellow", &["Coldplay"], Some(267)).is_some());
    }
}

#[cfg(test)]
mod web_api_tests {
    use super::*;

    #[test]
    fn membaca_format_baru_dan_lama() {
        let v = serde_json::json!([
            {"item": {"name": "A", "duration_ms": 61000, "artists": [{"name": "X"}, {"name": "Y"}]}},
            {"track": {"name": "B", "duration_ms": 1000, "artists": []}},
            {"item": null, "track": null}
        ]);
        let mut out = Vec::new();
        collect_web_api_tracks(&v, &mut out);
        assert_eq!(out.len(), 2);
        assert_eq!((out[0].title.as_str(), out[0].artist.as_str(), out[0].duration_secs), ("A", "X, Y", 61));
        assert_eq!(out[1].title, "B");
    }
}
