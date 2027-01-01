part of 'mv_provider.dart';

extension MvNotifierPart2 on MvNotifier {
  Future<VideoPlayerController?> _initControllerWithFallback(
    MvSource src,
  ) async {
    // 鸿蒙 ohos 暂无 video_player 原生实现：不进入候选循环反复创建/超时失败。
    if (PlatformCaps.isOhos) return null;
    final candidates = [src.url, ...src.backupUrls];
    Object? lastError;
    // 必须先起代理再取代理 URL，否则 mvProxyUrlFor 全 null、代理轮被跳过
    final proxyServer = _ref.read(audioProxyServerProvider);
    await proxyServer.ensureStarted();
    final proxied = {
      for (final u in candidates) u: proxyServer.mvProxyUrlFor(u, src.headers),
    };
    // 两轮尝试：直连在前（PiliNara 同款——CDN 直连 + ExoPlayer 原生管道
    // 缓冲，Dart 代理逐段转发是真机卡顿主因；MV 只需 Referer 头，ExoPlayer
    // httpHeaders 原生支持），代理伺服作全败兜底（不可达网络下的保险）
    final attempts = <(String, String?)>[
      for (final u in candidates) (u, null),
      if (proxied.values.any((p) => p != null))
        for (final u in candidates)
          if (proxied[u] != null) (u, proxied[u]),
    ];
    for (final (u, proxy) in attempts) {
      final c = VideoPlayerController.networkUrl(
        Uri.parse(proxy ?? u),
        httpHeaders: src.headers,
      );
      try {
        _lastInitError = null;
        _trackInitProgress(c);
        // 不可达 CDN 会「TCP 连上但数据停摆」，initialize 无限挂起——
        // 限时判负立即换下一候选，避免整条初始化链挂死几分钟
        await c.initialize().timeout(const Duration(seconds: 6));
        _initProgressTimer?.cancel();
        if (c.value.hasError) {
          throw StateError(c.value.errorDescription ?? 'init error');
        }
        if (attempts.length > 1) {
          AppLog.debug(
            'mv',
            'init ok url=$u via=${proxy != null ? 'proxy' : 'direct'}',
          );
        }
        return c;
      } catch (e) {
        _initProgressTimer?.cancel();
        _lastInitError = e.toString();
        lastError = e;
        await c.dispose().catchError((Object e) {
          AppLog.debug('async', '忽略异步异常: $e');
        });
      }
    }
    _initProgressTimer?.cancel();
    AppLog.warn(
      'mv',
      'init failed all ${attempts.length} candidates: $lastError',
    );
    return null;
  }

  Future<MvSource?> _resolve(Map<String, dynamic> song, String quality) async {
    final emptyKey = MvNotifier._mvEmptyKey(song);
    if (emptyKey != null && _mvNoResultCache.contains(emptyKey)) {
      AppLog.debug('mv', 'MV 探测会话缓存命中(无结果) key=$emptyKey');
      return null;
    }
    _mvResolveAmbiguous = false;
    _mvResolvedDefinitive = false;
    for (final q in MvNotifier._qualityCandidates(quality)) {
      final src = await _resolveQuality(song, q);
      if (src != null && src.url.isNotEmpty) return src;
    }
    // 本源插件明确答复过"无 MV"才缓存，方法不存在/路由异常等未知态不缓存
    if (_mvResolvedDefinitive && emptyKey != null) {
      _mvNoResultCache.add(emptyKey);
    }
    return null;
  }

  Future<MvSource?> resolveDownloadSource(QueueItem song, String quality) =>
      _resolve(mvSongOf(song), quality);

