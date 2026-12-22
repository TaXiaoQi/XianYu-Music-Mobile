part of 'mv_provider.dart';

extension MvNotifierPart1 on MvNotifier {
  Future<String?> toggle(QueueItem c) async {
    if (_extState.requested) {
      await stop();
      return null;
    }
    _ref.read(playerProvider.notifier).mvSuppressFocusLoss = true;
    _song = c;
    return _start(c);
  }

  void syncSong(QueueItem? c) {
    if (_sameSong(_song, c)) return;
    _song = c;
    _stallTicks = 0;
    _lastVposMs = -1;
    _lastApMs = -1;
    _restartCount = 0;
    if (c != null) {
      unawaited(
        guardFuture(
          probeMvFor(c),
          tag: 'lib/src/player/mv_provider.ext1.dart:23',
        ),
      );
    }
    if (!_extState.requested) {
      if (_extState.source != null) {
        _extState = const MvState();
      }
      return;
    }
    if (c == null || !mvSupports(c)) {
      _hardStop();
      return;
    }
    unawaited(
      guardFuture(_start(c), tag: 'lib/src/player/mv_provider.ext1.dart:40'),
    );
  }

  Future<void> stop() async {
    _ref.read(playerProvider.notifier).mvSuppressFocusLoss = false;
    await _hardStop();
  }

  Future<String?> setQuality(String quality) async {
    final song = _song;
    if (song == null || !_extState.requested) return 'MV 未开启';
    return _start(song, quality: quality);
  }

  String _defaultQuality() {
    final q = _ref.read(settingsProvider).valueOrNull?.onlineDefaultMvQuality;
    return normalizeMvQuality(q ?? '720P');
  }

  Future<void> probeMvFor(QueueItem c) async {
    final key = _mvProbeKey(c);
    if (key.isEmpty || _mvProbeResult.containsKey(key)) return;
    bool? has;
    try {
      final src = await _resolve(mvSongOf(c), _defaultQuality());
      has = _mvResolveAmbiguous ? null : (src != null && src.url.isNotEmpty);
    } catch (_) {
      has = null;
    }
    if (has != null) _mvProbeResult[key] = has;
    if (!mounted) return;
    if (has == null || has == _hasMvIdentityHint(c)) return;
    _extState = _extState.refresh();
  }

