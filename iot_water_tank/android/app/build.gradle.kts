import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Per-app build (website "Mobile app" tab). Both files are optional:
// without them this builds today's app, debug-signed.
//   android/iot_app.properties: applicationId, appLabel, versionName, versionCode
//   android/key.properties: storeFile, storePassword, keyAlias, keyPassword
fun loadProps(name: String): Properties {
    val props = Properties()
    val file = rootProject.file(name)
    if (file.exists()) file.inputStream().use { props.load(it) }
    return props
}
val iotApp = loadProps("iot_app.properties")
val keyProps = loadProps("key.properties")
val hasReleaseKey = keyProps.getProperty("storeFile") != null

android {
    // Kotlin package of MainActivity: stays fixed for every app build
    namespace = "com.example.iot_water_tank"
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
        applicationId = iotApp.getProperty("applicationId") ?: "com.example.iot_water_tank"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = iotApp.getProperty("versionCode")?.trim()?.toIntOrNull() ?: flutter.versionCode
        versionName = iotApp.getProperty("versionName") ?: flutter.versionName
        manifestPlaceholders["appLabel"] = iotApp.getProperty("appLabel") ?: "IoT Hub"
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without android/key.properties: debug keys, so release builds still work
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

flutter {
    source = "../.."
}
