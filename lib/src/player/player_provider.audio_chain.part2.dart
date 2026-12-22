import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/ios_audio_session.dart';
import '../core/json_safe.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../analytics/recommend_events.dart';
import '../library/library_provider.dart';
import '../effects/sound_effect_provider.dart';
import '../core/saf_channel.dart';
import '../remote/remote_library_service.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import 'mv_auto_sync.dart';
import 'usb_exclusive_service.dart';
import 'player_provider.dart';

extension PlayerNotifierAudioChainPart2 on PlayerNotifier {
  Future<bool> tryStartDspPipeline(
    String path, {
    required double startAtSecs,
    required bool isPlaying,
    String? streamCacheUrl,
    Map<String, String>? streamCacheHeaders,
    bool castPlayback = false,
  }) async {
    // 鸿蒙版 ohos_audio 输出层（OHAudio 共享流）已支持 DSP 管线，
    // 启动失败自然走下方冷却与回退逻辑。
    if (DateTime.now().isBefore(dspFailUntil)) {
      AppLog.warn('play', '[dsp] 跳过接管: 失败冷却中(至 $dspFailUntil)');
      return false;
    }
    // 音效引擎总开关：关闭即完全旁通 DSP 管线，播放走系统播放器
    if (!(stateRef.read(settingsProvider).valueOrNull?.dspEngineEnabled ??
        true)) {
      AppLog.info('play', '[dsp] 跳过接管: 音效引擎已关闭（总开关）');
      return false;
    }
    if (dspSkipNextStart) {
      dspSkipNextStart = false;
      AppLog.warn('play', '[dsp] 跳过接管: skipNextStart 标志(管线曾异常退出)');
      return false;
    }
    if (!path.startsWith('http')) {
      LastAudioSource.recordFilePath(path);
    }
    try {
      // DLNA 投放时出声的是渲染端，本机不抢焦点
      if (isPlaying && !castPlayback && !await ensurePipelineAudioFocus()) {
        return false;
      }
      if (PlatformCaps.isIOS) {
        // iOS 管线经 cpal AURemoteIO 输出：先提交源采样率偏好（外接 DAC
        // 尽量贴近源规格），再激活 .playback 会话（后台可播、不受静音键影响）
        await _applyIosPreferredSampleRate(path);
        await prepareIosPipelineAudioSession();
      }
      var sfx = stateRef.read(soundEffectProvider).settings;
      if (castPlayback) {
        // 被投播放按 DLNA 语义强制原速原调，其余音效（EQ/混响等）保持
        sfx = sfx.copyWith(playbackRate: 100.0, pitchShift: 100.0);
      }
      final settings = stateRef.read(settingsProvider).valueOrNull;
      final deviceName = await startUsbExclusivePlayback(
        path: path,
        deviceId: settings?.usbExclusiveDeviceId ?? -1,
        volume: mvAudioOverride ? 0.0 : stateRef.read(volumeProvider),
        startTimeSecs: startAtSecs,
        isPlaying: isPlaying,
        volumeBalanceGain: effectiveBalanceGain(),
        equalizerSettingsJson: jsonEncode(sfx.toEqualizerRustJson()),
        soundEffectSettingsJson: jsonEncode(sfx.toRustJson()),
        bitPerfect: false,
        dsdNativePassthrough: false,
        sharedMode: true,
        streamCacheUrl: streamCacheUrl,
        streamCacheHeaders: streamCacheHeaders == null
            ? null
            : jsonEncode(streamCacheHeaders),
        skipSilenceEnabled: settings?.skipSilenceEnabled ?? false,
        skipSilenceThresholdDb: settings?.skipSilenceThresholdDb ?? -45.0,
        skipSilenceKeepMs: settings?.skipSilenceKeepMs ?? 500,
      );
      state = state.copyWith(
        usbExclusive: false,
        dspActive: true,
        isPlaying: isPlaying,
      );
      startExclusivePolling();
      syncToSystemMediaSession();
      AppLog.info('play', '[dsp] 共享管线接管成功: $deviceName');
      return true;
    } catch (e) {
      state = state.copyWith(dspActive: false);
      dspFailUntil = DateTime.now().add(const Duration(seconds: 60));
      AppLog.warn('play', '[dsp] 启动失败(60s冷却后重试) 回退ExoPlayer: $e');
      return false;
    }
  }

