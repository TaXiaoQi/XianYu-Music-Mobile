part of 'player_provider.dart';

extension PlayerNotifierAudioChain on PlayerNotifier {
  Future<void> _probeAndRebuild(String reason) async {
    if (_rebuildingPlayer) return;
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
    await _rebuildPlayer(reason);
  }

  Future<void> _rebuildPlayer(String reason) async {
    if (_rebuildingPlayer) return;
    _rebuildingPlayer = true;
    try {
      final old = _player;
      AppLog.warn('play', '[player-rebuild] 重建播放器通道 reason=$reason');
      unawaited(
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
      );
      _player = _GatedAudioPlayer();
      _subscribePlayerStreams();
      try {
        await _player
            .setVolume(_effectiveVolume())
            .timeout(const Duration(seconds: 2));
      } catch (e) {
        AppLog.warn('player', '重建后音量设置失败: $e');
      }
    } finally {
      _rebuildingPlayer = false;
    }
  }

  /// 音效引擎总开关切换：关 → 停管线保进度回退系统播放器；开 → 重新接管。
  Future<void> _onDspEngineSettingChanged(bool enabled) async {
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
      if (item.isOnline || PlayerNotifier._isRemotePath(item.path)) {
        AppLog.info('play', '[dsp] 音效引擎已开启，当前在线曲目下一首生效');
        return;
      }
      final ok = await _tryStartDspPipeline(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
      if (ok) {
        try {
          await _player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        state = state.copyWith(isPlaying: playing);
        _syncToSystemMediaSession();
      }
      return;
    }
    // 关：管线/独占在播才需要回退；ExoPlayer 在播无需动作。
    // 在线/远端曲目不走本地文件回退（lx://、cloud:// 等交给下一首生效），
    // 否则 _setLocalSource 会拿非本地路径报错，把当前播放静默打断
    if (!state.usbExclusive && !state.dspActive) return;
    if (item.isOnline || PlayerNotifier._isRemotePath(item.path)) {
      AppLog.info('play', '[dsp] 音效引擎已关闭，当前在线曲目下一首生效');
      return;
    }
    await _stopExclusive();
    try {
      await _updateRgGain(target);
      await _setLocalSource(target);
      await _player.setVolume(_effectiveVolume());
      await _player.seek(Duration(milliseconds: (pos * 1000).round()));
      if (playing) {
        await _player.play();
      } else {
        _pauseOrigin = 'dspEngineDisabled';
        await _player.pause();
      }
      state = state.copyWith(isPlaying: playing);
      _syncToSystemMediaSession();
    } catch (e) {
      AppLog.warn('player', '关闭音效引擎后恢复普通播放失败: $e');
      state = state.copyWith(isPlaying: false);
      _syncToSystemMediaSession();
    }
  }

  Future<void> _onExclusiveSettingChanged(bool enabled) async {
    final item = state.current;
    if (item == null ||
        item.isOnline ||
        PlayerNotifier._isRemotePath(item.path)) {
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
      final ok = await _tryStartExclusive(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
      if (ok) {
        try {
          await _player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        state = state.copyWith(isPlaying: playing);
        _syncToSystemMediaSession();
      }
    } else {
      if (!state.usbExclusive) return;
      await _stopExclusive();
      final ok = await _tryStartDspPipeline(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
      if (ok) {
        try {
          await _player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        state = state.copyWith(isPlaying: playing);
        _syncToSystemMediaSession();
        return;
      }
      try {
        await _updateRgGain(target);
        await _setLocalSource(target);
        await _player.setVolume(_effectiveVolume());
        await _player.seek(Duration(milliseconds: (pos * 1000).round()));
        if (playing) {
          await _player.play();
        } else {
          // 不经 toggle，自行标注来源，否则日志只显示 origin=unknown
          _pauseOrigin = 'outputDeviceChanged';
          await _player.pause();
        }
        state = state.copyWith(isPlaying: playing);
        _syncToSystemMediaSession();
      } catch (e) {
        AppLog.warn('exclusive', '关闭 USB 独占后恢复普通播放失败: $e');
        state = state.copyWith(isPlaying: false);
        _syncToSystemMediaSession();
      }
    }
  }

  Future<void> _onOutputDeviceChanged() async {
    if (!state.usbExclusive && !state.dspActive) return;
    final item = state.current;
    if (item == null ||
        item.isOnline ||
        PlayerNotifier._isRemotePath(item.path)) {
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
        _ref.read(settingsProvider).valueOrNull?.usbExclusiveOutput ?? false;
    await _stopExclusive();
    var ok = false;
    if (wantExclusive) {
      ok = await _tryStartExclusive(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
    } else {
      ok = await _tryStartDspPipeline(
        target,
        startAtSecs: pos,
        isPlaying: playing,
      );
    }
    if (ok) {
      try {
        await _player.stop();
      } catch (e) {
        AppLog.warn('player', '播放器停止失败: $e');
      }
      state = state.copyWith(isPlaying: playing);
      _syncToSystemMediaSession();
      return;
    }
    try {
      await _updateRgGain(target);
      await _setLocalSource(target);
      await _player.setVolume(_effectiveVolume());
      await _player.seek(Duration(milliseconds: (pos * 1000).round()));
      if (playing) {
        await _player.play();
      } else {
        // 不经 toggle，自行标注来源，否则日志只显示 origin=unknown
        _pauseOrigin = 'outputDeviceChangedShared';
        await _player.pause();
      }
      state = state.copyWith(isPlaying: playing);
      _syncToSystemMediaSession();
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
  Future<void> _onSimultaneousPlaybackChanged(bool enabled) async {
    if (simultaneousPlaybackActive == enabled) return;
    simultaneousPlaybackActive = enabled;
    await _configureAudioSession(enabled);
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
        _restoredOnlinePending = state.position;
      } else {
        _restoredLocalPending = state.position;
      }
    }
    await _rebuildPlayer('simultaneous-playback-toggle');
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
  Future<bool> _ensurePipelineAudioFocus() async {
    if (_isOhos) {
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
  bool get _isOhos => Platform.operatingSystem == 'ohos';

  Future<bool> _tryStartExclusive(
    String path, {
    required double startAtSecs,
    required bool isPlaying,
  }) async {
    if (!path.startsWith('http')) {
      LastAudioSource.recordFilePath(path);
    }
    try {
      if (isPlaying && !await _ensurePipelineAudioFocus()) return false;
      final sfx = _ref.read(soundEffectProvider).settings;
      final settings = _ref.read(settingsProvider).valueOrNull;
      final bitPerfect = settings?.bitPerfectOutput ?? false;
      final dsd = settings?.dsdNativePassthrough ?? false;
      if (_isOhos) {
        // 鸿蒙 USB 独占（椒盐式）：Rust 管线（解码→DSP→环形缓冲）先起，
        // 等格式就绪后由 ArkTS usbManager claim UAC 接口拉取直写 DAC。
        // 任一步失败都停掉管线并回落普通播放。
        try {
          await startUsbExclusivePlayback(
            path: path,
            deviceId: -1,
            volume: _mvAudioOverride ? 0.0 : _ref.read(volumeProvider),
            startTimeSecs: startAtSecs,
            isPlaying: isPlaying,
            volumeBalanceGain: bitPerfect ? 1.0 : _effectiveBalanceGain(),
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
          final fmt = await _ref
              .read(usbExclusiveServiceProvider)
              .waitFormat(const Duration(seconds: 3));
          if (fmt == null) {
            throw Exception('USB 输出格式未就绪（无 DAC / 解码失败）');
          }
          final deviceName = await _ref
              .read(usbExclusiveServiceProvider)
              .startDevice(
                sampleRate: fmt.sampleRate,
                channels: fmt.channels,
                bytesPerSample: fmt.bytesPerSample,
              );
          _ref.read(usbExclusiveServiceProvider).onDeviceLost = (reason) {
            AppLog.warn('usb-dac', 'USB 设备丢失，走回退链: $reason');
            unawaited(_onExclusiveDisconnect());
          };
          AppLog.info(
            'usb-dac',
            'USB 独占启动成功: 设备=$deviceName '
                '${fmt.sampleRate}Hz/${fmt.channels}ch/${fmt.bytesPerSample * 8}bit'
                '${bitPerfect ? ' (bit-perfect)' : ''}',
          );
        } catch (e) {
          try {
            await _ref.read(usbExclusiveServiceProvider).stopDevice();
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
        _startExclusivePolling();
        _syncToSystemMediaSession();
        return true;
      }
      await startUsbExclusivePlayback(
        path: path,
        deviceId: settings?.usbExclusiveDeviceId ?? -1,
        volume: _mvAudioOverride ? 0.0 : _ref.read(volumeProvider),
        startTimeSecs: startAtSecs,
        isPlaying: isPlaying,
        volumeBalanceGain: bitPerfect ? 1.0 : _effectiveBalanceGain(),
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
      _startExclusivePolling();
      _syncToSystemMediaSession();
      return true;
    } catch (e) {
      state = state.copyWith(usbExclusive: false);
      AppLog.warn('exclusive', 'USB 独占输出启动失败，回退普通播放: $e');
      return false;
    }
  }

  Future<bool> _tryStartDspPipeline(
    String path, {
    required double startAtSecs,
    required bool isPlaying,
    String? streamCacheUrl,
    Map<String, String>? streamCacheHeaders,
    bool castPlayback = false,
  }) async {
    // 鸿蒙版 ohos_audio 输出层（OHAudio 共享流）已支持 DSP 管线，
    // 启动失败自然走下方冷却与回退逻辑。
    if (DateTime.now().isBefore(_dspFailUntil)) {
      AppLog.warn('play', '[dsp] 跳过接管: 失败冷却中(至 $_dspFailUntil)');
      return false;
    }
    // 音效引擎总开关：关闭即完全旁通 DSP 管线，播放走系统播放器
    if (!(_ref.read(settingsProvider).valueOrNull?.dspEngineEnabled ?? true)) {
      AppLog.info('play', '[dsp] 跳过接管: 音效引擎已关闭（总开关）');
      return false;
    }
    if (_dspSkipNextStart) {
      _dspSkipNextStart = false;
      AppLog.warn('play', '[dsp] 跳过接管: skipNextStart 标志(管线曾异常退出)');
      return false;
    }
    if (!path.startsWith('http')) {
      LastAudioSource.recordFilePath(path);
    }
    try {
      // DLNA 投放时出声的是渲染端，本机不抢焦点
      if (isPlaying && !castPlayback && !await _ensurePipelineAudioFocus()) {
        return false;
      }
      if (PlatformCaps.isIOS) {
        // iOS 管线经 cpal AURemoteIO 输出：先提交源采样率偏好（外接 DAC
        // 尽量贴近源规格），再激活 .playback 会话（后台可播、不受静音键影响）
        await _applyIosPreferredSampleRate(path);
        await prepareIosPipelineAudioSession();
      }
      var sfx = _ref.read(soundEffectProvider).settings;
      if (castPlayback) {
        // 被投播放按 DLNA 语义强制原速原调，其余音效（EQ/混响等）保持
        sfx = sfx.copyWith(playbackRate: 100.0, pitchShift: 100.0);
      }
      final settings = _ref.read(settingsProvider).valueOrNull;
      final deviceName = await startUsbExclusivePlayback(
        path: path,
        deviceId: settings?.usbExclusiveDeviceId ?? -1,
        volume: _mvAudioOverride ? 0.0 : _ref.read(volumeProvider),
        startTimeSecs: startAtSecs,
        isPlaying: isPlaying,
        volumeBalanceGain: _effectiveBalanceGain(),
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
      _startExclusivePolling();
      _syncToSystemMediaSession();
      AppLog.info('play', '[dsp] 共享管线接管成功: $deviceName');
      return true;
    } catch (e) {
      state = state.copyWith(dspActive: false);
      _dspFailUntil = DateTime.now().add(const Duration(seconds: 60));
      AppLog.warn('play', '[dsp] 启动失败(60s冷却后重试) 回退ExoPlayer: $e');
      return false;
    }
  }

  Future<void> _stopExclusive() async {
    _stopExclusivePolling();
    _ref.read(usbExclusiveServiceProvider).onDeviceLost = null;
    try {
      await stopUsbExclusivePlayback();
    } catch (e) {
      AppLog.warn('player', '停止独占播放失败: $e');
    }
    if (PlatformCaps.isIOS) {
      // 管线停了就让出 iOS 音频会话（notifyOthersOnDeactivation）
      await releaseIosPipelineAudioSession();
    }
    if (_isOhos) {
      // ArkTS 侧等时循环 + releaseInterface/closePipe（幂等）
      try {
        await _ref.read(usbExclusiveServiceProvider).stopDevice();
      } catch (e) {
        AppLog.warn('player', '停止 USB 设备拉取失败: $e');
      }
    }
    // 管线没了，预排的下一首与过渡计数一并作废
    _gaplessNextIndex = -1;
    _gaplessNextPath = null;
    _lastTransitionSeq = 0;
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

  void _startExclusivePolling() {
    _stopExclusivePolling();
    // 管线启动成功（独占/共享均走这里）：记录归属纪元，供轮询甄别过期事件
    _pipelineEpoch = _playEpoch;
    _exclusiveLastPos = -1;
    // 新会话的管线侧配置是默认值：把交叉时长补上（默认关 → 0）
    final s = _ref.read(settingsProvider).valueOrNull;
    _pushCrossfade(s?.crossfadeEnabled ?? false, s?.crossfadeSeconds ?? 5);
    _exclusiveTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _pollExclusive(),
    );
  }

  void _stopExclusivePolling() {
    _exclusiveTimer?.cancel();
    _exclusiveTimer = null;
  }

  /// 下发曲间交叉淡入淡出时长（未接管时忽略；关闭 = 0）。
  void _pushCrossfade(bool enabled, int seconds) {
    if (!state.usbExclusive && !state.dspActive) return;
    try {
      setUsbExclusiveCrossfade(ms: enabled ? (seconds * 1000) : 0);
    } catch (e) {
      AppLog.warn('player', '交叉淡入淡出下发失败: $e');
    }
  }

  /// 下发跳过静音参数到 Rust 管线（未接管时忽略）。
  void _pushSkipSilence(bool enabled, double thresholdDb, int keepMs) {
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
    if (_exclusivePollBusy) return;
    _exclusivePollBusy = true;
    try {
      await _pollExclusiveInner();
    } finally {
      _exclusivePollBusy = false;
    }
  }

  Future<void> _pollExclusiveInner() async {
    try {
      final pos = await getUsbExclusivePositionSecs();
      // 位置跳变合理性：正常播放 250ms 内 pos 前进 ≤ ~1s。恢复播放瞬间
      // 剩余解码缓冲被一次性放行时 pos 会跳到整曲长度（见 _exclusiveLastPos
      // 注释），此时不能按曲终推进队列。seek 会主动刷新基准值不受影响。
      final prevPos = _exclusiveLastPos;
      _exclusiveLastPos = pos;
      final plausiblePos = prevPos < 0 || pos - prevPos < 30;
      state = state.copyWith(position: pos);
      _syncToSystemMediaSession();
      _persistPositionDebounced();
      _maybePrecacheNextRemote(pos);
      final infoStr = await getUsbExclusiveDeviceInfo();
      final info = jsonDecode(infoStr) as Map<String, dynamic>;
      final engineDur = (info['durationSecs'] as num?)?.toDouble() ?? 0.0;
      if (engineDur > 0) {
        state = state.copyWith(duration: engineDur);
      }
      // 输出格式（AAudio 流实际参数）：质量指示要显示「源 → 输出」，
      // 只有拿到真实输出采样率才能判断有没有重采样。
      final outRate = (info['sampleRate'] as num?)?.toInt() ?? 0;
      final outCh = (info['channels'] as num?)?.toInt() ?? 0;
      final srcCh = (info['sourceChannels'] as num?)?.toInt() ?? 0;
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
      final tseq = (info['transitionSeq'] as num?)?.toInt() ?? 0;
      if (tseq != _lastTransitionSeq) {
        _lastTransitionSeq = tseq;
        await _onGaplessTransition();
        return;
      }
      if (info['active'] != true) {
        // 管线已被更新的 _playAt 接管（升档重播/手动切歌会先停旧管线）：
        // 这是旧管线的过期退出事件，静默忽略，让新 _playAt 自己接管生命周期
        if (_pipelineEpoch != _playEpoch) return;
        final lastErr = (info['lastError'] as String?)?.trim() ?? '';
        AppLog.warn(
          'play',
          '[dsp] 轮询发现 active=false pos=${pos.toStringAsFixed(1)} lastError=$lastErr',
        );
        if (dur > 0 && pos >= dur - 0.3 && plausiblePos) {
          await _onExclusiveTrackEnd();
        } else {
          // 跳变不合理时用 prevPos（污染前最后正常位置）续播
          await _onExclusiveDisconnect(
            startAtSecs: plausiblePos ? null : prevPos,
          );
        }
        return;
      }
      if (dur > 0 && pos >= dur - 0.3 && plausiblePos) {
        // 同上：新 _playAt 接管期间旧管线还活着，此时不能按曲终推进队列
        if (_pipelineEpoch != _playEpoch) return;
        await _onExclusiveTrackEnd();
        return;
      }
      // 快播完了就把下一首预排给 Rust（本地/直链才预排）
      _maybeQueueGaplessNext();
    } catch (e) {
      AppLog.warn('player', '独占管线轮询失败: $e');
    }
  }

  Future<void> _onExclusiveDisconnect({double? startAtSecs}) async {
    final epoch = _playEpoch;
    final cur = state.current;
    statsReporter.flush(state);
    AppLog.warn('play', '[dsp] 管线提前退出(active=false) 自动重播回退 cur=${cur?.title}');
    if (cur != null) statsReporter.reportBehavior(cur, 'usb_disconnect', 0);
    await _stopExclusive();
    // 停旧管线的间隙来了新的 _playAt（升档重播/手动切歌）：本次回退已过期，
    // 必须让位——否则会与新 _playAt 互杀管线、同一首歌重复解析音源
    if (epoch != _playEpoch) return;
    _dspSkipNextStart = true;
    if (cur == null) return;
    // 位置跳变不合理（恢复瞬间缓冲整段放行）时轮询已把 state.position 污染
    // 成整曲长度，重播须回到最后正常位置续播，而不是从曲头重来
    final resumePos = (startAtSecs != null && startAtSecs > 0.5)
        ? startAtSecs
        : 0.0;
    await _playAt(state.queueIndex, startAtSecs: resumePos);
  }

  Future<void> _onExclusiveTrackEnd() async {
    // 曲终推进与 ExoPlayer 侧 _onTrackEnd 共用同一把闸：任何一侧已在
    // 推进队列时，另一侧的重复事件直接丢弃（多轮回调并发触发会连跳多首）
    if (_onTrackEndBusy) return;
    final epoch = _playEpoch;
    _onTrackEndBusy = true;
    try {
      final ended = state.current;
      if (ended != null) statsReporter.reportBehavior(ended, 'complete', 0);
      statsReporter.flush(state);
      await _stopExclusive();
      // 停管线期间来了新的 _playAt（升档重播/手动切歌）：曲终事件过期，让位
      if (epoch != _playEpoch) return;
      if (state.playMode == 1) {
        await _playAt(state.queueIndex);
        return;
      }
      if (await _playFromTempQueue()) return;
      final next = _pickNextIndex();
      if (next < 0) {
        state = state.copyWith(isPlaying: false, position: 0);
        _syncToSystemMediaSession();
        return;
      }
      await _playAt(next);
    } finally {
      _onTrackEndBusy = false;
    }
  }

  /// 剩余不多时把「下一首」预排给 Rust：播完直接接上，不重启管线。
  ///
  /// 只预排本地文件；在线源需要 Dart 先解析直链并预热流缓存（后续再做），
  /// 这里不下发，让它走普通切歌，不会更差。
  void _maybeQueueGaplessNext() {
    if (!state.usbExclusive && !state.dspActive) return;
    final gapless =
        _ref.read(settingsProvider).valueOrNull?.gaplessEnabled ?? true;
    if (!gapless) return;
    if (_gaplessNextIndex >= 0) return; // 已预排
    // 临时队列待播时不预排：预排锁定的是主队列下一首，会绕过「下一首播放」
    // 意图；曲终走 _playFromTempQueue 普通切歌（本地歌差距可忽略）
    if (_tempQueue.isNotEmpty) return;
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
      next = _pickNextIndex();
    }
    if (next < 0 || next >= queue.length) return;
    final item = queue[next];
    if (item.isOnline || PlayerNotifier._isRemotePath(item.path)) return;
    if (item.path.startsWith('http')) return; // 直链留给后续（需预热流缓存）
    _gaplessNextIndex = next;
    _gaplessNextPath = item.path;
    try {
      setUsbExclusiveNext(path: item.path);
      AppLog.info('play', '[gapless] 预排下一首 index=$next path=$_gaplessNextPath');
    } catch (e) {
      _gaplessNextIndex = -1;
      _gaplessNextPath = null;
      AppLog.warn('play', '[gapless] 预排下发失败: $e');
    }
  }

  /// Rust 侧已无缝接上下一首：只推进 Dart 状态，不碰管线（一碰就又出缝）。
  Future<void> _onGaplessTransition() async {
    final queue = state.queue;
    final target = _gaplessNextIndex;
    _gaplessNextIndex = -1;
    _gaplessNextPath = null;
    if (target < 0 || target >= queue.length) {
      // 没预排却收到过渡（理论上不会发生）：按曲终兜底，避免状态停在旧曲
      AppLog.warn('play', '[gapless] 过渡回调缺少预排下标，按曲终兜底');
      await _onExclusiveTrackEnd();
      return;
    }
    final ended = state.current;
    if (ended != null) statsReporter.reportBehavior(ended, 'complete', 0);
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
    _syncToSystemMediaSession();
    unawaited(Future(() => _preloadQueueCovers()));
  }

  void _syncExclusiveEffects(SoundEffectSettings s) {
    if (!state.usbExclusive && !state.dspActive) return;
    _sfxSyncTimer?.cancel();
    _sfxSyncTimer = Timer(const Duration(milliseconds: 50), () async {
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

  Future<void> _applyEffectSpeedPitch(SoundEffectSettings s) async {
    if (state.usbExclusive || state.dspActive) return;
    try {
      final rate = s.playbackRate.clamp(50.0, 200.0) / 100.0;
      await _player.setSpeed(rate);
      if (s.preservesPitch) {
        await _player.setPitch(1.0);
      } else {
        final pitch = s.pitchShift.clamp(50.0, 200.0) / 100.0;
        await _player.setPitch(pitch);
      }
    } catch (e) {
      AppLog.warn('player', '倍速/变调应用失败: $e');
    }
  }

  Future<void> setMvAudioOverride(bool value) async {
    if (_mvAudioOverride == value) return;
    _mvAudioOverride = value;
    if (!value) _mvSongGain = 1.0;
    await _player.setVolume(_effectiveVolume());
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: _ref.read(volumeProvider) * _mvSongGain,
        );
      } catch (e) {
        AppLog.warn('player', 'MV 音量下发失败: $e');
      }
    }
  }

  Future<void> setMvSongGain(double gain) async {
    _mvSongGain = gain.clamp(0.0, 1.0);
    await _player.setVolume(_effectiveVolume());
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: _ref.read(volumeProvider) * _mvSongGain,
        );
      } catch (e) {
        AppLog.warn('player', 'MV 音量下发失败: $e');
      }
    }
  }

  double _effectiveVolume() =>
      (_ref.read(volumeProvider) *
              _effectiveBalanceGain() *
              (_mvAudioOverride ? _mvSongGain : 1.0) *
              _sleepFade)
          .clamp(0.0, 4.0);

  double _effectiveBalanceGain() {
    final s = _ref.read(settingsProvider).valueOrNull;
    return (s?.volumeBalanceEnabled ?? false) ? _rgGain : 1.0;
  }

  Future<Duration?> _setLocalSource(String path) async {
    // iOS：起播前按源采样率提交 AVAudioSession 偏好（Apple Music 路线，
    // 见 ios_audio_session.dart）；安卓/鸿蒙无此概念，空操作。
    await _applyIosPreferredSampleRate(path);
    var target = path;
    if (target.startsWith('http://') || target.startsWith('https://')) {
      return _player.setUrl(target);
    }
    if (path.startsWith('content://')) {
      final tmp = await getTemporaryDirectory();
      target = await SafChannel.ensureLocalPlaybackCopy(
        path,
        p.join(tmp.path, 'saf_playback'),
      );
    }
    if (target.startsWith('content://')) {
      return _player.setUrl(target);
    }
    return _player.setFilePath(target);
  }

  /// iOS 采样率跟随：本地曲目取扫描入库的 sampleRate（曲库按路径线性查，
  /// 万首级毫秒内完成），网盘曲目取直链探测所得 cloudSourceRate。
  /// 网盘探测发生在首包之后，首轮可能拿到 0（跳过），后续起播即生效。
  Future<void> _applyIosPreferredSampleRate(String path) async {
    if (!PlatformCaps.isIOS) return;
    var rate = 0;
    if (state.current?.isOnline ?? false) {
      rate = state.cloudSourceRate;
    } else {
      final songs = _ref.read(libraryProvider).songs;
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

  Future<void> _updateRgGain(String? path) async {
    final s = _ref.read(settingsProvider).valueOrNull;
    if (s?.volumeBalanceEnabled != true ||
        path == null ||
        path.isEmpty ||
        path.startsWith('http')) {
      _rgGain = 1.0;
      return;
    }
    try {
      _rgGain = await loudnessPlaybackGainForFile(
        filePath: path,
        gainOffsetDb: s?.volumeBalanceGainOffsetDb ?? 0,
        preventClipping: s?.volumeBalancePreventClipping ?? true,
      );
    } catch (_) {
      _rgGain = 1.0;
    }
  }

  Future<void> _onVolumeBalanceSettingChanged() async {
    final item = state.current;
    if (item == null) return;
    if (item.isOnline) {
      _rgGain = 1.0;
    } else if (PlayerNotifier._isRemotePath(item.path)) {
      try {
        final plan = await RemoteLibraryService(_ref).playbackSource(item.path);
        await _updateRgGain(plan.isCached ? plan.cachedPath : null);
      } catch (_) {
        _rgGain = 1.0;
      }
    } else {
      await _updateRgGain(item.path);
    }
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolumeBalanceGain(gain: _effectiveBalanceGain());
      } catch (e) {
        AppLog.warn('player', '均衡增益下发失败: $e');
      }
    } else if (!item.isOnline && !state.dspActive) {
      try {
        await _player.setVolume(_effectiveVolume());
      } catch (e) {
        AppLog.warn('player', '音量设置失败: $e');
      }
    }
  }
}