  Future<MvSource?> _resolveQuality(
    Map<String, dynamic> song,
    String quality,
  ) async {
    String? sourceId = song['pluginId']?.toString();
    sourceId ??= song['source']?.toString();
    if (sourceId == null || sourceId.isEmpty) {
      final plugin = song['plugin'];
      if (plugin is Map) {
        sourceId = plugin['id']?.toString() ?? plugin['name']?.toString();
      } else if (plugin != null) {
        sourceId = plugin.toString();
      }
    }
    if (sourceId == null || sourceId.isEmpty) return null;

    final isLxSong = song['format']?.toString() == 'lx';

    final args = <dynamic>[song, if (quality.isNotEmpty) quality];
    try {
      final engine = await _ref.read(pluginEngineProvider.future);

      if (!isLxSong) {
        try {
          final raw = await engine.call(sourceId, 'getMvSource', args);
          if (raw is Map<String, dynamic> && raw.isNotEmpty) {
            final parsed = MvSource.fromJson(raw);
            if (parsed.url.isNotEmpty) return parsed;
          }
          // 方法存在且答复为空：插件对自家歌曲的权威结论
          _mvResolvedDefinitive = true;
          AppLog.debug('mv', 'getMvSource($sourceId) 无有效结果');
        } catch (e) {
          _mvResolveAmbiguous = true;
          AppLog.debug('mv', 'getMvSource($sourceId) 调用失败: $e');
        }
      }

      final identity = MvNotifier._songIdentityForPluginMatch(song, sourceId);
      final candidates = _matchMfPlugins(
        identity,
      ).where((c) => c.$1 != sourceId).toList();
      for (final (pluginId, _) in candidates) {
        try {
          final raw = await engine.call(pluginId, 'getMvSource', args);
          if (raw is Map<String, dynamic> && raw.isNotEmpty) {
            final parsed = MvSource.fromJson(raw);
            if (parsed.url.isNotEmpty) {
              return parsed;
            }
          }
        } catch (e) {
          _mvResolveAmbiguous = true;
          AppLog.debug('mv', 'getMvSource($pluginId) 调用失败: $e');
        }
      }
    } catch (e) {
      _mvResolveAmbiguous = true;
      AppLog.warn('mv', 'MV 插件路由跳过: $e');
    }

    final host = await resolveHostMvFallback(song: song, quality: quality);
    if (host != null) {
      return host;
    }
    // 全链路无 MV 属常见常态（多数插件未实现 getMvSource），每源仅告警一次
    if (_mvFailWarned.add(sourceId)) {
      AppLog.warn('mv', 'MV 解析失败: plugin=$sourceId q=$quality（插件与宿主兜底均无结果）');
    } else {
      AppLog.debug('mv', 'MV 解析失败: plugin=$sourceId q=$quality（插件与宿主兜底均无结果）');
    }
    return null;
  }

  List<(String, String)> _matchMfPlugins(String identity) {
    final lower = identity.toLowerCase();
    final keywords = <String>{};
    MvNotifier._kSourceToMfKeywords.forEach((_, kws) {
      for (final kw in kws) {
        if (lower.contains(kw.toLowerCase())) {
          keywords.addAll(kws);
          break;
        }
      }
    });
    if (keywords.isEmpty) return const [];
    final store = _ref.read(pluginManagerProvider);
    final sources = store.sources.where(
      (s) =>
          s.format == PluginFormat.musicfree || s.format == PluginFormat.baka,
    );
    final matched = <(String, String)>[];
    for (final s in sources) {
      final lowerName = s.name.toLowerCase();
      final lowerId = s.id.toLowerCase();
      for (final kw in keywords) {
        if (lowerName.contains(kw.toLowerCase()) ||
            lowerId.contains(kw.toLowerCase())) {
          matched.add((s.id, s.name));
          break;
        }
      }
    }
    return matched;
  }