  Future<void> probeQueueMvs(List<QueueItem> items) async {
    var first = true;
    for (final it in items) {
      final key = _mvProbeKey(it);
      if (key.isEmpty || _mvProbeResult.containsKey(key)) continue;
      if (!first) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted) return;
      }
      first = false;
      await probeMvFor(it);
      if (!mounted) return;
    }
  }

  Future<String?> _start(QueueItem c, {String? quality}) async {
    final song = mvSongOf(c);
    final ver = ++_requestVersion;
    final target = (quality != null && quality.isNotEmpty)
        ? normalizeMvQuality(quality)
        : _defaultQuality();
    final identity = _songIdentity(c);
    _syncOffsetMs = mvCachedSyncOffset(identity) ?? 0;

    // 无缝画质切换（PiliNara 同款体验，video_player 无「同实例换源」，
    // 用双实例过渡实现）：旧画面继续显示播放，新实例后台就绪并 seek 到
    // 旧画面当前位置后原子替换。任何失败都保留旧画面只报错
    final switching =
        quality != null &&
        _extState.ready &&
        _extState.controller != null &&
        _extState.source != null;
    if (!switching && _audioTakenOver) await _releaseAudio();
    if (!switching) {
      // 换歌时旧 MV 控制器不再挂在新状态里，必须显式释放，
      // 否则旧实例会留在原生播放器里继续解码
      final prevCtrl = _extState.controller;
      _extState = const MvState(
        requested: true,
        loading: true,
        phase: 'resolve',
        source: null,
      );
      unawaited(
        guardFuture(
          prevCtrl?.dispose(),
          tag: 'lib/src/player/mv_provider.ext1.dart:120',
        ),
      );
    }

    final src = await _resolve(song, target);
    if (ver != _requestVersion) return null;
    if (src == null || src.url.isEmpty) {
      if (!_mvResolveAmbiguous) {
        final key = _mvProbeKey(c);
        if (key.isNotEmpty) _mvProbeResult[key] = false;
      }
      if (!switching) _extState = const MvState();
      return '此歌曲无 MV 或插件未提供 MV 解析';
    }

    if (!switching) {
      _extState = _extState.copyWith(phase: 'init', bufferedSec: 0);
    }
    final controller = await _initControllerWithFallback(src);
    if (controller == null) {
      if (ver != _requestVersion || !mounted) return null;
      if (!switching) _extState = const MvState();
      AppLog.warn('mv', 'init failed for all candidates: ${src.url}');
      return _lastInitError == null
          ? 'MV 加载失败'
          : 'MV 加载失败：${_shortMvError(_lastInitError!)}';
    }
    if (ver != _requestVersion || !mounted) {
      await controller.dispose();
      return null;
    }

    await controller.setLooping(true);
    if (switching) {
      // 位置恢复：对齐旧画面当前位置（同一 MV 内容换档，画面不跳）
      final oldPos = _extState.controller?.value.position.inMilliseconds ?? 0;
      final vd = controller.value.duration.inMilliseconds;
      if (vd > 0) {
        var posMs = oldPos % vd;
        if (posMs < 0) posMs += vd;
        await controller.seekTo(Duration(milliseconds: posMs));
      }
    } else {
      await controller.setVolume(0);
      final ad = _ref.read(playerProvider);
      final vd0 = controller.value.duration;
      if (ad.current != null && vd0 > Duration.zero) {
        final vd0Ms = vd0.inMilliseconds;
        var posMs = ((ad.position * 1000).round() + _syncOffsetMs) % vd0Ms;
        if (posMs < 0) posMs += vd0Ms;
        await controller.seekTo(Duration(milliseconds: posMs));
      }
    }
    if (ver != _requestVersion || !mounted) {
      await controller.dispose();
      return null;
    }

    final wasTakenOver = switching && _extState.audioTakenOver;
    final old = _extState.controller;
    _extState = MvState(
      requested: true,
      ready: true,
      source: src,
      controller: controller,
      audioTakenOver: wasTakenOver,
    );
    await old?.dispose();
    unawaited(
      guardFuture(
        controller.play(),
        tag: 'lib/src/player/mv_provider.ext1.dart:192',
      ),
    );
    // 切换时接管态延续：歌曲本就被暂停压制，新源直接出声，不再重走接管
    if (wasTakenOver) {
      await controller.setVolume(1);
    }
    final vs = controller.value.size;
    AppLog.debug(
      'mv',
      'init ok dim=${vs.width.toInt()}x${vs.height.toInt()} '
          'dur=${controller.value.duration} q=$target url=${src.url}',
    );
    // 桌面端同款模型：起播位置按偏移环形映射（未分析时 offset=0，与歌曲
    // 同刻度），音画天然同步。autoSync 命中后仅做一次重对齐 seek，
    // 无持续同步机器。合流 MP4 自带音轨→接管淡出歌曲；DASH 视频流等
    // 无声源不接管，歌曲继续出声，画面纯跟时间轴。
    // 画质切换时接管态已延续（wasTakenOver），不再重走接管淡入
    if (src.hasAudioTrack && !switching) {
      await _takeOverAudio();
    }
    unawaited(
      guardFuture(
        _runTakeover(c, identity, ver),
        tag: 'lib/src/player/mv_provider.ext1.dart:216',
      ),
    );
    return null;
  }

  Future<void> _runTakeover(QueueItem c, String identity, int ver) async {
    final cacheDir = await mvSyncCacheDir();
    if (cacheDir == null) {
      AppLog.warn('mv', '[takeover] skip: sync cache dir unavailable');
      return;
    }
    final song = mvSongOf(c);
    final anchor = _ref.read(playerProvider);
    final result = await analyzeMvLocalForSong(
      identity: identity,
      resolveSource: (q) => _resolveQuality(song, q),
      qualities: const ['360P', '480P', '720P'],
      cacheDir: cacheDir,
      songPosSec: anchor.position,
      songDurationSec: anchor.duration,
      songPath: LastAudioSource.filePath ?? (c.isOnline ? null : c.path),
      songUrl: LastAudioSource.url,
      songHeaders: LastAudioSource.headers,
    );
    if (result == null) return;
    if (!mounted || ver != _requestVersion) return;
    if (_song == null || _songIdentity(_song!) != identity) return;
    if (!_extState.requested || !_extState.ready) return;
    final ctrl = _extState.controller;
    if (ctrl == null ||
        !ctrl.value.isInitialized ||
        ctrl.value.duration <= Duration.zero) {
      return;
    }
    _syncOffsetMs = result.offsetMs;
    final now = _ref.read(playerProvider);
    if (now.current != null) {
      final target = _ringTarget(now.position * 1000, ctrl.value.duration);
      _lastSeekAt = DateTime.now();
      _stallTicks = 0;
      _lastVposMs = -1;
      try {
        await ctrl.seekTo(target);
      } catch (e) {
        AppLog.warn('mv', 'realign seek failed: $e');
      }
    }
  }

  Future<void> _takeOverAudio() async {
    if (_audioTakenOver) return;
    // 合流 MP4 自带音轨：视频控制器即音源，直接拉其音量
    final target = _extState.controller;
    if (target == null || !target.value.isInitialized) return;
    _audioTakenOver = true;
    if (mounted) _extState = _extState.copyWith(audioTakenOver: true);
    final pn = _ref.read(playerProvider.notifier);
    await pn.setMvAudioOverride(true);
    final vol = _ref.read(volumeProvider).clamp(0.0, 1.0);
    const steps = 14;
    for (var i = 1; i <= steps; i++) {
      final k = (i / steps) * math.pi / 2;
      try {
        await pn.setMvSongGain(math.cos(k));
        await target.setVolume(vol * math.sin(k));
      } catch (_) {
        return;
      }
      if (i < steps) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }
  }

  Future<void> _releaseAudio() async {
    if (!_audioTakenOver) return;
    _audioTakenOver = false;
    if (mounted) _extState = _extState.copyWith(audioTakenOver: false);
    final pn = _ref.read(playerProvider.notifier);
    final target = _extState.controller;
    if (target != null && target.value.isInitialized) {
      final vol = _ref.read(volumeProvider).clamp(0.0, 1.0);
      const steps = 6;
      for (var i = 1; i <= steps; i++) {
        final k = (i / steps) * math.pi / 2;
        try {
          await target.setVolume(vol * math.cos(k));
          await pn.setMvSongGain(math.sin(k));
        } catch (_) {
          break;
        }
        if (i < steps) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }
      try {
        await target.setVolume(0);
      } catch (e) {
        AppLog.warn('player', 'MV 音量归零失败: $e');
      }
    }
    await pn.setMvAudioOverride(false);
  }

  void alignToAudioSeconds(double secs) {
    if (!_extState.requested || !_extState.ready) return;
    final c = _extState.controller;
    if (c == null || !c.value.isInitialized) return;
    final vd = c.value.duration;
    if (vd <= Duration.zero) return;
    _lastSeekAt = null;
    _stallTicks = 0;
    _lastVposMs = -1;
    final t = _ringTarget(secs * 1000, vd);
    unawaited(
      guardFuture(c.seekTo(t), tag: 'lib/src/player/mv_provider.ext1.dart:334'),
    );
  }

  void seekToMvSeconds(double mvSecs) {
    if (!_extState.requested || !_extState.ready) return;
    final c = _extState.controller;
    if (c == null || !c.value.isInitialized) return;
    final vdMs = c.value.duration.inMilliseconds;
    if (vdMs <= 0) return;
    var off = _syncOffsetMs % vdMs;
    if (off < 0) off += vdMs;
    var tMs = (mvSecs * 1000).round();
    if (tMs < 0) tMs = 0;
    if (tMs > vdMs) tMs = vdMs;
    final songDurMs = (_ref.read(playerProvider).duration * 1000).round();
    if (songDurMs > 0) {
      if (tMs < off) tMs = off;
      final maxSongMs = songDurMs > 800 ? songDurMs - 500 : songDurMs;
      if (tMs - off > maxSongMs) tMs = off + maxSongMs;
      if (tMs >= vdMs) tMs = vdMs - 1;
    } else if (tMs < off) {
      tMs = off;
    }
    final songSecs = (tMs - off) / 1000.0;
    _stallTicks = 0;
    _lastVposMs = -1;
    unawaited(
      guardFuture(
        _ref.read(playerProvider.notifier).seek(songSecs),
        tag: 'lib/src/player/mv_provider.ext1.dart:362',
      ),
    );
    _lastSeekAt = DateTime.now();
    unawaited(
      guardFuture(
        c.seekTo(Duration(milliseconds: tMs)),
        tag: 'lib/src/player/mv_provider.ext1.dart:369',
      ),
    );
  }

  Future<void> _hardStop() async {
    _requestVersion++;
    final old = _extState.controller;
    if (_audioTakenOver) await _releaseAudio();
    _extState = const MvState();
    await old?.dispose();
  }

  void _trackInitProgress(VideoPlayerController c) {
    _initProgressTimer?.cancel();
    _initProgressTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      final v = c.value;
      final endMs = v.buffered.isEmpty ? 0 : v.buffered.last.end.inMilliseconds;
      final sec = (endMs / 1000).round();
      if (mounted &&
          _extState.loading &&
          _extState.phase == 'init' &&
          sec != _extState.bufferedSec) {
        _extState = _extState.copyWith(bufferedSec: sec);
      }
    });
  }

  String _shortMvError(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('timeout') || raw.contains('超时')) return '网络超时';
    if (s.contains('403') || s.contains('forbidden')) return '链接无权限（403）';
    if (s.contains('404') || s.contains('not found')) return '链接已失效（404）';
    if (s.contains('network') || s.contains('socket') || s.contains('连接')) {
      return '网络连接失败';
    }
    if (s.contains('codec') || s.contains('format') || s.contains('decoder')) {
      return '画面格式不支持';
    }
    final t = raw.trim();
    return t.length > 24 ? '${t.substring(0, 24)}…' : t;
  }
}
