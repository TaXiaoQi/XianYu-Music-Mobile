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
            return mapOf("supported" to false, "available" to false, "enabled" to false)
        }
        return spatializerState()
    }

    /** Spatializer 类引用隔离在本方法内，低版本运行时不会走到。 */
    @RequiresApi(Build.VERSION_CODES.S_V2)
    private fun spatializerState(): Map<String, Any> {
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return mapOf("supported" to false, "available" to false, "enabled" to false)
        val sp = am.spatializer
        // 平台支持性判定：immersiveAudioLevel 为 NONE 即不支持空间化
        // （trunk-stable SDK 的 AudioManager 无 isSpatializerSupported()，
        // 用此等价判据兼容所有 compileSdk）
        val supported =
            sp.immersiveAudioLevel != Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE
        return if (!supported) {
            mapOf("supported" to false, "available" to false, "enabled" to false)
        } else {
            mapOf(
                "supported" to true,
                "available" to sp.isAvailable,
                "enabled" to sp.isEnabled,
            )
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
    }

    private fun removeListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) return
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return
        val l = listener ?: return
        listener = null
        runCatching { am.spatializer.removeOnSpatializerStateChangedListener(l) }
    }

    private fun emitCurrent() {
        val s = sink ?: return
        val snapshot = state()
        mainHandler.post {
            runCatching { s.success(snapshot) }
        }
    }
}
