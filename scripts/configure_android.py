#!/usr/bin/env python3
"""Applies AndroidManifest, Rustify launcher icons, persistent APK signing keystore (rustify.jks),
AudioServiceActivity MainActivity, DownloadForegroundService, and minSdk=23 cleanly with strict validation."""

import os
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ANDROID_DIR = ROOT / "android"
MANIFEST_SRC = ROOT / "android_config" / "AndroidManifest.xml"
MANIFEST_DST = ANDROID_DIR / "app" / "src" / "main" / "AndroidManifest.xml"
ACTIVITY_TMPL = ROOT / "android_config" / "MainActivity.kt.tmpl"
DL_SERVICE_TMPL = ROOT / "android_config" / "DownloadForegroundService.kt.tmpl"
KEYSTORE_SRC = ROOT / "android_config" / "rustify.jks"
KEYSTORE_DST = ANDROID_DIR / "app" / "rustify.jks"
RES_SRC = ROOT / "android_config" / "res"
RES_DST = ANDROID_DIR / "app" / "src" / "main" / "res"


def configure_manifest() -> None:
    MANIFEST_DST.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(MANIFEST_SRC, MANIFEST_DST)
    print(f"[OK] Copied AndroidManifest.xml -> {MANIFEST_DST}")


def configure_launcher_icons() -> None:
    if not RES_SRC.exists():
        print("[WARN] android_config/res not found, skipping launcher icons")
        return
    count = 0
    for src_file in RES_SRC.rglob("*"):
        if src_file.is_file():
            rel = src_file.relative_to(RES_SRC)
            dst_file = RES_DST / rel
            dst_file.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src_file, dst_file)
            count += 1
    launch_xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<layer-list xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <item android:drawable="@color/ic_launcher_background" />\n'
        '</layer-list>\n'
    )
    for launch_bg in RES_DST.rglob("launch_background.xml"):
        launch_bg.write_text(launch_xml, encoding="utf-8")
    print(f"[OK] Installed {count} Rustify Android launcher icon resources -> {RES_DST}")


def configure_kotlin_sources() -> None:
    kotlin_root = ANDROID_DIR / "app" / "src" / "main" / "kotlin"
    matches = list(kotlin_root.rglob("MainActivity.kt"))
    if not matches:
        raise FileNotFoundError(f"MainActivity.kt not found under {kotlin_root}")

    activity_file = matches[0]
    original = activity_file.read_text(encoding="utf-8")
    pkg_match = re.search(r"^package\s+([\w\.]+)", original, re.MULTILINE)
    package_name = pkg_match.group(1) if pkg_match else "com.fatzreal.ytm_rust_player"

    activity_text = ACTIVITY_TMPL.read_text(encoding="utf-8").replace("__PACKAGE_NAME__", package_name)
    activity_file.write_text(activity_text, encoding="utf-8")
    print(f"[OK] Updated MainActivity.kt ({package_name}) with AudioServiceActivity + Native Bridge")

    dl_service_file = activity_file.parent / "DownloadForegroundService.kt"
    dl_service_text = DL_SERVICE_TMPL.read_text(encoding="utf-8").replace("__PACKAGE_NAME__", package_name)
    dl_service_file.write_text(dl_service_text, encoding="utf-8")
    print(f"[OK] Installed DownloadForegroundService.kt -> {dl_service_file}")


