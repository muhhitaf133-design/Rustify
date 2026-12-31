#!/usr/bin/env bash
set -euo pipefail

echo "==> 1. Ensuring Android-only Flutter scaffold..."
if [ ! -f "android/gradlew" ]; then
  flutter create --platforms=android --org com.fatzreal --project-name ytm_rust_player .
fi

echo "==> 2. Applying AndroidManifest, Rustify Icons & AudioServiceActivity..."
python3 scripts/configure_android.py

echo "==> 3. Fetching Flutter packages..."
flutter pub get

echo "==> 4. Generating Flutter <-> Rust bindings..."
mkdir -p lib/src/rust
flutter_rust_bridge_codegen generate

echo "==> 5. Cross-compiling Rust core for Android (arm64-v8a & armeabi-v7a)..."
(cd rust && cargo ndk --platform 23 -t arm64-v8a -t armeabi-v7a -o ../android/app/src/main/jniLibs build --release)

echo "==> 6. Building Android release APKs..."
flutter build apk --release --split-per-abi

echo "==> DONE! APKs available in build/app/outputs/flutter-apk/"
