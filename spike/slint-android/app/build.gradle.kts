plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.hsin.spike"
    compileSdk = 34
    defaultConfig {
        applicationId = "com.hsin.spike"
        minSdk = 26
        targetSdk = 34
        versionCode = 1
        versionName = "spike-1"
        ndk { abiFilters += listOf("arm64-v8a") }
    }
    buildTypes { getByName("release") { isMinifyEnabled = false } }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    // .so dari cargo-ndk ditaruh di src/main/jniLibs (diisi CI sebelum gradle)
}
