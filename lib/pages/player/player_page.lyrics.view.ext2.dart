part of 'player_page.lyrics.view.dart';

extension _LyricsViewStatePart2 on LyricsViewState {
  void _updateDraggingIndex() {
    if (!_scrollCtrl.hasClients || lyricLines.isEmpty) return;

    final offset = _scrollCtrl.offset;
    final viewport = _scrollCtrl.position.viewportDimension;
    final center = offset + viewport / 2;

    int? best;
    var bestDist = double.infinity;
    _lineLayouts.forEach((i, layout) {
      final dist = (layout.$1 + layout.$2 / 2 - center).abs();
      if (dist < bestDist) {
        bestDist = dist;
        best = i;
      }
    });

    if (best != null) {
      final idx = best!.clamp(0, lyricLines.length - 1);
      if (_draggingIndex != idx) {
        setPageState(() => _draggingIndex = idx);
      }
      _draggingIndexTimer?.cancel();
      _draggingIndexTimer = Timer(const Duration(seconds: 2), () {
        if (mounted && _draggingIndex != null) {
          setPageState(() => _draggingIndex = null);
        }
      });
    }
  }

  void _seekToDraggingLine() {
    final idx = _draggingIndex;
    if (idx == null || idx < 0 || idx >= lyricLines.length) return;

    seekAudioWithMv(
      ref,
      ref.read(playerProvider.notifier),
      lyricLines[idx].timeMs / 1000.0,
    );

    _draggingIndexTimer?.cancel();
    setPageState(() {
      _draggingIndex = null;
      _userInteracted = false;
    });
    _autoScrollToActiveLine(force: true);
  }

