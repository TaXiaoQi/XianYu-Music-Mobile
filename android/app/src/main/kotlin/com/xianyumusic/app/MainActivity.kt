package com.xianyumusic.app

import android.Manifest
import android.app.ActivityManager
import android.content.Context
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.graphics.Color
import android.view.Surface
import android.view.View
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import android.window.BackEvent
import android.window.OnBackAnimationCallback
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.io.File

class MainActivity : AudioServiceActivity() {
    companion object {
        // 双实例保险丝：singleTask + 默认包亲和下系统本不应再创建第二个
        // MainActivity，但实测仍存在两条路径能造出来——① 覆盖安装前旧版本
        // （曾用 taskAffinity=""）留下的陈旧任务记录，其亲和性与新版本不一致，
        // 外部 VIEW intent 按亲和匹配不到任务 → 新建任务 + 第二实例；② 个别
        // ROM 的任务匹配不按文档走。第二实例即第二套 Flutter 引擎：白屏任务
        // 卡片 + 深链被冷引擎接走（插件导入在其上崩溃）。保险丝策略：新实例
        // 把深链写入静态交接位、用 moveTaskToFront 把存活实例带回前台，然后
        // finish 自毁——任务卡片随 finish 消失，后台永远只留一个弦予。
        private var live: MainActivity? = null

        /** 第二实例移交的深链，由存活实例 onResume 领取派发。 */
        private var handoffLink: String? = null

        /**
         * 系统级删除确认框的回填目标。
         *
         * 与 SAF 目录选择同理：确认框是系统 Activity，期间本 Activity 可能被
         * 回收重建，实例字段会丢回填目标 → Dart 侧 Future 永久挂起。放 companion。
         */
        private var pendingMediaDeleteResult: MethodChannel.Result? = null
        private var readyMessenger: BinaryMessenger? = null

        // SAF 枚举/复制都是重 I/O：进程级共享线程池，避免每次 Activity 重建泄漏线程。
        private val safExecutor: ExecutorService by lazy {
            Executors.newSingleThreadExecutor()
        }

        private const val MAX_PENDING_DEEP_LINKS = 32
    }

    /** 非空时表示本实例是「应自毁移交」的第二实例（onCreate 期确定，只读）。 */
    private var handoffTo: MainActivity? = null
    private var lastHotMainIntentAt: Long = 0L
    private var taskRemoveRelaunchScheduled = false
    private var mainResumed = false

    private val CHANNEL = "xianyu/audio_devices"
    private val SAF_CHANNEL = "xianyu/saf"
    // 曲库删除：系统级删除确认 + 直删能力探测（见 SongDeleteEngine 调用方）
    private val SONG_DELETE_CHANNEL = "xianyu/song_delete"
    private val DEEP_LINK_CHANNEL = "xianyu/deeplink"
    private val ROTATION_EVENT_CHANNEL = "xianyu/rotation/events"
    private val DEVICE_INFO_CHANNEL = "xianyu/device_info"
    private val SYSTEM_UI_CHANNEL = "xianyu/system_ui"
    private val HAPTICS_CHANNEL = "xianyu/haptics"
    private val REQ_CHOOSE_TREE = 1001
    // 蓝牙 codec 查询的 BLUETOOTH_CONNECT 运行时权限（避开 1001 SAF / 4201 WatchLink）
    private val REQ_BT_CODEC = 4202
    // 曲库「彻底删除」的系统确认框（MediaStore.createDeleteRequest）
    private val REQ_MEDIA_DELETE = 1004

    // 横竖屏旋转事件：旋转一开始系统即回调 onConfigurationChanged，把当前屏幕
    // 方向（1 竖 / 2 横）推给 Dart 侧，让布局在旋转开始就切换，尽量第一帧出横屏，
    // 缩短系统旋转期间「拉伸竖屏」的停留。
    private var rotationEvents: EventChannel.EventSink? = null

    // xianyu:// 深链：分享落地页拉起后把 intent 交给 Flutter 解析播放（有界队列防覆盖）。
    private var deepLinkChannel: MethodChannel? = null
    private val pendingDeepLinks = ArrayDeque<String>()
    private var myTreeResult: MethodChannel.Result? = null
    private var myMediaDeleteResult: MethodChannel.Result? = null
    private var noisyReceiver: BroadcastReceiver? = null
    private var noisySink: EventChannel.EventSink? = null

    // Dart 侧 handler 就绪门：冷启动时 MethodChannel 的 handler 尚未注册，
    // 若此刻就把深链消息 invokeMethod 发进引擎会被静默丢弃且 pending 已清空，
    // 深链彻底丢失（小体积 .js 复制极快，dispatchIfReady 极易命中该窗口）。
    // 只有 Dart 调过 setMethodCallHandler 之后才允许主动派发；此前一律留存
    // pending，由 Dart 侧 init 时 getInitialDeepLink 取走。
    private var dartReady: Boolean = false

    private lateinit var saf: SafEngine
    private val mainHandler = Handler(Looper.getMainLooper())

    // DLNA 渲染器：Wi-Fi 组播锁（SSDP 1900 端口组播接收必需）。
    private var multicastLock: android.net.wifi.WifiManager.MulticastLock? = null

    // 预测返回诊断：系统导航观察者回调（onDestroy 注销）。
    private var backGestureObserver: OnBackInvokedCallback? = null

    // 三键区底色 override：Dart 侧按底栏色块下发等效不透明色（null=透明，
    // 横屏沉浸/壁纸模式用）。API ≤ S 涂色随布局 flag 重申顶回；API ≥ 33
    // 由 applyModernSystemBars 维护（35+ 涂色被系统忽略，底色由 Flutter
    // 侧实色垫呈现，override 仅余图标亮度依据）
    private var navBarColorOverride: Int? = null

    /** 获取组播锁（引用计数为 0 时真正加锁，幂等）。 */
    private fun dlnaMulticastLock() {
        if (multicastLock?.isHeld == true) return
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager
        val lock = multicastLock ?: wifi.createMulticastLock("xianyu_dlna").apply {
            setReferenceCounted(false)
            multicastLock = this
        }
        try {
            lock.acquire()
        } catch (_: Exception) {
        }
    }

    /** 释放组播锁（未持有时为 no-op）。 */
    private fun dlnaMulticastRelease() {
        val lock = multicastLock ?: return
        try {
            if (lock.isHeld) lock.release()
        } catch (_: Exception) {
        }
    }

    // DLNA 投放：手机灭屏进入 Doze 后，dozable 防火墙链会拦截未加电池优化
    // 白名单应用的全部网络（SYN-ACK 都发不出去），表现为「手机显示投放中、
    // 播放端无声」。投放会话期间需：①电池优化白名单（dozable 链豁免）；
    // ②WifiLock 防 Wi-Fi 省电断流。WAKE_LOCK / REQUEST_IGNORE_BATTERY_
    // OPTIMIZATIONS 权限见 AndroidManifest。
    private var wifiLock: android.net.wifi.WifiManager.WifiLock? = null

