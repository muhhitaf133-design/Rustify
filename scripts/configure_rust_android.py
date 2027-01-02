#!/usr/bin/env python3
"""Configures a pure-Rust Android Gradle project (android_rust/) using android.app.NativeActivity,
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
        return ("5.20.9", 40)
    return (m.group(1), int(m.group(2)))


def detect_agp_version() -> str:
    settings = FLUTTER_ANDROID / "settings.gradle.kts"
    if settings.exists():
        text = settings.read_text(encoding="utf-8")
        m = re.search(r'id\("com\.android\.application"\)\s+version\s+"([^"]+)"', text)
        if m:
            return m.group(1)
    top_gradle = FLUTTER_ANDROID / "build.gradle.kts"
    if top_gradle.exists():
        text = top_gradle.read_text(encoding="utf-8")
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


def write_gradle_project(version_name: str, build_number: int, agp_version: str) -> None:
    RUST_ANDROID.mkdir(parents=True, exist_ok=True)
    app_dir = RUST_ANDROID / "app"
    main_dir = app_dir / "src" / "main"
    main_dir.mkdir(parents=True, exist_ok=True)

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
        '    <uses-permission android:name="android.permission.READ_MEDIA_AUDIO" />\n'
        '    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />\n\n'
        '    <uses-feature android:name="android.software.leanback" android:required="false" />\n'
        '    <uses-feature android:name="android.hardware.touchscreen" android:required="false" />\n\n'
        '    <application\n'
        '        android:label="Rustify"\n'
        '        android:icon="@mipmap/ic_launcher"\n'
        '        android:roundIcon="@mipmap/ic_launcher_round"\n'
        '        android:banner="@drawable/tv_banner"\n'
        '        android:usesCleartextTraffic="true"\n'
        '        android:theme="@style/RustifyNativeTheme">\n\n'
        '        <activity\n'
        '            android:name="android.app.NativeActivity"\n'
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
        '        </activity>\n'
        '    </application>\n'
        '</manifest>\n',
        encoding="utf-8",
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
        f"[OK] Configured pure-Rust android_rust/ (AGP={agp_version}, version={version_name}-rust, code={univ_version_code})"
    )


if __name__ == "__main__":
    v_name, b_num = read_pubspec_version()
    agp = detect_agp_version()
    copy_gradle_wrapper()
    write_gradle_project(v_name, b_num, agp)