  String _draggingTimeLabel() {
    final idx = _draggingIndex;
    if (idx == null || idx < 0 || idx >= lyricLines.length) return '00:00';
    final s = lyricLines[idx].timeMs / 1000.0;
    final m = s ~/ 60;
    final sec = (s % 60).floor();
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  Future<void> _fetchLyrics() async {
    final item = widget.current;
    if (item == null) return;
    if (_loadedPath == item.path && lyricLines.isNotEmpty) return;

    final token = ++_fetchGen;
    final cached = lyricsCache[item.path];
    if (cached != null && cached.isNotEmpty) {
      if (mounted && token == _fetchGen) {
        setPageState(() {
          _loading = false;
          _loadedPath = item.path;
          lyricLines = cached;
        });
        _reportRomaji();
        _lastActiveIndex = -1;
        _renderActiveIndex = -1;
        _pendingCenterJump = true;
        _autoScrollToActiveLine(force: true);
      }
      return;
    }

    if (mounted && token == _fetchGen) {
      setPageState(() {
        _loading = true;
        _loadedPath = item.path;
      });
    }

    try {
      String jsonStr = '';

      // cloud:// 曲目 isOnline 恒为 false（仅插件/直链源为 true），
      // 必须显式加入，否则网盘曲目永远走本地 DB 分支拿不到内嵌歌词
      if (item.isOnline || item.path.startsWith('cloud://')) {
        final repoLines = await ref
            .read(lyricsRepositoryProvider)
            .fetchLyrics(item);
        final viewLines = lyricLinesToViewItems(repoLines);
        if (viewLines.isNotEmpty && mounted && token == _fetchGen) {
          cacheLyrics(item.path, viewLines);
          setPageState(() {
            lyricLines = viewLines;
            _loading = false;
          });
          _reportRomaji();
          _lastActiveIndex = -1;
          _renderActiveIndex = -1;
          _pendingCenterJump = true;
          _autoScrollToActiveLine(force: true);
          return;
        }
      } else {
        jsonStr = await ref
            .read(lyricsRepositoryProvider)
            .lyricsPayloadJsonForPath(item.path);
        // 本地导入曲目（SAF content URI）DB 查不到内嵌歌词，回落导入期
        // 提取的原文
        if ((jsonStr.isEmpty || jsonStr == 'null') &&
            (item.localLyricsRaw?.trim().isNotEmpty ?? false)) {
          jsonStr = await ref
              .read(lyricsRepositoryProvider)
              .parseRawLyricsJson(item.localLyricsRaw!);
        }
      }

      if (jsonStr.isNotEmpty && jsonStr != 'null') {
        final parsed = await compute(parseLyricLinesJson, jsonStr);
        final lines = await compute(normalizeLyricLineBoundaries, parsed);

        if (lines.isNotEmpty && mounted && token == _fetchGen) {
          cacheLyrics(item.path, lines);
          setPageState(() {
            lyricLines = lines;
            _loading = false;
          });
          _reportRomaji();
          _lastActiveIndex = -1;
          _renderActiveIndex = -1;
          _pendingCenterJump = true;
          _autoScrollToActiveLine(force: true);
          return;
        }
      }

      if (mounted && token == _fetchGen) {
        setPageState(() {
          lyricLines = [];
          _loading = false;
        });
        _reportRomaji();
      }
    } catch (_) {
      if (mounted && token == _fetchGen) {
        setPageState(() {
          lyricLines = [];
          _loading = false;
        });
        _reportRomaji();
      }
    }
  }

  void _reportRomaji() {
    final has = lyricLines.any((l) => l.romaji != null && l.romaji!.isNotEmpty);
    if (has != _hasRomaji) {
      _hasRomaji = has;
      widget.onRomajiAvailable(has);
    }
  }

  int _activeIndexFor(double pos) {
    final curMs = ((pos - _offsetMs / 1000.0) * 1000).toInt();
    int activeIndex = -1;
    for (int i = 0; i < lyricLines.length; i++) {
      if (lyricLines[i].timeMs <= curMs) {
        activeIndex = i;
      } else {
        break;
      }
    }
    return activeIndex;
  }

  void _tryPendingCenterJump() {
    if (_userInteracted) return;
    if (lyricLines.isEmpty || !_scrollCtrl.hasClients) return;
    final idx = _activeIndexFor(_displayPos);
    final viewport = _scrollCtrl.position.viewportDimension;
    if (viewport <= 0) return;
    final layout = _lineLayouts[idx];
    if (layout == null) {
      if (idx >= 0 && lyricLines.length > 1) {
        final maxScroll = _scrollCtrl.position.maxScrollExtent;
        final target = (maxScroll * idx / (lyricLines.length - 1)).clamp(
          0.0,
          maxScroll,
        );
        if ((target - _scrollCtrl.offset).abs() >= 1) {
          _scrollCtrl.jumpTo(target);
        }
      }
      _pendingCenterFallback?.cancel();
      _pendingCenterFallback = Timer(const Duration(milliseconds: 500), () {
        if (mounted) {
          _pendingCenterJump = false;
          _pendingCenterFallback = null;
        }
      });
      return;
    }
    _pendingCenterJump = false;
    _pendingCenterFallback?.cancel();
    _pendingCenterFallback = null;
    _lastActiveIndex = idx;
    final target = (layout.$1 + layout.$2 / 2 - viewport / 2).clamp(
      0.0,
      _scrollCtrl.position.maxScrollExtent,
    );
    if ((target - _scrollCtrl.offset).abs() >= 1) {
      _scrollCtrl.jumpTo(target);
    }
  }

  void _autoScrollToActiveLine({bool force = false}) {
    if (lyricLines.isEmpty || !_scrollCtrl.hasClients) return;
    if (_userInteracted && !force) return;

    if (_pendingCenterJump && !force) {
      _tryPendingCenterJump();
      return;
    }

    final curMs = ((_displayPos - _offsetMs / 1000.0) * 1000).toInt();

    int activeIndex = 0;
    for (int i = 0; i < lyricLines.length; i++) {
      if (lyricLines[i].timeMs <= curMs) {
        activeIndex = i;
      } else {
        break;
      }
    }

    if (activeIndex == _lastActiveIndex && !force) return;
    final prevIndex = _lastActiveIndex;
    _lastActiveIndex = activeIndex;

    final maxScroll = _scrollCtrl.position.maxScrollExtent;
    final viewport = _scrollCtrl.position.viewportDimension;

    double targetOffset;
    final layout = _lineLayouts[activeIndex];
    if (layout != null && viewport > 0) {
      targetOffset = layout.$1 + layout.$2 / 2 - viewport / 2;
    } else {
      targetOffset =
          maxScroll *
          (activeIndex / (lyricLines.length > 1 ? (lyricLines.length - 1) : 1));
    }
    targetOffset = targetOffset.clamp(0.0, maxScroll);

    final isPlaying = ref.read(playerProvider).isPlaying;
    if (force || !isPlaying || _userInteracted || activeIndex <= prevIndex) {
      _cancelPull();
    } else if (layout != null) {
      _beginPull(activeIndex, targetOffset - _scrollCtrl.offset, viewport);
    }

    final current = _scrollCtrl.offset;
    if (!force && (targetOffset - current).abs() < 1) return;

    _scrollCtrl.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 550),
      curve: _pullActive
          ? Curves.easeOutQuad
          : const Cubic(0.40, 0.10, 0.00, 1.00),
    );
  }
}