    /** 获取 Wi-Fi 低延迟锁（API 29 以下回退高性能模式，幂等）。 */
    private fun dlnaWifiLockAcquire() {
        if (wifiLock?.isHeld == true) return
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY
        } else {
            @Suppress("DEPRECATION")
            android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF
        }
        val lock = wifiLock ?: wifi.createWifiLock(mode, "xianyu_dlna_cast").apply {
            setReferenceCounted(false)
            wifiLock = this
        }
        try {
            lock.acquire()
        } catch (_: Exception) {
        }
    }

    /** 释放 Wi-Fi 锁（未持有时为 no-op）。 */
    private fun dlnaWifiLockRelease() {
        val lock = wifiLock ?: return
        try {
            if (lock.isHeld) lock.release()
        } catch (_: Exception) {
        }
    }

    /** 电池优化白名单：已在白名单返回 true（不弹框）；否则拉起系统授权框并
     *  返回 false（用户是否授权经设置页/后续 isIgnoringBatteryOptimizations
     *  观测，投放在弹框期间照常进行）。 */
    private fun dlnaRequestIgnoreBatteryOptimization(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        if (pm.isIgnoringBatteryOptimizations(packageName)) return true
        // 打开系统电池优化列表/应用详情，由用户主动放行应用（不申请
        // REQUEST_IGNORE_BATTERY_OPTIMIZATIONS 受限权限）。
        return try {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            false
        } catch (_: Exception) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName"),
                    )
                )
            } catch (_: Exception) {
            }
            false
        }
    }

    /** 在 SAF 后台线程执行重 I/O，结果回传主线程（MethodChannel.Result 要求主线程回调）。 */
    private fun safAsync(result: MethodChannel.Result, block: () -> Any?) {
        safExecutor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("saf_error", e.message ?: "unknown", null)
                }
            }
        }
    }

    /** 共享存储能否直接 File.delete：API<30 或已授予「所有文件访问」。 */
    @Suppress("NewApi")
    private fun canDeleteDirectFiles(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.R

    /**
     * Android 11+ 系统级删除确认：弹系统的「允许删除」框，用户点允许后由
     * MediaStore 执行真正的删除，结果经 onActivityResult 回填。
     * 这批文件若不在媒体库索引里（例如自建的非常规目录），uris 为空 → false，
     * Dart 侧据此提示用户改用系统文件管理器。
     */
    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    private fun startMediaDeleteRequest(
        paths: List<String>,
        result: MethodChannel.Result,
    ) {
        val uris = saf.mediaStoreUrisFor(paths)
        if (uris.isEmpty()) {
            result.success(false)
            return
        }
        pendingMediaDeleteResult?.takeIf { it !== result }?.let {
            runCatching { it.success(false) }
        }
        pendingMediaDeleteResult = result
        myMediaDeleteResult = result
        try {
            val pi = android.provider.MediaStore.createDeleteRequest(contentResolver, uris)
            startIntentSenderForResult(pi.intentSender, REQ_MEDIA_DELETE, null, 0, 0, 0)
        } catch (_: Exception) {
            pendingMediaDeleteResult = null
            myMediaDeleteResult = null
            result.success(false)
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        saf = SafEngine(this)
        super.onCreate(savedInstanceState)
        applyLegacyEdgeToEdgeLayout()
        applyLandscapeSystemBarImmersive()
        // 开启挖孔(cutout)窗口模式：允许 UI/背景绘制进摄像头区域。
        // 全程沉浸全屏（含横屏）时若不开此模式，Flutter 渲染会被限制在
        // 摄像头清除安全区之外，挖孔那条只能留黑/被截断，表现为「摄像头位置不可显示 UI」。
        // 这属于窗口布局模式，并非权限授权。API 30+ 用 ALWAYS（任意边均可绘制进挖孔），
        // 28-29 回退 SHORT_EDGES（仅短边，横屏摄像头即落在短边）。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        // Android 15+ 组件选择面板「生成的预览」（幂等 + 限速重试）。
        WidgetShared.ensurePreviewGen(this)
        // 双实例保险丝：已有存活实例时本实例切换为移交模式（深链写交接位 +
        // moveTaskToFront 唤活旧实例 + finish 自毁）；否则登记自己为存活实例。
        // 注意移交实例不得覆盖 live：其 finish 销毁时不能清掉旧实例的登记。
        run {
            val other = live
            if (other != null && other != this && !other.isFinishing) {
                handoffTo = other
            } else {
                live = this
            }
        }
        // 移交实例兜底自毁：若本次 intent 无深链内容或后台复制失败，1.5s 后
        // 仍移交未遂则自行 finish，绝不留白屏第二任务卡片。
        if (handoffTo != null) {
            mainHandler.postDelayed({
                if (!isFinishing) finish()
            }, 1500)
        }
        // 冷启动：Flutter 的 MethodChannel handler 尚未注册，若此时走 onDeepLink
        // 派发，消息会被引擎丢弃且 pendingDeepLink 已被清空，深链彻底丢失。
        // 只暂存链接，交由 Dart 侧 init 时调用 getInitialDeepLink 主动取走。
        processDeepLink(intent)
    }

    /**
     * 鸿蒙 4（Android 12 兼容层，API ≤ 31）及以前的 edge-to-edge 布局兜底。
     *
     * 实测（NOH-AN00 / API 29）：Flutter 引擎的 edge-to-edge 迁移
     * （targetSdk 35+ 强制启用）会在首帧前后把窗口改写为——
     *  1. statusBarColor = 0x40000000（引擎认为旧系统不支持全透明，涂半透明
     *     黑 scrim，覆盖主题的透明声明）→「状态栏颜色一直在」；
     *  2. systemUiVisibility 整体重置（丢掉 LAYOUT_STABLE | LAYOUT_FULLSCREEN，
     *     内容退回状态栏下方布局）。
     *
     * 这里在窗口层重申：全维度满铺布局 flag + 状态栏/导航栏全透明。
     * 导航栏维度旧版被刻意排除（LAYOUT_HIDE_NAVIGATION 被清掉，内容退到
     * 三键上方），因当时导航栏保持不透明黑、铺进去会被遮挡；现配套把
     * navigationBarColor 涂透明（ROM 的对比度强制 scrim 一并关闭），
     * 三键区域透出页面内容/壁纸，与状态栏观感统一。导航栏按键亮度按
     * 系统深色模式切换（浅色模式黑按键/深色模式白按键），与状态栏由
     * Theme.Light/Black 决定图标色的策略一致。
     */
    private fun applyLegacyEdgeToEdgeLayout() {
        if (Build.VERSION.SDK_INT > Build.VERSION_CODES.S) {
            applyModernSystemBars()
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        }
        @Suppress("DEPRECATION")
        val decor = window.decorView
        @Suppress("DEPRECATION")
        decor.systemUiVisibility = decor.systemUiVisibility or
            (View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION)
        window.setStatusBarColor(Color.TRANSPARENT)
        window.navigationBarColor = navBarColorOverride ?: Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // 部分 ROM（含华为兼容层）对透明导航栏强制叠加对比度 scrim，
            // 表现为透明声明无效、三键区域回填纯黑
            window.isNavigationBarContrastEnforced = false
        }
        // 三键图标亮度随涂色：浅色底需深色图标（LIGHT_NAVIGATION_BAR），
        // 手算 luminance 避免 API 门槛；未涂色维持系统深浅模式逻辑
        val override = navBarColorOverride
        // override 为 null（壁纸毛玻璃）时不强写图标亮度，避免与 Dart
        // SystemChrome.setSystemUIOverlayStyle 及系统深浅色判断互相覆盖。
        if (override != null) {
            val lightBar = (Color.red(override) * 0.2126 +
                Color.green(override) * 0.7152 + Color.blue(override) * 0.0722) / 255.0 > 0.5
            @Suppress("DEPRECATION")
            decor.systemUiVisibility = if (lightBar) {
                decor.systemUiVisibility or
                    View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            } else {
                decor.systemUiVisibility and
                    View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR.inv()
            }
        }
    }

    /**
     * 新安卓（API ≥ 33/T）三键区维护：窗口满铺由引擎/系统强制接管，布局
     * flag 不再由本层管辖，只维护三键区观感——
     *  1. 关对比度 scrim：targetSdk 35+ 强制 edge-to-edge 后导航栏恒透明，
     *     系统默认叠加的对比度 scrim 即三键区灰带（实测 Android 17）；
     *  2. 涂底色 override：33/34 涂色仍生效；35+ 涂色 API 被系统忽略，
     *     底色由 Flutter 侧实色垫（app.dart，API 35+ 启用）呈现；
     *  3. 三键图标亮度随涂色，浅底深键/深底浅键。
     * 与旧路径同节奏重申（onCreate/聚焦/首帧/600ms/通道），防 ROM 打回。
     */
    private fun applyModernSystemBars() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        @Suppress("DEPRECATION")
        window.navigationBarColor = navBarColorOverride ?: Color.TRANSPARENT
        window.isNavigationBarContrastEnforced = false
        val override = navBarColorOverride
        if (override != null) {
            val lightBar = (Color.red(override) * 0.2126 +
                Color.green(override) * 0.7152 + Color.blue(override) * 0.0722) / 255.0 > 0.5
            WindowCompat.getInsetsController(window, window.decorView)
                .isAppearanceLightNavigationBars = lightBar
        }
    }

    /**
     * 横屏系统栏沉浸：Flutter 侧的 immersiveSticky（shell.dart 横屏分流）在
     * 车机等 ROM 上不被执行或被系统在窗口聚焦/键盘弹出等时机打回，状态栏
     * 常驻盖住页面大标题。这里在窗口层用 InsetsController 按横竖屏直接
     * 隐藏/恢复系统栏（横屏对应 immersiveSticky 隐藏状态+导航栏，竖屏恢复
     * 交给既有手动模式）。同时横屏保证 decorFitsSystemWindows(false)：
     * 若 ROM 拒绝隐藏（部分车机状态栏为系统常驻），真实 inset 仍会传给
     * Flutter（MediaQuery.padding.top > 0），页面内容自动下移避让而非被盖。
     * 窗口聚焦/旋转/创建时重申，与 applyLegacyEdgeToEdgeLayout 同节奏。
     */
    private fun applyLandscapeSystemBarImmersive(allowHide: Boolean = true) {
        val landscape =
            resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        runCatching {
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            if (landscape) {
                // 窗口聚焦重申时不主动强制 hide：避免普通横屏设置页被反复藏系统栏，
                // 仅由创建/旋转/首帧路径维持沉浸策略，竖屏仍恢复显示。
                if (!allowHide) return@runCatching
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    window.setDecorFitsSystemWindows(false)
                }
                controller.systemBarsBehavior =
                    WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(WindowInsetsCompat.Type.systemBars())
            } else {
                controller.show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }

    // 旧安卓（API ≤ S）涂色看门狗：Flutter 引擎的 edge-to-edge 迁移会在首帧
    // 后一段时间内多次改写窗口系统栏属性——实测 EMUI Android 12 云手机：首帧
    // 后 0.5~9s 多次把 navigationBarColor 重涂为不透明黑并重置布局 flag，且
    // 最后一笔晚于全部固定重申时机（onCreate/聚焦/首帧/600ms/通道）。attr 停
    // 在黑色后，EMUI 把聚焦窗口的 navigationBarColor 实时镜像为系统导航栏窗
    // 口背景，三键区域恒黑，直到下一次窗口聚焦（回桌面重进）才恢复。修复：
    // 首帧后 20s 内每 250ms 对账涂色与期望值（override 或透明），发现被改写
    // 立即重申——attr 恢复的瞬间 EMUI 镜像即恢复。
    private var legacyPaintWatchdogArmed = false

    private fun armLegacyPaintWatchdog() {
        if (Build.VERSION.SDK_INT > Build.VERSION_CODES.S) return
        if (legacyPaintWatchdogArmed) return
        legacyPaintWatchdogArmed = true
        val startUptime = android.os.SystemClock.uptimeMillis()
        fun tick() {
            if (!legacyPaintWatchdogArmed) return
            if (window.navigationBarColor != (navBarColorOverride ?: Color.TRANSPARENT)) {
                applyLegacyEdgeToEdgeLayout()
            }
            if (android.os.SystemClock.uptimeMillis() - startUptime < 20_000) {
                window.decorView.postDelayed({ tick() }, 250)
            } else {
                legacyPaintWatchdogArmed = false
            }
        }
        window.decorView.postDelayed({ tick() }, 250)
    }

    /**
     * 窗口聚焦时重申布局 flag：部分 ROM（含鸿蒙兼容层）在键盘弹出/收回、
     * 焦点切换等时机会重置 systemUiVisibility，丢失后实色状态栏条复现。
     * flag 幂等，且只影响布局不影响系统栏显隐，重复设置安全。
     */
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyLegacyEdgeToEdgeLayout()
            applyLandscapeSystemBarImmersive(allowHide = false)
            armLegacyPaintWatchdog()
        }
    }

    /** 首帧渲染完成：引擎此刻已完成 edge-to-edge 迁移与 scrim 涂色，立即重申透明。 */
    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        applyLegacyEdgeToEdgeLayout()
        applyLandscapeSystemBarImmersive()
        // 引擎在首帧后仍会多次改写系统栏属性（实测 NOH-AN00：首帧后的
        // 重申会被引擎随后的涂色覆盖，三键区域回黑，直到下一次窗口聚焦
        // 才恢复）。延迟再重申一次，跨过引擎的最后一笔涂色。
        window.decorView.postDelayed({
            applyLegacyEdgeToEdgeLayout()
            applyLandscapeSystemBarImmersive()
        }, 600)
        // 固定重申时机可能全部落在引擎最后一笔涂黑之前（EMUI Android 12
        // 实测最后一笔在首帧后 ~9s），挂看门狗兜底对账。
        armLegacyPaintWatchdog()
    }

    /** singleTask 复用已启动 Activity 时的深链回调（外部 VIEW intent 命中现存实例）。 */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == Intent.ACTION_MAIN) {
            lastHotMainIntentAt = SystemClock.elapsedRealtime()
            // 从后台/最近任务点图标回来时（主界面尚未 resumed）记录一次「热启动请求」，
            // 供已驻留的跳板判断是否属于「划卡后立刻重开」的竞态。
            if (!mainResumed) {
                writeHotMainClaim(lastHotMainIntentAt)
            }
        }
        // 热启动：Flutter handler 已就绪，直接走 onDeepLink 事件派发。
        processDeepLink(intent)
    }

    override fun onResume() {
        super.onResume()
        mainResumed = true
        taskRemoveRelaunchScheduled = false
        // 领取第二实例移交的深链（本次任务切前台可能正是移交触发的）。
        handoffLink?.let { link ->
            handoffLink = null
            enqueuePendingDeepLink(link)
        }
        dispatchIfReady()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (!isFinishing) {
            startRelaunchHelperSafely()
        }
    }

    override fun onPause() {
        mainResumed = false
        // 划卡后立刻重开被旧任务吞掉的竞态兜底：singleTask 把新启动投递进
        // 「正在移除的 TaskRecord」（onNewIntent 热启动），随后 removeTask 把该 Task
        // 连同刚拉起的界面删掉，并按 remove task delayed 直接 SIGKILL 旧主进程
        // （onStop/onDestroy 不会执行，进程死前最后保证执行的是 onPause）。
        // 用户离开界面（Home/最近任务/切到别的应用…）时先把透明跳板驻留到它自己的
        // 任务里：跳板本身是前台可见 Activity，之后无论主任务何时被划卡移除，它拉
        // 起新实例都不受 EMUI BAL 后台启动限制（实测 onPause 里直接 startActivity
        // 偶发 "Abort background activity starts"）。
        // 跳板只在「主任务已消失 + 800ms 内刚收到过 MAIN 热启动请求」时才拉起新实例，
        // 普通划卡不重开不会复活；正常热启动后立刻按 Home 也不会被拉回来。
        if (!isFinishing) {
            startRelaunchHelperSafely()
        }
        // 兜底：划卡移除瞬间（isFinishing=true）且 400ms 内刚有 MAIN 热启动时，
        // 再直接尝试起一次跳板（若 onUserLeaveHint/onPause-background 已起过，singleInstance 复用）。
        if (isFinishing && !taskRemoveRelaunchScheduled && lastHotMainIntentAt > 0L &&
            SystemClock.elapsedRealtime() - lastHotMainIntentAt <= 400L
        ) {
            taskRemoveRelaunchScheduled = true
            startRelaunchHelperSafely()
        }
        super.onPause()
    }

    private fun startRelaunchHelperSafely() {
        runCatching {
            startActivity(Intent(this, RelaunchHelperActivity::class.java))
        }
    }

    private fun writeHotMainClaim(elapsed: Long) {
        runCatching {
            java.io.File(filesDir, RelaunchHelperActivity.HOT_CLAIM_FILE)
                .writeText(elapsed.toString())
        }
    }

    override fun onDestroy() {
        noisyReceiver?.let { r ->
            runCatching { unregisterReceiver(r) }
        }
        noisyReceiver = null
        if (!isChangingConfigurations) {
            // 本实例发起且尚未回填的系统弹窗：销毁前回填取消值，防止 Dart Future 永久挂起；
            // 仅清理静态槽仍指向本实例结果的情况，避免误清重建后新实例刚发起的请求。
            myTreeResult?.let { pending ->
                if (SafEngine.pendingTreeResult === pending) {
                    SafEngine.pendingTreeResult = null
                    SafEngine.pendingTreePersist = true
                    runCatching { pending.success("") }
                }
            }
            myTreeResult = null
            myMediaDeleteResult?.let { pending ->
                if (pendingMediaDeleteResult === pending) {
                    pendingMediaDeleteResult = null
                    runCatching { pending.success(false) }
                }
            }
            myMediaDeleteResult = null
        }
        backGestureObserver?.let { cb ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                runCatching {
                    onBackInvokedDispatcher.unregisterOnBackInvokedCallback(cb)
                }
            }
        }
        backGestureObserver = null
        if (live === this) live = null
        if (isFinishing) {
            super.onDestroy()
            return
        }
        // 系统移除 task（划卡/批量清理）销毁 activity 时 isFinishing=false，部分
        // 批量清理路径既不 SIGKILL 也不派发 onTaskRemoved，进程残留且继续出声。
        // 延迟确认自己的 task 确已消失再自杀：内存回收销毁 activity 时 task 仍在
        // （后台播放进程留壳属正常），不误杀；进程若已被杀则定时器随之消亡。
        mainHandler.postDelayed({
            val taskAlive = try {
                val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                am.appTasks.any {
                    it.taskInfo?.baseIntent?.component?.className ==
                        MainActivity::class.java.name
                }
            } catch (_: Exception) {
                true
            }
            if (!taskAlive) {
                android.os.Process.killProcess(android.os.Process.myPid())
            }
        }, 2000)
        super.onDestroy()
    }

    /** 旋转一开始系统即回调：把当前屏幕方向推给 Dart 侧，实现旋转即切横竖屏布局。 */
    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        emitRotation()
        // 旋转后横竖屏系统栏策略立即跟上（横屏隐藏/竖屏恢复）
        applyLandscapeSystemBarImmersive()
    }

    /** 推送当前屏幕方向（1 竖 / 2 横）：主动读 Display 旋转角（0/90/180/270），
     *  仅旋转那一瞬上报、非常节能，最贴近原生行为。 */
    private fun emitRotation() {
        val rotation = windowManager.defaultDisplay.rotation
        // Surface.ROTATION_*：0 自然竖 / 90 横 / 180 反向竖 / 270 反向横。
        val landscape = rotation == Surface.ROTATION_90 || rotation == Surface.ROTATION_270
        val orientation =
            if (landscape) Configuration.ORIENTATION_LANDSCAPE else Configuration.ORIENTATION_PORTRAIT
        mainHandler.post { runCatching { rotationEvents?.success(orientation) } }
    }

    /**
     * 预测返回诊断：以「系统导航观察者」优先级旁听系统预测返回事件原值。
     *
     * 背景：引擎送达 Dart 的手势进度恒 0（日志实锤 update 3~5 帧 p=0.000），
     * Dart 层两条路径（自研 detector / 框架内置 PiliNara 同款）均不跟手，
     * 应用侧已全部排除。本观察者与引擎回调**并行**收到同一系统回调序列——
     * 引擎用 PRIORITY_DEFAULT 注册、本观察者用 PRIORITY_SYSTEM_NAVIGATION_
     * OBSERVER 注册（纯旁听，不参与手势 target 竞争，不影响引擎链路）。
     * 把系统原始 BackEvent（progress/touch/swipeEdge）逐帧打进应用日志：
     *  · native 值正常递增而引擎送达值恒 0 → 引擎转发链问题，可自建通道驱动；
     *  · native 值同样恒 0 → ROM 对本应用门控，只能自绘手势兜底。
     * OnBackAnimationCallback / 观察者优先级均为 API 34 引入，低版本不注册。
     */
    private fun registerBackGestureObserver() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // guard 跳过也要留痕：否则「无 registered」无法区分「API 不足」与「没装上」。
            storeBackGestureStatus("native skip: API=${Build.VERSION.SDK_INT} < 34")
            return
        }
        val callback = object : OnBackAnimationCallback {
            private var frame = 0
            private var committed = false

            private fun emit(phase: String, event: BackEvent?) {
                val msg = "$phase #${++frame} " +
                    "p=${"%.3f".format(event?.progress ?: 0f)} " +
                    "touch=${event?.touchX?.toInt()},${event?.touchY?.toInt()} " +
                    "edge=${event?.swipeEdge ?: '-'}"
                android.util.Log.i("XyBack", msg)
                val messenger = FlutterMessengerHolder.messenger ?: return
                mainHandler.post {
                    runCatching {
                        MethodChannel(messenger, "xianyu/backgesture")
                            .invokeMethod("event", msg)
                    }
                }
            }

            override fun onBackStarted(event: BackEvent) {
                frame = 0
                committed = false
                emit("start", event)
            }

            override fun onBackProgressed(event: BackEvent) = emit("update", event)

            override fun onBackCancelled() = emit("cancel", null)

            // 提交通知（无参）：API 34~37 的 OnBackInvokedCallback 仅有这一条提交
            // 回调（带参 onBackCommitted 在现有平台 SDK 中不存在），flag 防重复触发。
            override fun onBackInvoked() {
                if (committed) return
                committed = true
                emit("commit", null)
            }
        }
        runCatching {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_SYSTEM_NAVIGATION_OBSERVER,
                callback,
            )
            backGestureObserver = callback
            val ok = "native registered API=${Build.VERSION.SDK_INT} " +
                "rom=${romVersion()}"
            android.util.Log.i("XyBack", ok)
            storeBackGestureStatus(ok)
        }.onFailure { e ->
            // 注册失败也要可见：应用日志里「有 registered 无事件」= ROM 不给
            // 观察者优先级下发；「无 registered」= 注册本身失败。
            storeBackGestureStatus("native register failed: ${e.message}")
        }
    }

    /** 暂存注册结果：注册发生在 Dart handler 挂上之前，主动推送会被引擎
     *  静默丢弃；Dart 就绪后经 pull 主动取走（deepLink 同款就绪门套路）。 */
    private var backGestureStatus: String? = null

    private fun storeBackGestureStatus(msg: String) {
        backGestureStatus = msg
    }

    private fun processDeepLink(intent: Intent?) {
        val data = intent?.data
        // 诊断日志：确认深链 intent 是否到达、data 原文是什么（落地页 intent:// 拉起时
        // scheme 解析失败的唯一观测点）。
        android.util.Log.i("XyDeepLink", "processDeepLink data=${data?.toString() ?: "null"}")
        if (data == null) return
        if (data.scheme == "xianyu") {
            deliver(data.toString())
            return
        }
        // 系统文件管理器/分享面板打开本地音频：ACTION_VIEW 的 data 为 file:// 或
        // content://。just_audio 无法可靠播放 content 流，且这是受让的一次性读权限，
        // 因此先把内容物化到应用缓存目录得到真实路径，再封装成
        // xianyu://open?target=file&file=<path>&name=<原标题> 深链交给 Flutter 直播。
        // 复制为重 I/O，放后台线程；完成后在主线程派发深链。
        // 标题取内容提供者声明的 DisplayName（content:// 的 lastPathSegment 通常是
        // media 数字 ID，直接当歌名就会变成一串数字）。
        val mimeType = intent?.type
        // 查询 DISPLAY_NAME（跨进程 ContentProvider query）与复制统一放后台线程，
        // 先拿到 name 再物化，最后回主线程投递，避免主线程同步 query 卡顿。
        safExecutor.execute {
            val rawName = queryDisplayName(data) ?: data.lastPathSegment ?: "song"
            val looksLikeJs = rawName.endsWith(".js", ignoreCase = true) ||
                mimeType?.contains("javascript", ignoreCase = true) == true
            val target = when {
                looksLikeJs -> "plugin"
                rawName.endsWith(".json", ignoreCase = true) ||
                    mimeType == "application/json" -> "theme"
                else -> "file"
            }
            val localPath = copyContentToCache(data, rawName)
            if (localPath == null) return@execute
            val link = "xianyu://open?target=$target" +
                "&name=${Uri.encode(rawName)}&file=${Uri.encode(localPath)}"
            deliver(link)
        }
    }

    private fun enqueuePendingDeepLink(link: String) {
        while (pendingDeepLinks.size >= MAX_PENDING_DEEP_LINKS) {
            pendingDeepLinks.removeFirst()
        }
        pendingDeepLinks.addLast(link)
    }

    /** 深链交付：移交模式的第二实例把链接写进静态交接位并自毁；正常实例暂存
     *  pending 并尝试派发。全部状态变更收敛到主线程，避免与 getInitialDeepLink
     *  的读取互踩。 */
    private fun deliver(link: String) {
        if (handoffTo == null) {
            // 后台复制线程也会走到这里：写 pending 统一收敛主线程，
            // 与 getInitialDeepLink 的主线程读取严格串行，杜绝互踩。
            mainHandler.post {
                enqueuePendingDeepLink(link)
                dispatchIfReady()
            }
            return
        }
        mainHandler.post {
            handoffLink = link
            // 用本应用 Launcher Intent 唤起已存活任务（singleTask 复用，无需
            // REORDER_TASKS 权限）：由存活实例在 onResume 领取深链并派发；
            // 带不回前台也无妨，用户下次进入弦予时同样领取。
            try {
                startActivity(
                    Intent(this, MainActivity::class.java).apply {
                        action = Intent.ACTION_MAIN
                        addCategory(Intent.CATEGORY_LAUNCHER)
                        addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                                Intent.FLAG_ACTIVITY_CLEAR_TOP,
                        )
                    },
                )
            } catch (_: Exception) {
            }
            finish()
        }
    }

    /** 查询内容提供者声明的展示名（OpenableColumns.DISPLAY_NAME）。
     *  content:// 的 lastPathSegment 常是 media 数字 ID，不能直接当歌名；
     *  用提供者元数据取真实文件名，失败返回 null 走回退。 */
    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0 && !c.isNull(idx)) c.getString(idx) else null
                } else null
            }
        } catch (_: Exception) {
            null
        }
    }

    /** 把一次性的 file/content 音频读权限物化为应用缓存目录里的真实文件，返回其路径。
     *  用「时间戳_随机数_原名」唯一命名避免覆盖仍在播放的同名文件；先写 .tmp 再改名，
     *  并顺手清理 opened 下较旧的文件；失败返回 null（交给 Flutter 报错）。 */
    private fun copyContentToCache(uri: Uri, rawName: String): String? {
        return try {
            val destDir = File(cacheDir, "opened")
            if (!destDir.exists()) destDir.mkdirs()
            // 文件名若被文件管理器追加了随机后缀（.tmp 等），仅保留可识别的主体；否则用原名。
            val raw = if (rawName.endsWith(".tmp")) "song" else rawName
            // ContentProvider 的 DISPLAY_NAME 不可信：去掉路径分隔符/空字符并拒绝 . / ..
            val safe = raw
                .replace('/', '_')
                .replace('\\', '_')
                .replace("\u0000", "_")
                .trim()
                .ifEmpty { "song" }
            val cleanName = if (safe == "." || safe == "..") "song" else safe
            val name = "${System.currentTimeMillis()}_${(0..9999).random()}_$cleanName"
            val destDirCanonical = destDir.canonicalFile
            val dest = File(destDir, name).canonicalFile
            if (dest.parentFile?.canonicalPath != destDirCanonical.canonicalPath) {
                return null
            }
            val tmp = File(destDir, ".$name.tmp")
            val input = contentResolver.openInputStream(uri) ?: return null
            try {
                input.use { ins -> tmp.outputStream().use { out -> ins.copyTo(out) } }
                if (!tmp.renameTo(dest)) {
                    tmp.copyTo(dest, overwrite = true)
                    tmp.delete()
                }
            } finally {
                runCatching { if (tmp.exists()) tmp.delete() }
            }
            // 清理 24h 前旧文件与超出最近 10 个的积压（跳过刚写入的目标文件）。
            runCatching {
                val cutoff = System.currentTimeMillis() - 24L * 60 * 60 * 1000
                destDir.listFiles()?.filter { it.isFile && it.name != dest.name }
                    ?.sortedByDescending { it.lastModified() }
                    ?.forEachIndexed { index, file ->
                        if (index >= 9 || file.lastModified() < cutoff) {
                            runCatching { file.delete() }
                        }
                    }
            }
            dest.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    /** 引擎就绪（warm start / onNewIntent）时走事件通道主动派发。
     *  deepLinkChannel 在 configureFlutterEngine（早于 Dart main）就已注册，
     *  「channel 非 null」不等于「Dart 侧 handler 已挂」——小体积 .js 复制
     *  毫秒级完成、先于 Dart 注册时，invokeMethod 发进无人监听的通道会被
     *  静默丢弃且 pending 已清空，深链凭空丢失。以 Dart 首次调
     *  getInitialDeepLink 作为就绪信号，未就绪一律留存 pending 等取走。 */
    private fun dispatchIfReady() {
        if (!dartReady) return
        val ch = deepLinkChannel ?: return
        while (pendingDeepLinks.isNotEmpty()) {
            val link = pendingDeepLinks.removeFirst()
            runCatching { ch.invokeMethod("onDeepLink", link) }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_CHOOSE_TREE) {
            myTreeResult = null
            saf.onTreeResult(data?.data)
        }
        if (requestCode == REQ_MEDIA_DELETE) {
            val result = pendingMediaDeleteResult
            pendingMediaDeleteResult = null
            myMediaDeleteResult = null
            result?.success(resultCode == RESULT_OK)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        com.xianyumusic.app.watch.WatchLink.onPermissionResult(requestCode, grantResults)
        if (requestCode == REQ_BT_CODEC) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            com.xianyumusic.app.AudioDeviceWatcher.onBtPermissionResult(granted)
        }
    }

    /** 蓝牙 codec 查询前置权限：API<31 或已授予返回 true，否则发起申请
     *  （返回 false，授权结果经 onRequestPermissionsResult → AudioDeviceWatcher 事件流回推）。 */
    private fun ensureBtPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED
        ) return true
        ActivityCompat.requestPermissions(
            this, arrayOf(Manifest.permission.BLUETOOTH_CONNECT), REQ_BT_CODEC
        )
        return false
    }

    /** 直通（direct）播放支持检测：API 33+ 走公开的 getDirectPlaybackSupport；
     *  29–32 经反射调 isDirectPlaybackSupported（该方法为 SystemApi，公开 SDK
     *  jar 无此方法，只能运行时反射）。低版本返回 null 表示无法检测。
     *  声道 >2 简化为 5.1/7.1 常量（8ch 以上用 7.1）。 */
    private fun directPlaybackSupport(encoding: String?, sampleRate: Int, channels: Int): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        if (encoding == null || sampleRate <= 0 || channels <= 0) return null
        return try {
            val enc = when (encoding) {
                "pcm16" -> AudioFormat.ENCODING_PCM_16BIT
                "pcm24" -> AudioFormat.ENCODING_PCM_24BIT_PACKED
                "pcm32" -> AudioFormat.ENCODING_PCM_32BIT
                "float" -> AudioFormat.ENCODING_PCM_FLOAT
                else -> return null
            }
            val mask = when {
                channels == 1 -> AudioFormat.CHANNEL_OUT_MONO
                channels == 2 -> AudioFormat.CHANNEL_OUT_STEREO
                channels >= 8 -> AudioFormat.CHANNEL_OUT_7POINT1_SURROUND
                else -> AudioFormat.CHANNEL_OUT_5POINT1
            }
            val format = AudioFormat.Builder()
                .setEncoding(enc)
                .setSampleRate(sampleRate)
                .setChannelMask(mask)
                .build()
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                ?: return null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                AudioManager.getDirectPlaybackSupport(format, attrs) !=
                    AudioManager.DIRECT_PLAYBACK_NOT_SUPPORTED
            } else {
                AudioManager::class.java
                    .getMethod(
                        "isDirectPlaybackSupported",
                        AudioFormat::class.java,
                        AudioAttributes::class.java,
                    )
                    .invoke(am, format, attrs) as? Boolean
            }
        } catch (_: Exception) {
            null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 音频长流无连接复用收益，禁用 keep-alive 减少 HttpURLConnection
        // 连接池状态机的不确定性（在线播放间歇挂死的最终根因是 media3
        // 1.4.1 与新机型 audio HAL 兼容性缺陷，已在 just_audio fork 升级
        // media3 1.11.1 修复；此项保留作稳健性加固）。
        System.setProperty("http.keepAlive", "false")
        val currentMessenger = flutterEngine.dartExecutor.binaryMessenger
        FlutterMessengerHolder.messenger = currentMessenger
        // 共享引擎复用：若 Dart 曾在同一存活引擎上完成初始化（readyMessenger 相同），
        // 新 MainActivity 直接继承就绪态；引擎已更换则清掉过期记录重新等冷启动就绪。
        if (readyMessenger != null && readyMessenger !== currentMessenger) {
            readyMessenger = null
        }
        if (readyMessenger === currentMessenger) {
            dartReady = true
            mainHandler.post { dispatchIfReady() }
        }
        // 手表联动 RFCOMM 传输层（Kotlin 仅字节管道，协议在 Dart 侧）
        com.xianyumusic.app.watch.WatchLink.register(flutterEngine.dartExecutor.binaryMessenger, this)
        // 蓝牙音频设备连接沿（A2DP）：驱动「自动跟随蓝牙接入」
        BluetoothAudioWatcher.register(flutterEngine.dartExecutor.binaryMessenger, this)
        // 空间音频状态（标准 Spatializer，API 32+）：播放页徽标展示
        com.xianyumusic.app.SpatialAudioWatcher.register(
            flutterEngine.dartExecutor.binaryMessenger, this)
        // 输出设备枚举（标准 AudioManager.getDevices，API 23+）：
        // LE Audio/蓝牙/USB/有线路由识别，播放页输出徽标展示
        com.xianyumusic.app.AudioDeviceWatcher.register(
            flutterEngine.dartExecutor.binaryMessenger, this)
        // 荣耀高清音频播放（AudioKit 私有 SDK）：设置开关经此下发 enable
        com.xianyumusic.app.HonorHiResAudio.register(
            flutterEngine.dartExecutor.binaryMessenger, this)
        // HiCar 桥接（AAR 在位为真实现，缺省为空实现；见 build.gradle.kts 条件编译）
        com.xianyumusic.app.hicar.HiCarBridge.init(this)
        // 系统分享：原生 ACTION_SEND + 普通 startActivity，国产 ROM 才会弹自家分享面板
        SystemShare.register(flutterEngine.dartExecutor.binaryMessenger, this)
        deepLinkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL)
            .apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getInitialDeepLink" -> {
                        // 冷启动：返回 onCreate 阶段暂存的深链并清空；
                        // Dart 能调到本方法即其 handler 已注册，置就绪门，
                        // 此后到达的深链可直接事件派发。
                        dartReady = true
                        readyMessenger = flutterEngine.dartExecutor.binaryMessenger
                        val first = if (pendingDeepLinks.isEmpty()) {
                            null
                        } else {
                            pendingDeepLinks.removeFirst()
                        }
                        result.success(first)
                        if (pendingDeepLinks.isNotEmpty()) {
                            mainHandler.post { dispatchIfReady() }
                        }
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DownloadNotification.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateDownloadProgress" -> {
                        val currentTitle = call.argument<String>("currentTitle") ?: ""
                        val currentArtist = call.argument<String>("currentArtist") ?: ""
                        val doneCount = call.argument<Int>("doneCount") ?: 0
                        val totalCount = call.argument<Int>("totalCount") ?: 0
                        val progressPercent = call.argument<Int>("progressPercent") ?: 0
                        val isFinished = call.argument<Boolean>("isFinished") ?: false
                        val isFailed = call.argument<Boolean>("isFailed") ?: false

                        DownloadNotification.showOrUpdate(
                            this,
                            currentTitle,
                            currentArtist,
                            doneCount,
                            totalCount,
                            progressPercent,
                            isFinished,
                            isFailed
                        )
                        result.success(true)
                    }
                    "dismissDownloadNotification" -> {
                        DownloadNotification.cancel(this)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 与 AudioDeviceWatcher 共用通道名：该 handler 在其之后注册（覆盖同方法），
        // 必须同时支持新（getDevices）旧（listOutputDevices）两个方法
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listOutputDevices" -> result.success(listOutputDevices())
                    "getDevices" -> result.success(
                        com.xianyumusic.app.AudioDeviceWatcher.devicesSnapshot()
                    )
                    "ensureBtPermission" -> result.success(ensureBtPermission())
                    "directSupport" -> {
                        val encoding = call.argument<String>("encoding")
                        val sampleRate = call.argument<Int>("sampleRate") ?: 0
                        val channels = call.argument<Int>("channels") ?: 0
                        result.success(directPlaybackSupport(encoding, sampleRate, channels))
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_INFO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> result.success(JSONObject().apply {
                        put("brand", Build.BRAND)
                        put("manufacturer", Build.MANUFACTURER)
                        put("model", Build.MODEL)
                        put("market_name", marketName())
                        // 系统版本带国产 ROM 名（如 MagicOS 10），后台一眼识别设备
                        val rom = romVersion()
                        put(
                            "os_version",
                            "Android " + Build.VERSION.RELEASE + " (API " + Build.VERSION.SDK_INT + ")" +
                                if (rom.isEmpty()) "" else " · " + rom
                        )
                    }.toString())
                    // 安装来源（installer 包名，侧载/未知为 null）：自更新逻辑据此
                    // 判定商店渠道（F-Droid/Play），商店政策禁止绕过商店自更新
                    "getInstallerSource" -> result.success(installerSource())
                    // 平台级稳定设备 ID：Widevine DRM 设备 ID（硬件派生，恢复出厂
                    // 一般不变）优先，退回 ANDROID_ID（免权限，重装不变）
                    "getStableDeviceId" -> result.success(stableDeviceId())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_UI_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // 三键区底色随底栏色块走（null=透明）；顺带重申布局
                    // flag——引擎迁移会改写系统栏，纯 Dart 重建无法自愈
                    "setNavigationBarColor" -> {
                        // ARGB32 超出 Int32 时标准编解码落地为 Long，统一收窄
                        navBarColorOverride =
                            call.argument<Number>("color")?.toInt()
                        applyLegacyEdgeToEdgeLayout()
                        // 引擎的涂黑可能晚于本次重申（EMUI Android 12 实测），
                        // 挂看门狗兜底对账
                        armLegacyPaintWatchdog()
                        result.success(null)
                    }
                    // 新安卓判定用：Flutter 侧 API 35+ 切实色垫
                    "getSdkInt" -> result.success(Build.VERSION.SDK_INT)
                    else -> result.notImplemented()
                }
            }
        // ExoPlayer 卡死诊断（问题设备在用户手上、无 adb）：threadDump 返回
        // 播放器相关线程的堆栈快照，Dart 侧写入 App 日志随「导出日志」回收，
        // 直接看出卡在网络读取/解析/解码/AudioTrack 哪一层。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xianyu/diag")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // 楔死探测（player_provider._probeAndRebuild）：handler 在主线程
                    // 执行——主线程活着则立即回包（内容无所谓），Dart 侧判定不重建；
                    // 主线程被挂死的 ExoPlayer release/dispose 阻塞时调用排队无人
                    // 处理，Dart 侧 2s 超时后判定楔死并重建播放器通道。
                    "ping" -> result.success(null)
                    "threadDump" -> {
                        val kw = listOf(
                            "exo", "loader", "audio", "media", "codec",
                            "track", "playback", "just_audio"
                        )
                        val out = StringBuilder()
                        Thread.getAllStackTraces().entries
                            .sortedBy { it.key.name }
                            .forEach { (t, st) ->
                                val n = t.name.lowercase()
                                if (kw.any { n.contains(it) }) {
                                    out.append("thread ").append(t.name)
                                        .append(" state=").append(t.state).append('\n')
                                    st.take(14).forEach { f ->
                                        out.append("  at ").append(f.toString()).append('\n')
                                    }
                                    out.append('\n')
                                }
                            }
                        result.success(
                            if (out.isEmpty()) "(无播放器相关线程)" else out.toString()
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        // 下载 MediaStore 回退：直写受限的国产 ROM 上经 ContentResolver 落盘
        // （API 29+ 自有媒体条目免存储权限），详见 MediaStoreWriter 注释。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xianyu/media_store")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "writeFromPath" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.error("unsupported", "需要 Android 10+", null)
                        } else {
                            val relativePath = call.argument<String>("relativePath") ?: "Music/弦予"
                            val displayName = call.argument<String>("displayName")
                                ?: return@setMethodCallHandler result.error("args", "缺 displayName", null)
                            val mime = call.argument<String>("mime") ?: "application/octet-stream"
                            val srcPath = call.argument<String>("srcPath") ?: ""
                            safAsync(result) {
                                MediaStoreWriter.writeFromPath(
                                    this, relativePath, displayName, mime, srcPath)
                            }
                        }
                    }
                    "deleteMedia" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.success(false)
                        } else {
                            safAsync(result) { MediaStoreWriter.deleteMedia(this, path) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HAPTICS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // 触觉反馈幅值振动：设置里轻/正常/重三档在 Android 12 上
                    // 区分不开（部分 ROM 把引擎三档 HapticFeedbackConstants
                    // 全渲染成最重效果），改按幅值直接驱动马达
                    "vibrateAmplitude" -> {
                        val amp = (call.argument<Number>("amplitude")?.toInt() ?: 160)
                            .coerceIn(1, 255)
                        val ms = call.argument<Number>("durationMs")?.toLong() ?: 24L
                        result.success(vibrateWithAmplitude(amp, ms))
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, ROTATION_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    rotationEvents = events
                    emitRotation()
                }
                override fun onCancel(arguments: Any?) {
                    rotationEvents = null
                }
            })
        // 系统拔出耳机/断开蓝牙的 becomingNoisy 广播旁路：不依赖音频焦点，
        // 共存模式下 Dart 也能收到暂停信号。事件值固定为字符串 "noisy"。
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "xianyu/noisy_events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    noisySink = events
                    noisyReceiver?.let { old -> runCatching { unregisterReceiver(old) } }
                    noisyReceiver = null
                    val receiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context?, intent: Intent?) {
                            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                                runCatching { noisySink?.success("noisy") }
                            }
                        }
                    }
                    runCatching {
                        ContextCompat.registerReceiver(
                            this@MainActivity,
                            receiver,
                            IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                            ContextCompat.RECEIVER_EXPORTED,
                        )
                        noisyReceiver = receiver
                    }
                }

                override fun onCancel(arguments: Any?) {
                    noisyReceiver?.let { r -> runCatching { unregisterReceiver(r) } }
                    noisyReceiver = null
                    noisySink = null
                }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SAF_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "chooseFolderTree" -> {
                        // 覆盖前先按取消语义（空串→Dart null）回填旧请求，避免 Future 悬挂。
                        SafEngine.pendingTreeResult?.takeIf { it !== result }?.let {
                            runCatching { it.success("") }
                        }
                        SafEngine.pendingTreeResult = result
                        myTreeResult = result
                        SafEngine.pendingTreePersist =
                            call.argument<Boolean>("persist") ?: true
                        try {
                            startActivityForResult(
                                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQ_CHOOSE_TREE)
                        } catch (e: Exception) {
                            if (SafEngine.pendingTreeResult === result) {
                                SafEngine.pendingTreeResult = null
                            }
                            if (myTreeResult === result) myTreeResult = null
                            result.error("saf_error", e.message ?: "无法打开目录选择器", null)
                        }
                    }
                    "persistPermission" -> {
                        saf.persistPermission(call.argument<String>("uri") ?: "")
                        result.success(null)
                    }
                    "isTreePersisted" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        safAsync(result) { saf.isTreePersisted(uri) }
                    }
                    "isTreeAvailable" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        safAsync(result) { saf.isTreeAvailable(uri) }
                    }
                    "releasePermission" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        safAsync(result) {
                            saf.releasePermission(uri)
                            null
                        }
                    }
                    "friendlyTreeName" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        safAsync(result) { saf.friendlyTreeName(uri) }
                    }
                    "listMediaAudioFolders" -> {
                        safAsync(result) { saf.listMediaAudioFolders() }
                    }
                    "listAudioTree" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val exts = (call.argument<List<*>>("extensions") ?: emptyList<Any>())
                            .map { it.toString() }
                        safAsync(result) { saf.listAudioTree(uri, exts) }
                    }
                    "openFd" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val docId = call.argument<String>("docId") ?: ""
                        safAsync(result) { saf.openFd(uri, docId) }
                    }
                    "closeFd" -> {
                        val fd = (call.argument<Int>("fd")) ?: -1
                        safAsync(result) {
                            saf.closeFd(fd)
                            null
                        }
                    }
                    "createTreeFile" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val fileName = call.argument<String>("fileName") ?: ""
                        val content = call.argument<String>("content") ?: ""
                        safAsync(result) { saf.createTreeFile(uri, fileName, content) }
                    }
                    "copyFileToTree" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val fileName = call.argument<String>("fileName") ?: ""
                        val mime = call.argument<String>("mime")
                            ?: "application/octet-stream"
                        val srcPath = call.argument<String>("srcPath") ?: ""
                        safAsync(result) {
                            saf.copyFileToTree(uri, fileName, mime, srcPath)
                        }
                    }
                    "copyTreeDocToInternal" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val docId = call.argument<String>("docId") ?: ""
                        val destDir = call.argument<String>("destDir") ?: ""
                        safAsync(result) { saf.copyTreeDocToInternal(uri, docId, destDir) }
                    }
                    "deleteTreeDoc" -> {
                        val uri = call.argument<String>("uri") ?: ""
                        val docId = call.argument<String>("docId") ?: ""
                        safAsync(result) { saf.deleteTreeDoc(uri, docId) }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SONG_DELETE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canDeleteDirect" -> result.success(canDeleteDirectFiles())
                    "requestDelete" -> {
                        val paths = (call.argument<List<*>>("paths") ?: emptyList<Any>())
                            .map { it.toString() }
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || paths.isEmpty()) {
                            result.success(false)
                        } else {
                            startMediaDeleteRequest(paths, result)
                        }
                    }
                    "deleteViaMediaStore" -> {
                        // 不弹窗的兜底：只对本应用拥有的媒体条目有效
                        val paths = (call.argument<List<*>>("paths") ?: emptyList<Any>())
                            .map { it.toString() }
                        safAsync(result) {
                            paths.count { MediaStoreWriter.deleteMedia(this, it) }
                        }
                    }
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LyricsOverlayService.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> {
                        LyricsOverlayService.show(this)
                        result.success(null)
                    }
                    "hide" -> {
                        LyricsOverlayService.hide(this)
                        result.success(null)
                    }
                    "setLyrics" -> {
                        LyricsOverlayService.deliverLyrics(
                            call.argument<String>("json") ?: "")
                        result.success(null)
                    }
                    "setPlayback" -> {
                        val posMs = (call.argument<Number>("positionMs")?.toLong()) ?: 0L
                        LyricsOverlayService.deliverPlayback(
                            posMs,
                            call.argument<Boolean>("isPlaying") ?: false)
                        result.success(null)
                    }
                    "setSettings" -> {
                        LyricsOverlayService.deliverSettings(
                            call.argument<String>("json") ?: "")
                        result.success(null)
                    }
                    "setLocked" -> {
                        val effectiveLocked = LyricsOverlayService.deliverLocked(
                            call.argument<Boolean>("locked") ?: false)
                        result.success(effectiveLocked)
                    }
                    "resetPosition" -> {
                        LyricsOverlayService.instance?.resetPosition()
                        result.success(null)
                    }
                    "isPermissionGranted" -> {
                        result.success(LyricsOverlayService.canDraw(this))
                    }
                    "openPermissionSettings" -> {
                        runCatching {
                            startActivity(LyricsOverlayService.permissionIntent(this))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xianyu/player_widget")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setState" -> {
                        // Flutter 侧经此把组件状态 JSON 落盘（确定性 key，不依赖插件存储格式）。
                        val json = call.argument<String>("json") ?: ""
                        getSharedPreferences("player_widget", MODE_PRIVATE)
                            .edit().putString("state", json).apply()
                        result.success(null)
                    }
                    "update" -> {
                        WidgetShared.updateAll(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xianyu/dlna")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // DLNA 渲染器：SSDP 组播发现/广播依赖接收组播包，
                    // Wi-Fi 组播默认被系统过滤，需持有 MulticastLock。
                    "acquireMulticast" -> {
                        dlnaMulticastLock()
                        result.success(null)
                    }
                    "releaseMulticast" -> {
                        dlnaMulticastRelease()
                        result.success(null)
                    }
                    "acquireWifiLock" -> {
                        dlnaWifiLockAcquire()
                        result.success(null)
                    }
                    "releaseWifiLock" -> {
                        dlnaWifiLockRelease()
                        result.success(null)
                    }
                    "requestIgnoreBatteryOptimization" -> {
                        result.success(dlnaRequestIgnoreBatteryOptimization())
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, StatusBarLyricsNotification.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "show" -> {
                        StatusBarLyricsNotification.show(
                            this,
                            call.argument<String>("title") ?: "",
                            call.argument<String>("artist") ?: "",
                            call.argument<String>("lyric") ?: "",
                            call.argument<String>("coverPath"))
                        result.success(null)
                    }
                    "cancel" -> {
                        StatusBarLyricsNotification.cancel(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // 预测返回诊断观察者（messenger 就绪后注册，事件经 xianyu/backgesture 转发）。
        registerBackGestureObserver()
        // Dart 就绪后主动拉取注册结果（注册先于 Dart handler，推送会丢）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xianyu/backgesture")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pull" -> {
                        result.success(backGestureStatus)
                        backGestureStatus = null
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 应用安装来源：返回 installer 包名（如 Google Play 的 com.android.vending、
     *  F-Droid 客户端的 org.fdroid.fdroid）；adb/文件管理器侧载或查询失败返回 null。
     *  API 30+ 用 getInstallSourceInfo，低版本回退 getInstallerPackageName。 */
    private fun installerSource(): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            packageManager.getInstallSourceInfo(packageName).installingPackageName
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstallerPackageName(packageName)
        }
    } catch (_: Exception) {
        null
    }

    /** 硬件级稳定设备 ID（SHA-256 归一化）：
     *  1. Widevine DRM 设备唯一 ID：由 TEE/硬件密钥派生，免权限，卸载重装不变，
     *     恢复出厂通常也不变（跟着硬件走）——最强用户态标识；
     *  2. 退回 ANDROID_ID：以「应用签名+用户」为作用域，重装不变，恢复出厂会变。
     *  查询全程 try 兜底，模拟器/异常设备返回空串，上层回退本地随机 ID。 */
    private fun stableDeviceId(): String {
        widevineDeviceId()?.let { return sha256Hex("wv|$it") }
        val androidId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
        return if (!androidId.isNullOrEmpty()) sha256Hex("aid|$androidId") else ""
    }

    /** Widevine 设备唯一 ID（hex 编码），不可用返回 null。 */
    private fun widevineDeviceId(): String? = try {
        // Widevine UUID（EC3A-DC 系列标准值，全平台固定）
        val widevine = java.util.UUID(-0x121074568629b532L, -0x5c37d8232ae2de13L)
        val drm = android.media.MediaDrm(widevine)
        try {
            drm.getPropertyByteArray(android.media.MediaDrm.PROPERTY_DEVICE_UNIQUE_ID)
                ?.joinToString("") { "%02x".format(it) }
                ?.takeIf { it.isNotEmpty() }
        } finally {
            drm.release()
        }
    } catch (_: Exception) {
        null
    }

    private fun sha256Hex(s: String): String =
        java.security.MessageDigest.getInstance("SHA-256")
            .digest(s.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

    /** 设备市场名（如「小米16」）：反射读 ro.product.marketname（小米/OPPO/vivo/荣耀等
     *  国产 ROM 均有）；读不到返回空串，上层回退用 Build.MODEL。 */
    private fun marketName(): String = try {
        val sp = Class.forName("android.os.SystemProperties")
        val get = sp.getMethod("get", String::class.java)
        listOf(
            "ro.product.marketname",
            "ro.product.vendor.marketname",
            "ro.product.odm.marketname",
        ).firstNotNullOfOrNull { key ->
            (get.invoke(null, key) as? String)?.trim()?.takeIf { it.isNotEmpty() }
        } ?: ""
    } catch (_: Exception) {
        ""
    }

    /** 反射读取单个系统属性，读不到返回空串。 */
    private fun sysProp(key: String): String = try {
        val sp = Class.forName("android.os.SystemProperties")
        val get = sp.getMethod("get", String::class.java)
        (get.invoke(null, key) as? String)?.trim() ?: ""
    } catch (_: Exception) {
        ""
    }

    /** 国产 ROM 版本名（如 MagicOS 10 / HyperOS 2.0.1.0 / ColorOS 15.0.1），未知返回空串。
     *  逐厂商探测属性键，取第一个命中；值自带名称则原样使用，否则补平台名前缀。
     *  属性键在各厂商固件上不统一，多键兜底，全部未命中则不显示 ROM 名。 */
    private fun romVersion(): String {
        // vivo/iQOO：name（OriginOS/Funtouch OS）与 version 分开上报，组合展示
        run {
            val ver = sysProp("ro.vivo.os.version")
            val name = sysProp("ro.vivo.os.name")
            if (ver.isNotEmpty()) {
                return if (name.isNotEmpty() && !ver.startsWith(name, ignoreCase = true)) "$name $ver" else ver
            }
            if (name.isNotEmpty()) return name
        }
        data class Rom(val key: String, val name: String, val strip: Regex? = null)
        val roms = listOf(
            Rom("ro.mi.os.version.name", "HyperOS"),                             // 小米澎湃OS
            Rom("ro.miui.ui.version.name", "MIUI", Regex("^V")),                 // 小米MIUI（旧，值如V14）
            Rom("ro.build.version.magic", "MagicOS"),                            // 荣耀（值如MagicOS 7.1）
            Rom("ro.magic.os.version", "MagicOS"),                               // 荣耀（部分固件键名不同）
            Rom("hw_sc.build.platform.version", "HarmonyOS"),                    // 华为鸿蒙（APK形态2~4）
            Rom("ro.build.version.emui", "EMUI", Regex("(?i)^EmotionUI_")),      // 华为EMUI（旧）
            Rom("ro.build.version.opporom", "ColorOS", Regex("^V")),             // OPPO/一加
            Rom("ro.build.version.realmerom", "realme UI", Regex("^V")),         // realme
            Rom("ro.flyme.os.version", "Flyme"),                                 // 魅族（部分机型）
            Rom("ro.build.nubia.rom", "MyOS"),                                   // 努比亚/中兴
            Rom("ro.zui.version", "ZUI"),                                        // 联想/摩托罗拉
        )
        for (rom in roms) {
            val raw = sysProp(rom.key)
            if (raw.isEmpty()) continue
            val value = rom.strip?.replaceFirst(raw, "") ?: raw
            return if (value.startsWith(rom.name, ignoreCase = true)) value else "${rom.name} $value"
        }
        // 魅族兜底：Build.DISPLAY 以 Flyme/FlymeAIOS 开头（如 FlymeAIOS 15.x）
        if (Build.DISPLAY.startsWith("Flyme")) return Build.DISPLAY.substringBefore(' ')
        return ""
    }

    /** 枚举全部输出音频设备，返回 JSON 数组 JSON。id 与 AAudio setDeviceId 一致。 */
    private fun listOutputDevices(): String {
        val arr = JSONArray()
        if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.M) {
            return arr.toString()
        }
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        for (d in devices) {
            val o = JSONObject()
            o.put("id", d.id)
            o.put("name", d.productName.toString())
            o.put("type", deviceTypeLabel(d.type))
            o.put("sampleRates", JSONArray(d.sampleRates.toList()))
            o.put("channelCounts", JSONArray(d.channelCounts.toList()))
            arr.put(o)
        }
        return arr.toString()
    }

    private fun deviceTypeLabel(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "听筒"
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "扬声器"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "有线耳机(带麦)"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "有线耳机"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "蓝牙通话"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "蓝牙耳机"
        AudioDeviceInfo.TYPE_HDMI -> "HDMI"
        AudioDeviceInfo.TYPE_DOCK -> "底座/扩展坞"
        AudioDeviceInfo.TYPE_USB_DEVICE -> "USB 设备"
        AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB 附件"
        AudioDeviceInfo.TYPE_AUX_LINE -> "Line 输出"
        AudioDeviceInfo.TYPE_BLE_HEADSET -> "BLE 耳机"
        AudioDeviceInfo.TYPE_BLE_SPEAKER -> "BLE 音箱"
        else -> "设备#${type}"
    }

    /**
     * 幅值振动（触觉反馈三档强度的基础）：按 amplitude（1-255）直接驱动马达，
     * 不经 HapticFeedbackConstants 渲染。API 26 引入 VibrationEffect.createOneShot，
     * 31（Android 12）起 VibratorManager 为标准获取路径（旧 API 已弃用但仍可用）。
     * 马达不支持幅值控制（hasAmplitudeControl=false）返回 false，Dart 侧回落
     * 引擎 HapticFeedback 常量（此时与旧行为一致）。
     */
    private fun vibrateWithAmplitude(amplitude: Int, durationMs: Long): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as android.os.VibratorManager)
                .defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as android.os.Vibrator
        }
        if (!vibrator.hasAmplitudeControl()) return false
        return try {
            vibrator.vibrate(android.os.VibrationEffect.createOneShot(durationMs, amplitude))
            true
        } catch (_: Exception) {
            false
        }
    }
}
