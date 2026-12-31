use crate::api::youtube::{get_client, map_track, SongItem};
use anyhow::{anyhow, Context, Result};
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::f64::consts::PI;
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone)]
pub struct DetectedTrack {
    pub title: String,
    pub artist: String,
    pub album: Option<String>,
    pub cover_url: Option<String>,
    pub source: String,
    pub matched_song: Option<SongItem>,
}

#[derive(Deserialize)]
struct LrcSearchItem {
    #[serde(rename = "trackName")]
    track_name: Option<String>,
    #[serde(rename = "artistName")]
    artist_name: Option<String>,
}

pub async fn detect_music_from_pcm(
    pcm_bytes: Vec<u8>,
    sample_rate: u32,
    optional_audd_token: Option<String>,
) -> Result<DetectedTrack> {
    if pcm_bytes.len() < 8000 {
        return Err(anyhow!("Audio terlalu pendek. Dekatkan HP ke sumber musik lalu coba lagi."));
    }

    let samples: Vec<i16> = pcm_bytes
        .chunks_exact(2)
        .map(|b| i16::from_le_bytes([b[0], b[1]]))
        .collect();

    let peak_amp = samples
        .iter()
        .map(|&s| (s as i32).abs())
        .max()
        .unwrap_or(0);
    if peak_amp < 120 {
        return Err(anyhow!(
            "Suara musik terlalu pelan atau mikrofon hening. Dekatkan ke speaker lalu coba lagi."
        ));
    }

    let rate = if sample_rate == 0 { 16000 } else { sample_rate };
    let sample_ms = ((samples.len() as u64) * 1000 / (rate as u64)).max(1000);

    let http = crate::net_dns::build_custom_client(Some(16), None)?;

    let mut last_err: String;

    match recognize_via_shazam(&http, &samples, rate, sample_ms).await {
        Ok(Some(mut track)) => {
            track.matched_song = resolve_on_ytm(&track.title, &track.artist).await;
            return Ok(track);
        }
        Ok(None) => {
            last_err = "Musik belum cocok di database Shazam. Pastikan lagu terdengar jelas atau coba mode Deteksi Lirik.".to_string();
        }
        Err(e) => {
            last_err = format!("Shazam: {}", e);
        }
    }

    if let Some(token) = optional_audd_token.as_deref().map(str::trim).filter(|t| !t.is_empty()) {
        match recognize_via_audd(&http, &pcm_bytes, rate, token).await {
            Ok(Some(mut track)) => {
                track.matched_song = resolve_on_ytm(&track.title, &track.artist).await;
                return Ok(track);
            }
            Ok(None) => {
                last_err = "Tidak ditemukan kecocokan di Shazam maupun AudD.".to_string();
            }
            Err(e) => {
                last_err = format!("{} | AudD: {}", last_err, e);
            }
        }
    }

    Err(anyhow!("{}", last_err))
}

pub async fn detect_music_by_lyrics(snippet: String) -> Result<Vec<SongItem>> {
    let trimmed = snippet.trim();
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }

    let http = crate::net_dns::build_custom_client(Some(10), Some("Rustify/3.5 (Android)"))?;

    let mut songs: Vec<SongItem> = Vec::new();
    let mut seen_ids: Vec<String> = Vec::new();

    if let Ok(resp) = http
        .get("https://lrclib.net/api/search")
        .query(&[("q", trimmed)])
        .send()
        .await
    {
        if resp.status().is_success() {
            if let Ok(items) = resp.json::<Vec<LrcSearchItem>>().await {
                let mut unique_pairs: Vec<(String, String)> = Vec::new();
                for item in items.into_iter().take(10) {
                    let title = item.track_name.unwrap_or_default().trim().to_string();
                    let artist = item.artist_name.unwrap_or_default().trim().to_string();
                    if title.is_empty() {
                        continue;
                    }
                    let key_exists = unique_pairs.iter().any(|(t, a)| {
                        t.eq_ignore_ascii_case(&title) && a.eq_ignore_ascii_case(&artist)
                    });
                    if !key_exists {
                        unique_pairs.push((title, artist));
                    }
                    if unique_pairs.len() >= 4 {
                        break;
                    }
                }

                for (title, artist) in unique_pairs {
                    if let Some(song) = resolve_on_ytm(&title, &artist).await {
                        if !seen_ids.contains(&song.id) {
                            seen_ids.push(song.id.clone());
                            songs.push(song);
                        }
                    }
                }
            }
        }
    }

    if let Ok(rp) = get_client() {
        if let Ok(results) = rp.query().music_search_tracks(trimmed).await {
            for track in results.items.items.into_iter().take(6) {
                let song = map_track(track);
                if !seen_ids.contains(&song.id) {
                    seen_ids.push(song.id.clone());
                    songs.push(song);
                }
            }
        }
    }

    Ok(songs)
}

