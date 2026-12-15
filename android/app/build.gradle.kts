import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProperties = Properties()
val signingFile = rootProject.file("key.properties")
if (signingFile.exists()) signingFile.inputStream().use { signingProperties.load(it) }
fun signingValue(env: String, property: String): String? =
    System.getenv(env)?.takeIf { it.isNotBlank() }
        ?: signingProperties.getProperty(property)?.takeIf { it.isNotBlank() }
val keystorePath = signingValue("HAKO_KEYSTORE_PATH", "storeFile")
val keystorePassword = signingValue("HAKO_KEYSTORE_PASSWORD", "storePassword")
val keyAliasValue = signingValue("HAKO_KEY_ALIAS", "keyAlias")
val keyPasswordValue = signingValue("HAKO_KEY_PASSWORD", "keyPassword")
val signingValues = listOf(keystorePath, keystorePassword, keyAliasValue, keyPasswordValue)
require(signingValues.all { it == null } || signingValues.all { it != null }) {
    "Release signing configuration is incomplete; provide all four values."
}

android {
    namespace = "dev.hako.app"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.hako.app"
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

    signingConfigs {
        if (keystorePath != null) {
            create("hakoRelease") {
                storeFile = rootProject.file(keystorePath)
                storePassword = keystorePassword
                keyAlias = keyAliasValue
                keyPassword = keyPasswordValue
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePath == null) {
                logger.lifecycle("Hako release: using debug signing for compatible local upgrades")
                signingConfigs.getByName("debug")
            } else {
                logger.lifecycle("Hako release: using configured release signing")
                signingConfigs.getByName("hakoRelease")
            }
        }
    }

    packaging {
        jniLibs {
            // 默认（false）下 .so 以不压缩方式存进 APK，体积接近 100 MB。
            // 改为传统打包后 .so 走 deflate，APK 约减半；代价是安装时解压到应用目录，
            // 首次安装稍慢，运行时加载的仍是同一份原生库，播放能力不受影响。
            useLegacyPackaging = true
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
