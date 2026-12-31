use crate::api::youtube::{
    fetch_segment_bytes_retry, get_http_client, open_range_response, resolve_direct_stream,
    resolve_download_source, reset_visitor_data, try_copy_completed_cache, DownloadSource, ResolvedDirectStream,
    ResolvedHlsStream,
};
use crate::frb_generated::StreamSink;
use anyhow::{anyhow, Context, Result};
use futures_util::StreamExt;
use std::path::{Path, PathBuf};
use std::time::Duration;
use tokio::fs;
use tokio::io::AsyncWriteExt;

#[derive(Debug, Clone)]
pub struct DownloadProgress {
    pub video_id: String,
    pub downloaded_kb: u32,
    pub total_kb: u32,
    pub progress: f64,
    pub file_path: Option<String>,
    pub is_done: bool,
    pub error: Option<String>,
}

pub async fn download_audio(
    video_id: String,
    save_dir: String,
    sink: StreamSink<DownloadProgress>,
) -> Result<()> {
    if let Err(err) = run_download(&video_id, &save_dir, &sink).await {
        let _ = sink.add(DownloadProgress {
            video_id,
            downloaded_kb: 0,
            total_kb: 0,
            progress: 0.0,
            file_path: None,
            is_done: false,
            error: Some(err.to_string()),
        });
    }
    Ok(())
}

async fn run_download(
    video_id: &str,
    save_dir: &str,
    sink: &StreamSink<DownloadProgress>,
) -> Result<()> {
    let _ = sink.add(DownloadProgress {
        video_id: video_id.to_string(),
        downloaded_kb: 0,
        total_kb: 0,
        progress: 0.02,
        file_path: None,
        is_done: false,
        error: None,
    });

    let dir_path = PathBuf::from(save_dir);
    fs::create_dir_all(&dir_path)
        .await
        .context("Gagal membuat folder unduhan")?;

    // Fast path: instant copy from completed playback cache (Direct or HLS)
    if let Some((final_path, bytes)) = try_copy_completed_cache(video_id, &dir_path).await {
        let total_kb = (bytes / 1024) as u32;
        let _ = sink.add(DownloadProgress {
            video_id: video_id.to_string(),
            downloaded_kb: total_kb,
            total_kb,
            progress: 1.0,
            file_path: Some(final_path.to_string_lossy().to_string()),
            is_done: true,
            error: None,
        });
        return Ok(());
    }

    // Coba sampai 3 kali; tiap gagal, klien YouTube yang bermasalah dilewati.
    let mut skip: Vec<String> = Vec::new();
    let mut last_err = anyhow!("Unduhan gagal");
    let mut done: Option<(PathBuf, u64)> = None;

    for attempt in 1..=3u64 {
        match download_once(video_id, &dir_path, &mut skip, sink).await {
            Ok(result) => {
                done = Some(result);
                break;
            }
            Err(err) => {
                last_err = err;
                if attempt == 2 {
                    skip.clear();
                }
                reset_visitor_data().await;
                tokio::time::sleep(Duration::from_millis(1200 * attempt)).await;
            }
        }
    }

    let Some((final_path, downloaded)) = done else {
        return Err(last_err);
    };

    let total_kb = (downloaded / 1024) as u32;
    let _ = sink.add(DownloadProgress {
        video_id: video_id.to_string(),
        downloaded_kb: total_kb,
        total_kb,
        progress: 1.0,
        file_path: Some(final_path.to_string_lossy().to_string()),
        is_done: true,
        error: None,
    });

    Ok(())
}

async fn download_once(
    video_id: &str,
    dir_path: &Path,
    skip: &mut Vec<String>,
    sink: &StreamSink<DownloadProgress>,
) -> Result<(PathBuf, u64)> {
    let http = get_http_client()?;
    let source = resolve_download_source(video_id, skip).await?;
    skip.push(match &source {
        DownloadSource::Direct(d) => d.client_label.clone(),
        DownloadSource::Hls(h) => h.client_label.clone(),
    });

    let result = match source {
        DownloadSource::Direct(mut resolved) => {
            let final_path = dir_path.join(format!("{}.{}", video_id, resolved.extension));
            let part_path = dir_path.join(format!("{}.{}.part", video_id, resolved.extension));
            match write_direct_to_part(&http, video_id, &mut resolved, &part_path, sink).await {
                Ok(bytes) if bytes >= 1024 => {
                    fs::rename(&part_path, &final_path)
                        .await
                        .context("Gagal menyimpan file audio offline")?;
                    (final_path, bytes)
                }
                Ok(_) => {
                    let _ = fs::remove_file(&part_path).await;
                    return Err(anyhow!("File audio yang diunduh terlalu kecil atau korup"));
                }
                Err(err) => {
                    let _ = fs::remove_file(&part_path).await;
                    return Err(err);
                }
            }
        }
        DownloadSource::Hls(hls) => {
            download_verified_hls(&http, video_id, &hls, dir_path, sink).await?
        }
    };

    Ok(result)
}

