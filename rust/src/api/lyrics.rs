use crate::api::youtube::get_client;
use anyhow::Result;
use serde::Deserialize;

#[derive(Debug, Clone)]
pub struct LyricsData {
    pub synced_lyrics: Option<String>,
    pub plain_lyrics: Option<String>,
    pub source: String,
}

#[derive(Deserialize)]
struct LrcLibResponse {
    #[serde(rename = "syncedLyrics")]
    synced_lyrics: Option<String>,
    #[serde(rename = "plainLyrics")]
    plain_lyrics: Option<String>,
    duration: Option<f64>,
}

fn clean_title_for_lyrics(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut depth_paren: i32 = 0;
    let mut depth_bracket: i32 = 0;

    for ch in raw.chars() {
        match ch {
            '(' => depth_paren += 1,
            ')' => {
                if depth_paren > 0 {
                    depth_paren -= 1;
                }
            }
            '[' => depth_bracket += 1,
            ']' => {
                if depth_bracket > 0 {
                    depth_bracket -= 1;
                }
            }
            _ => {
                if depth_paren == 0 && depth_bracket == 0 {
                    out.push(ch);
                }
            }
        }
    }

    let trimmed = out
        .split('|')
        .next()
        .unwrap_or(&out)
        .replace("Official Music Video", "")
        .replace("Official Video", "")
        .replace("Official Audio", "")
        .replace("Lyric Video", "")
        .trim()
        .to_string();

    if trimmed.is_empty() {
        raw.trim().to_string()
    } else {
        trimmed
    }
}

fn primary_artist(raw: &str) -> String {
    let first = raw
        .split(',')
        .next()
        .unwrap_or(raw)
        .split('&')
        .next()
        .unwrap_or(raw)
        .split("feat.")
        .next()
        .unwrap_or(raw)
        .split("ft.")
        .next()
        .unwrap_or(raw)
        .trim()
        .to_string();
    if first.is_empty() {
        raw.trim().to_string()
    } else {
        first
    }
}

pub async fn fetch_lyrics(
    video_id: String,
    title: String,
    artist: String,
    duration_secs: u32,
) -> Result<LyricsData> {
    let clean_title = clean_title_for_lyrics(&title);
    let clean_artist = primary_artist(&artist);

    if let Ok(Some(lrc)) = fetch_from_lrclib_exact(&clean_title, &clean_artist, duration_secs).await {
        return Ok(lrc);
    }

    let search_q = format!("{} {}", clean_title, clean_artist);
    if let Ok(Some(lrc)) = fetch_from_lrclib_search(&search_q, duration_secs).await {
        return Ok(lrc);
    }

    if !video_id.starts_with("local_") {
        if let Ok(rp) = get_client() {
            if let Ok(details) = rp.query().music_details(&video_id).await {
                if let Some(lyrics_id) = details.lyrics_id {
                    if let Ok(ytm_lyrics) = rp.query().music_lyrics(&lyrics_id).await {
                        let body = ytm_lyrics.body.trim().to_string();
                        if !body.is_empty() {
                            return Ok(LyricsData {
                                synced_lyrics: None,
                                plain_lyrics: Some(body),
                                source: "YouTube Music".to_string(),
                            });
                        }
                    }
                }
            }
        }
    }

    Ok(LyricsData {
        synced_lyrics: None,
        plain_lyrics: None,
        source: "Tidak ditemukan".to_string(),
    })
}

pub async fn search_lyrics_manual(query: String, duration_secs: u32) -> Result<LyricsData> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Ok(LyricsData {
            synced_lyrics: None,
            plain_lyrics: None,
            source: "Query kosong".to_string(),
        });
    }
    if let Ok(Some(lrc)) = fetch_from_lrclib_search(trimmed, duration_secs).await {
        return Ok(lrc);
    }
    Ok(LyricsData {
        synced_lyrics: None,
        plain_lyrics: None,
        source: "Tidak ditemukan".to_string(),
    })
}

async fn fetch_from_lrclib_exact(
    title: &str,
    artist: &str,
    duration_secs: u32,
) -> Result<Option<LyricsData>> {
    let client = crate::net_dns::build_custom_client(Some(8), Some("Rustify/3.5 (Android)"))?;

    let mut params = vec![
        ("track_name", title.to_string()),
        ("artist_name", artist.to_string()),
    ];
    if duration_secs > 0 {
        params.push(("duration", duration_secs.to_string()));
    }

    let resp = client
        .get("https://lrclib.net/api/get")
        .query(&params)
        .send()
        .await?;

    if !resp.status().is_success() {
        return Ok(None);
    }

    let parsed: LrcLibResponse = resp.json().await?;
    let synced = parsed.synced_lyrics.filter(|s| !s.trim().is_empty());
    let plain = parsed.plain_lyrics.filter(|s| !s.trim().is_empty());

    if synced.is_none() && plain.is_none() {
        return Ok(None);
    }

    Ok(Some(LyricsData {
        synced_lyrics: synced,
        plain_lyrics: plain,
        source: "LRCLIB".to_string(),
    }))
}

async fn fetch_from_lrclib_search(
    query: &str,
    duration_secs: u32,
) -> Result<Option<LyricsData>> {
    let client = crate::net_dns::build_custom_client(Some(8), Some("Rustify/3.5 (Android)"))?;

    let resp = client
        .get("https://lrclib.net/api/search")
        .query(&[("q", query)])
        .send()
        .await?;

    if !resp.status().is_success() {
        return Ok(None);
    }

    let list: Vec<LrcLibResponse> = resp.json().await?;
    let mut best: Option<(bool, u32, Option<String>, Option<String>)> = None;

    for item in list.into_iter().take(12) {
        let synced = item.synced_lyrics.filter(|s| !s.trim().is_empty());
        let plain = item.plain_lyrics.filter(|s| !s.trim().is_empty());
        if synced.is_none() && plain.is_none() {
            continue;
        }
        let has_synced = synced.is_some();
        let diff = if duration_secs > 0 {
            let d = item.duration.unwrap_or(duration_secs as f64).round().max(0.0) as u32;
            d.abs_diff(duration_secs)
        } else {
            0
        };

        let replace = match &best {
            None => true,
            Some((best_synced, best_diff, _, _)) => {
                (has_synced && !*best_synced) || (has_synced == *best_synced && diff < *best_diff)
            }
        };
        if replace {
            best = Some((has_synced, diff, synced, plain));
        }
    }

    if let Some((_, _, synced, plain)) = best {
        return Ok(Some(LyricsData {
            synced_lyrics: synced,
            plain_lyrics: plain,
            source: "LRCLIB Search".to_string(),
        }));
    }

    Ok(None)
}