  Future<void> stopExclusive() async {
    _stopExclusivePolling();
    stateRef.read(usbExclusiveServiceProvider).onDeviceLost = null;
    try {
      await stopUsbExclusivePlayback();
    } catch (e) {
      AppLog.warn('player', '停止独占播放失败: $e');
    }
    if (PlatformCaps.isIOS) {
      // 管线停了就让出 iOS 音频会话（notifyOthersOnDeactivation）
      await releaseIosPipelineAudioSession();
    }
    if (isOhos) {
      // ArkTS 侧等时循环 + releaseInterface/closePipe（幂等）
      try {
        await stateRef.read(usbExclusiveServiceProvider).stopDevice();
      } catch (e) {
        AppLog.warn('player', '停止 USB 设备拉取失败: $e');
      }
    }
    // 管线没了，预排的下一首与过渡计数一并作废
    gaplessNextIndex = -1;
    gaplessNextPath = null;
    lastTransitionSeq = 0;
    if (state.usbExclusive ||
        state.dspActive ||
        state.outSampleRate != 0 ||
        state.outChannels != 0 ||
        state.sourceChannels != 0 ||
        state.outBitPerfect) {
      state = state.copyWith(
        usbExclusive: false,
        dspActive: false,
        // 回退到 ExoPlayer 后输出参数不再来自 AAudio，清掉避免显示过期格式
        outSampleRate: 0,
        outChannels: 0,
        sourceChannels: 0,
        outBitPerfect: false,
      );
    }
  }