async fn download_verified_hls(
    http: &reqwest::Client,
    video_id: &str,
    hls: &ResolvedHlsStream,
    dir_path: &Path,
    sink: &StreamSink<DownloadProgress>,
) -> Result<(PathBuf, u64)> {
    let ext = if hls.init_map_url.is_some() || hls.seg_ext == "m4s" {
        "m4a"
    } else {
        hls.seg_ext.as_str()
    };

    let part_path = dir_path.join(format!("{}.{}.part", video_id, ext));
    let final_path = dir_path.join(format!("{}.{}", video_id, ext));

    let mut file = fs::File::create(&part_path)
        .await
        .context("Gagal membuat file sementara HLS")?;

    let mut downloaded: u64 = 0;

    if let Some(ref map_bytes) = hls.init_map_bytes {
        file.write_all(map_bytes)
            .await
            .context("Gagal menulis header audio HLS")?;
        downloaded += map_bytes.len() as u64;
    } else if let Some(ref map_url) = hls.init_map_url {
        let bytes = fetch_segment_bytes_retry(http, map_url, hls.init_map_range, &hls.user_agent)
            .await
            .context("Gagal mengunduh header audio HLS")?;
        file.write_all(&bytes)
            .await
            .context("Gagal menulis header audio HLS")?;
        downloaded += bytes.len() as u64;
    }

    let total_segs = hls.segments.len();
    let mut last_reported: f64 = 0.03;

    for (idx, seg) in hls.segments.iter().enumerate() {
        let bytes: Vec<u8> = if idx == 0 && !hls.first_seg_bytes.is_empty() {
            hls.first_seg_bytes.clone()
        } else if idx + 1 == total_segs && hls.last_seg_bytes.is_some() {
            hls.last_seg_bytes.clone().unwrap_or_default()
        } else {
            match fetch_segment_bytes_retry(http, &seg.url, seg.byte_range, &hls.user_agent).await {
                Ok(b) if !b.is_empty() => b,
                Ok(_) => {
                    // Segmen kosong = file akan terpotong, anggap gagal.
                    let _ = fs::remove_file(&part_path).await;
                    return Err(anyhow!("Segmen HLS #{} kosong", idx + 1));
                }
                Err(e) => {
                    drop(file);
                    let _ = fs::remove_file(&part_path).await;
                    return Err(anyhow!("Segmen HLS #{} gagal: {}", idx + 1, e));
                }
            }
        };

        if let Err(e) = file.write_all(&bytes).await {
            drop(file);
            let _ = fs::remove_file(&part_path).await;
            return Err(anyhow!("Gagal menulis segmen HLS: {}", e));
        }
        downloaded += bytes.len() as u64;

        let progress = (0.04 + 0.94 * ((idx + 1) as f64 / total_segs as f64)).clamp(0.04, 0.99);
        if (progress - last_reported) >= 0.02 || idx + 1 == total_segs {
            last_reported = progress;
            let dl_kb = (downloaded / 1024) as u32;
            let est_total_kb = if progress > 0.05 {
                ((dl_kb as f64) / progress) as u32
            } else {
                dl_kb
            };
            let _ = sink.add(DownloadProgress {
                video_id: video_id.to_string(),
                downloaded_kb: dl_kb,
                total_kb: est_total_kb,
                progress,
                file_path: None,
                is_done: false,
                error: None,
            });
        }
    }

    file.flush().await?;
    drop(file);

    if downloaded < 1024 {
        let _ = fs::remove_file(&part_path).await;
        return Err(anyhow!("File audio HLS terlalu kecil atau korup"));
    }

    fs::rename(&part_path, &final_path)
        .await
        .context("Gagal menyimpan file audio HLS offline")?;

    Ok((final_path, downloaded))
}

