import groovy.json.JsonSlurper
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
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

val vibicPackage = "com.vibic.vibic_flutter_preview"
// An HTTP or offline build must not initialize a Firebase client at startup.
val firebaseConfig = file("google-services.json")
if (transportOptions.any { it.startsWith("VIBIC_API_URL=https://") } && firebaseConfig.isFile) {
    require(fileTree("src") { include("**/google-services.json") }.isEmpty) {
        "Remove variant-specific Firebase overrides"
    }
    val config = runCatching { JsonSlurper().parse(firebaseConfig) as Map<*, *> }.getOrNull()
    val project = config?.get("project_info") as? Map<*, *>
    val clients = config?.get("client") as? List<*>
    require(project?.get("project_id") == "vibic-c65cd" && clients?.count { client ->
        val info = (client as? Map<*, *>)?.get("client_info") as? Map<*, *>
        val androidInfo = info?.get("android_client_info") as? Map<*, *>
        androidInfo?.get("package_name") == vibicPackage
    } == 1) { "Expected a single Vibic Flutter Android client in vibic-c65cd" }
    apply(plugin = "com.google.gms.google-services")
}

android {
    if (internalHttp) {
        sourceSets.getByName("release").res.srcDir("src/internalHttp/res")
        sourceSets.getByName("debug").res.srcDir("src/internalHttp/res")
    }

    namespace = vibicPackage
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = vibicPackage
        // Flutter's default ABI list also packages plugin libraries for targets
        // that lack libflutter.so and libapp.so in an ARM64-only build.
        if (providers.gradleProperty("target-platform").orNull == "android-arm64" &&
            providers.gradleProperty("split-per-abi").orNull != "true") {
            ndk.abiFilters.clear()
            ndk.abiFilters.add("arm64-v8a")
        }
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

dependencies {
    implementation("androidx.media3:media3-transformer:1.9.2")
    implementation("androidx.media3:media3-effect:1.9.2")
}
