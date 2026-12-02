import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.isFile) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

fun readSigningProperty(propKey: String, envKey: String): String? {
    val fromEnv = System.getenv(envKey)?.trim()
    if (!fromEnv.isNullOrEmpty()) return fromEnv
    val fromProp = keystoreProperties.getProperty(propKey)?.trim()
    return if (fromProp.isNullOrEmpty()) null else fromProp
}

val releaseStorePath = readSigningProperty("storeFile", "POCKET_PET_ANDROID_KEYSTORE_PATH")
val releaseStorePassword = readSigningProperty("storePassword", "POCKET_PET_ANDROID_KEYSTORE_PASSWORD")
val releaseKeyAlias = readSigningProperty("keyAlias", "POCKET_PET_ANDROID_KEY_ALIAS")
val releaseKeyPassword = readSigningProperty("keyPassword", "POCKET_PET_ANDROID_KEY_PASSWORD")
val releaseKeystoreFile = releaseStorePath?.let { path ->
    val direct = file(path)
    if (direct.isFile) direct else rootProject.file(path).takeIf { it.isFile }
}
val hasReleaseSigning = releaseKeystoreFile != null &&
    releaseStorePassword != null &&
    releaseKeyAlias != null &&
    releaseKeyPassword != null

android {
    namespace = "com.pocketpet.pocket_pet_mobile"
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
        applicationId = "com.pocketpet.pocket_pet_mobile"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures {
        aidl = true
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = releaseKeystoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                logger.lifecycle("Pocket Pet Android release signing not configured; falling back to debug keystore.")
                signingConfigs.getByName("debug")
            }
        }
    }
}

dependencies {
    // Shizuku 免 Root 通道：用于按需直接读写小米主题管理器背屏槽位
    val shizukuVersion = "13.1.5"
    implementation("dev.rikka.shizuku:api:$shizukuVersion")
    implementation("dev.rikka.shizuku:provider:$shizukuVersion")

    // 可选接入小米穿戴互联 SDK（xms-wearable-lib*.aar）：
    // 存在 AAR 时自动编入 APK 启用 XmsInterconnectTransport；缺失时零报错自动降级为 StubBandTransport。
    val xmsWearableAars = fileTree("libs") {
        include("xms-wearable-lib*.aar")
    }
    if (!xmsWearableAars.isEmpty) {
        implementation(xmsWearableAars)
    }

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

flutter {
    source = "../.."
}