async fn write_direct_to_part(
    http: &reqwest::Client,
    video_id: &str,
    resolved: &mut ResolvedDirectStream,
    part_path: &PathBuf,
    sink: &StreamSink<DownloadProgress>,
) -> Result<u64> {
    let mut file = fs::File::create(part_path)
        .await
        .context("Gagal membuat file sementara")?;

    let total_bytes = resolved.total_len;
    let total_kb = (total_bytes / 1024) as u32;
    let mut downloaded: u64 = 0;

    if total_bytes > 0 {
        let mut cursor: u64 = 0;
        if !resolved.head_bytes.is_empty() {
            file.write_all(&resolved.head_bytes)
                .await
                .context("Gagal menulis header audio")?;
            cursor = resolved.head_bytes.len() as u64;
            downloaded = cursor;
        }

        let chunk_size: u64 = 262_144;
        let mut last_reported: f64 = 0.02;
        let mut failed_clients: Vec<String> = Vec::new();

        while cursor < total_bytes {
            let chunk_end = (cursor + chunk_size - 1).min(total_bytes - 1);
            let mut chunk_ok = false;
            let mut last_err = String::from("gagal mengambil data audio");

            for attempt in 1..=6u32 {
                match open_range_response(
                    http,
                    &resolved.url,
                    &resolved.user_agent,
                    cursor,
                    chunk_end,
                    resolved.use_range_query,
                )
                .await
                {
                    Ok(resp) => {
                        let mut byte_stream = resp.bytes_stream();
                        let mut got_any = false;
                        let mut stream_err = false;

                        while cursor <= chunk_end {
                            match tokio::time::timeout(
                                Duration::from_secs(12),
                                byte_stream.next(),
                            )
                            .await
                            {
                                Ok(Some(Ok(bytes))) => {
                                    if bytes.is_empty() {
                                        continue;
                                    }
                                    let need = (chunk_end - cursor + 1) as usize;
                                    let take = bytes.len().min(need);
                                    file.write_all(&bytes[..take])
                                        .await
                                        .context("Gagal menulis data audio ke penyimpanan")?;
                                    cursor += take as u64;
                                    downloaded += take as u64;
                                    got_any = true;

                                    let progress =
                                        (downloaded as f64 / total_bytes as f64).clamp(0.02, 0.99);
                                    if (progress - last_reported) >= 0.02 {
                                        last_reported = progress;
                                        let _ = sink.add(DownloadProgress {
                                            video_id: video_id.to_string(),
                                            downloaded_kb: (downloaded / 1024) as u32,
                                            total_kb,
                                            progress,
                                            file_path: None,
                                            is_done: false,
                                            error: None,
                                        });
                                    }
                                }
                                Ok(Some(Err(e))) => {
                                    last_err = e.to_string();
                                    stream_err = true;
                                    break;
                                }
                                Ok(None) => break,
                                Err(_) => {
                                    last_err = "koneksi unduhan timeout".to_string();
                                    stream_err = true;
                                    break;
                                }
                            }
                        }

                        if cursor > chunk_end || (got_any && !stream_err) {
                            chunk_ok = true;
                            break;
                        }
                    }
                    Err(e) => {
                        last_err = e.to_string();
                    }
                }

                if attempt >= 2 {
                    if !failed_clients.contains(&resolved.client_label) {
                        failed_clients.push(resolved.client_label.clone());
                    }
                    let skip_slice: &[String] = if attempt <= 4 { &failed_clients } else { &[] };
                    if let Ok(fresh) =
                        resolve_direct_stream(video_id, Some(resolved.itag), skip_slice).await
                    {
                        if fresh.total_len == total_bytes {
                            resolved.url = fresh.url;
                            resolved.user_agent = fresh.user_agent;
                            resolved.client_label = fresh.client_label;
                            resolved.use_range_query = fresh.use_range_query;
                        }
                    }
                }
                tokio::time::sleep(Duration::from_millis(300 * attempt as u64)).await;
            }

            if !chunk_ok {
                return Err(anyhow!("Unduhan terputus: {}", last_err));
            }
        }
    } else {
        let mut req = http.get(&resolved.url).header("Range", "bytes=0-");
        if !resolved.user_agent.is_empty() {
            req = req.header("User-Agent", &resolved.user_agent);
        }
        let resp = req
            .send()
            .await
            .context("Gagal mengunduh stream audio")?;
        if !(resp.status().is_success() || resp.status().as_u16() == 206) {
            return Err(anyhow!("Server menolak unduhan dengan HTTP {}", resp.status()));
        }
        let content_len = resp.content_length().unwrap_or(total_bytes);
        let fallback_total_kb = (content_len / 1024) as u32;
        let mut last_reported: f64 = 0.02;
        let mut byte_stream = resp.bytes_stream();

        while let Some(chunk_res) = byte_stream.next().await {
            let chunk = chunk_res.context("Koneksi terputus saat mengunduh audio")?;
            file.write_all(&chunk)
                .await
                .context("Gagal menulis data audio ke penyimpanan")?;
            downloaded += chunk.len() as u64;
            let progress = if content_len > 0 {
                (downloaded as f64 / content_len as f64).clamp(0.02, 0.99)
            } else {
                0.5
            };
            if (progress - last_reported) >= 0.03 {
                last_reported = progress;
                let _ = sink.add(DownloadProgress {
                    video_id: video_id.to_string(),
                    downloaded_kb: (downloaded / 1024) as u32,
                    total_kb: fallback_total_kb,
                    progress,
                    file_path: None,
                    is_done: false,
                    error: None,
                });
            }
        }
    }

    file.flush().await?;
    drop(file);
    Ok(downloaded)
}

