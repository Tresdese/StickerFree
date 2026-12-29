#!/bin/sh
# Compila el núcleo Rust para Android (arm64-v8a) y genera el APK con Flutter.
# Requiere: ANDROID_HOME, ANDROID_NDK_HOME, rustup target aarch64-linux-android, cargo-ndk, flutter.
set -e
cd "$(dirname "$0")"
(cd rust && cargo ndk -t arm64-v8a -P 28 -o ../app/android/app/src/main/jniLibs build --release)
(cd app && flutter build apk --debug)
echo "APK: app/build/app/outputs/flutter-apk/app-debug.apk"