async fn resolve_on_ytm(title: &str, artist: &str) -> Option<SongItem> {
    let rp = get_client().ok()?;
    let query = if artist.trim().is_empty() {
        title.trim().to_string()
    } else {
        format!("{} {}", title.trim(), artist.trim())
    };
    let results = rp.query().music_search_tracks(&query).await.ok()?;
    results.items.items.into_iter().next().map(map_track)
}

async fn recognize_via_shazam(
    http: &reqwest::Client,
    samples: &[i16],
    sample_rate: u32,
    sample_ms: u64,
) -> Result<Option<DetectedTrack>> {
    let sig_uri = build_shazam_signature_uri(samples, sample_rate);
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as u64;

    let uuid1 = pseudo_uuid(now_ms ^ 0x5A17_93F1_C24B_1109);
    let uuid2 = pseudo_uuid(now_ms.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407));
    let url = format!(
        "https://amp.shazam.com/discovery/v5/en/US/android/-/tag/{}/{}?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&video=v3",
        uuid1, uuid2
    );

    let payload = json!({
        "geolocation": {
            "altitude": 300,
            "latitude": 0,
            "longitude": 0
        },
        "signature": {
            "samplems": sample_ms,
            "timestamp": now_ms,
            "uri": sig_uri
        },
        "timestamp": now_ms,
        "timezone": "Asia/Makassar"
    });

    let resp = http
        .post(&url)
        .header("User-Agent", "Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8 Build/UQ1A.240205.004)")
        .header("Content-Language", "en_US")
        .header("Content-Type", "application/json")
        .json(&payload)
        .send()
        .await
        .context("Gagal menghubungi server deteksi musik")?;

    if !resp.status().is_success() {
        return Err(anyhow!("HTTP {}", resp.status().as_u16()));
    }

    let body: Value = resp.json().await.context("Respons deteksi tidak valid")?;
    let track = &body["track"];
    if track.is_null() {
        return Ok(None);
    }

    let title = track["title"].as_str().unwrap_or("").trim().to_string();
    let artist = track["subtitle"].as_str().unwrap_or("").trim().to_string();
    if title.is_empty() {
        return Ok(None);
    }

    let cover_url = track["images"]["coverarthq"]
        .as_str()
        .or_else(|| track["images"]["coverart"].as_str())
        .map(|s| s.to_string());

    let album = track["sections"]
        .as_array()
        .and_then(|secs| {
            secs.iter().find_map(|sec| {
                sec["metadata"].as_array().and_then(|meta| {
                    meta.iter().find_map(|m| {
                        if m["title"].as_str() == Some("Album") {
                            m["text"].as_str().map(|s| s.to_string())
                        } else {
                            None
                        }
                    })
                })
            })
        });

    Ok(Some(DetectedTrack {
        title,
        artist: if artist.is_empty() {
            "Unknown Artist".to_string()
        } else {
            artist
        },
        album,
        cover_url,
        source: "Shazam Acoustic Engine".to_string(),
        matched_song: None,
    }))
}

async fn recognize_via_audd(
    http: &reqwest::Client,
    pcm_bytes: &[u8],
    sample_rate: u32,
    api_token: &str,
) -> Result<Option<DetectedTrack>> {
    let wav = wrap_pcm_as_wav(pcm_bytes, sample_rate);
    let b64_audio = base64_encode(&wav);

    let resp = http
        .post("https://api.audd.io/")
        .form(&[
            ("api_token", api_token),
            ("audio", b64_audio.as_str()),
            ("return", "apple_music,spotify"),
        ])
        .send()
        .await
        .context("Gagal menghubungi AudD API")?;

    if !resp.status().is_success() {
        return Err(anyhow!("AudD HTTP {}", resp.status().as_u16()));
    }

    let data: Value = resp.json().await?;
    let res = &data["result"];
    if res.is_null() {
        return Ok(None);
    }

    let title = res["title"].as_str().unwrap_or("").trim().to_string();
    let artist = res["artist"].as_str().unwrap_or("").trim().to_string();
    if title.is_empty() {
        return Ok(None);
    }

    let album = res["album"].as_str().map(|s| s.to_string());
    let cover_url = res["spotify"]["album"]["images"]
        .as_array()
        .and_then(|arr| arr.first())
        .and_then(|img| img["url"].as_str())
        .map(|s| s.to_string());

    Ok(Some(DetectedTrack {
        title,
        artist: if artist.is_empty() {
            "Unknown Artist".to_string()
        } else {
            artist
        },
        album,
        cover_url,
        source: "AudD Audio Engine".to_string(),
        matched_song: None,
    }))
}

