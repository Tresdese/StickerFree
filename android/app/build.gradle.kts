plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.tresdese.stickerfree"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.tresdese.stickerfree"
        minSdk = 28 // ImageDecoder: HEIC y orientación EXIF
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"
        ndk { abiFilters += "arm64-v8a" }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
