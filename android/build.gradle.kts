// Root build file. Versions come from gradle/libs.versions.toml (spec 2.1 pins them).
plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.android) apply false
}
