import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The upload key for Google Play, from android/key.properties (git-ignored; see
// android/key.properties.example and docs/plan/manual-steps.md). Without it, a
// release build is signed with the debug key, with a warning: Play refuses that.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val hasUploadKey = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    .all { !keystoreProperties.getProperty(it).isNullOrBlank() }

android {
    namespace = "com.csen1114.workout_tracker"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications (rest alerts).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Kept as it is for now (IMPLEMENTATION.md override 6). The final id is
        // decided before the first Play upload, after which it can never
        // change: docs/plan/manual-steps.md, "P7 (rest, part 1)".
        applicationId = "com.againgym.app"
        minSdk = flutter.minSdkVersion
        // Pinned rather than flutter.targetSdkVersion, so a Flutter upgrade
        // never moves it silently: each Android version's behaviour changes
        // (exact alarms, notification permission, edge to edge) are checked
        // before the target moves. Play sets a minimum target for uploads
        // each year; check it in Play Console before a release.
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasUploadKey) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without the upload key, the debug one, so `flutter run --release`
            // still works on any machine (warned about below); Play rejects it.
            signingConfig = signingConfigs.getByName(if (hasUploadKey) "release" else "debug")
            // R8 and resource shrinking are on for release: the Flutter Gradle
            // plugin turns them on (unless `--no-shrink`) and adds
            // proguard-rules.pro, this app's keep rules. Resources only Dart
            // names (the notification icon, the rest sounds) are kept by
            // res/raw/keep.xml.
        }
    }
}

// Said only when a release build is asked for, not on every debug run.
if (!hasUploadKey) {
    gradle.taskGraph.whenReady {
        if (allTasks.any { it.name.contains("Release") }) {
            logger.warn(
                "WARNING: android/key.properties is missing or incomplete, so this release build is " +
                    "signed with the DEBUG key and Google Play will refuse it. " +
                    "See android/key.properties.example."
            )
        }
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // InBody sheets read on the phone (MainActivity's text recognition): the
    // Play services build, whose model Play installs (the manifest's
    // com.google.mlkit.vision.DEPENDENCIES), so the app itself stays small.
    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.1")
}
