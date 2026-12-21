plugins {
    alias(libs.plugins.android.application)
}

android {
    namespace = "com.matthewyjiang.rho"
    compileSdk = libs.versions.compileSdk.get().toInt()
    defaultConfig {
        applicationId = "com.matthewyjiang.rho"
        minSdk = libs.versions.minSdk.get().toInt()
        targetSdk = libs.versions.compileSdk.get().toInt()
        versionCode = 1
        versionName = "0.1.0"
        // The core's (scripts/build-android.sh): JNA brings more, and a
        // phone that picked one of those would have no core.
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    buildTypes {
        release {
            // Installable, for testers alone: the key is this machine's own
            // debug key, so an APK another machine built must be
            // uninstalled first. A store release needs a key of its own.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
    testOptions.managedDevices.localDevices.create("emulator") {
        device = "Pixel 9"
        apiLevel = 36
        systemImageSource = "aosp-atd"
    }
}

dependencies {
    implementation(project(":core"))
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
}
