import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式签名：读取 android/key.properties（已 gitignore，含随机密码）。
// 缺失时回退 debug 签名，保证开发/CI 环境 `flutter run --release` 仍可构建。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// HiCar SDK 条件接入：华为准入制离线分发（邮件申请 → 签协议 → 获 AAR），
// 无公开 maven 坐标，AAR 受协议限制不入库（.gitignore 已排除）。把
// huawei-hicar-sdk.aar 放入 app/libs/ 重新构建即自动切换到 src/hicar/kotlin
// 真实现；缺失时走 src/nohicar/kotlin 空实现，常规构建零影响。两份
// HiCarBridge 类名/签名一致，调用点（MainActivity）无需感知差异。
val hasHiCarSdk = file("libs/huawei-hicar-sdk.aar").exists()

android {
    namespace = "com.xianyumusic.app"
    // file_picker 依赖的 flutter_plugin_android_lifecycle 要求 compileSdk >= 36；
    // 37：Honor/MagicOS ROM 按 targetSdk 分层下发预测返回进度事件，
    // targetSdk=36 时真手指手势进度恒为 0（页面不跟手），37 正常（对齐 PiliNara）
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.xianyumusic.app"
        minSdk = flutter.minSdkVersion
        // 见 compileSdk 注释：预测返回进度需要 targetSdk 37
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 仅打包 arm64：与发布脚本一致，排除 armv7 / x86_64 引擎。
        // debug 包同步受益（体积减半）。
        // 注意：abiFilters 只限制打包，不限制 AOT 编译——gen_snapshot 仍会为
        // 3 个 ABI 各跑一次（白跑两次、构建变慢）。构建命令加
        // --target-platform android-arm64 可只编译 arm64（无法写入
        // gradle.properties，flutter 工具命令行参数优先级更高）；
        // DWARF 警告已由 gradle.properties 的 --strip 清零，与此无关。
        ndk {
            abiFilters += "arm64-v8a"
        }
    }

    // 安装包压缩：.so 在 APK 内 deflate（安装时解压到本地），
    // 下载/分发体积约省 40%；代价是安装后设备占用 = APK + 解压出的 .so
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String? ?: ""
            keyPassword = keystoreProperties["keyPassword"] as String? ?: ""
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String? ?: ""
        }
    }

    buildTypes {
        // debug 使用独立包名 com.xianyumusic.app.debug，与正式版共存互不覆盖：
        // run 调试不再顶掉设备上已装的正式版，且调试版拥有独立沙箱数据互不污染。
        // FileProvider authorities 等清单内 ${applicationId} 自动跟随后缀，
        // 代码侧（SystemShare 等）动态取 packageName，无需改动。
        // 注意：QQ 互联按包名+签名校验 appid，调试版包名不同 → QQ 分享/登录不可用；
        // xianyu:// 深链与文件打开会同时命中两包，系统弹「打开方式」选择框属预期。
        debug {
            applicationIdSuffix = ".debug"
            // debug 应用显示名带「·测试」后缀，与 release 正式版在一屏内可区分
            // （src/debug/res 覆盖 app_name，三语言对齐 main 的 values-en/values-zh-rTW）
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        release {
            // key.properties 存在时用专用 release 密钥签名，缺失时回退 debug 签名
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // R8 代码收缩 + 资源收缩：dex/资源再省约 0.5~1.5MB
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    sourceSets {
        // HiCar 条件编译：AAR 在位编 src/hicar/kotlin 真实现，否则编
        // src/nohicar/kotlin 空实现（两份 HiCarBridge 类名/签名一致）
        getByName("main") {
            kotlin.srcDir(if (hasHiCarSdk) "src/hicar/kotlin" else "src/nohicar/kotlin")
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
    // HiCar SDK（准入制离线分发，见文件顶部说明）：AAR 就位才参与编译
    if (hasHiCarSdk) {
        implementation(files("libs/huawei-hicar-sdk.aar"))
    }
    // 华为 Wear Engine SDK（Android 手机侧）：查询穿戴设备 + ping 远程冷启动
    // 腕上端应用。宿主服务为华为运动健康，授权弹窗由运动健康承载。
    // 版本号可按官方「版本更新说明」页升级。
    implementation("com.huawei.hms:wearengine:5.0.2.306")
    // 荣耀 AudioKit：高清音频播放（96~192kHz 无损），经荣耀音频基础服务开关。
    // 版本号索引见官方「版本信息」页；非荣耀设备 isDeviceSupported=false，零影响。
    implementation("com.hihonor.mcs:media-audio:1.2.0.301")
}

// wearengine 仅发布在华为 maven 仓。Flutter Gradle 插件会在 project 级注入
// 仓库列表（google/mavenCentral/flutter 存储），使 settings 里
// dependencyResolutionManagement 声明的仓库被整体忽略（PREFER_PROJECT 默认
// 模式），因此华为仓必须在这里补进 :app 的 project 级列表才能被解析到。
// 荣耀仓同理（media-audio 仅发布在 developer.hihonor.com/repo）。
repositories {
    maven { url = uri("https://developer.huawei.com/repo/") }
    maven { url = uri("https://developer.hihonor.com/repo") }
}

// 禁用 lint 关键检查 task（避免构建时从 dl.google.com 下载 lint 依赖超时）
tasks.configureEach {
    if (name.startsWith("lintVital")) {
        enabled = false
    }
}

// Rust 自动编译钩子：flutter run / flutter build apk 时自动检测并编译
// Rust（绑定 + .so，见 scripts/gradle-rust-hook.ps1）。
// 默认自动检测并编译 Rust（绑定 + .so）；如需完全跳过（直接复用工程中已有 .so 产物），
// 设置 XIANMU_SKIP_RUST=1。（XIANMU_BUILD_RUST 仅作历史兼容保留，已不再需要）
val isWindows = System.getProperty("os.name").lowercase().contains("windows")
tasks.register("rustHook") {
    doLast {
        // 默认自动审查并编译 Rust 后端（与桌面端 tauri dev 行为一致：有变更才编译，
        // 无变更时钩子内部 1 秒静默放行）。如需完全跳过，设置 XIANMU_SKIP_RUST=1。
        // 按 OS 分派：Windows 走 PowerShell 版钩子，Linux/macOS 走 bash 版
        // （逻辑一致，便于 F-Droid 等云端 Linux 构建机从源码编译 Rust）。
        val hookCmd = if (isWindows) {
            listOf(
                "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
                "-File", rootProject.projectDir.resolve("../scripts/gradle-rust-hook.ps1").absolutePath,
            )
        } else {
            listOf(
                "bash", rootProject.projectDir.resolve("../scripts/gradle-rust-hook.sh").absolutePath,
            )
        }
        val proc = ProcessBuilder(hookCmd).apply {
            directory(projectDir)
            inheritIO()
        }.start()
        val code = proc.waitFor()
        if (code != 0) {
            // 正式包(release)的 AOT 编译(gen_snapshot)是 gradle 内部任务，跑在 preBuild(rustHook)
            // 之后，本次重新生成的绑定与 .so 当轮即可被使用，无需再跑一次（一次性）。
            // 但 debug/profile run 是工具先编译 Dart 再进 gradle，绑定要重跑才能生效——
            // 因此只有 code==3(绑定已重新生成) 且为 release 构建时才放行。
            // 通过顶层任务名判断最稳妥（release 一定走 assemble/bundle Release）。
            val flMode = if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
                "release"
            } else {
                "debug"
            }
            if (code == 3 && flMode == "release") {
                logger.lifecycle("[rustHook] 正式包：Rust 绑定已重新生成，随本次构建直接生效")
            } else {
                throw GradleException(
                    "Rust 钩子退出码 $code：若上方提示 API 绑定已更新，重新运行一次 flutter run / flutter build 即可",
                )
            }
        }
    }
}
tasks.matching { it.name == "preBuild" }.configureEach {
    dependsOn("rustHook")
}

// 正式包自动归档：assembleRelease 完成后把 universal release APK（abiFilters 已限定
// arm64）复制到 releases/android/弦予音乐v<版本>-Mobile.apk（预发布版本名自带
// -betaN 后缀），并把 gen_snapshot 的混淆符号 (--save-debugging-info=app.symbols，
// 落于项目根) 归档到 releases/symbols/<版本>/，让裸 `flutter build apk --release`
// 完整等价旧 build-release.ps1。命名沿用历史中文名「弦予音乐」，平台目录细分到
// releases/android。符号用于 `flutter symbolize -d app.symbols` 还原线上混淆堆栈。
tasks.register("archiveReleaseApk") {
    group = "build"
    doLast {
        val apk = layout.buildDirectory.file("outputs/flutter-apk/app-release.apk").get().asFile
        if (!apk.exists()) return@doLast
        val version = runCatching { flutter.versionName }.getOrDefault("0.0.0")
        val projectRoot = rootProject.projectDir.parentFile
        val releasesAndroidDir = File(File(projectRoot, "releases"), "android")
        releasesAndroidDir.mkdirs()
        // 架构后缀：abiFilters 已限定 arm64-v8a 单架构（见 defaultConfig ndk 块），
        // 包名恒为 -arm64，与鸿蒙 -arm64/-x86、腕上端 -arm32/-arm64 命名体系对齐。
        val dest = File(releasesAndroidDir, "弦予音乐v$version-Mobile-arm64.apk")
        apk.copyTo(dest, overwrite = true)
        logger.lifecycle("已归档正式安装包: ${dest.absolutePath} (${"%.1f".format(dest.length() / 1024.0 / 1024.0)} MB)")
        // 混淆符号归档（abiFilters 已限定 arm64 单架构，符号有效）
        val sym = File(projectRoot, "app.symbols")
        if (sym.exists()) {
            val symDir = File(File(projectRoot, "releases"), "symbols/$version")
            symDir.mkdirs()
            sym.copyTo(File(symDir, "app.symbols"), overwrite = true)
            sym.delete()
            logger.lifecycle("已归档混淆符号: ${symDir.absolutePath}")
        }
    }
}
tasks.matching { it.name == "assembleRelease" }.configureEach {
    finalizedBy("archiveReleaseApk")
}