fn wrap_pcm_as_wav(pcm_bytes: &[u8], sample_rate: u32) -> Vec<u8> {
    let data_len = pcm_bytes.len() as u32;
    let file_size = 36u32.saturating_add(data_len);
    let byte_rate = sample_rate * 2;
    let mut wav = Vec::with_capacity(44 + pcm_bytes.len());
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&file_size.to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes());
    wav.extend_from_slice(&sample_rate.to_le_bytes());
    wav.extend_from_slice(&byte_rate.to_le_bytes());
    wav.extend_from_slice(&2u16.to_le_bytes());
    wav.extend_from_slice(&16u16.to_le_bytes());
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_len.to_le_bytes());
    wav.extend_from_slice(pcm_bytes);
    wav
}

struct FreqPeak {
    fft_pass: u32,
    peak_magnitude: u16,
    freq_bin: u16,
}

fn build_shazam_signature_uri(samples: &[i16], sample_rate: u32) -> String {
    let pcm_16k: Vec<f64> = if sample_rate == 16000 {
        samples.iter().map(|&s| s as f64).collect()
    } else {
        let ratio = sample_rate as f64 / 16000.0;
        let out_len = ((samples.len() as f64) / ratio) as usize;
        (0..out_len)
            .map(|i| {
                let idx = ((i as f64) * ratio) as usize;
                samples.get(idx).copied().unwrap_or(0) as f64
            })
            .collect()
    };

    const FFT_SIZE: usize = 2048;
    const HOP_SIZE: usize = 128;

    let hann: Vec<f64> = (0..FFT_SIZE)
        .map(|i| 0.5 * (1.0 - (2.0 * PI * (i as f64) / ((FFT_SIZE - 1) as f64)).cos()))
        .collect();

    let mut spectra: Vec<Vec<f64>> = Vec::new();
    let mut pos = 0usize;
    while pos + FFT_SIZE <= pcm_16k.len() {
        let mut re = vec![0.0f64; FFT_SIZE];
        let mut im = vec![0.0f64; FFT_SIZE];
        for i in 0..FFT_SIZE {
            re[i] = pcm_16k[pos + i] * hann[i];
        }
        fft_radix2(&mut re, &mut im);
        let mut mag = vec![0.0f64; FFT_SIZE / 2 + 1];
        for k in 0..=FFT_SIZE / 2 {
            let m = (re[k] * re[k] + im[k] * im[k]) / (1u64 << 17) as f64;
            mag[k] = m.max(0.0000000001);
        }
        spectra.push(mag);
        pos += HOP_SIZE;
    }

    let mut spread: Vec<Vec<f64>> = spectra.clone();
    let n_frames = spectra.len();
    for t in 0..n_frames {
        for f in 0..=FFT_SIZE / 2 {
            let mut m = spectra[t][f];
            for df in [-2isize, -1, 1, 2] {
                let nf = f as isize + df;
                if nf >= 0 && (nf as usize) <= FFT_SIZE / 2 {
                    if spectra[t][nf as usize] > m {
                        m = spectra[t][nf as usize];
                    }
                }
            }
            spread[t][f] = m;
        }
    }

    let mut band_peaks: BTreeMap<u32, Vec<FreqPeak>> = BTreeMap::new();
    if n_frames > 50 {
        for pass in 46..(n_frames - 3) {
            for bin in 10..1015 {
                let mag = spectra[pass][bin];
                if mag <= 1.0 / 64.0 {
                    continue;
                }
                let prev_max = spread[pass - 1][bin]
                    .max(spread[pass - 3][bin])
                    .max(spread[pass - 6][bin]);
                if mag <= prev_max {
                    continue;
                }

                let band_id: u32 = match bin {
                    32..=65 => 0x60030040,
                    66..=185 => 0x60030041,
                    186..=448 => 0x60030042,
                    449..=704 => 0x60030043,
                    _ => continue,
                };

                let log_mag = (mag.ln() * 1477.3 + 6144.0).clamp(0.0, 65535.0) as u16;
                let freq_val = (bin * 64) as u16;
                let list = band_peaks.entry(band_id).or_default();
                if list.len() < 250 {
                    list.push(FreqPeak {
                        fft_pass: pass as u32,
                        peak_magnitude: log_mag,
                        freq_bin: freq_val,
                    });
                }
            }
        }
    }

    let mut contents = Vec::new();
    contents.extend_from_slice(&0x40000000u32.to_le_bytes());
    contents.extend_from_slice(&0u32.to_le_bytes());

    for (band_id, peaks) in &band_peaks {
        if peaks.is_empty() {
            continue;
        }
        let mut band_buf = Vec::new();
        let mut last_pass = 0u32;
        for p in peaks {
            let mut diff = p.fft_pass.saturating_sub(last_pass);
            if diff >= 255 {
                band_buf.push(255u8);
                band_buf.extend_from_slice(&p.fft_pass.to_le_bytes());
                diff = 0;
            }
            band_buf.push(diff as u8);
            band_buf.extend_from_slice(&p.peak_magnitude.to_le_bytes());
            band_buf.extend_from_slice(&p.freq_bin.to_le_bytes());
            last_pass = p.fft_pass;
        }

        contents.extend_from_slice(&band_id.to_le_bytes());
        contents.extend_from_slice(&(band_buf.len() as u32).to_le_bytes());
        contents.extend_from_slice(&band_buf);
        while contents.len() % 4 != 0 {
            contents.push(0);
        }
    }

    let size_minus_header = (contents.len() + 8) as u32;
    let num_samples_plus_offset = (pcm_16k.len() as u32).saturating_add(4096);

    let mut header_body = Vec::with_capacity(48 + contents.len());
    header_body.extend_from_slice(&0xcafe2580u32.to_le_bytes());
    header_body.extend_from_slice(&0u32.to_le_bytes());
    header_body.extend_from_slice(&size_minus_header.to_le_bytes());
    header_body.extend_from_slice(&0x94119c00u32.to_le_bytes());
    header_body.extend_from_slice(&[0u8; 12]);
    header_body.extend_from_slice(&(3u32 << 27).to_le_bytes());
    header_body.extend_from_slice(&[0u8; 8]);
    header_body.extend_from_slice(&num_samples_plus_offset.to_le_bytes());
    header_body.extend_from_slice(&((15u32 << 19) + 0x40000).to_le_bytes());
    header_body.extend_from_slice(&contents);

    let crc = crc32_ieee(&header_body[8..]);
    header_body[4..8].copy_from_slice(&crc.to_le_bytes());

    format!("data:audio/vnd.shazam.sig;base64,{}", base64_encode(&header_body))
}

