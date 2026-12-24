plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.balintodab.reelbox"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.balintodab.reelbox"
        minSdk = 23
        targetSdk = 35
        versionCode = System.getenv("BUILD_NUMBER")?.toInt() ?: 1
        versionName = "1.0.$versionCode"
    }
    signingConfigs {
        create("tv") {
            storeFile = rootProject.file("reelbox.p12")
            storeType = "PKCS12"
            storePassword = "reelbox"
            keyAlias = "reelbox"
            keyPassword = "reelbox"
        }
    }
    buildTypes { release { signingConfig = signingConfigs.getByName("tv") } }
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    lint { checkReleaseBuilds = false }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.5.1")
    implementation("androidx.media3:media3-exoplayer-dash:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("com.google.zxing:core:3.5.3")
}
