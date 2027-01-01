package com.xianyumusic.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.hihonor.android.magicx.media.audio.config.ResultCode
import com.hihonor.android.magicx.media.audio.interfaces.HnAudioClient
import com.hihonor.android.magicx.media.audio.interfaces.HnAudioPlayClient
import com.hihonor.android.magicx.media.audio.interfaces.IAudioServiceCallback
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 荣耀高清音频播放桥（AudioKit / com.hihonor.mcs:media-audio）：
 * 经荣耀音频基础服务开关 96~192kHz 无损播放能力。
 *
 * 接入链路（回调式，官方文档「SDK 接入初始化」+「高清音频播放」）：
 *   isDeviceSupported → HnAudioClient.initialize() → AUDIO_SERVICE_SUCCESS
 *   → getSupportedServices 含 HNAUDIO_SERVICE_HIGHSAMPLERATEPLAY
 *   → createService(HnAudioPlayClient) → AUDIO_PLAY_SERVICE_SUCCESS
 *   → enableHighSampleRatePlay(true/false)
 *
 * 生命周期按「进程级单例 + 用户设置开关」管理（区别于文档的用时创建/用毕
 * 销毁示例）：Dart 侧设置开启时 connect+enable，关闭时 disable+destroy 释放；
 * 基础服务/播放服务意外断连且期望态为开时，择机单次重连。
 *
 * 非荣耀设备 isDeviceSupported=false：getStatus 如实上报，Dart 侧据此隐藏
 * 设置开关，功能零影响。荣耀侧若未完成应用注册/协议签署，运行时可能拒绝
 * 服务连接（各错误码经 lastResult 上报，便于真机排查）。
 */
object HonorHiResAudio {
    private const val CHANNEL = "xianyu/hires_audio"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null

    // Dart 设置项镜像：用户想要的高清音频播放状态
    @Volatile private var desiredEnabled = false

    // 连接链路状态快照（getStatus 上报）
    @Volatile private var deviceSupported = false
    @Volatile private var probed = false
    @Volatile private var serviceSupported = false
    @Volatile private var playConnected = false
    @Volatile private var lastResult = 0

    private var baseClient: HnAudioClient? = null
    private var playClient: HnAudioPlayClient? = null
    private var connecting = false
    private var reconnectPending = false
    private var connectGeneration = 0