  void startExclusivePolling() {
    _stopExclusivePolling();
    // 管线启动成功（独占/共享均走这里）：记录归属纪元，供轮询甄别过期事件
    pipelineEpoch = playEpoch;
    exclusiveLastPos = -1;
    // 新会话的管线侧配置是默认值：把交叉时长补上（默认关 → 0）
    final s = stateRef.read(settingsProvider).valueOrNull;
    pushCrossfade(s?.crossfadeEnabled ?? false, s?.crossfadeSeconds ?? 5);
    exclusiveTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _pollExclusive(),
    );
  }

  void _stopExclusivePolling() {
    exclusiveTimer?.cancel();
    exclusiveTimer = null;
  }

  /// 下发曲间交叉淡入淡出时长（未接管时忽略；关闭 = 0）。
  void pushCrossfade(bool enabled, int seconds) {
    if (!state.usbExclusive && !state.dspActive) return;
    try {
      setUsbExclusiveCrossfade(ms: enabled ? (seconds * 1000) : 0);
    } catch (e) {
      AppLog.warn('player', '交叉淡入淡出下发失败: $e');
    }
  }

  /// 下发跳过静音参数到 Rust 管线（未接管时忽略）。
  void pushSkipSilence(bool enabled, double thresholdDb, int keepMs) {
    if (!state.usbExclusive && !state.dspActive) return;
    try {
      setUsbExclusiveSkipSilence(
        enabled: enabled,
        thresholdDb: thresholdDb,
        keepMs: keepMs,
      );
    } catch (e) {
      AppLog.warn('player', '跳过静音下发失败: $e');
    }
  }

  Future<void> _pollExclusive() async {
    if (!state.usbExclusive && !state.dspActive) return;
    // 上一轮回调未跑完（低端机卡顿时会超 250ms）：丢弃本轮而非并发飞行，
    // 避免多轮回调各自处理同一个 active=false 事件造成连跳多首
    if (exclusivePollBusy) return;
    exclusivePollBusy = true;
    try {
      await _pollExclusiveInner();
    } finally {
      exclusivePollBusy = false;
    }
  }

  Future<void> _pollExclusiveInner() async {
    try {
      final pos = await getUsbExclusivePositionSecs();
      // 位置跳变合理性：正常播放 250ms 内 pos 前进 ≤ ~1s。恢复播放瞬间
      // 剩余解码缓冲被一次性放行时 pos 会跳到整曲长度（见 _exclusiveLastPos
      // 注释），此时不能按曲终推进队列。seek 会主动刷新基准值不受影响。
      final prevPos = exclusiveLastPos;
      exclusiveLastPos = pos;
      final plausiblePos = prevPos < 0 || pos - prevPos < 30;
      state = state.copyWith(position: pos);
      syncToSystemMediaSession();
      persistPositionDebounced();
      maybePrecacheNextRemote(pos);
      final infoStr = await getUsbExclusiveDeviceInfo();
      final info = (jsonMap(jsonDecode(infoStr)) ?? const <String, dynamic>{});
      final engineDur = (jsonDouble(info['durationSecs']));
      if (engineDur > 0) {
        state = state.copyWith(duration: engineDur);
      }
      // 输出格式（AAudio 流实际参数）：质量指示要显示「源 → 输出」，
      // 只有拿到真实输出采样率才能判断有没有重采样。
      final outRate = (jsonInt(info['sampleRate']));
      final outCh = (jsonInt(info['channels']));
      final srcCh = (jsonInt(info['sourceChannels']));
      final outBp = info['bitPerfect'] == true;
      if (state.outSampleRate != outRate ||
          state.outChannels != outCh ||
          state.sourceChannels != srcCh ||
          state.outBitPerfect != outBp) {
        state = state.copyWith(
          outSampleRate: outRate,
          outChannels: outCh,
          sourceChannels: srcCh,
          outBitPerfect: outBp,
        );
      }
      // 管线关键事件（seek / 预排就绪 / 无缝拼接 / 交叉时长 / 跳过静音切换）：
      // Rust 侧「取出即清空」，所以只有真发生事件时才非空，不会刷屏。
      // 作用是让这几项在真机上可从日志核对，而不是只能靠耳朵判断。
      final diag = await takeUsbExclusivePipelineDiag();
      if (diag.isNotEmpty) {
        AppLog.info('play', '[dsp-diag] $diag');
      }
      final dur = state.duration;
      // 无缝拼接已发生：Rust 侧已经接上下一首，这里只把队列/UI 推进过去，
      // 绝不能重启管线（重启就又出缝了）。
      final tseq = (jsonInt(info['transitionSeq']));
      if (tseq != lastTransitionSeq) {
        lastTransitionSeq = tseq;
        await _onGaplessTransition();
        return;
      }
      if (info['active'] != true) {
        // 管线已被更新的 _playAt 接管（升档重播/手动切歌会先停旧管线）：
        // 这是旧管线的过期退出事件，静默忽略，让新 _playAt 自己接管生命周期
        if (pipelineEpoch != playEpoch) return;
        final lastErr = (jsonNullableString(info['lastError']))?.trim() ?? '';
        AppLog.warn(
          'play',
          '[dsp] 轮询发现 active=false pos=${pos.toStringAsFixed(1)} lastError=$lastErr',
        );
        if (dur > 0 && pos >= dur - 0.3 && plausiblePos) {
          await _onExclusiveTrackEnd();
        } else {
          // 跳变不合理时用 prevPos（污染前最后正常位置）续播
          await onExclusiveDisconnect(
            startAtSecs: plausiblePos ? null : prevPos,
          );
        }
        return;
      }
      if (dur > 0 && pos >= dur - 0.3 && plausiblePos) {
        // 同上：新 _playAt 接管期间旧管线还活着，此时不能按曲终推进队列
        if (pipelineEpoch != playEpoch) return;
        await _onExclusiveTrackEnd();
        return;
      }
      // 快播完了就把下一首预排给 Rust（本地/直链才预排）
      _maybeQueueGaplessNext();
    } catch (e) {
      AppLog.warn('player', '独占管线轮询失败: $e');
    }
  }

  Future<void> onExclusiveDisconnect({double? startAtSecs}) async {
    final epoch = playEpoch;
    final cur = state.current;
    statsReporter.flush(state);
    AppLog.warn('play', '[dsp] 管线提前退出(active=false) 自动重播回退 cur=${cur?.title}');
    if (cur != null) statsReporter.reportBehavior(cur, 'usb_disconnect', 0);
    await stopExclusive();
    // 停旧管线的间隙来了新的 _playAt（升档重播/手动切歌）：本次回退已过期，
    // 必须让位——否则会与新 _playAt 互杀管线、同一首歌重复解析音源
    if (epoch != playEpoch) return;
    dspSkipNextStart = true;
    if (cur == null) return;
    // 位置跳变不合理（恢复瞬间缓冲整段放行）时轮询已把 state.position 污染
    // 成整曲长度，重播须回到最后正常位置续播，而不是从曲头重来
    final resumePos = (startAtSecs != null && startAtSecs > 0.5)
        ? startAtSecs
        : 0.0;
    await playAt(state.queueIndex, startAtSecs: resumePos);
  }

  Future<void> _onExclusiveTrackEnd() async {
    // 曲终推进与 ExoPlayer 侧 _onTrackEnd 共用同一把闸：任何一侧已在
    // 推进队列时，另一侧的重复事件直接丢弃（多轮回调并发触发会连跳多首）
    if (onTrackEndBusy) return;
    final epoch = playEpoch;
    onTrackEndBusy = true;
    try {
      final ended = state.current;
      if (ended != null) {
        statsReporter.reportBehavior(ended, 'complete', 0);
        final auth = stateRef.read(authProvider.notifier);
        final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
        trackRecommendPlaybackFinish(
          auth.requestAction,
          uid,
          path: ended.path,
          positionSecs: state.position,
          durationSecs: state.duration,
        );
      }
      statsReporter.flush(state);
      await stopExclusive();
      // 停管线期间来了新的 _playAt（升档重播/手动切歌）：曲终事件过期，让位
      if (epoch != playEpoch) return;
      if (state.playMode == 1) {
        await playAt(state.queueIndex);
        return;
      }
      if (await playFromTempQueue()) return;
      final next = pickNextIndex();
      if (next < 0) {
        state = state.copyWith(isPlaying: false, position: 0);
        syncToSystemMediaSession();
        return;
      }
      await playAt(next);
    } finally {
      onTrackEndBusy = false;
    }
  }

  /// 剩余不多时把「下一首」预排给 Rust：播完直接接上，不重启管线。
  ///
  /// 只预排本地文件；在线源需要 Dart 先解析直链并预热流缓存（后续再做），
  /// 这里不下发，让它走普通切歌，不会更差。
  void _maybeQueueGaplessNext() {
    if (!state.usbExclusive && !state.dspActive) return;
    final gapless =
        stateRef.read(settingsProvider).valueOrNull?.gaplessEnabled ?? true;
    if (!gapless) return;
    if (gaplessNextIndex >= 0) return; // 已预排
    // 临时队列待播时不预排：预排锁定的是主队列下一首，会绕过「下一首播放」
    // 意图；曲终走 _playFromTempQueue 普通切歌（本地歌差距可忽略）
    if (tempQueue.isNotEmpty) return;
    final dur = state.duration;
    if (dur <= 0) return;
    if (dur - state.position > 15) return; // 还早，等下一轮轮询再看
    final queue = state.queue;
    if (queue.isEmpty) return;
    final int next;
    if (state.playMode == 1) {
      next = state.queueIndex; // 单曲循环：无缝重来
    } else {
      // 注意：随机模式下这里会消费一次随机队列，所以结果必须缓存下来，
      // 过渡时直接用它，不能再算一次。
      next = pickNextIndex();
    }
    if (next < 0 || next >= queue.length) return;
    final item = queue[next];
    if (item.isOnline || PlayerNotifier.isRemotePath(item.path)) return;
    if (item.path.startsWith('http')) return; // 直链留给后续（需预热流缓存）
    gaplessNextIndex = next;
    gaplessNextPath = item.path;
    try {
      setUsbExclusiveNext(path: item.path);
      AppLog.info('play', '[gapless] 预排下一首 index=$next path=$gaplessNextPath');
    } catch (e) {
      gaplessNextIndex = -1;
      gaplessNextPath = null;
      AppLog.warn('play', '[gapless] 预排下发失败: $e');
    }
  }

  /// Rust 侧已无缝接上下一首：只推进 Dart 状态，不碰管线（一碰就又出缝）。
  Future<void> _onGaplessTransition() async {
    final queue = state.queue;
    final target = gaplessNextIndex;
    gaplessNextIndex = -1;
    gaplessNextPath = null;
    if (target < 0 || target >= queue.length) {
      // 没预排却收到过渡（理论上不会发生）：按曲终兜底，避免状态停在旧曲
      AppLog.warn('play', '[gapless] 过渡回调缺少预排下标，按曲终兜底');
      await _onExclusiveTrackEnd();
      return;
    }
    final ended = state.current;
    if (ended != null) {
      statsReporter.reportBehavior(ended, 'complete', 0);
      final auth = stateRef.read(authProvider.notifier);
      final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
      trackRecommendPlaybackFinish(
        auth.requestAction,
        uid,
        path: ended.path,
        positionSecs: state.position,
        durationSecs: state.duration,
      );
    }
    statsReporter.flush(state);
    final item = queue[target];
    statsReporter.resetCounters();
    AppLog.info('play', '[gapless] 已无缝接上 index=$target title=${item.title}');
    state = state.copyWith(
      queueIndex: target,
      current: item,
      position: 0,
      duration: item.durationMs / 1000.0,
      isPlaying: true,
      error: null,
    );
    statsReporter.reportBehavior(item, 'play', 0);
    statsReporter.recordRecentPlay(item);
    statsReporter.recordHistory(item);
    statsReporter.noteTrackStart();
    final auth = stateRef.read(authProvider.notifier);
    final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    trackRecommendPlaybackStart(
      auth.requestAction,
      uid,
      path: item.path,
      title: item.title,
      artist: item.artist,
    );
    syncToSystemMediaSession();
    unawaited(
      guardFuture(
        Future(() => preloadQueueCovers()),
        tag: 'lib/src/player/player_provider.audio_chain.part2.dart:442',
      ),
    );
  }

  void syncExclusiveEffects(SoundEffectSettings s) {
    if (!state.usbExclusive && !state.dspActive) return;
    sfxSyncTimer?.cancel();
    sfxSyncTimer = Timer(const Duration(milliseconds: 50), () async {
      try {
        await setUsbExclusiveEqualizer(
          settingsJson: jsonEncode(s.toEqualizerRustJson()),
        );
        await setUsbExclusiveSoundEffect(
          settingsJson: jsonEncode(s.toRustJson()),
        );
      } catch (e) {
        AppLog.warn('player', '独占音效同步失败: $e');
      }
    });
  }

  Future<void> applyEffectSpeedPitch(SoundEffectSettings s) async {
    if (state.usbExclusive || state.dspActive) return;
    try {
      final rate = s.playbackRate.clamp(50.0, 200.0) / 100.0;
      await player.setSpeed(rate);
      if (s.preservesPitch) {
        await player.setPitch(1.0);
      } else {
        final pitch = s.pitchShift.clamp(50.0, 200.0) / 100.0;
        await player.setPitch(pitch);
      }
    } catch (e) {
      AppLog.warn('player', '倍速/变调应用失败: $e');
    }
  }

  Future<void> setMvAudioOverride(bool value) async {
    if (mvAudioOverride == value) return;
    mvAudioOverride = value;
    if (!value) mvSongGain = 1.0;
    await player.setVolume(effectiveVolume());
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: stateRef.read(volumeProvider) * mvSongGain,
        );
      } catch (e) {
        AppLog.warn('player', 'MV 音量下发失败: $e');
      }
    }
  }

  Future<void> setMvSongGain(double gain) async {
    mvSongGain = gain.clamp(0.0, 1.0);
    await player.setVolume(effectiveVolume());
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: stateRef.read(volumeProvider) * mvSongGain,
        );
      } catch (e) {
        AppLog.warn('player', 'MV 音量下发失败: $e');
      }
    }
  }

  double effectiveVolume() =>
      (stateRef.read(volumeProvider) *
              effectiveBalanceGain() *
              (mvAudioOverride ? mvSongGain : 1.0) *
              sleepFade)
          .clamp(0.0, 4.0);

  double effectiveBalanceGain() {
    final s = stateRef.read(settingsProvider).valueOrNull;
    return (s?.volumeBalanceEnabled ?? false) ? rgGain : 1.0;
  }

  Future<Duration?> setLocalSource(String path) async {
    // iOS：起播前按源采样率提交 AVAudioSession 偏好（Apple Music 路线，
    // 见 ios_audio_session.dart）；安卓/鸿蒙无此概念，空操作。
    await _applyIosPreferredSampleRate(path);
    var target = path;
    if (target.startsWith('http://') || target.startsWith('https://')) {
      return player.setUrl(target);
    }
    if (path.startsWith('content://')) {
      final tmp = await getTemporaryDirectory();
      target = await SafChannel.ensureLocalPlaybackCopy(
        path,
        p.join(tmp.path, 'saf_playback'),
      );
    }
    if (target.startsWith('content://')) {
      return player.setUrl(target);
    }
    return player.setFilePath(target);
  }
}

