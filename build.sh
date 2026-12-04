#!/bin/sh
# Compila la biblioteca Rust para Android y genera el APK de depuración.
# Requiere: ANDROID_HOME, ANDROID_NDK_HOME, JAVA_HOME (JDK 17-21), rustup target aarch64-linux-android, cargo-ndk.
set -e
# El script de Slint busca android.jar; cargo-ndk le pasa el nivel mínimo (28), que no hace falta instalar.
export ANDROID_JAR="${ANDROID_JAR:-$ANDROID_HOME/platforms/android-35/android.jar}"
cd "$(dirname "$0")"
(cd rust && cargo ndk -t arm64-v8a -P 28 --link-libcxx-shared -o ../android/app/src/main/jniLibs build --release)
(cd android && ./gradlew --no-daemon assembleDebug)
echo "APK: android/app/build/outputs/apk/debug/app-debug.apk"
