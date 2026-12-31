plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "nl.eventfriend.eventfriend"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Nodig voor flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "nl.eventfriend.eventfriend"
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

    // Twee apps uit dezelfde code: EventFriend (alles) en NoteFriend (alleen
    // notities, startpunt lib/main_notes.dart). Elk een eigen pakketnaam,
    // zodat ze naast elkaar op de telefoon kunnen staan.
    flavorDimensions += "app"
    productFlavors {
        create("eventfriend") {
            dimension = "app"
            applicationId = "nl.eventfriend.eventfriend"
            manifestPlaceholders["appLabel"] = "EventFriend"
        }
        create("notefriend") {
            dimension = "app"
            applicationId = "nl.eventfriend.notefriend"
            manifestPlaceholders["appLabel"] = "NoteFriend"
        }
    }

    // Vaste sleutel voor beide apps (in CI gezet). Zonder die sleutel, zoals
    // lokaal, wordt de gewone testsleutel gebruikt.
    val keystorePath = System.getenv("EF_KEYSTORE_FILE")
    if (!keystorePath.isNullOrEmpty()) {
        signingConfigs.create("fixed") {
            storeFile = file(keystorePath)
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("fixed")
                ?: signingConfigs.getByName("debug")
        }
    }
}

// De apps om te delen zijn alleen voor 64-bit telefoons. Onderdelen van anderen
// brengen ook stukjes voor andere soorten mee. Bleven die erin zitten, dan liet
// een oude telefoon de app wel toe, maar liep hij bij het openen vast.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(
            "lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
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
}
