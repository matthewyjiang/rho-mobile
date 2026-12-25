// The Rust core for the app: `RhoCore`, and what scripts/build-android.sh
// writes into src/debug (with FakeMachine) and src/release, the library
// and its Kotlin bindings.
plugins {
    alias(libs.plugins.android.library)
}

android {
    namespace = "com.matthewyjiang.rho.core"
    compileSdk = libs.versions.compileSdk.get().toInt()
    defaultConfig {
        minSdk = libs.versions.minSdk.get().toInt()
    }
}

// The Java half of the certificate check must be the version of its Rust
// half, which Cargo.lock holds.
val verifierVersion = providers
    .fileContents(rootProject.layout.projectDirectory.file("../Cargo.lock"))
    .asText
    .map { lock ->
        Regex("name = \"rustls-platform-verifier-android\"\nversion = \"([^\"]+)\"")
            .find(lock)?.groupValues?.get(1)
            ?: error("no rustls-platform-verifier-android in Cargo.lock")
    }

dependencies {
    api(libs.coroutines.android)
    // The generated bindings use both.
    implementation(libs.androidx.annotation)
    implementation(variantOf(libs.jna) { artifactType("aar") })
    implementation(verifierVersion.map { "org.rustls:rustls-platform-verifier:$it" })
}
