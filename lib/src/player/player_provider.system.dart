part of 'player_provider.dart';

extension PlayerNotifierSystem on PlayerNotifier {
  Future<void> toggleFavoriteFromSystem() async {
    final item = state.current;
    if (item == null) return;
    await _ref.read(favoritesProvider.notifier).toggle(item);
    _syncToSystemMediaSession();
  }

  Future<void> resumeFromSystem() async {
    if (state.isPlaying) return;
    await toggle();
  }

  Future<void> _sleepFadeOutAndPause() async {
    if (_sleepFadeBusy) return;
    _sleepFadeBusy = true;
    try {
      // Keep the user's effective volume and all DSP/RG gains intact; only
      // multiply a temporary fade factor into _effectiveVolume().
      for (var step = 20; step >= 0; step--) {
        _sleepFade = step / 20;
        await _applySleepFadeVolume();
        if (step != 0) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        }
      }
      await pauseFromSystem(origin: 'sleepTimer');
    } finally {
      _sleepFade = 1.0;
      try {
        await _applySleepFadeVolume();
      } catch (e) {
        AppLog.warn('player', '音量恢复失败: $e');
      }
      _sleepFadeBusy = false;
    }
  }

  /// 睡眠定时渐弱要作用到「当前真正在出声」的输出上：
  /// 管线/独占在播时 `_player.setVolume` 不会生效，需要显式下发到管线
  Future<void> _applySleepFadeVolume() async {
    final vol = _effectiveVolume();
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: _ref.read(volumeProvider) * _mvSongGain * _sleepFade,
        );
        return;
      } catch (e) {
        AppLog.warn('player', '睡眠定时音量下发失败: $e');
      }
    }
    await _player.setVolume(vol);
  }

  /// 最近一次暂停的来源标签，供 MV 等外部逻辑判断是否为系统打断
  String get lastPauseOrigin => _pauseOrigin;

  Future<void> pauseFromSystem({String origin = 'unknown'}) async {
    if (!state.isPlaying) return;
    _pauseOrigin = origin;
    final st = StackTrace.current.toString().split('\n').take(3).join(' <- ');
    AppLog.warn('playgate', 'pauseFromSystem[$origin] $st');
    await toggle();
  }

  DateTime get lastUserPauseAt => _lastUserPauseAt;

  Future<void> resumeAfterMvPause() async {
    AppLog.warn('playgate', 'resume after mv focus-fight pause');
    await _player.play();
  }

  Future<void> _pauseForInterruption({bool toast = true}) async {
    if (_ref.read(dlnaCastProvider).isCasting) return;
    // 走 _player.pause() 不经 toggle，必须在这里自己标注来源：日志里
    // 「player PAUSED origin=interruption」即可与其它暂停路径区分
    _pauseOrigin = 'audioInterruption';
    AppLog.warn('playgate', 'interruption pause origin=$_pauseOrigin');
    try {
      if (state.usbExclusive || state.dspActive) {
        await pauseUsbExclusive();
      } else {
        await _player.pause();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption pause failed: $e');
    }
    state = state.copyWith(isPlaying: false);
    _syncToSystemMediaSession();
    _persistSession();
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      if (toast) _showPlaybackToast(tr('音频输出被其他应用占用，已暂停'));
    } else if (toast) {
      // 关闭/后台期间被抢占输出：toast 无处展示，记标记回前台补弹窗
      _pendingInterruptionNotice = true;
    }
  }

  Future<void> _resumeAfterInterruption() async {
    if (_ref.read(dlnaCastProvider).isCasting) return;
    try {
      statsReporter.noteTrackStart();
      if (state.usbExclusive || state.dspActive) {
        // 永久性焦点丢失后原生侧已自动 abandon，恢复前必须重新申请
        if (!await _ensurePipelineAudioFocus()) return;
        await resumeUsbExclusive();
      } else {
        await _player.play();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption resume failed: $e');
      return;
    }
    state = state.copyWith(isPlaying: true);
    _syncToSystemMediaSession();
    _persistSession();
  }

  Future<void> toggle({String origin = 'unknown'}) async {
    if (PlayerNotifier._autoResumeOrigins.contains(origin)) {
      if (state.isPlaying || _autoResuming) return;
      _autoResuming = true;
      try {
        await _toggle(origin: origin);
      } finally {
        _autoResuming = false;
      }
      return;
    }
    await _toggle(origin: origin);
  }

  Future<void> _toggle({String origin = 'unknown'}) async {
    if (state.current == null) return;
    if (origin != 'unknown') _pauseOrigin = origin;
    AppLog.info(
      'playgate',
      'toggle cur=${state.isPlaying ? "play->pause" : "pause->play"} '
          'origin=$_pauseOrigin',
    );
    _pauseOrigin = 'unknown';
    if (_ref.read(dlnaCastProvider).isCasting) {
      final cast = _ref.read(dlnaCastProvider.notifier);
      if (state.isPlaying) {
        statsReporter.flush(state);
        await cast.castPause();
        state = state.copyWith(isPlaying: false);
      } else {
        statsReporter.noteTrackStart();
        await cast.castResume();
        state = state.copyWith(isPlaying: true);
      }
      _syncToSystemMediaSession();
      return;
    }
    if (state.usbExclusive || state.dspActive) {
      if (state.isPlaying) {
        statsReporter.flush(state);
        _lastUserPauseAt = DateTime.now();
        await pauseUsbExclusive();
        state = state.copyWith(isPlaying: false);
      } else {
        if (!await _ensurePipelineAudioFocus()) return;
        statsReporter.noteTrackStart();
        await resumeUsbExclusive();
        state = state.copyWith(isPlaying: true);
      }
      _syncToSystemMediaSession();
      _persistSession();
      return;
    }
    if (state.isPlaying) {
      statsReporter.flush(state);
      _lastUserPauseAt = DateTime.now();
      await _player.pause();
    } else {
      statsReporter.noteTrackStart();
      final pendingPos = _restoredOnlinePending;
      if (pendingPos != null) {
        _restoredOnlinePending = null;
        final idx = state.queueIndex;
        if (idx >= 0 && idx < state.queue.length) {
          try {
            await _playAt(idx, startAtSecs: pendingPos, skipOnFailure: false);
          } catch (e) {
            AppLog.warn('player', '恢复上次播放失败: $e');
          }
          _persistSession();
          return;
        }
      }
      final pendingLocalPos = _restoredLocalPending;
      if (pendingLocalPos != null) {
        _restoredLocalPending = null;
        final idx = state.queueIndex;
        if (idx >= 0 && idx < state.queue.length) {
          await _playAt(idx, startAtSecs: pendingLocalPos);
          _persistSession();
          return;
        }
      }
      await _player.play();
    }
    _syncToSystemMediaSession();
    _persistSession();
  }

  Future<void> seek(double secs) async {
    final st = StackTrace.current.toString().split('\n').take(4).join(' <- ');
    AppLog.info('play', '[seek] t=$secs $st');
    if (_ref.read(dlnaCastProvider).isCasting) {
      await _ref.read(dlnaCastProvider.notifier).castSeek(secs);
      state = state.copyWith(position: secs);
      _syncToSystemMediaSession(force: true);
      return;
    }
    if (_restoredOnlinePending != null) {
      _restoredOnlinePending = secs;
      state = state.copyWith(position: secs);
      _syncToSystemMediaSession(force: true);
      return;
    }
    if (state.usbExclusive || state.dspActive) {
      await seekUsbExclusive(timeSecs: secs, isPlaying: state.isPlaying);
      _exclusiveLastPos = secs;
      state = state.copyWith(position: secs);
      _syncToSystemMediaSession(force: true);
      return;
    }
    await _player.seek(Duration(milliseconds: (secs * 1000).round()));
    _syncToSystemMediaSession(force: true);
  }

  Future<void> next() async {
    if (await _playFromTempQueue()) return;
    final i = _pickNextIndex();
    if (i >= 0) await _playAt(i, manualNav: true);
  }

  Future<void> previous() async {
    if (state.position > 3) {
      await seek(0);
      return;
    }
    final n = state.queue.length;
    if (n == 0) return;
    if (state.playMode == 2) {
      final i = _randomPrevIndex();
      // 后退不压 history 不清 future（future 已在 _randomPrevIndex 中记下
      // 返程），否则前进时无法原路返回
      if (i >= 0) await _playAt(i, shuffleAdvance: false, manualNav: true);
      return;
    }
    final i = state.queueIndex <= 0 ? n - 1 : state.queueIndex - 1;
    await _playAt(i, manualNav: true);
  }

  void _showPlaybackToast(String message) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    showXianYuToastByOverlay(overlay, message);
  }

  /// 后台/关闭期间被其他应用占用输出的补弹窗：当时 toast 无处展示，回到
  /// 前台后询问是否继续播放，或跳转修改「被打断后自动恢复播放」开关。
  Future<void> _showPendingInterruptionDialog() async {
    if (!_pendingInterruptionNotice) return;
    _pendingInterruptionNotice = false;
    if (state.current == null || state.isPlaying) return;
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showDialog<void>(
      context: ctx,
      builder: (dctx) => AlertDialog(
        title: Text(tr('播放被打断')),
        content: Text(
          tr('上次播放被其他应用占用音频输出，已暂停。是否继续播放？'),
          style: const TextStyle(fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dctx);
              GoRouter.of(ctx).push('/settings/playback');
            },
            child: Text(tr('修改开关')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dctx);
              unawaited(
                guardFuture(
                  _resumeAfterInterruption(),
                  tag: 'lib/src/player/player_provider.system.dart:294',
                ),
              );
            },
            child: Text(tr('继续播放')),
          ),
        ],
      ),
    );
  }

  Future<void> _onPlaybackError(Object e) async {
    if (_playbackErrorHandling) return;
    final item = state.current;
    if (item == null) return;
    AppLog.error('play', '播放器错误 path=${item.path} error=$e');
    _playbackErrorHandling = true;
    try {
      state = state.copyWith(isPlaying: false);
      _syncToSystemMediaSession();
      if (item.isOnline) {
        final behavior =
            _ref.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
            'stop';
        final switched = await _autoSwitchSource(item);
        if (switched) return;
        if (state.current?.path != item.path) return;
        if (behavior == 'skip') {
          _markOnlineSourceFailed(item, error: e);
          _skipDepth++;
          final next = _pickNextIndex();
          if (next >= 0 && next != state.queueIndex) {
            await _playAt(next);
            return;
          }
        }
        state = state.copyWith(
          error: tr('播放失败：{e}', {'e': e.toString()}),
          isPlaying: false,
        );
        _showPlaybackToast(
          behavior == 'autoswitch'
              ? tr('在线播放失败，已自动换源无果，请重试或更换音源')
              : tr('在线播放失败：{e}', {'e': e.toString()}),
        );
        _syncToSystemMediaSession();
      } else {
        if (state.current?.path != item.path) return;
        state = state.copyWith(
          error: tr('本地播放失败：{e}', {'e': e.toString()}),
          isPlaying: false,
        );
        _syncToSystemMediaSession();
      }
    } finally {
      _playbackErrorHandling = false;
    }
  }

  Future<void> _handleBrokenOnlineStream(QueueItem item) async {
    if (_playbackErrorHandling) return;
    _playbackErrorHandling = true;
    try {
      state = state.copyWith(isPlaying: false, resolving: true);
      final behavior =
          _ref.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
          'skip';
      final switched = await _autoSwitchSource(item);
      if (switched) return;
      if (state.current?.path != item.path) return;
      if (behavior == 'skip') {
        _markOnlineSourceFailed(item);
        _skipDepth++;
        final next = _pickNextIndex();
        if (next >= 0 && next != state.queueIndex) {
          await _playAt(next);
          return;
        }
      }
      final msg = behavior == 'autoswitch'
          ? tr('在线音源已失效，未能自动换源')
          : tr('在线音源已失效');
      state = state.copyWith(error: msg, isPlaying: false, resolving: false);
      _showPlaybackToast(msg);
      _syncToSystemMediaSession();
    } finally {
      _playbackErrorHandling = false;
    }
  }

  void _checkStalledProgress() {
    if (state.usbExclusive || state.dspActive) return;
    if (!state.isPlaying ||
        _playbackErrorHandling ||
        _onTrackEndBusy ||
        state.resolving ||
        _ref.read(dlnaCastProvider).isCasting) {
      _resetStallTracking();
      return;
    }
    final item = state.current;
    if (item == null) return;
    final pos = state.position;
    if (pos <= 0 || _stallLastPos < 0 || (pos - _stallLastPos).abs() >= 0.05) {
      _stallLastPos = pos;
      _stallTicks = 0;
    } else {
      _stallTicks++;
    }
    final dur = state.duration;
    if (dur > 0 && pos >= dur - 0.3) {
      _resetStallTracking();
      AppLog.warn('play', '[stall] 进度到达末尾未收到 completed，兜底切歌 pos=$pos dur=$dur');
      unawaited(
        guardFuture(
          _onTrackEnd(),
          tag: 'lib/src/player/player_provider.system.dart:405',
        ),
      );
      return;
    }
    final unknownDur = dur <= 0;
    final nearEnd = dur > 0 && pos >= dur - 3;
    final required = item.isOnline ? 12 : 4;
    if (_stallTicks >= required && (unknownDur || nearEnd)) {
      _resetStallTracking();
      AppLog.warn(
        'play',
        '[stall] 进度停滞判定为播放结束 pos=$pos dur=$dur '
            'online=${item.isOnline} ticks=$required',
      );
      unawaited(
        guardFuture(
          _onTrackEnd(),
          tag: 'lib/src/player/player_provider.system.dart:418',
        ),
      );
    }
  }

  void _resetStallTracking() {
    _stallLastPos = -1;
    _stallTicks = 0;
  }

  String? _onlineSourceKey(QueueItem item) {
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json != null && json.isNotEmpty) {
      try {
        final m = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
        final pid = m['pluginId'];
        if (pid is String && pid.isNotEmpty) return 'plugin:$pid';
        final src = m['source'];
        if (src is String && src.isNotEmpty) return 'lx:$src';
      } catch (_) {
        // 解析失败按默认值处理
      }
    }
    final src = item.source;
    if (src != null && src.isNotEmpty) return 'lx:$src';
    return null;
  }

  void _markOnlineSourceFailed(QueueItem item, {Object? error}) {
    final key = _onlineSourceKey(item);
    if (key == null) return;
    final temporary =
        error != null &&
        PlayerNotifier._temporarySourceFailurePattern.hasMatch(
          error.toString(),
        );
    _failedOnlineSources[key] = DateTime.now();
    if (temporary) {
      _failedOnlineSourcesTemporary.add(key);
    } else {
      _failedOnlineSourcesTemporary.remove(key);
    }
    if (_failedOnlineSources.length > 32) {
      final evict = _failedOnlineSources.keys.first;
      _failedOnlineSources.remove(evict);
      _failedOnlineSourcesTemporary.remove(evict);
    }
  }

  bool _isOnlineSourceFailed(QueueItem item) {
    final key = _onlineSourceKey(item);
    if (key == null) return false;
    final t = _failedOnlineSources[key];
    if (t == null) return false;
    // 临时性故障 30 秒即过期（对齐插件熔断量级），持久性故障 600 秒
    final ttl = _failedOnlineSourcesTemporary.contains(key)
        ? PlayerNotifier.onlineSourceTemporaryFailureTtl
        : PlayerNotifier.onlineSourcePersistentFailureTtl;
    if (DateTime.now().difference(t) > ttl) {
      _failedOnlineSources.remove(key);
      _failedOnlineSourcesTemporary.remove(key);
      return false;
    }
    return true;
  }

  Future<void> _onTrackEnd() async {
    if (_onTrackEndBusy) return;
    _onTrackEndBusy = true;
    try {
      await _onTrackEndInner();
    } finally {
      _onTrackEndBusy = false;
    }
  }

  Future<void> _onTrackEndInner() async {
    final ended = state.current;
    if (ended != null &&
        ended.isOnline &&
        !_playbackErrorHandling &&
        _skipDepth < state.queue.length) {
      final declaredMs = ended.durationMs;
      final actualMs = state.duration * 1000.0;
      if (declaredMs >= 30000 &&
          actualMs > 0 &&
          actualMs < declaredMs * 0.5 &&
          actualMs < 15000) {
        AppLog.warn(
          'play',
          '[onTrackEnd] 在线流异常完成 '
              'declared=${declaredMs}ms actual=${actualMs}ms path=${ended.path}',
        );
        await _handleBrokenOnlineStream(ended);
        return;
      }
    }
    if (ended != null) statsReporter.reportBehavior(ended, 'complete', 0);
    statsReporter.flush(state);
    if (state.playMode == 1) {
      await seek(0);
      await _player.play();
      statsReporter.noteTrackStart();
      return;
    }
    if (await _playFromTempQueue()) return;
    final next = _pickNextIndex();
    if (next < 0) {
      // 队列播完自动停：不经 toggle，自行标注来源
      _pauseOrigin = 'queueEnded';
      await _player.pause();
      if (state.current != null) await seek(0);
      return;
    }
    await _playAt(next);
  }
}
