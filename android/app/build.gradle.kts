import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasSigning = keystorePropertiesFile.exists()
if (hasSigning) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "dev.moriya.verticalbrowser"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Release lint (`lintVitalAnalyzeRelease`) crashes inside AGP lint
    // itself while analysing webview_flutter_android
    // (NoSuchMethodError in JavaDocParser: List.removeLast on JDK 17),
    // i.e. in plugin code, not in ours. Dart `flutter analyze` and
    // `flutter test` still run in CI; skip the Android release lint.
    lint {
        checkReleaseBuilds = false
    }

    // The bundled ripgrep binary (jniLibs/<abi>/librg.so) must be
    // extracted to the native library dir at install time so the app
    // can execute it (SELinux denies execute_no_trans on
    // app_data_file). useLegacyPackaging=true is the AGP way to
    // request extraction; setting extractNativeLibs in the manifest
    // is rejected by AGP (the Flutter default leaves the native
    // library dir empty because the .so files are loaded straight
    // from the APK).
    packagingOptions {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    defaultConfig {
        applicationId = "dev.moriya.verticalbrowser"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasSigning) {
            create("pinned") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                storeType = (keystoreProperties["storeType"] as String?) ?: "PKCS12"
            }
        }
    }
    buildTypes {
        debug {
            if (hasSigning) {
                signingConfig = signingConfigs.getByName("pinned")
            }
        }
        release {
            // Pinned signing when key.properties is present (CI writes it
            // from repo secrets); debug keys otherwise so local release
            // runs still work.
            signingConfig = if (hasSigning) {
                signingConfigs.getByName("pinned")
            } else {
                signingConfigs.getByName("debug")
            }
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
