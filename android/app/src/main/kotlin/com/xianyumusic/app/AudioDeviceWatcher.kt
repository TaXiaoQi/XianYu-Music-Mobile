package com.xianyumusic.app

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * 输出设备枚举桥：走 Android 标准 AudioManager.getDevices + registerAudioDeviceCallback
 * （API 23+，无需任何蓝牙/存储权限）。
 *
 * · MethodChannel(xianyu/audio_devices)：getDevices 拉取一次性快照；
 * · EventChannel(xianyu/audio_devices_events)：耳机插拔/蓝牙连接切换/USB DAC
 *   接入时推送最新输出设备列表，订阅即推当前状态。
 *
 * 每个设备：id（系统设备 id）、type（AudioDeviceInfo 类型常量）、name（厂商名）、
 * isLeAudio（TYPE_BLE_HEADSET/TYPE_BLE_SPEAKER，API 31+，即 LE Audio/LC3 路由）、
 * isBt（A2DP/Sco）。Dart 侧按优先级推断当前输出路由并显示徽标
 * （LE Audio > 蓝牙 > USB > 有线 > HDMI > 扬声器）。
 *
 * 多引擎：audio_service 启动播放前台服务时会 spawn 背景引擎并重跑完整 main()
 * （AudioServicePlugin.getFlutterEngine），该引擎同样会构建 provider 树并调用
 * 本通道，但不会走 MainActivity.configureFlutterEngine。因此 register 可对
 * 多个引擎的 messenger 各调一次（背景引擎由 AudioServicePlugin 补挂），事件
 * 广播到所有已订阅 sink；AudioDeviceCallback 全局只注册一份。
 */
object AudioDeviceWatcher {
    private const val CHANNEL = "xianyu/audio_devices"
    private const val EVENT_CHANNEL = "xianyu/audio_devices_events"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var callback: AudioDeviceCallback? = null
    private val sinks = mutableListOf<EventChannel.EventSink>()