def configure_keystore_and_gradle() -> None:
    if not KEYSTORE_SRC.exists():
        raise FileNotFoundError(f"Persistent signing keystore missing: {KEYSTORE_SRC}")

    KEYSTORE_DST.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(KEYSTORE_SRC, KEYSTORE_DST)
    print(f"[OK] Installed persistent signing keystore -> {KEYSTORE_DST}")

    kts_path = ANDROID_DIR / "app" / "build.gradle.kts"
    groovy_path = ANDROID_DIR / "app" / "build.gradle"

    if kts_path.exists():
        content = kts_path.read_text(encoding="utf-8")
        content = re.sub(r"minSdk\s*=\s*[^\n]+", "minSdk = 23", content)
        content = re.sub(r"compileSdk\s*=\s*flutter\.compileSdkVersion", "compileSdk = 35", content)
        content = re.sub(r"targetSdk\s*=\s*flutter\.targetSdkVersion", "targetSdk = 35", content)
        ndk_home = os.environ.get("ANDROID_NDK_HOME", "").rstrip("/")
        ndk_ver = Path(ndk_home).name if ndk_home else ""
        if re.match(r"^\d+\.\d+\.\d+$", ndk_ver):
            content = re.sub(r"ndkVersion\s*=\s*[^\n]+", f'ndkVersion = "{ndk_ver}"', content)

        if 'storeFile = file("rustify.jks")' not in content:
            signing_block = (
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
                '\\1buildTypes {'
            )
            content, n_bt = re.subn(r"([ \t]*)buildTypes\s*\{", signing_block, content, count=1)
            if n_bt != 1:
                raise RuntimeError("Could not locate buildTypes { in build.gradle.kts")

        content, n_sc = re.subn(
            r'signingConfig\s*=\s*signingConfigs\.getByName\(\s*"debug"\s*\)',
            'signingConfig = signingConfigs.getByName("release")',
            content,
        )
        if 'signingConfigs.getByName("release")' not in content:
            raise RuntimeError("Failed to switch release signingConfig from debug to release in build.gradle.kts")

        kts_path.write_text(content, encoding="utf-8")
        print(f"[OK] Patched & verified {kts_path} (minSdk=23, compileSdk=35, targetSdk=35, release signing={n_sc})")

    elif groovy_path.exists():
        content = groovy_path.read_text(encoding="utf-8")
        content = re.sub(r"minSdkVersion\s+[^\n]+", "minSdkVersion 23", content)
        content = re.sub(r"minSdk\s*=\s*[^\n]+", "minSdk = 23", content)
        content = re.sub(r"compileSdkVersion\s+flutter\.compileSdkVersion", "compileSdkVersion 35", content)
        content = re.sub(r"targetSdkVersion\s+flutter\.targetSdkVersion", "targetSdkVersion 35", content)
        ndk_home = os.environ.get("ANDROID_NDK_HOME", "").rstrip("/")
        ndk_ver = Path(ndk_home).name if ndk_home else ""
        if re.match(r"^\d+\.\d+\.\d+$", ndk_ver):
            content = re.sub(r"ndkVersion\s+[^\n]+", f'ndkVersion "{ndk_ver}"', content)

        if 'storeFile file("rustify.jks")' not in content:
            signing_block = (
                '    signingConfigs {\n'
                '        release {\n'
                '            storeFile file("rustify.jks")\n'
                '            storePassword System.getenv("RUSTIFY_STORE_PASSWORD") ?: "rustify2026fatzreal"\n'
                '            keyAlias System.getenv("RUSTIFY_KEY_ALIAS") ?: "rustify"\n'
                '            keyPassword System.getenv("RUSTIFY_KEY_PASSWORD") ?: "rustify2026fatzreal"\n'
                '            v1SigningEnabled true\n'
                '            v2SigningEnabled true\n'
                '            enableV3Signing true\n'
                '        }\n'
                '    }\n\n'
                '\\1buildTypes {'
            )
            content, n_bt = re.subn(r"([ \t]*)buildTypes\s*\{", signing_block, content, count=1)
            if n_bt != 1:
                raise RuntimeError("Could not locate buildTypes { in build.gradle")

        content = re.sub(
            r"signingConfig\s*=?\s*signingConfigs\.debug",
            "signingConfig signingConfigs.release",
            content,
        )
        if "signingConfigs.release" not in content:
            raise RuntimeError("Failed to switch release signingConfig from debug to release in build.gradle")

        groovy_path.write_text(content, encoding="utf-8")
        print(f"[OK] Patched & verified {groovy_path} (minSdk=23, compileSdk=35, targetSdk=35, release signing)")
    else:
        raise FileNotFoundError("Neither build.gradle.kts nor build.gradle found in android/app/")

    jni_dir = ANDROID_DIR / "app" / "src" / "main" / "jniLibs"
    jni_dir.mkdir(parents=True, exist_ok=True)
    print(f"[OK] Ensured jniLibs directory exists -> {jni_dir}")


if __name__ == "__main__":
    configure_manifest()
    configure_launcher_icons()
    configure_kotlin_sources()
    configure_keystore_and_gradle()
    print("[DONE] Rustify v5.4 Android configuration complete.")