extension PlayerNotifierAudioChainPart3 on PlayerNotifier {
  /// iOS 采样率跟随：本地曲目取扫描入库的 sampleRate（曲库按路径线性查，
  /// 万首级毫秒内完成），网盘曲目取直链探测所得 cloudSourceRate。
  /// 网盘探测发生在首包之后，首轮可能拿到 0（跳过），后续起播即生效。
  Future<void> _applyIosPreferredSampleRate(String path) async {
    if (!PlatformCaps.isIOS) return;
    var rate = 0;
    if (state.current?.isOnline ?? false) {
      rate = state.cloudSourceRate;
    } else {
      final songs = stateRef.read(libraryProvider).songs;
      for (final song in songs) {
        if (song.path == path) {
          rate = song.sampleRate;
          break;
        }
      }
    }
    if (rate <= 0) return;
    final out = await setIosPreferredSampleRate(rate);
    if (out > 0 && out != rate) {
      AppLog.info('ios-audio', '系统输出 $out Hz ≠ 源 $rate Hz（系统重采样，属预期）');
    }
  }

  Future<void> updateRgGain(String? path) async {
    final s = stateRef.read(settingsProvider).valueOrNull;
    if (s?.volumeBalanceEnabled != true ||
        path == null ||
        path.isEmpty ||
        path.startsWith('http')) {
      rgGain = 1.0;
      return;
    }
    try {
      rgGain = await loudnessPlaybackGainForFile(
        filePath: path,
        gainOffsetDb: s?.volumeBalanceGainOffsetDb ?? 0,
        preventClipping: s?.volumeBalancePreventClipping ?? true,
      );
    } catch (_) {
      rgGain = 1.0;
    }
  }

  Future<void> onVolumeBalanceSettingChanged() async {
    final item = state.current;
    if (item == null) return;
    if (item.isOnline) {
      rgGain = 1.0;
    } else if (PlayerNotifier.isRemotePath(item.path)) {
      try {
        final plan = await RemoteLibraryService(
          stateRef,
        ).playbackSource(item.path);
        await updateRgGain(plan.isCached ? plan.cachedPath : null);
      } catch (_) {
        rgGain = 1.0;
      }
    } else {
      await updateRgGain(item.path);
    }
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolumeBalanceGain(gain: effectiveBalanceGain());
      } catch (e) {
        AppLog.warn('player', '均衡增益下发失败: $e');
      }
    } else if (!item.isOnline && !state.dspActive) {
      try {
        await player.setVolume(effectiveVolume());
      } catch (e) {
        AppLog.warn('player', '音量设置失败: $e');
      }
    }
  }
}