fn fft_radix2(re: &mut [f64], im: &mut [f64]) {
    let n = re.len();
    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while (j & bit) != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }

    let mut len = 2usize;
    while len <= n {
        let ang = -2.0 * PI / (len as f64);
        let wlen_re = ang.cos();
        let wlen_im = ang.sin();
        let mut i = 0usize;
        while i < n {
            let mut w_re = 1.0f64;
            let mut w_im = 0.0f64;
            let half = len / 2;
            for k in 0..half {
                let u_re = re[i + k];
                let u_im = im[i + k];
                let v_re = re[i + k + half] * w_re - im[i + k + half] * w_im;
                let v_im = re[i + k + half] * w_im + im[i + k + half] * w_re;
                re[i + k] = u_re + v_re;
                im[i + k] = u_im + v_im;
                re[i + k + half] = u_re - v_re;
                im[i + k + half] = u_im - v_im;
                let next_w_re = w_re * wlen_re - w_im * wlen_im;
                w_im = w_re * wlen_im + w_im * wlen_re;
                w_re = next_w_re;
            }
            i += len;
        }
        len <<= 1;
    }
}

fn crc32_ieee(data: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for &byte in data {
        crc ^= byte as u32;
        for _ in 0..8 {
            if (crc & 1) != 0 {
                crc = (crc >> 1) ^ 0xEDB8_8320;
            } else {
                crc >>= 1;
            }
        }
    }
    !crc
}

fn base64_encode(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(((input.len() + 2) / 3) * 4);
    let mut i = 0;
    while i < input.len() {
        let b0 = input[i] as u32;
        let b1 = if i + 1 < input.len() { input[i + 1] as u32 } else { 0 };
        let b2 = if i + 2 < input.len() { input[i + 2] as u32 } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;

        out.push(TABLE[((triple >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((triple >> 12) & 0x3F) as usize] as char);
        if i + 1 < input.len() {
            out.push(TABLE[((triple >> 6) & 0x3F) as usize] as char);
        } else {
            out.push('=');
        }
        if i + 2 < input.len() {
            out.push(TABLE[(triple & 0x3F) as usize] as char);
        } else {
            out.push('=');
        }
        i += 3;
    }
    out
}

fn pseudo_uuid(seed: u64) -> String {
    let mut s = seed;
    let mut next_u32 = || -> u32 {
        s ^= s << 13;
        s ^= s >> 7;
        s ^= s << 17;
        (s & 0xFFFF_FFFF) as u32
    };
    let a = next_u32();
    let b = (next_u32() & 0xFFFF) as u16;
    let c = ((next_u32() & 0x0FFF) | 0x4000) as u16;
    let d = ((next_u32() & 0x3FFF) | 0x8000) as u16;
    let e1 = (next_u32() & 0xFFFF) as u16;
    let e2 = next_u32();
    format!("{:08x}-{:04x}-{:04x}-{:04x}-{:04x}{:08x}", a, b, c, d, e1, e2)
}
