import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audio_session/audio_session.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/application_logger.dart';
import '../core/settings.dart';
import '../effects/sound_effect_provider.dart';
import '../library/saf_channel.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import 'mv_auto_sync.dart';
import 'usb_exclusive_service.dart';
import 'player_provider.dart';

extension PlayerNotifierAudioChain on PlayerNotifier {
  Future<void> probeAndRebuild(String reason) async {
    if (rebuildingPlayer) return;
    try {
      await const MethodChannel(
        'xianyu/diag',
      ).invokeMethod<Object>('ping').timeout(const Duration(seconds: 2));
      return; // 主线程有响应，不重建
    } on TimeoutException {
      // 主线程无响应 → 楔死，走重建
    } catch (_) {
      return;
    }
    await rebuildPlayer(reason);
  }

  Future<void> rebuildPlayer(String reason) async {
    if (rebuildingPlayer) return;
    rebuildingPlayer = true;
    try {
      final old = player;
      AppLog.warn('play', '[player-rebuild] 重建播放器通道 reason=$reason');
      unawaited(
        guardFuture(
          old
              .dispose()
              .catchError((Object e) {
                AppLog.debug('async', '忽略异步异常: $e');
              })
              .timeout(
                const Duration(seconds: 3),
                onTimeout: () {
                  AppLog.warn('play', '[player-rebuild] 旧实例 dispose 挂起，放弃等待');
                },
              ),
          tag: 'lib/src/player/player_provider.audio_chain.dart:41',
        ),
      );
      player = GatedAudioPlayer(
        () => stateRef.read(playerRuntimeProvider).beforePlayGate,
      );
      subscribePlayerStreams();
      try {
        await player
            .setVolume(effectiveVolume())
            .timeout(const Duration(seconds: 2));
      } catch (e) {
        AppLog.warn('player', '重建后音量设置失败: $e');
      }
    } finally {
      rebuildingPlayer = false;
    }
  }