    fun register(messenger: BinaryMessenger, context: Context) {
        appContext = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> result.success(status())
                "setEnabled" -> {
                    desiredEnabled = call.argument<Boolean>("value") ?: false
                    if (desiredEnabled) {
                        connectIfNeeded()
                    } else {
                        teardown()
                    }
                    result.success(status())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun status(): Map<String, Any> {
        // 惰性探测设备支持性：Dart 启动即拉 getStatus，探测一次并缓存，
        // 避免连接链从未发起时 deviceSupported 恒为 false（设置开关据此展示）
        if (!probed) {
            probed = true
            val ctx = appContext
            deviceSupported = ctx != null && try {
                HnAudioClient.isDeviceSupported(ctx)
            } catch (_: Throwable) {
                false
            }
        }
        return mapOf(
            "deviceSupported" to deviceSupported,
            "serviceSupported" to serviceSupported,
            "playConnected" to playConnected,
            "enabled" to (desiredEnabled && playConnected),
            "desiredEnabled" to desiredEnabled,
            "lastResult" to lastResult,
        )
    }

    private fun connectIfNeeded() {
        mainHandler.post { connectIfNeededMain() }
    }

    private fun connectIfNeededMain() {
        val ctx = appContext ?: return
        if (connecting || (baseClient != null && playConnected)) return
        // 设备支持性探测（缓存；非荣耀设备直接上报 false，不发起连接）
        if (!probed) {
            probed = true
            deviceSupported = try {
                HnAudioClient.isDeviceSupported(ctx)
            } catch (_: Throwable) {
                false
            }
            if (!deviceSupported) return
        }
        if (!deviceSupported) return
        if (baseClient != null) return
        connecting = true
        reconnectPending = false
        val gen = ++connectGeneration
        // 6s 连接超时兜底：SDK 回调迟迟不回时释放半连接状态并允许有限退避重试。
        mainHandler.postDelayed({
            if (connecting && connectGeneration == gen) {
                lastResult = -1
                teardownClients()
                if (desiredEnabled) scheduleReconnect()
            }
        }, 6000L)
        try {
            baseClient = HnAudioClient(ctx, callback).also { it.initialize() }
        } catch (_: Throwable) {
            teardownClients()
            if (desiredEnabled) scheduleReconnect()
        }
    }

    private val callback = object : IAudioServiceCallback {
        override fun onResult(resultCode: Int) {
            // SDK 回调线程不保证为主线程，统一收敛 mainHandler 串行修改连接状态。
            mainHandler.post { handleResult(resultCode) }
        }
    }

    private fun handleResult(resultCode: Int) {
        lastResult = resultCode
        when (resultCode) {
                ResultCode.AUDIO_SERVICE_SUCCESS -> {
                    val client = baseClient ?: return
                    val services = try {
                        client.getSupportedServices()
                    } catch (_: Throwable) {
                        null
                    }
                    serviceSupported = services?.contains(
                        HnAudioClient.ServiceType.HNAUDIO_SERVICE_HIGHSAMPLERATEPLAY.getServiceType()
                    ) == true
                    if (!serviceSupported) {
                        // 设备不支持该能力：释放基础服务，状态如实上报
                        teardown()
                        return
                    }
                    playClient = try {
                        client.createService(
                            HnAudioClient.ServiceType.HNAUDIO_SERVICE_HIGHSAMPLERATEPLAY
                        ) as? HnAudioPlayClient
                    } catch (_: Throwable) {
                        null
                    }
                    if (playClient == null) {
                        // 未拿到播放客户端：立即清理半连接并按期望态退避重试。
                        connecting = false
                        teardownClients()
                        if (desiredEnabled) scheduleReconnect()
                    }
                }
                ResultCode.AUDIO_PLAY_SERVICE_SUCCESS -> {
                    connecting = false
                    playConnected = true
                    reconnectPending = false
                    applyDesired()
                }
                ResultCode.AUDIO_SERVICE_DISCONNECTED,
                ResultCode.AUDIO_PLAY_SERVICE_DISCONNECTED,
                -> {
                    connecting = false
                    playConnected = false
                    if (desiredEnabled) scheduleReconnect()
                }
                else -> {
                    // 连接失败类错误（LINKFAILED/BIND_ERROR/DIED 等）：
                    // 期望态为开时择机重连，其余保持如实上报
                    connecting = false
                    playConnected = false
                    if (desiredEnabled) scheduleReconnect()
                }
            }
    }

    private fun applyDesired() {
        val pc = playClient ?: return
        if (!playConnected) return
        try {
            pc.enableHighSampleRatePlay(desiredEnabled)
        } catch (_: Throwable) {
        }
    }

    /** 断连后的单次择机重连：3 秒后重建整条连接链（避免立即重试撞上服务重启窗口）。 */
    private fun scheduleReconnect() {
        if (reconnectPending) return
        reconnectPending = true
        val gen = connectGeneration
        mainHandler.postDelayed({
            // 旧代次重试直接丢弃，绝不拆掉期间已建立的新链路。
            if (gen != connectGeneration) return@postDelayed
            reconnectPending = false
            if (desiredEnabled && !playConnected) {
                teardownClients()
                connectIfNeededMain()
            }
        }, 3000L)
    }

    /** 关闭开关：下发 disable 后整体释放两个 client（官方「资源释放」要求）。 */
    private fun teardown() {
        applyDesired()
        teardownClients()
    }

    private fun teardownClients() {
        connectGeneration++
        reconnectPending = false
        try {
            playClient?.destroy()
        } catch (_: Throwable) {
        }
        try {
            baseClient?.destroy()
        } catch (_: Throwable) {
        }
        playClient = null
        baseClient = null
        playConnected = false
        connecting = false
    }
}
