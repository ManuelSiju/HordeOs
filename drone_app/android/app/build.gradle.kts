import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing key (make keystore, once). key.properties is gitignored and points
// to a keystore OUTSIDE the repo; without it, release builds fall back to the debug
// key with a warning (fine for local tests, not for a release).
val releaseKey = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

android {
    namespace = "dev.hordeos.hordeos"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.hordeos.hordeos"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Two ways to ship (docs/OWNER_GUIDE.md "Release and Play Store"):
    // - demo: sideloaded for the hackathon; the Gateway sends SOS SMS directly
    //   (SEND_SMS is declared only in src/demo/AndroidManifest.xml).
    // - store: Play Store; no SEND_SMS, the Gateway opens a pre-filled SMS.
    // pubspec.yaml sets demo as the default flavor for `flutter run/build`.
    flavorDimensions += "dist"
    productFlavors {
        create("demo") { dimension = "dist" }
        create("store") { dimension = "dist" }
    }

    signingConfigs {
        if (!releaseKey.isEmpty) {
            create("release") {
                storeFile = file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("keyPassword")
            }
        }
    }

    // flutter_gemma pulls in native libraries HordeOS never loads (vector store,
    // image generation, vision tasks, Qualcomm NPU and WebGPU back ends, the
    // .litertlm runtime; we load .task models through MediaPipe). They are loaded
    // lazily, only when used, so leaving them out saves ~150 MB per APK.
    packaging {
        jniLibs {
            excludes += listOf(
                "**/libqdrant_edge_ffi.so",
                "**/libmediapipe_tasks_vision_image_generator_jni.so",
                "**/libimagegenerator_gpu.so",
                "**/libmediapipe_tasks_vision_jni.so",
                "**/libQnn*.so",
                "**/libLiteRtDispatch_Qualcomm.so",
                "**/libLiteRtWebGpuAccelerator.so",
                "**/libLiteRtTopKWebGpuSampler.so",
                "**/libLiteRtLm.so",
            )
        }
    }

    buildTypes {
        release {
            signingConfig = if (releaseKey.isEmpty) {
                logger.warn("HordeOS: no android/key.properties: release APKs are signed with the DEBUG key (run: make keystore)")
                signingConfigs.getByName("debug")
            } else {
                signingConfigs.getByName("release")
            }
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Seek: ML Kit face detection, bundled model (works offline, no Play Services download).
    implementation("com.google.mlkit:face-detection:16.1.7")
}