  /// 音效引擎总开关切换：关 → 停管线保进度回退系统播放器；开 → 重新接管。
  Future<void> onDspEngineSettingChanged(bool enabled) async {
    final item = state.current;
    if (item == null) return;
    final pos = state.position;
    final playing = state.isPlaying;
    var target = item.path;
    if (SafChannel.isSafPath(target)) {
      final tmp = await getTemporaryDirectory();
      target = await SafChannel.ensureLocalPlaybackCopy(
        target,
        p.join(tmp.path, 'saf_playback'),
      );
    }
    if (enabled) {
      // 开：管线/独占在播无需动作；在线/远端曲目不即时接管（下一首生效），
      // 本地曲目则立即从 ExoPlayer 换到管线（保进度）
      if (state.usbExclusive || state.dspActive) return;
      if (item.isOnline || PlayerNotifier.isRemotePath(item.path)) {
        AppLog.info('play', '[dsp] 音效引擎已开启，当前在线曲目下一首生效');
        return;
      }
      final ok = await tryStartDspPipeline(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
      if (ok) {
        try {
          await player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        state = state.copyWith(isPlaying: playing);
        syncToSystemMediaSession();
      }
      return;
    }
    // 关：管线/独占在播才需要回退；ExoPlayer 在播无需动作。
    // 在线/远端曲目不走本地文件回退（lx://、cloud:// 等交给下一首生效），
    // 否则 _setLocalSource 会拿非本地路径报错，把当前播放静默打断
    if (!state.usbExclusive && !state.dspActive) return;
    if (item.isOnline || PlayerNotifier.isRemotePath(item.path)) {
      AppLog.info('play', '[dsp] 音效引擎已关闭，当前在线曲目下一首生效');
      return;
    }
    await stopExclusive();
    try {
      await updateRgGain(target);
      await setLocalSource(target);
      await player.setVolume(effectiveVolume());
      await player.seek(Duration(milliseconds: (pos * 1000).round()));
      if (playing) {
        await player.play();
      } else {
        pauseOrigin = 'dspEngineDisabled';
        await player.pause();
      }
      state = state.copyWith(isPlaying: playing);
      syncToSystemMediaSession();
    } catch (e) {
      AppLog.warn('player', '关闭音效引擎后恢复普通播放失败: $e');
      state = state.copyWith(isPlaying: false);
      syncToSystemMediaSession();
    }
  }

  Future<void> onExclusiveSettingChanged(bool enabled) async {
    final item = state.current;
    if (item == null ||
        item.isOnline ||
        PlayerNotifier.isRemotePath(item.path)) {
      return;
    }
    final pos = state.position;
    final playing = state.isPlaying;
    var target = item.path;
    if (SafChannel.isSafPath(target)) {
      final tmp = await getTemporaryDirectory();
      target = await SafChannel.ensureLocalPlaybackCopy(
        target,
        p.join(tmp.path, 'saf_playback'),
      );
    }
    if (enabled) {
      if (state.usbExclusive) return;
      final ok = await tryStartExclusive(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
      if (ok) {
        try {
          await player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        state = state.copyWith(isPlaying: playing);
        syncToSystemMediaSession();
      }
    } else {
      if (!state.usbExclusive) return;
      await stopExclusive();
      final ok = await tryStartDspPipeline(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
      if (ok) {
        try {
          await player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        state = state.copyWith(isPlaying: playing);
        syncToSystemMediaSession();
        return;
      }
      try {
        await updateRgGain(target);
        await setLocalSource(target);
        await player.setVolume(effectiveVolume());
        await player.seek(Duration(milliseconds: (pos * 1000).round()));
        if (playing) {
          await player.play();
        } else {
          // 不经 toggle，自行标注来源，否则日志只显示 origin=unknown
          pauseOrigin = 'outputDeviceChanged';
          await player.pause();
        }
        state = state.copyWith(isPlaying: playing);
        syncToSystemMediaSession();
      } catch (e) {
        AppLog.warn('exclusive', '关闭 USB 独占后恢复普通播放失败: $e');
        state = state.copyWith(isPlaying: false);
        syncToSystemMediaSession();
      }
    }
  }

  Future<void> onOutputDeviceChanged() async {
    if (!state.usbExclusive && !state.dspActive) return;
    final item = state.current;
    if (item == null ||
        item.isOnline ||
        PlayerNotifier.isRemotePath(item.path)) {
      return;
    }
    final pos = state.position;
    final playing = state.isPlaying;
    var target = item.path;
    if (SafChannel.isSafPath(target)) {
      final tmp = await getTemporaryDirectory();
      target = await SafChannel.ensureLocalPlaybackCopy(
        target,
        p.join(tmp.path, 'saf_playback'),
      );
    }
    final wantExclusive =
        stateRef.read(settingsProvider).valueOrNull?.usbExclusiveOutput ??
        false;
    await stopExclusive();
    var ok = false;
    if (wantExclusive) {
      ok = await tryStartExclusive(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
    } else {
      ok = await tryStartDspPipeline(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
    }
    if (ok) {
      try {
        await player.stop();
      } catch (e) {
        AppLog.warn('player', '播放器停止失败: $e');
      }
      state = state.copyWith(isPlaying: playing);
      syncToSystemMediaSession();
      return;
    }
    try {
      await updateRgGain(target);
      await setLocalSource(target);
      await player.setVolume(effectiveVolume());
      await player.seek(Duration(milliseconds: (pos * 1000).round()));
      if (playing) {
        await player.play();
      } else {
        // 不经 toggle，自行标注来源，否则日志只显示 origin=unknown
        pauseOrigin = 'outputDeviceChangedShared';
        await player.pause();
      }
      state = state.copyWith(isPlaying: playing);
      syncToSystemMediaSession();
    } catch (e) {
      AppLog.warn('player', '关闭独占后恢复播放失败: $e');
    }
  }

  /// 「同时播放」开关变更：
  /// · 重配音频会话（iOS mixWithOthers）；
  /// · 重建播放器让 handleAudioSessionActivation 的新值生效——仅在非播放态
  ///   重建（播放中下次起播经 _playAt 的模式比对自动补建）；
  /// · 已加载源但暂停中：挂 pending 让下次播放经 _playAt 带进度全量重载，
  ///   否则重建后裸 play() 无源可放；
  /// · 开启时主动 abandon 焦点：旧播放器虽 dispose，但 audio_session 原生
  ///   缓存的焦点申请仍在，不释放的话其他应用请求焦点时仍会把我们当
  ///   焦点持有者通知（触发打断暂停），与共存目标相悖。
  Future<void> onSimultaneousPlaybackChanged(bool enabled) async {
    if (simultaneousPlaybackActive == enabled) return;
    simultaneousPlaybackActive = enabled;
    await configureAudioSession(enabled);
    if (enabled && Platform.operatingSystem == 'android') {
      // 开启即释放残留焦点（播放中也释放）：旧播放器实例（构建期固定
      // handleAudioSessionActivation=true）play() 申请的焦点若不释放，
      // 其他应用抢焦点仍会触发打断暂停，共存目标落空。iOS 无焦点概念，
      // 共存经 mixWithOthers 实现，setActive(false) 反而会掐断播放。
      try {
        final session = await AudioSession.instance;
        await session.setActive(false);
      } catch (e) {
        AppLog.warn('audio_session', 'abandon focus failed: $e');
      }
    }
    if (state.isPlaying) return;
    final cur = state.current;
    if (cur != null && state.queueIndex >= 0) {
      if (cur.isOnline) {
        restoredOnlinePending = state.position;
      } else {
        restoredLocalPending = state.position;
      }
    }
    await rebuildPlayer('simultaneous-playback-toggle');
  }

  /// Rust 管线（独占/DSP）接管后系统播放器完全退出，Android 上音频焦点必须
  /// 由应用层主动申请——interruptionEventStream 的前提是本应用持有焦点，
  /// 未持焦点的管线播放对来电/其他应用抢焦点完全免疫（打断暂停形同虚设的根因）。
  /// 鸿蒙版：audio_session 插件无 ohos 实现（必然抛异常），且 OHAudio 渲染流
  /// 由系统音频焦点自动托管（被抢焦点时系统直接暂停渲染流），直接放行。
  /// 焦点被拒（如正在通话）时不接管，回落系统播放器路径由其 play() 内部申请。
  /// 「同时播放」开启时主动释放焦点而非仅跳过申请：共存前 ExoPlayer 播放
  /// 申请的焦点可能仍被本应用持有（播放中切开关不重建播放器、管线接管也
  /// 不会释放），不释放的话其他应用一抢焦点系统就投递打断事件，把本应用
  /// 暂停——「同时播放失效」的根因。iOS 会话由管线专用会话托管不动。
  Future<bool> ensurePipelineAudioFocus() async {
    if (isOhos) {
      AppLog.info('audio_session', '鸿蒙版 OHAudio 由系统焦点托管，跳过 audio_session 申请');
      return true;
    }
    if (simultaneousPlaybackActive) {
      if (Platform.operatingSystem == 'android') {
        try {
          final session = await AudioSession.instance;
          await session.setActive(false);
        } catch (e) {
          AppLog.warn('audio_session', '共存模式释放残留焦点失败: $e');
        }
      }
      return true;
    }
    try {
      final session = await AudioSession.instance;
      return await session.setActive(true);
    } catch (e) {
      AppLog.warn('audio_session', '管线音频焦点申请失败: $e');
      return false;
    }
  }

  /// 鸿蒙平台标记（ohos triple 上 Platform.operatingSystem 返回 'ohos'）。
  bool get isOhos => Platform.operatingSystem == 'ohos';

  Future<bool> tryStartExclusive(
    String path, {
    required double startAtSecs,
    required bool isPlaying,
  }) async {
    if (!path.startsWith('http')) {
      LastAudioSource.recordFilePath(path);
    }
    try {
      if (isPlaying && !await ensurePipelineAudioFocus()) return false;
      final sfx = stateRef.read(soundEffectProvider).settings;
      final settings = stateRef.read(settingsProvider).valueOrNull;
      final bitPerfect = settings?.bitPerfectOutput ?? false;
      final dsd = settings?.dsdNativePassthrough ?? false;
      if (isOhos) {
        // 鸿蒙 USB 独占（椒盐式）：Rust 管线（解码→DSP→环形缓冲）先起，
        // 等格式就绪后由 ArkTS usbManager claim UAC 接口拉取直写 DAC。
        // 任一步失败都停掉管线并回落普通播放。
        try {
          await startUsbExclusivePlayback(
            path: path,
            deviceId: -1,
            volume: mvAudioOverride ? 0.0 : stateRef.read(volumeProvider),
            startTimeSecs: startAtSecs,
            isPlaying: isPlaying,
            volumeBalanceGain: bitPerfect ? 1.0 : effectiveBalanceGain(),
            equalizerSettingsJson: bitPerfect
                ? ''
                : jsonEncode(sfx.toEqualizerRustJson()),
            soundEffectSettingsJson: bitPerfect
                ? ''
                : jsonEncode(sfx.toRustJson()),
            bitPerfect: bitPerfect,
            dsdNativePassthrough: dsd,
            sharedMode: false,
            // 跳过静音：独占直出时也走解码器外层包装，直出照样能剪静音
            skipSilenceEnabled: settings?.skipSilenceEnabled ?? false,
            skipSilenceThresholdDb: settings?.skipSilenceThresholdDb ?? -45.0,
            skipSilenceKeepMs: settings?.skipSilenceKeepMs ?? 500,
          );
          final fmt = await stateRef
              .read(usbExclusiveServiceProvider)
              .waitFormat(const Duration(seconds: 3));
          if (fmt == null) {
            throw Exception('USB 输出格式未就绪（无 DAC / 解码失败）');
          }
          final deviceName = await stateRef
              .read(usbExclusiveServiceProvider)
              .startDevice(
                sampleRate: fmt.sampleRate,
                channels: fmt.channels,
                bytesPerSample: fmt.bytesPerSample,
              );
          stateRef.read(usbExclusiveServiceProvider).onDeviceLost = (reason) {
            AppLog.warn('usb-dac', 'USB 设备丢失，走回退链: $reason');
            unawaited(
              guardFuture(
                onExclusiveDisconnect(),
                tag: 'lib/src/player/player_provider.audio_chain.dart:408',
              ),
            );
          };
          AppLog.info(
            'usb-dac',
            'USB 独占启动成功: 设备=$deviceName '
                '${fmt.sampleRate}Hz/${fmt.channels}ch/${fmt.bytesPerSample * 8}bit'
                '${bitPerfect ? ' (bit-perfect)' : ''}',
          );
        } catch (e) {
          try {
            await stateRef.read(usbExclusiveServiceProvider).stopDevice();
          } catch (e) {
            AppLog.debug('app', 'player_provider.audio_chain 忽略异常: $e');
          }
          try {
            await stopUsbExclusivePlayback();
          } catch (e) {
            AppLog.debug('app', 'player_provider.audio_chain 忽略异常: $e');
          }
          rethrow;
        }
        state = state.copyWith(usbExclusive: true, isPlaying: isPlaying);
        startExclusivePolling();
        syncToSystemMediaSession();
        return true;
      }
      await startUsbExclusivePlayback(
        path: path,
        deviceId: settings?.usbExclusiveDeviceId ?? -1,
        volume: mvAudioOverride ? 0.0 : stateRef.read(volumeProvider),
        startTimeSecs: startAtSecs,
        isPlaying: isPlaying,
        volumeBalanceGain: bitPerfect ? 1.0 : effectiveBalanceGain(),
        equalizerSettingsJson: bitPerfect
            ? ''
            : jsonEncode(sfx.toEqualizerRustJson()),
        soundEffectSettingsJson: bitPerfect ? '' : jsonEncode(sfx.toRustJson()),
        bitPerfect: bitPerfect,
        dsdNativePassthrough: dsd,
        sharedMode: false,
        // 跳过静音：独占直出时也走解码器外层包装，直出照样能剪静音
        skipSilenceEnabled: settings?.skipSilenceEnabled ?? false,
        skipSilenceThresholdDb: settings?.skipSilenceThresholdDb ?? -45.0,
        skipSilenceKeepMs: settings?.skipSilenceKeepMs ?? 500,
      );
      state = state.copyWith(usbExclusive: true, isPlaying: isPlaying);
      startExclusivePolling();
      syncToSystemMediaSession();
      return true;
    } catch (e) {
      state = state.copyWith(usbExclusive: false);
      AppLog.warn('exclusive', 'USB 独占输出启动失败，回退普通播放: $e');
      return false;
    }
  }
}
