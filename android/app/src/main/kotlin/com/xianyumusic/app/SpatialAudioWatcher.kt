package com.xianyumusic.app

import android.content.Context
import android.media.AudioManager
import android.media.Spatializer
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * 空间音频状态桥：走 Android 标准 Spatializer 接口（API 32+，荣耀耳机空间
 * 音频即经此标准接口开放，任何 Android 12L+ 设备通用，不依赖荣耀私有 SDK）。
 *
 * · MethodChannel(xianyu/spatial_audio)：getState 拉取一次性快照；
 * · EventChannel(xianyu/spatial_audio_events)：订阅 available/enabled 变化
 *   （插拔耳机、用户在系统设置开/关空间音频均会触发），订阅即推当前状态。
 *
 * 三个状态语义不同，UI 侧需分开呈现：
 * · supported = API 32+ 且平台支持空间化（isSpatializerSupported）；
 * · available = 当前输出路由与音效兼容（扬声器上恒 false，耳机才 true）；
 * · enabled   = 用户已在系统设置开启（反映平台「希望」状态，实际生效仍看 available）。
 */
object SpatialAudioWatcher {
    private const val CHANNEL = "xianyu/spatial_audio"
    private const val EVENT_CHANNEL = "xianyu/spatial_audio_events"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var sink: EventChannel.EventSink? = null
    private var listener: Spatializer.OnSpatializerStateChangedListener? = null
    private var headTrackerListener: Any? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        appContext = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getState" -> result.success(state())
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                sink = events
                ensureListener()
                emitCurrent()
            }

            override fun onCancel(arguments: Any?) {
                sink = null
                removeListener()
            }
        })
    }

    private fun state(): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) {
            return mapOf(
                "supported" to false, "available" to false,
                "enabled" to false, "headTracker" to false,
            )
        }
        return spatializerState()
    }

    /** Spatializer 类引用隔离在本方法内，低版本运行时不会走到。 */
    @RequiresApi(Build.VERSION_CODES.S_V2)
    private fun spatializerState(): Map<String, Any> {
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return mapOf(
                "supported" to false, "available" to false,
                "enabled" to false, "headTracker" to false,
            )
        val sp = am.spatializer
        // 平台支持性判定：immersiveAudioLevel 为 NONE 即不支持空间化
        // （trunk-stable SDK 的 AudioManager 无 isSpatializerSupported()，
        // 用此等价判据兼容所有 compileSdk）
        val supported =
            sp.immersiveAudioLevel != Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE
        if (!supported) {
            return mapOf(
                "supported" to false, "available" to false,
                "enabled" to false, "headTracker" to false,
            )
        }
        return mapOf(
            "supported" to true,
            "available" to sp.isAvailable,
            "enabled" to sp.isEnabled,
            "headTracker" to headTrackerActive(sp),
        )
    }

    /** 头部追踪：API 33+ 公开接口 isHeadTrackerAvailable（头追传感器在位且系统
     *  已开启；isHeadTrackerSupported/Enabled 为 SystemApi，公开 SDK jar 无此
     *  方法）。设备无该能力或未开启均为 false，NoSuchMethodError 全兜底。 */
    private fun headTrackerActive(sp: Spatializer): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        return try {
            sp.isHeadTrackerAvailable
        } catch (_: Throwable) {
            false
        }
    }

    private fun ensureListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) return
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return
        if (am.spatializer.immersiveAudioLevel ==
            Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE) return
        if (listener != null) return
        val l = object : Spatializer.OnSpatializerStateChangedListener {
            override fun onSpatializerEnabledChanged(spat: Spatializer, enabled: Boolean) {
                emitCurrent()
            }

            override fun onSpatializerAvailableChanged(spat: Spatializer, available: Boolean) {
                emitCurrent()
            }
        }
        listener = l
        am.spatializer.addOnSpatializerStateChangedListener({ it.run() }, l)
        ensureHeadTrackerListener(am.spatializer)
    }

    /** 头追可用性监听（API 33+）：设备接上/移除头追传感器或系统开关变化即重推。 */
    private fun ensureHeadTrackerListener(sp: Spatializer) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (headTrackerListener != null) return
        try {
            val hl = object : Spatializer.OnHeadTrackerAvailableListener {
                override fun onHeadTrackerAvailableChanged(spat: Spatializer, available: Boolean) {
                    emitCurrent()
                }
            }
            sp.addOnHeadTrackerAvailableListener({ it.run() }, hl)
            headTrackerListener = hl
        } catch (_: Throwable) {
            // 个别 ROM 裁剪了该监听 API：头追状态仅随空间化状态变化时刷新
            headTrackerListener = null
        }
    }

    private fun removeListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) return
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return
        val l = listener
        listener = null
        if (l != null) {
            runCatching { am.spatializer.removeOnSpatializerStateChangedListener(l) }
        }
        val hl = headTrackerListener
        headTrackerListener = null
        if (hl != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            try {
                am.spatializer.removeOnHeadTrackerAvailableListener(
                    hl as Spatializer.OnHeadTrackerAvailableListener
                )
            } catch (_: Throwable) {
            }
        }
    }

    private fun emitCurrent() {
        val s = sink ?: return
        val snapshot = state()
        mainHandler.post {
            runCatching { s.success(snapshot) }
        }
    }
}