/// Ubah PCM 16-bit menjadi MP3 192 kbps.
pub async fn encode_mp3(
    pcm_path: String,
    out_path: String,
    sample_rate: u32,
    channels: u32,
    title: String,
    artist: String,
) -> Result<()> {
    tokio::task::spawn_blocking(move || {
        write_mp3(&pcm_path, &out_path, sample_rate, channels, &title, &artist)
    })
    .await
    .context("Proses MP3 terhenti")?
}

fn write_mp3(
    pcm_path: &str,
    out_path: &str,
    sample_rate: u32,
    channels: u32,
    title: &str,
    artist: &str,
) -> Result<()> {
    use mp3lame_encoder::{
        Bitrate, Builder, FlushNoGap, Id3Tag, InterleavedPcm, MonoPcm, Quality,
    };
    use std::io::{Read, Write};

    let mono = channels == 1;
    let mut builder = Builder::new().ok_or_else(|| anyhow!("Encoder MP3 tidak tersedia"))?;
    builder
        .set_num_channels(if mono { 1 } else { 2 })
        .map_err(|e| anyhow!("{e:?}"))?;
    builder
        .set_sample_rate(sample_rate)
        .map_err(|e| anyhow!("{e:?}"))?;
    builder
        .set_brate(Bitrate::Kbps192)
        .map_err(|e| anyhow!("{e:?}"))?;
    builder
        .set_quality(Quality::Good)
        .map_err(|e| anyhow!("{e:?}"))?;
    // Tag ID3 hanya aman untuk huruf Latin; selain itu dipakai nama file.
    if title.is_ascii() && artist.is_ascii() {
        let _ = builder.set_id3_tag(Id3Tag {
            title: title.as_bytes(),
            artist: artist.as_bytes(),
            album: b"",
            album_art: &[],
            year: b"",
            comment: b"",
        });
    }
    let mut encoder = builder.build().map_err(|e| anyhow!("{e:?}"))?;

    let mut input = std::fs::File::open(pcm_path).context("PCM tidak terbaca")?;
    let mut output = std::io::BufWriter::new(
        std::fs::File::create(out_path).context("Gagal membuat MP3")?,
    );
    let frame = if mono { 2 } else { 4 };
    let mut raw = vec![0u8; 1152 * 32 * 4];
    let mut held = 0;
    let mut mp3 = Vec::new();
    loop {
        let read = input.read(&mut raw[held..])?;
        if read == 0 {
            break;
        }
        held += read;
        let usable = held - held % frame;
        let samples: Vec<i16> = raw[..usable]
            .chunks_exact(2)
            .map(|b| i16::from_le_bytes([b[0], b[1]]))
            .collect();
        mp3.clear();
        mp3.reserve(mp3lame_encoder::max_required_buffer_size(samples.len()));
        if mono {
            encoder.encode_to_vec(MonoPcm(&samples), &mut mp3)
        } else {
            encoder.encode_to_vec(InterleavedPcm(&samples), &mut mp3)
        }
        .map_err(|e| anyhow!("{e:?}"))?;
        output.write_all(&mp3)?;
        raw.copy_within(usable..held, 0);
        held -= usable;
    }
    mp3.clear();
    mp3.reserve(7200);
    encoder
        .flush_to_vec::<FlushNoGap>(&mut mp3)
        .map_err(|e| anyhow!("{e:?}"))?;
    output.write_all(&mp3)?;
    output.flush()?;
    Ok(())
}
