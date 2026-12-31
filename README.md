# Rustify v5 — Liquid Glass & iOS Android Music Player (Flutter + Rust)

Pemutar musik Android bebas iklan dengan inti Rust (`rustypipe` + local progressive cache proxy), animasi splash logo geometris Rustify, background download service, dan 8 fitur premium lengkap.

## Fitur Utama v5
1. **Animasi Splash Screen Logo Rustify:** Perakitan 3-faset huruf "R" geometris + reveal "Rustify MUSIC" dengan transisi halus ke Beranda.
2. **Audio Engine Anti-Putus (v4.2+):** Head + Tail Probe, `visitorData`, progressive disk `stream_cache`, packet-by-packet local proxy, client-skipping retry, dan auto-recovery posisi.
3. **Background Offline Download Service:** `DownloadForegroundService` (`foregroundServiceType="dataSync"`) dengan notifikasi progres real-time agar unduhan tetap jalan saat layar mati atau pindah aplikasi.
4. **Tema Liquid Glass + Tema iOS (Dark & Light) + Obsidian Violet:** Ganti tampilan langsung dari menu Tema & Font.
5. **Font Astral:** Font geometris futuristik offline bawaan (+ iOS Clean & Sistem Android).
6. **Detect Music:** Engine sidik suara Shazam (FFT murni Rust via Android `AudioRecord`), opsi AudD, dan deteksi via lirik/suara (`RecognizerIntent` + `LRCLIB`).
7. **Lagu Offline Lengkap:** Unduhan Rustify + pemindai file audio lokal perangkat (`MediaStore.Audio.Media`).
8. **Lirik Karaoke Upgrade:** Pencarian 3-lapis, cache offline, zoom teks (`A-`/`A+`), salin, muat ulang, dan cari lirik manual.
9. **Local Storage Anti-Hilang:** Hive + Atomic JSON Snapshot (`.json` + `.bak`) dengan pemulihan otomatis + ekspor/impor 1 ketuk ke `Download/Rustify/Rustify_Backup_Data.json`.
10. **Rustify Wrapped:** 6 slide cerita interaktif ala Spotify Wrapped (Total Menit, Top 5 Artis, Top 5 Lagu, Grafik Aktivitas 24 Jam, Persona & Aura Musik, dan Kartu Ringkasan).