  void _syncTimeline() {
    final c = _extState.controller;
    if (c == null || !c.value.isInitialized) {
      if (!_extState.requested) return;
      _missCount++;
      if (_missCount % 10 == 1) {
        AppLog.warn(
          'mv',
          'tick skip: hasCtrl=${c != null} '
              'init=${c?.value.isInitialized}',
        );
      }
      return;
    }
    final vd = c.value.duration;
    if (vd <= Duration.zero) return;
    final audio = _ref.read(playerProvider);
    if (audio.current == null) {
      if (c.value.isPlaying) {
        unawaited(
          guardFuture(
            c.pause(),
            tag: 'lib/src/player/mv_provider.ext2.dart:213',
          ),
        );
      }
      return;
    }
    if (!audio.isPlaying) {
      if (c.value.isPlaying) {
        unawaited(
          guardFuture(
            c.pause(),
            tag: 'lib/src/player/mv_provider.ext2.dart:224',
          ),
        );
      }
      if (!_seekCooling && !c.value.isBuffering) {
        final t = _ringTarget(audio.position * 1000, vd);
        if ((c.value.position - t).abs() > const Duration(milliseconds: 50)) {
          _lastSeekAt = DateTime.now();
          AppLog.debug(
            'mv',
            'paused align vpos=${c.value.position} '
                'target=$t',
          );
          // _hardStop 可能正在释放旧控制器：确保当前仍是活跃控制器再 seek
          if (_extState.controller == c) {
            unawaited(
              guardFuture(
                c.seekTo(t),
                tag: 'lib/src/player/mv_provider.ext2.dart:242',
              ),
            );
          }
        }
      }
      return;
    }
    if (!c.value.isPlaying) {
      unawaited(
        guardFuture(c.play(), tag: 'lib/src/player/mv_provider.ext2.dart:254'),
      );
    }
    // 桌面端同款：播放中不做持续对齐——合流 MP4 音画同源自洽，
    // 起播/autoSync 各对齐一次即可；这里只做状态镜像与停摆自愈
    if (c.value.isBuffering) {
      if (!_lastBuffering) {
        _lastBuffering = true;
        AppLog.warn('mv', 'buffering start vpos=${c.value.position}');
      }
      return;
    }
    if (_lastBuffering) {
      _lastBuffering = false;
      AppLog.info(
        'mv',
        'buffering end vpos=${c.value.position} '
            'ap=${audio.position}',
      );
    }

    final vposMs = c.value.position.inMilliseconds;
    if (_lastVposMs >= 0) {
      final step = vposMs - _lastVposMs;
      if (step >= -1000 && step < 200) {
        _stallTicks++;
      } else {
        _stallTicks = 0;
      }
    }
    _lastVposMs = vposMs;
    if (_stallTicks >= 4) {
      _stallTicks = 0;
      unawaited(
        guardFuture(
          _restartForStall(vposMs),
          tag: 'lib/src/player/mv_provider.ext2.dart:288',
        ),
      );
      return;
    }

    // 歌曲进度被外部拖动（>3s 跳变）时 MV 环形映射跟随（桌面 currentTime
    // watch 同款行为）；MV 自身拖动由 seekToMvSeconds 的冷却期豁免
    final apMs = audio.position * 1000;
    if (_lastApMs >= 0 &&
        (apMs - _lastApMs).abs() > 3000 &&
        !_seekCooling &&
        !c.value.isBuffering) {
      _lastApMs = apMs;
      final t = _ringTarget(apMs, vd);
      _lastSeekAt = DateTime.now();
      AppLog.debug('mv', 'external seek follow ap=$apMs → $t');
      unawaited(
        guardFuture(
          c.seekTo(t),
          tag: 'lib/src/player/mv_provider.ext2.dart:308',
        ),
      );
      return;
    }
    _lastApMs = apMs;
  }

  Future<void> _restartForStall(int vposMs) async {
    final now = DateTime.now();
    if (_lastRestartAt != null &&
        now.difference(_lastRestartAt!) < const Duration(seconds: 10)) {
      return;
    }
    if (_restartCount >= 3) {
      AppLog.warn('mv', 'stall restart give up (3 times) vpos=$vposMs');
      return;
    }
    final song = _song;
    final q = _extState.source?.videoQuality;
    if (song == null) return;
    _lastRestartAt = now;
    _restartCount++;
    AppLog.warn(
      'mv',
      'stall detected, restart #$_restartCount '
          'vpos=$vposMs q=$q',
    );
    await _start(song, quality: q);
  }

  bool get _seekCooling =>
      _lastSeekAt != null &&
      DateTime.now().difference(_lastSeekAt!) < const Duration(seconds: 5);

  Duration _ringTarget(double audioPosMs, Duration vd) {
    final vdMs = vd.inMilliseconds;
    var t = (audioPosMs.round() + _syncOffsetMs) % vdMs;
    if (t < 0) t += vdMs;
    return Duration(milliseconds: t);
  }
}