    // —— 蓝牙 A2DP codec 实时查询（getCodecStatus/BluetoothCodecConfig 为隐藏
    //    API，全反射；BLUETOOTH_CONNECT 缺失或 SecurityException 时静默置空）——
    @Volatile private var codecName: String? = null
    @Volatile private var codecSampleRate: Int? = null
    private var a2dpProxy: BluetoothProfile? = null
    private var a2dpListener: BluetoothProfile.ServiceListener? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        android.util.Log.i(
            "audio-dev",
            "register called messenger=0x" +
                Integer.toHexString(System.identityHashCode(messenger)) +
                " thread=${Thread.currentThread().name}"
        )
        appContext = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDevices" -> {
                    val list = devices()
                    android.util.Log.i("audio-dev", "getDevices -> ${list.size} outputs")
                    result.success(list)
                }
                else -> result.notImplemented()
            }
        }
        android.util.Log.i("audio-dev", "handler registered on channel $CHANNEL")
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(
            StreamHandlerImpl(
                addSink = { s -> sinks.none { it === s } && sinks.add(s) },
                removeSink = { s -> sinks.removeAll { it === s }; sinks.isEmpty() },
                ensureCb = ::ensureCallback,
                emitCb = ::emitCurrent,
                removeCb = ::removeCallback,
            )
        )
    }

    /** 每个引擎的 EventChannel 一个实例，onCancel 时只摘除自己的 sink。 */
    private class StreamHandlerImpl(
        private val addSink: (EventChannel.EventSink) -> Boolean,
        private val removeSink: (EventChannel.EventSink) -> Boolean,
        private val ensureCb: () -> Unit,
        private val emitCb: () -> Unit,
        private val removeCb: () -> Unit,
    ) : EventChannel.StreamHandler {
        var mySink: EventChannel.EventSink? = null

        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            if (events != null) addSink(events)
            mySink = events
            ensureCb()
            emitCb()
            ensureA2dpProxy()
            emitCodec()
        }

        override fun onCancel(arguments: Any?) {
            val wasMine = mySink?.let(removeSink) ?: false
            mySink = null
            if (wasMine) removeCb()
        }
    }

    private fun devices(): List<Map<String, Any>> {
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return emptyList()
        val outs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS) ?: return emptyList()
        return outs.map { d ->
            buildMap<String, Any> {
                put("id", d.id)
                put("type", d.type)
                put("name", d.productName?.toString() ?: "")
                put("isLeAudio", Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    (d.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                        d.type == AudioDeviceInfo.TYPE_BLE_SPEAKER))
                put("isBt", d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    d.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO)
            }
        }
    }

    /** 供 MainActivity 的同名通道旧 handler（listOutputDevices）合并调用。 */
    fun devicesSnapshot(): List<Map<String, Any>> = devices()

    private fun ensureCallback() {
        if (callback != null) return
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
                emitCurrent()
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
                emitCurrent()
            }
        }
        callback = cb
        am.registerAudioDeviceCallback(cb, mainHandler)
    }

    private fun removeCallback() {
        val cb = callback ?: return
        callback = null
        // 最后一个订阅者离开：顺带解绑 A2DP profile 代理，防跨引擎泄漏
        unbindA2dpProxy()
        val am = appContext
            ?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return
        runCatching { am.unregisterAudioDeviceCallback(cb) }
    }

    private fun emitCurrent() {
        if (sinks.isEmpty()) return
        val snapshot = devices()
        mainHandler.post {
            for (s in sinks.toList()) {
                runCatching { s.success(snapshot) }
            }
        }
    }

    // =========================================================================
    // 蓝牙 A2DP codec（隐藏 API 全反射）
    // =========================================================================

    private fun btAdapter(): BluetoothAdapter? = try {
        (appContext?.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    } catch (_: Exception) {
        null
    }

    private fun hasBtPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val ctx = appContext ?: return false
        return ContextCompat.checkSelfPermission(
            ctx, android.Manifest.permission.BLUETOOTH_CONNECT
        ) == PackageManager.PERMISSION_GRANTED
    }

    /** 幂等绑定 A2DP 代理（绑定中或已绑即返回）。无 BLUETOOTH_CONNECT 权限时不绑。 */
    private fun ensureA2dpProxy() {
        if (a2dpProxy != null || a2dpListener != null) return
        if (!hasBtPermission()) return
        val ctx = appContext ?: return
        val adapter = btAdapter() ?: return
        val l = object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                a2dpProxy = proxy
                queryCodec()
            }

            override fun onServiceDisconnected(profile: Int) {
                a2dpProxy = null
                setCodec(null, null)
            }
        }
        a2dpListener = l
        try {
            adapter.getProfileProxy(ctx, l, BluetoothProfile.A2DP)
        } catch (_: Exception) {
            a2dpListener = null
        }
    }

    /** 解绑 A2DP 代理并清空 codec 状态（watcher 释放时调用，防泄漏）。 */
    private fun unbindA2dpProxy() {
        val l = a2dpListener ?: return
        val proxy = a2dpProxy
        a2dpListener = null
        a2dpProxy = null
        setCodec(null, null)
        val adapter = btAdapter()
        if (proxy != null && adapter != null) {
            runCatching { adapter.closeProfileProxy(BluetoothProfile.A2DP, proxy) }
        }
    }

    /** MainActivity 转发的 BLUETOOTH_CONNECT 授权结果。 */
    fun onBtPermissionResult(granted: Boolean) {
        if (granted) {
            if (a2dpProxy != null) queryCodec() else ensureA2dpProxy()
        } else {
            setCodec(null, null)
            emitCodecEvent(
                mapOf<String, Any?>(
                    "codecName" to null,
                    "codecSampleRate" to null,
                    "permissionDenied" to true,
                )
            )
        }
    }

    /** 取当前已连接 A2DP 设备的 codec（反射 getCodecStatus/getCodecConfig）。 */
    private fun queryCodec() {
        val proxy = a2dpProxy ?: return
        if (!hasBtPermission()) return
        val devices = try {
            proxy.connectedDevices
        } catch (_: SecurityException) {
            setCodec(null, null)
            return
        }
        val dev = devices?.firstOrNull()
        if (dev == null) {
            setCodec(null, null)
            return
        }
        val name: String?
        val rate: Int?
        try {
            val status = proxy.javaClass
                .getMethod("getCodecStatus", BluetoothDevice::class.java)
                .invoke(proxy, dev)
            val cfg = status?.javaClass?.getMethod("getCodecConfig")?.invoke(status)
            val type = cfg?.javaClass?.getMethod("getCodecType")?.invoke(cfg) as? Int
            rate = cfg?.javaClass?.getMethod("getSampleRate")?.invoke(cfg) as? Int
            name = codecNameOf(type)
        } catch (_: Throwable) {
            setCodec(null, null)
            return
        }
        setCodec(name, sampleRateOf(rate))
    }

    /** codecType → 显示名（BluetoothCodecConfig.CODEC_TYPE_* 常量值固定）。 */
    private fun codecNameOf(type: Int?): String? {
        if (type == null || type < 0) return null
        return when (type) {
            0 -> "SBC"
            1 -> "AAC"
            2 -> "aptX"
            3 -> "aptX HD"
            4 -> "LDAC"
            5 -> "LHDC"
            6 -> "LHDC V5"
            else -> "蓝牙 codec #$type"
        }
    }

    /** getSampleRate 返回 bit-flag（1=44.1k…32=192k），取最高一档。 */
    private fun sampleRateOf(flags: Int?): Int? {
        if (flags == null || flags <= 0) return null
        return when {
            flags and 32 != 0 -> 192000
            flags and 16 != 0 -> 176400
            flags and 8 != 0 -> 96000
            flags and 4 != 0 -> 88200
            flags and 2 != 0 -> 48000
            flags and 1 != 0 -> 44100
            else -> null
        }
    }

    private fun setCodec(name: String?, rate: Int?) {
        val changed = codecName != name || codecSampleRate != rate
        codecName = name
        codecSampleRate = rate
        if (changed && name != null) {
            android.util.Log.i("audio-dev", "a2dp codec $name ${rate ?: 0}Hz")
        }
        if (changed) emitCodec()
    }

    /** codec 状态经同一事件流以 Map 推送（设备列表事件是 List，Dart 侧按型分流）。 */
    private fun emitCodec() {
        emitCodecEvent(
            mapOf<String, Any?>(
                "codecName" to codecName,
                "codecSampleRate" to codecSampleRate,
            )
        )
    }

    private fun emitCodecEvent(map: Map<String, Any?>) {
        if (sinks.isEmpty()) return
        mainHandler.post {
            for (s in sinks.toList()) {
                runCatching { s.success(map) }
            }
        }
    }
}
