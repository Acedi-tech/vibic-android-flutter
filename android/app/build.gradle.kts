import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Keep source-only checkouts buildable without local Firebase configuration.
if (file("google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

// Flutter passes each --dart-define as a separate base64-encoded entry.
// All variants use the restrictive main resource unless explicitly opted in.
val transportOptions = providers.gradleProperty("dart-defines").orNull
    .orEmpty().split(',').filter { it.isNotEmpty() }
    .map { Base64.getDecoder().decode(it).toString(Charsets.UTF_8) }
    .filter { it.substringBefore('=') in setOf("VIBIC_API_URL", "VIBIC_INTERNAL_HTTP") }
require(transportOptions.map { it.substringBefore('=') }.distinct().size == transportOptions.size) {
    "Duplicate Vibic transport setting"
}
val internalHttp = "VIBIC_INTERNAL_HTTP=true" in transportOptions
require(!internalHttp || transportOptions.none { it.startsWith("VIBIC_API_URL=") }) {
    "Use either the HTTPS endpoint or the internal Android test stand"
}

android {
    if (internalHttp) {
        sourceSets.getByName("release").res.srcDir("src/internalHttp/res")
        sourceSets.getByName("debug").res.srcDir("src/internalHttp/res")
    }

    namespace = "com.vibic.vibic_flutter_preview"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.vibic.vibic_flutter_preview"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
