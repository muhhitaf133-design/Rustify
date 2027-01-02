#!/usr/bin/env python3
"""Configures the Full-Rust Android Gradle project (android_rust/) with RustifyNativeActivity,
Java OS wrappers (MediaStore, MediaCodec, MediaSession notifications, ForegroundService, Clipboard),
librustify_full.so, Rustify launcher icons, and persistent APK v1/v2/v3 signing (rustify.jks)."""

import os
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FLUTTER_ANDROID = ROOT / "android"
RUST_ANDROID = ROOT / "android_rust"
RES_SRC = ROOT / "android_config" / "res"
KEYSTORE_SRC = ROOT / "android_config" / "rustify.jks"
PUBSPEC = ROOT / "pubspec.yaml"


def read_pubspec_version() -> tuple[str, int]:
    text = PUBSPEC.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([^\s+#]+)\+(\d+)", text, re.MULTILINE)
    if not m:
        return ("5.21.0", 41)
    return (m.group(1), int(m.group(2)))


def detect_agp_version() -> str:
    for fname in ["settings.gradle.kts", "build.gradle.kts"]:
        p = FLUTTER_ANDROID / fname
        if p.exists():
            text = p.read_text(encoding="utf-8")
            m = re.search(r'id\("com\.android\.application"\)\s+version\s+"([^"]+)"', text)
            if m:
                return m.group(1)
    return "8.7.0"


def copy_gradle_wrapper() -> None:
    if not (FLUTTER_ANDROID / "gradlew").exists():
        raise FileNotFoundError(
            "Flutter android/gradlew missing. Run Flutter Android scaffold first."
        )
    RUST_ANDROID.mkdir(parents=True, exist_ok=True)
    for fname in ["gradlew", "gradlew.bat"]:
        src = FLUTTER_ANDROID / fname
        if src.exists():
            dst = RUST_ANDROID / fname
            shutil.copy2(src, dst)
            os.chmod(dst, 0o755)
    gradle_dir_src = FLUTTER_ANDROID / "gradle"
    gradle_dir_dst = RUST_ANDROID / "gradle"
    if gradle_dir_dst.exists():
        shutil.rmtree(gradle_dir_dst)
    shutil.copytree(gradle_dir_src, gradle_dir_dst)
    print(f"[OK] Copied Gradle wrapper into {RUST_ANDROID}")


RUSTIFY_NATIVE_ACTIVITY_JAVA = r"""package com.fatzreal.ytm_rust_player;

import android.Manifest;
import android.app.NativeActivity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.UiModeManager;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.database.Cursor;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMetadata;
import android.media.MediaScannerConnection;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;

public class RustifyNativeActivity extends NativeActivity {
    public static final String ACTION_MEDIA_CMD = "com.fatzreal.ytm_rust_player.MEDIA_CMD";
    public static final String EXTRA_MEDIA_CODE = "cmd_code";
    private static final String MEDIA_CHANNEL_ID = "rustify_media_playback";
    private static final int MEDIA_NOTIF_ID = 2001;
    private static final int PERMISSION_REQ_CODE = 1001;

    static {
        try {
            System.loadLibrary("rustify_full");
        } catch (Throwable ignored) {
        }
    }

    public static native void nativeOnMediaCommand(int code);

    private MediaSession mediaSession;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        ensureNotificationChannels();
    }

    @Override
    protected void onDestroy() {
        try {
            if (mediaSession != null) {
                mediaSession.setActive(false);
                mediaSession.release();
                mediaSession = null;
            }
        } catch (Throwable ignored) {
        }
        super.onDestroy();
    }

    private void ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            NotificationChannel mediaChan = new NotificationChannel(
                MEDIA_CHANNEL_ID,
                "Pemutaran Musik",
                NotificationManager.IMPORTANCE_LOW
            );
            mediaChan.setDescription("Kontrol pemutaran audio Rustify");
            mediaChan.setShowBadge(false);
            nm.createNotificationChannel(mediaChan);
        }
    }

    public boolean isAndroidTv() {
        try {
            UiModeManager uiMode = (UiModeManager) getSystemService(Context.UI_MODE_SERVICE);
            if (uiMode != null && uiMode.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION) {
                return true;
            }
            return getPackageManager().hasSystemFeature(PackageManager.FEATURE_LEANBACK);
        } catch (Throwable t) {
            return false;
        }
    }

    public void setOrientationForTv(final boolean tv) {
        mainHandler.post(() -> {
            try {
                setRequestedOrientation(
                    tv ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                       : ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                );
            } catch (Throwable ignored) {
            }
        });
    }

    public void requestMediaPermissions() {
        mainHandler.post(() -> {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return;
            List<String> needed = new ArrayList<>();
            if (Build.VERSION.SDK_INT >= 33) {
                if (checkSelfPermission(Manifest.permission.READ_MEDIA_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                    needed.add(Manifest.permission.READ_MEDIA_AUDIO);
                }
                if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                    needed.add(Manifest.permission.POST_NOTIFICATIONS);
                }
            } else {
                if (checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                    needed.add(Manifest.permission.READ_EXTERNAL_STORAGE);
                }
                if (Build.VERSION.SDK_INT <= 29
                        && checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                    needed.add(Manifest.permission.WRITE_EXTERNAL_STORAGE);
                }
            }
            if (!needed.isEmpty()) {
                requestPermissions(needed.toArray(new String[0]), PERMISSION_REQ_CODE);
            }
        });
    }

    public void setClipboardText(final String text) {
        final CountDownLatch latch = new CountDownLatch(1);
        mainHandler.post(() -> {
            try {
                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                if (cm != null) {
                    cm.setPrimaryClip(ClipData.newPlainText("Rustify", text == null ? "" : text));
                }
            } catch (Throwable ignored) {
            } finally {
                latch.countDown();
            }
        });
        try {
            latch.await(500, TimeUnit.MILLISECONDS);
        } catch (InterruptedException ignored) {
        }
    }

    public String getClipboardText() {
        final AtomicReference<String> ref = new AtomicReference<>("");
        final CountDownLatch latch = new CountDownLatch(1);
        mainHandler.post(() -> {
            try {
                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                if (cm != null && cm.hasPrimaryClip()) {
                    ClipData clip = cm.getPrimaryClip();
                    if (clip != null && clip.getItemCount() > 0) {
                        CharSequence seq = clip.getItemAt(0).coerceToText(this);
                        if (seq != null) {
                            ref.set(seq.toString());
                        }
                    }
                }
            } catch (Throwable ignored) {
            } finally {
                latch.countDown();
            }
        });
        try {
            latch.await(500, TimeUnit.MILLISECONDS);
        } catch (InterruptedException ignored) {
        }
        return ref.get();
    }

    public String scanLocalAudioJson() {
        JSONArray arr = new JSONArray();
        try {
            Uri uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI;
            String[] proj = new String[] {
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.DURATION,
                MediaStore.Audio.Media.DATA,
                MediaStore.Audio.Media.IS_MUSIC
            };
            String sort = MediaStore.Audio.Media.DATE_ADDED + " DESC";
            try (Cursor c = getContentResolver().query(uri, proj, null, null, sort)) {
                if (c != null) {
                    int idxId = c.getColumnIndexOrThrow(MediaStore.Audio.Media._ID);
                    int idxTitle = c.getColumnIndex(MediaStore.Audio.Media.TITLE);
                    int idxArtist = c.getColumnIndex(MediaStore.Audio.Media.ARTIST);
                    int idxAlbum = c.getColumnIndex(MediaStore.Audio.Media.ALBUM);
                    int idxDur = c.getColumnIndex(MediaStore.Audio.Media.DURATION);
                    int idxData = c.getColumnIndex(MediaStore.Audio.Media.DATA);
                    while (c.moveToNext()) {
                        long id = c.getLong(idxId);
                        long durMs = idxDur >= 0 ? c.getLong(idxDur) : 0L;
                        if (durMs < 5000L) continue;
                        String title = idxTitle >= 0 ? c.getString(idxTitle) : null;
                        String artist = idxArtist >= 0 ? c.getString(idxArtist) : null;
                        String album = idxAlbum >= 0 ? c.getString(idxAlbum) : null;
                        String path = idxData >= 0 ? c.getString(idxData) : null;
                        Uri contentUri = ContentUris.withAppendedId(uri, id);
                        JSONObject obj = new JSONObject();
                        obj.put("id", "local_" + id);
                        obj.put("title", (title == null || title.trim().isEmpty()) ? "Audio Lokal" : title.trim());
                        obj.put("artist", (artist == null || artist.equals("<unknown>") || artist.trim().isEmpty()) ? "Artis Lokal" : artist.trim());
                        if (album != null && !album.trim().isEmpty()) {
                            obj.put("album", album.trim());
                        }
                        obj.put("durationSecs", Math.max(0L, durMs / 1000L));
                        obj.put("contentUri", contentUri.toString());
                        if (path != null && !path.isEmpty()) {
                            obj.put("path", path);
                        }
                        arr.put(obj);
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return arr.toString();
    }

    public String exportBackupToDownloads(String filename, String content) throws Exception {
        byte[] bytes = (content == null ? "{}" : content).getBytes(StandardCharsets.UTF_8);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContentResolver cr = getContentResolver();
            Uri col = MediaStore.Downloads.EXTERNAL_CONTENT_URI;
            try {
                cr.delete(
                    col,
                    MediaStore.MediaColumns.DISPLAY_NAME + "=? AND " + MediaStore.MediaColumns.RELATIVE_PATH + "=?",
                    new String[] { filename, Environment.DIRECTORY_DOWNLOADS + "/Rustify/" }
                );
            } catch (Throwable ignored) {
            }
            ContentValues cv = new ContentValues();
            cv.put(MediaStore.MediaColumns.DISPLAY_NAME, filename);
            cv.put(MediaStore.MediaColumns.MIME_TYPE, "application/json");
            cv.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Rustify");
            cv.put(MediaStore.MediaColumns.IS_PENDING, 1);
            Uri item = cr.insert(col, cv);
            if (item == null) {
                throw new IllegalStateException("Gagal membuat file di MediaStore Downloads");
            }
            try (OutputStream os = cr.openOutputStream(item, "w")) {
                if (os == null) throw new IllegalStateException("OutputStream null");
                os.write(bytes);
                os.flush();
            }
            ContentValues done = new ContentValues();
            done.put(MediaStore.MediaColumns.IS_PENDING, 0);
            cr.update(item, done, null, null);
            return "Download/Rustify/" + filename;
        }
        File dir = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "Rustify");
        if (!dir.exists()) dir.mkdirs();
        File out = new File(dir, filename);
        try (FileOutputStream fos = new FileOutputStream(out)) {
            fos.write(bytes);
            fos.flush();
        }
        return out.getAbsolutePath();
    }

    public String importBackupFromDownloads(String filename) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                ContentResolver cr = getContentResolver();
                Uri col = MediaStore.Downloads.EXTERNAL_CONTENT_URI;
                String[] proj = new String[] { MediaStore.MediaColumns._ID };
                String sel = MediaStore.MediaColumns.DISPLAY_NAME + "=?";
                String sort = MediaStore.MediaColumns.DATE_MODIFIED + " DESC";
                try (Cursor c = cr.query(col, proj, sel, new String[] { filename }, sort)) {
                    if (c != null && c.moveToFirst()) {
                        long id = c.getLong(0);
                        Uri uri = ContentUris.withAppendedId(col, id);
                        try (InputStream is = cr.openInputStream(uri)) {
                            if (is != null) {
                                return readUtf8(is);
                            }
                        }
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        File dl = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS);
        for (File cand : new File[] { new File(new File(dl, "Rustify"), filename), new File(dl, filename) }) {
            if (cand.isFile() && cand.canRead()) {
                try (FileInputStream fis = new FileInputStream(cand)) {
                    return readUtf8(fis);
                } catch (Throwable ignored) {
                }
            }
        }
        return null;
    }

    private static String readUtf8(InputStream is) throws Exception {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = is.read(buf)) >= 0) {
            bos.write(buf, 0, n);
        }
        return new String(bos.toByteArray(), StandardCharsets.UTF_8);
    }

    public String decodeToPcmJson(String input, String output) throws Exception {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec codec = null;
        FileOutputStream fos = null;
        ParcelFileDescriptor pfd = null;
        try {
            if (input.startsWith("content://")) {
                pfd = getContentResolver().openFileDescriptor(Uri.parse(input), "r");
                if (pfd == null) throw new IllegalStateException("Tidak dapat membuka URI audio");
                extractor.setDataSource(pfd.getFileDescriptor());
            } else {
                extractor.setDataSource(input);
            }

            int audioTrack = -1;
            MediaFormat format = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat mf = extractor.getTrackFormat(i);
                String mime = mf.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) {
                    audioTrack = i;
                    format = mf;
                    break;
                }
            }
            if (audioTrack < 0 || format == null) {
                throw new IllegalStateException("Track audio tidak ditemukan");
            }

            extractor.selectTrack(audioTrack);
            String mime = format.getString(MediaFormat.KEY_MIME);
            codec = MediaCodec.createDecoderByType(mime);
            codec.configure(format, null, null, 0);
            codec.start();

            fos = new FileOutputStream(output);
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            boolean sawInputEos = false;
            boolean sawOutputEos = false;
            int outRate = format.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                ? format.getInteger(MediaFormat.KEY_SAMPLE_RATE) : 44100;
            int outChannels = format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                ? format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) : 2;
            byte[] chunkBuf = new byte[16384];

            while (!sawOutputEos) {
                if (!sawInputEos) {
                    int inIdx = codec.dequeueInputBuffer(10_000);
                    if (inIdx >= 0) {
                        ByteBuffer inBuf = codec.getInputBuffer(inIdx);
                        if (inBuf != null) {
                            int sampleSize = extractor.readSampleData(inBuf, 0);
                            if (sampleSize < 0) {
                                codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                                sawInputEos = true;
                            } else {
                                long pts = extractor.getSampleTime();
                                codec.queueInputBuffer(inIdx, 0, sampleSize, pts, 0);
                                extractor.advance();
                            }
                        }
                    }
                }

                int outIdx = codec.dequeueOutputBuffer(info, 10_000);
                if (outIdx >= 0) {
                    ByteBuffer outBuf = codec.getOutputBuffer(outIdx);
                    if (outBuf != null && info.size > 0) {
                        outBuf.position(info.offset);
                        outBuf.limit(info.offset + info.size);
                        int rem = info.size;
                        while (rem > 0) {
                            int take = Math.min(rem, chunkBuf.length);
                            outBuf.get(chunkBuf, 0, take);
                            fos.write(chunkBuf, 0, take);
                            rem -= take;
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        sawOutputEos = true;
                    }
                } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    MediaFormat outFmt = codec.getOutputFormat();
                    if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        outRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                    }
                    if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        outChannels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    }
                }
            }
            fos.flush();

            JSONObject res = new JSONObject();
            res.put("rate", outRate);
            res.put("channels", Math.max(1, Math.min(2, outChannels)));
            return res.toString();
        } finally {
            try { if (fos != null) fos.close(); } catch (Throwable ignored) {}
            try { if (codec != null) { codec.stop(); codec.release(); } } catch (Throwable ignored) {}
            try { extractor.release(); } catch (Throwable ignored) {}
            try { if (pfd != null) pfd.close(); } catch (Throwable ignored) {}
        }
    }

    public String saveToMusic(String path, String name, String folder) throws Exception {
        String sub = (folder == null || folder.trim().isEmpty()) ? "Rustify" : "Rustify/" + folder.trim();
        File src = new File(path);
        if (!src.isFile()) throw new IllegalStateException("File sumber tidak ditemukan: " + path);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContentResolver cr = getContentResolver();
            Uri col = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI;
            ContentValues cv = new ContentValues();
            cv.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
            cv.put(MediaStore.MediaColumns.MIME_TYPE, "audio/mpeg");
            cv.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_MUSIC + "/" + sub);
            cv.put(MediaStore.Audio.Media.IS_MUSIC, 1);
            cv.put(MediaStore.MediaColumns.IS_PENDING, 1);
            Uri dstUri = cr.insert(col, cv);
            if (dstUri == null) throw new IllegalStateException("Gagal membuat entry Music di MediaStore");
            try (InputStream is = new FileInputStream(src); OutputStream os = cr.openOutputStream(dstUri, "w")) {
                if (os == null) throw new IllegalStateException("OutputStream Music null");
                byte[] buf = new byte[16384];
                int n;
                while ((n = is.read(buf)) >= 0) {
                    os.write(buf, 0, n);
                }
                os.flush();
            }
            ContentValues done = new ContentValues();
            done.put(MediaStore.MediaColumns.IS_PENDING, 0);
            cr.update(dstUri, done, null, null);
            return "Music/" + sub + "/" + name;
        }

        File musicDir = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), sub);
        if (!musicDir.exists()) musicDir.mkdirs();
        File out = new File(musicDir, name);
        try (InputStream is = new FileInputStream(src); OutputStream os = new FileOutputStream(out)) {
            byte[] buf = new byte[16384];
            int n;
            while ((n = is.read(buf)) >= 0) {
                os.write(buf, 0, n);
            }
            os.flush();
        }
        MediaScannerConnection.scanFile(this, new String[] { out.getAbsolutePath() }, new String[] { "audio/mpeg" }, null);
        return out.getAbsolutePath();
    }

    public void updateDownloadNotification(final String title, final int progress, final int count) {
        mainHandler.post(() -> {
            try {
                Intent i = new Intent(this, DownloadForegroundService.class);
                i.setAction(DownloadForegroundService.ACTION_UPDATE);
                i.putExtra("title", title);
                i.putExtra("progress", progress);
                i.putExtra("count", count);
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(i);
                } else {
                    startService(i);
                }
            } catch (Throwable ignored) {
            }
        });
    }

    public void stopDownloadNotification() {
        mainHandler.post(() -> {
            try {
                Intent i = new Intent(this, DownloadForegroundService.class);
                i.setAction(DownloadForegroundService.ACTION_STOP);
                stopService(i);
            } catch (Throwable ignored) {
            }
        });
    }

    public void updateMediaNotification(final String title, final String artist, final boolean isPlaying) {
        mainHandler.post(() -> {
            try {
                ensureNotificationChannels();
                if (mediaSession == null) {
                    mediaSession = new MediaSession(this, "RustifyFullSession");
                    mediaSession.setCallback(new MediaSession.Callback() {
                        @Override public void onPlay() { nativeOnMediaCommand(1); }
                        @Override public void onPause() { nativeOnMediaCommand(1); }
                        @Override public void onSkipToNext() { nativeOnMediaCommand(2); }
                        @Override public void onSkipToPrevious() { nativeOnMediaCommand(3); }
                        @Override public void onStop() { nativeOnMediaCommand(4); }
                    });
                    mediaSession.setActive(true);
                }

                int state = isPlaying ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED;
                PlaybackState pb = new PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY_PAUSE
                            | PlaybackState.ACTION_PLAY
                            | PlaybackState.ACTION_PAUSE
                            | PlaybackState.ACTION_SKIP_TO_NEXT
                            | PlaybackState.ACTION_SKIP_TO_PREVIOUS
                            | PlaybackState.ACTION_STOP
                    )
                    .setState(state, PlaybackState.PLAYBACK_POSITION_UNKNOWN, isPlaying ? 1.0f : 0.0f)
                    .build();
                mediaSession.setPlaybackState(pb);

                MediaMetadata meta = new MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, title == null ? "Rustify" : title)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, artist == null ? "" : artist)
                    .build();
                mediaSession.setMetadata(meta);

                Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    ? new Notification.Builder(this, MEDIA_CHANNEL_ID)
                    : new Notification.Builder(this);

                Intent openIntent = new Intent(this, RustifyNativeActivity.class);
                openIntent.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
                int piFlags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                    ? PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE
                    : PendingIntent.FLAG_UPDATE_CURRENT;
                PendingIntent contentPi = PendingIntent.getActivity(this, 0, openIntent, piFlags);

                b.setSmallIcon(R.mipmap.ic_launcher)
                    .setContentTitle(title == null ? "Rustify" : title)
                    .setContentText(artist == null ? "" : artist)
                    .setContentIntent(contentPi)
                    .setOngoing(isPlaying)
                    .setOnlyAlertOnce(true)
                    .setVisibility(Notification.VISIBILITY_PUBLIC)
                    .addAction(
                        android.R.drawable.ic_media_previous,
                        "Prev",
                        mediaActionPi(3, piFlags)
                    )
                    .addAction(
                        isPlaying ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play,
                        isPlaying ? "Pause" : "Play",
                        mediaActionPi(1, piFlags)
                    )
                    .addAction(
                        android.R.drawable.ic_media_next,
                        "Next",
                        mediaActionPi(2, piFlags)
                    );

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                    Notification.MediaStyle style = new Notification.MediaStyle()
                        .setMediaSession(mediaSession.getSessionToken())
                        .setShowActionsInCompactView(0, 1, 2);
                    b.setStyle(style);
                }

                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) {
                    nm.notify(MEDIA_NOTIF_ID, b.build());
                }
            } catch (Throwable ignored) {
            }
        });
    }

    private PendingIntent mediaActionPi(int code, int piFlags) {
        Intent i = new Intent(this, MediaControlReceiver.class);
        i.setAction(ACTION_MEDIA_CMD);
        i.putExtra(EXTRA_MEDIA_CODE, code);
        return PendingIntent.getBroadcast(this, 500 + code, i, piFlags);
    }

    public void clearMediaNotification() {
        mainHandler.post(() -> {
            try {
                NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm != null) nm.cancel(MEDIA_NOTIF_ID);
            } catch (Throwable ignored) {
            }
        });
    }
}
"""

DOWNLOAD_FOREGROUND_SERVICE_JAVA = r"""package com.fatzreal.ytm_rust_player;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

public class DownloadForegroundService extends Service {
    public static final String ACTION_UPDATE = "com.fatzreal.ytm_rust_player.DL_UPDATE";
    public static final String ACTION_STOP = "com.fatzreal.ytm_rust_player.DL_STOP";
    private static final String CHANNEL_ID = "rustify_bg_download";
    private static final int NOTIF_ID = 3001;

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null) {
                NotificationChannel ch = new NotificationChannel(
                    CHANNEL_ID,
                    "Unduhan Offline Rustify",
                    NotificationManager.IMPORTANCE_LOW
                );
                ch.setShowBadge(false);
                nm.createNotificationChannel(ch);
            }
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && ACTION_STOP.equals(intent.getAction())) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE);
            } else {
                stopForeground(true);
            }
            stopSelf();
            return START_NOT_STICKY;
        }

        String title = intent != null ? intent.getStringExtra("title") : null;
        int progress = intent != null ? intent.getIntExtra("progress", 0) : 0;
        int count = intent != null ? intent.getIntExtra("count", 1) : 1;

        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
            ? new Notification.Builder(this, CHANNEL_ID)
            : new Notification.Builder(this);

        String contentTitle = (count > 1)
            ? "Mengunduh " + count + " lagu (" + progress + "%)"
            : "Mengunduh offline (" + progress + "%)";

        b.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(contentTitle)
            .setContentText(title == null ? "Rustify" : title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(100, Math.max(0, Math.min(100, progress)), progress <= 0);

        Notification n = b.build();
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        } else {
            startForeground(NOTIF_ID, n);
        }
        return START_NOT_STICKY;
    }
}
"""

MEDIA_CONTROL_RECEIVER_JAVA = r"""package com.fatzreal.ytm_rust_player;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class MediaControlReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null) return;
        if (RustifyNativeActivity.ACTION_MEDIA_CMD.equals(intent.getAction())) {
            int code = intent.getIntExtra(RustifyNativeActivity.EXTRA_MEDIA_CODE, 0);
            if (code > 0) {
                try {
                    RustifyNativeActivity.nativeOnMediaCommand(code);
                } catch (Throwable ignored) {
                }
            }
        }
    }
}
"""


def write_gradle_project(version_name: str, build_number: int, agp_version: str) -> None:
    RUST_ANDROID.mkdir(parents=True, exist_ok=True)
    app_dir = RUST_ANDROID / "app"
    main_dir = app_dir / "src" / "main"
    java_dir = main_dir / "java" / "com" / "fatzreal" / "ytm_rust_player"
    java_dir.mkdir(parents=True, exist_ok=True)

    (RUST_ANDROID / "settings.gradle.kts").write_text(
        'pluginManagement {\n'
        '    repositories {\n'
        '        google()\n'
        '        mavenCentral()\n'
        '        gradlePluginPortal()\n'
        '    }\n'
        '}\n'
        'dependencyResolutionManagement {\n'
        '    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)\n'
        '    repositories {\n'
        '        google()\n'
        '        mavenCentral()\n'
        '    }\n'
        '}\n'
        'rootProject.name = "rustify_full_android"\n'
        'include(":app")\n',
        encoding="utf-8",
    )

    (RUST_ANDROID / "build.gradle.kts").write_text(
        'plugins {\n'
        f'    id("com.android.application") version "{agp_version}" apply false\n'
        '}\n',
        encoding="utf-8",
    )

    (RUST_ANDROID / "gradle.properties").write_text(
        'org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=1G\n'
        'android.useAndroidX=true\n'
        'android.nonTransitiveRClass=true\n',
        encoding="utf-8",
    )

    shutil.copyfile(KEYSTORE_SRC, app_dir / "rustify.jks")

    # Keep versionCode aligned with the Dart release family so One UI updates smoothly.
    univ_version_code = 3000 + build_number
    ndk_home = os.environ.get("ANDROID_NDK_HOME", "").rstrip("/")
    ndk_ver = Path(ndk_home).name if ndk_home else ""
    ndk_line = f'    ndkVersion = "{ndk_ver}"\n' if re.match(r"^\d+\.\d+\.\d+$", ndk_ver) else ""

    (app_dir / "build.gradle.kts").write_text(
        'plugins {\n'
        '    id("com.android.application")\n'
        '}\n\n'
        'android {\n'
        '    namespace = "com.fatzreal.ytm_rust_player"\n'
        '    compileSdk = 35\n'
        f'{ndk_line}\n'
        '    compileOptions {\n'
        '        sourceCompatibility = JavaVersion.VERSION_17\n'
        '        targetCompatibility = JavaVersion.VERSION_17\n'
        '    }\n\n'
        '    defaultConfig {\n'
        '        applicationId = "com.fatzreal.ytm_rust_player"\n'
        '        minSdk = 23\n'
        '        targetSdk = 35\n'
        f'        versionCode = {univ_version_code}\n'
        f'        versionName = "{version_name}-rust"\n'
        '    }\n\n'
        '    signingConfigs {\n'
        '        create("release") {\n'
        '            storeFile = file("rustify.jks")\n'
        '            storePassword = System.getenv("RUSTIFY_STORE_PASSWORD") ?: "rustify2026fatzreal"\n'
        '            keyAlias = System.getenv("RUSTIFY_KEY_ALIAS") ?: "rustify"\n'
        '            keyPassword = System.getenv("RUSTIFY_KEY_PASSWORD") ?: "rustify2026fatzreal"\n'
        '            enableV1Signing = true\n'
        '            enableV2Signing = true\n'
        '            enableV3Signing = true\n'
        '        }\n'
        '    }\n\n'
        '    buildTypes {\n'
        '        release {\n'
        '            signingConfig = signingConfigs.getByName("release")\n'
        '            isMinifyEnabled = false\n'
        '            isShrinkResources = false\n'
        '        }\n'
        '    }\n\n'
        '    splits {\n'
        '        abi {\n'
        '            isEnable = true\n'
        '            reset()\n'
        '            include("arm64-v8a", "armeabi-v7a")\n'
        '            isUniversalApk = true\n'
        '        }\n'
        '    }\n\n'
        '    packaging {\n'
        '        jniLibs {\n'
        '            useLegacyPackaging = false\n'
        '        }\n'
        '    }\n'
        '}\n',
        encoding="utf-8",
    )

    (main_dir / "AndroidManifest.xml").write_text(
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <uses-permission android:name="android.permission.INTERNET" />\n'
        '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />\n'
        '    <uses-permission android:name="android.permission.WAKE_LOCK" />\n'
        '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />\n'
        '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />\n'
        '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />\n'
        '    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />\n'
        '    <uses-permission android:name="android.permission.READ_MEDIA_AUDIO" />\n'
        '    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />\n'
        '    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29" />\n\n'
        '    <uses-feature android:name="android.software.leanback" android:required="false" />\n'
        '    <uses-feature android:name="android.hardware.touchscreen" android:required="false" />\n\n'
        '    <application\n'
        '        android:label="Rustify"\n'
        '        android:icon="@mipmap/ic_launcher"\n'
        '        android:roundIcon="@mipmap/ic_launcher_round"\n'
        '        android:banner="@drawable/tv_banner"\n'
        '        android:usesCleartextTraffic="true"\n'
        '        android:requestLegacyExternalStorage="true"\n'
        '        android:theme="@style/RustifyNativeTheme">\n\n'
        '        <activity\n'
        '            android:name=".RustifyNativeActivity"\n'
        '            android:label="Rustify"\n'
        '            android:exported="true"\n'
        '            android:launchMode="singleTask"\n'
        '            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|screenLayout|density|uiMode"\n'
        '            android:windowSoftInputMode="adjustResize">\n'
        '            <meta-data\n'
        '                android:name="android.app.lib_name"\n'
        '                android:value="rustify_full" />\n'
        '            <intent-filter>\n'
        '                <action android:name="android.intent.action.MAIN" />\n'
        '                <category android:name="android.intent.category.LAUNCHER" />\n'
        '            </intent-filter>\n'
        '            <intent-filter>\n'
        '                <action android:name="android.intent.action.MAIN" />\n'
        '                <category android:name="android.intent.category.LEANBACK_LAUNCHER" />\n'
        '            </intent-filter>\n'
        '        </activity>\n\n'
        '        <service\n'
        '            android:name=".DownloadForegroundService"\n'
        '            android:exported="false"\n'
        '            android:foregroundServiceType="dataSync|mediaPlayback" />\n\n'
        '        <receiver\n'
        '            android:name=".MediaControlReceiver"\n'
        '            android:exported="false" />\n'
        '    </application>\n'
        '</manifest>\n',
        encoding="utf-8",
    )

    (java_dir / "RustifyNativeActivity.java").write_text(
        RUSTIFY_NATIVE_ACTIVITY_JAVA.lstrip("\n"), encoding="utf-8"
    )
    (java_dir / "DownloadForegroundService.java").write_text(
        DOWNLOAD_FOREGROUND_SERVICE_JAVA.lstrip("\n"), encoding="utf-8"
    )
    (java_dir / "MediaControlReceiver.java").write_text(
        MEDIA_CONTROL_RECEIVER_JAVA.lstrip("\n"), encoding="utf-8"
    )

    res_dst = main_dir / "res"
    if RES_SRC.exists():
        for src_file in RES_SRC.rglob("*"):
            if src_file.is_file():
                rel = src_file.relative_to(RES_SRC)
                dst_file = res_dst / rel
                dst_file.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src_file, dst_file)

    values_dir = res_dst / "values"
    values_dir.mkdir(parents=True, exist_ok=True)
    (values_dir / "rustify_native_theme.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<resources>\n'
        '    <style name="RustifyNativeTheme" parent="@android:style/Theme.DeviceDefault.NoActionBar">\n'
        '        <item name="android:windowBackground">#0A0B0F</item>\n'
        '        <item name="android:statusBarColor">#0A0B0F</item>\n'
        '        <item name="android:navigationBarColor">#0D0F15</item>\n'
        '    </style>\n'
        '</resources>\n',
        encoding="utf-8",
    )

    (main_dir / "jniLibs").mkdir(parents=True, exist_ok=True)
    print(
        f"[OK] Configured Full-Rust android_rust/ + Java 17 host wrappers (AGP={agp_version}, version={version_name}-rust, code={univ_version_code})"
    )


if __name__ == "__main__":
    v_name, b_num = read_pubspec_version()
    agp = detect_agp_version()
    copy_gradle_wrapper()
    write_gradle_project(v_name, b_num, agp)
