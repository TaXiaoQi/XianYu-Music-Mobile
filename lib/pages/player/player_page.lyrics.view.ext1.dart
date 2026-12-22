part of 'player_page.lyrics.view.dart';

extension _LyricsViewStatePart1 on LyricsViewState {
  bool get _blurSteady =>
      !_userInteracted &&
      DateTime.now().millisecondsSinceEpoch >= _blurSteadyAtMs;

  void _enterBlurTransition() {
    _blurSteadyAtMs = DateTime.now().millisecondsSinceEpoch + 700;
    _blurSteadyTimer?.cancel();
    _blurSteadyTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setPageState(() {});
    });
  }

  String _blurSnapshotKey(
    int index,
    double sigma,
    double mainFont,
    int widthBucket,
  ) {
    return '${widget.current?.path}|$index|s${sigma.toStringAsFixed(1)}'
        '|f${mainFont.toStringAsFixed(1)}|w$widthBucket'
        '|t${_showTranslation ? 1 : 0}|r${_showRomaji ? 1 : 0}'
        '|a${_align.index}';
  }

  BlurredLineSnapshot? _findFallbackSnapshot(
    int index,
    double sigma,
    double mainFont,
    int widthBucket,
  ) {
    final pathPrefix = '${widget.current?.path}|$index|';
    final tail =
        '|f${mainFont.toStringAsFixed(1)}|w$widthBucket'
        '|t${_showTranslation ? 1 : 0}|r${_showRomaji ? 1 : 0}'
        '|a${_align.index}';
    BlurredLineSnapshot? best;
    var bestDiff = 1.5;
    for (final entry in _blurSnapshots.entries) {
      final k = entry.key;
      if (!k.startsWith(pathPrefix) || !k.endsWith(tail)) continue;
      final parts = k.split('|');
      if (parts.length < 3) continue;
      final s = double.tryParse(parts[2].substring(1));
      if (s == null) continue;
      final diff = (s - sigma).abs();
      if (diff <= bestDiff) {
        bestDiff = diff;
        best = entry.value;
      }
    }
    return best;
  }

  void _scheduleBlurCapture(int index, String key, double sigma) {
    if (_blurCapturing.contains(key)) return;
    _blurCapturing.add(key);
    _blurCaptureQueue.add(
      BlurCaptureTask(index: index, key: key, sigma: sigma),
    );
    _pumpBlurCaptures();
  }

  void _pumpBlurCaptures() {
    if (_blurCapturePumping || !mounted) return;
    if (_blurCaptureQueue.isEmpty) return;
    _blurCapturePumping = true;
    final task = _blurCaptureQueue.removeAt(0);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await _captureBlurLine(task);
      } finally {
        _blurCapturePumping = false;
        if (mounted && _blurCaptureQueue.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _pumpBlurCaptures(),
          );
        }
      }
    });
  }

  Future<void> _captureBlurLine(BlurCaptureTask task) async {
    if (!mounted || !_blurSteady) return;
    final gk = _blurBoundaryKeys[task.index];
    final boundary =
        gk?.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null ||
        !boundary.attached ||
        !boundary.hasSize ||
        // debugNeedsPaint 是 debug-only API（release 下内部 late 未初始
        // 化，一读即抛 LateInitializationError），必须用 kDebugMode 短路。
        (kDebugMode && boundary.debugNeedsPaint)) {
      return;
    }
    final dpr = MediaQuery.devicePixelRatioOf(
      context,
    ).clamp(1.0, 2.0).toDouble();
    final ui.Image raw;
    try {
      raw = await boundary.toImage(pixelRatio: dpr);
    } catch (_) {
      return;
    }
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImage(
      raw,
      Offset.zero,
      Paint()
        ..imageFilter = ImageFilter.blur(
          sigmaX: task.sigma,
          sigmaY: task.sigma,
        ),
    );
    final picture = recorder.endRecording();
    final blurred = await picture.toImage(raw.width, raw.height);
    raw.dispose();
    picture.dispose();
    if (!mounted) {
      blurred.dispose();
      return;
    }
    while (_blurSnapshots.length >= LyricsViewState._blurSnapshotCap) {
      _blurSnapshots.remove(_blurSnapshots.keys.first)?.dispose();
    }
    _blurSnapshots.remove(task.key)?.dispose();
    _blurSnapshots[task.key] = BlurredLineSnapshot(
      image: blurred,
      width: boundary.size.width,
      height: boundary.size.height,
    );
    if (mounted) setPageState(() {});
  }

  void _clearBlurSnapshots() {
    _blurSteadyTimer?.cancel();
    _blurCaptureQueue.clear();
    _blurCapturePumping = false;
    for (final s in _blurSnapshots.values) {
      s.dispose();
    }
    _blurSnapshots.clear();
    _blurCapturing.clear();
    _blurBoundaryKeys.clear();
  }

  void _beginPull(int anchor, double distancePx, double viewport) {
    if (distancePx <= 1 || viewport <= 0) {
      _cancelPull();
      return;
    }
    _pullActive = true;
    _pullAnchor = anchor;
    _pullDistance = distancePx;
    _pullOffsets.clear();
    final ratio = (distancePx.abs() / viewport).clamp(0.0, 1.0);
    _pullDelayMs = (50 + ratio * (4 - 50)).round();
    _pullWatch
      ..reset()
      ..start();
  }

  void _cancelPull() {
    if (!_pullActive && _pullOffsets.isEmpty) return;
    _pullActive = false;
    _pullOffsets.clear();
    _pullRevision.value++;
  }

  void _advancePull() {
    if (!_pullActive) return;
    const durationMs = 550;
    final t = _pullWatch.elapsedMilliseconds;
    final globalE = pullEase(t / durationMs);
    final contribution = _pullDistance * globalE;
    var changed = _pullOffsets.isNotEmpty;
    var previous = 0.0;
    for (var i = _pullAnchor + 1; i <= _pullAnchor + 16; i++) {
      if (i >= lyricLines.length) break;
      final startMs = _pullDelayMs * (i - _pullAnchor);
      double offset;
      if (t < startMs) {
        offset = contribution;
      } else {
        final itemE = pullEase((t - startMs) / durationMs);
        offset = (contribution - _pullDistance * itemE).clamp(
          0.0,
          double.infinity,
        );
      }
      final clamped = math.max(offset, previous);
      previous = clamped;
      if (_pullOffsets[i] != clamped) {
        _pullOffsets[i] = clamped;
        changed = true;
      }
    }
    if (t >= durationMs + _pullDelayMs * 16) {
      _pullActive = false;
      _pullOffsets.clear();
      changed = true;
    }
    if (changed) _pullRevision.value++;
  }

  void _onPositionChanged(double next) {
    final isPlaying = ref.read(playerProvider).isPlaying;
    final jumped = (next - _displayPos).abs() > 1.2;
    anchorPos = next;
    anchorWatch.reset();
    if (jumped) {
      _recenterTimer?.cancel();
      _userInteracted = false;
      _displayPos = next;
      playbackProgress.value = next;
      _autoScrollToActiveLine(force: true);
    } else if (!isPlaying) {
      _displayPos = next;
      playbackProgress.value = next;
    }
    _syncTicker();
    _autoScrollToActiveLine();
    final idx = _activeIndexFor(_displayPos);
    if (idx != _renderActiveIndex) {
      _prevActiveIndex = _renderActiveIndex;
      _renderActiveIndex = idx;
      _enterBlurTransition();
      if (mounted) setPageState(() {});
    }
  }

  void _onTick(Duration _) {
    _advancePull();
    final next = anchorPos + anchorWatch.elapsedMilliseconds / 1000.0;
    if ((next - _displayPos).abs() < 0.002) return;
    _displayPos = next;
    playbackProgress.value = next;
    _autoScrollToActiveLine();
    final idx = _activeIndexFor(_displayPos);
    if (idx != _renderActiveIndex) {
      _prevActiveIndex = _renderActiveIndex;
      _renderActiveIndex = idx;
      if (mounted) setPageState(() {});
    }
  }

  void _syncTicker() {
    final st = ref.read(playerProvider);
    final shouldRun = st.isPlaying && widget.visible;
    if (shouldRun && !ticker.isActive) {
      anchorPos = st.position;
      _displayPos = anchorPos;
      playbackProgress.value = anchorPos;
      _pendingCenterJump = true;
      _pendingCenterFallback?.cancel();
      anchorWatch
        ..reset()
        ..start();
      ticker.start();
    } else if (!shouldRun && ticker.isActive) {
      ticker.stop();
      anchorWatch.stop();
      if (!st.isPlaying) {
        _displayPos = anchorPos;
        playbackProgress.value = anchorPos;
        _cancelPull();
      }
    }
  }

  void _onUserScrollStart() {
    _recenterTimer?.cancel();
    _cancelPull();
    if (!_userInteracted) {
      setPageState(() {
        _userInteracted = true;
      });
    }
  }

  void _scheduleAutoRecenter() {
    _recenterTimer?.cancel();
    _recenterTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted && _userInteracted) {
        _recenterToActiveLine();
      }
    });
  }

  void _recenterToActiveLine() {
    _recenterTimer?.cancel();
    if (mounted) {
      setPageState(() {
        _userInteracted = false;
      });
      _enterBlurTransition();
      _autoScrollToActiveLine(force: true);
    }
  }

  // ==================== 拖动选行播放 ====================

  void _onLineMeasured(int index, double viewportDy, double height) {
    if (!mounted) return;
    _lineLayouts[index] = (viewportDy + _scrollCtrl.offset, height);
    if (_pendingCenterJump &&
        !_userInteracted &&
        index == _activeIndexFor(_displayPos)) {
      _tryPendingCenterJump();
    }
  }
}
