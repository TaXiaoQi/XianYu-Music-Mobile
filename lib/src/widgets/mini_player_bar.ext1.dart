part of 'mini_player_bar.dart';

extension _MiniPlayerBarStatePart1 on _MiniPlayerBarState {
  bool get _isLandscape =>
      MediaQuery.sizeOf(context).width >=
      MediaQuery.sizeOf(context).height * 1.05;

  /// 位置固定（外观设置「mini播放条」分组）：开启后不可拖拽、固定在该
  /// 方向记忆的拖放位置（无记忆则默认位）。仅宿主 mini 条生效；播放页
  /// 内嵌条（onPanUpdate 外接）有自己的拖拽展开语义，不受此开关约束
  bool get _posLocked {
    if (widget.onPanUpdate != null) return false;
    final s = ref.read(settingsProvider).valueOrNull;
    return (_isLandscape
        ? (s?.miniBarLockLandscape ?? false)
        : (s?.miniBarLockPortrait ?? false));
  }

  double get _barH {
    final v = ref.read(settingsProvider).valueOrNull?.landscapeBarSize ?? 1;
    return _isLandscape ? _MiniPlayerBarState._barHeights[v.clamp(0, 3)] : 58.0;
  }

  double get _barWidth {
    final w = MediaQuery.sizeOf(context).width;
    if (!_isLandscape) return w - 36.0;
    // 档位宽度倍率比高度略陡：换档横向长度变化更可感
    final v = ref.read(settingsProvider).valueOrNull?.landscapeBarSize ?? 1;
    const widthFactors = [0.85, 1.0, 1.28, 1.62];
    final scaled = math.min(w * 0.55, 520.0) * widthFactors[v.clamp(0, 3)];
    return math.min(scaled, w - 12.0);
  }

  double get _defaultLeft {
    final w = MediaQuery.sizeOf(context).width;
    if (!_isLandscape) return 18.0;
    final barW = _barWidth;
    return ((w - barW) / 2.0).clamp(6.0, math.max(6.0, w - barW - 6.0));
  }

  double get _defaultTop {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final batchLift = ref.read(batchBarLiftProvider);
    return size.height - padding.bottom - _barH - 12.0 - batchLift;
  }

  Offset _clampToPageGeometry(Offset p) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final barW = _barWidth;
    final barH = _barH;
    const minLeft = 6.0;
    final maxLeft = size.width - barW - 6.0;
    final minTop = padding.top + 6.0;
    const bottomInset = 12.0;
    final batchLift = ref.read(batchBarLiftProvider);
    final maxTop =
        size.height - padding.bottom - barH - bottomInset - batchLift;
    return Offset(
      p.dx.clamp(minLeft, maxLeft > minLeft ? maxLeft : minLeft),
      p.dy.clamp(minTop, maxTop > minTop ? maxTop : minTop),
    );
  }

  void _onRouteChanged() {
    if (mounted) _setState(() {});
  }

  void _syncSpin({
    required bool isPlaying,
    required bool resolving,
    required String path,
  }) {
    if (path != _lastSpinPath) {
      _spin.stop();
      _spin.value = 0;
      _lastSpinPath = path;
      if (isPlaying && !resolving) _spin.repeat();
      return;
    }
    if (isPlaying && !resolving && !_spin.isAnimating) {
      _spin.repeat();
    } else if ((!isPlaying || resolving) && _spin.isAnimating) {
      _spin.stop();
    }
  }

  void _updateCoverTarget() {
    final ctx = _coverKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _coverRect = box.localToGlobal(Offset.zero) & box.size;

    final fp = _targetProvider;
    if (widget.registerTarget) {
      final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
      if (!isCurrent) {
        if (fp != null) {
          ref.read(flyingCoverProvider).unregisterTarget(fp);
          _targetProvider = null;
        }
      } else {
        _targetProvider ??= () {
          final c = _coverKey.currentContext;
          final b = c?.findRenderObject() as RenderBox?;
          if (b == null || !b.hasSize || !b.attached) return _coverRect;
          return b.localToGlobal(Offset.zero) & b.size;
        };
        ref.read(flyingCoverProvider).registerTarget(_targetProvider!);
      }
    } else if (fp != null) {
      ref.read(flyingCoverProvider).unregisterTarget(fp);
      _targetProvider = null;
    }

    _syncReturnRegistration();
  }

  void _syncReturnRegistration() {
    // 返回目标（PredictiveCoverReturn.targetRect）由 MiniPlayerOverlay 宿主
    // 常驻注册（跟手拖拽位置）：条子树在播放页打开期间会被整树卸载
    // （_barGone），注册挂在子树里会在手势飞回时全部清空、落进左下兜底
    final internal = widget.onPanUpdate == null;
    if (!internal) return;
    if (playerOpenNotifier.value) {
      final s = _returnSourceProvider;
      if (s != null) {
        ref.read(predictiveCoverReturnProvider).unregisterSource(s);
        _returnSourceProvider = null;
      }
      return;
    }
    final provider = _returnSourceProvider ??= () => _coverRect;
    final c = ref.read(playerProvider).current;
    ref
        .read(predictiveCoverReturnProvider)
        .registerSource(
          songPath: c?.path,
          networkUrl: c?.coverUrl,
          rectProvider: provider,
        );
  }

  void _defaultPanUpdate(DragUpdateDetails d) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final barW = _barWidth;
    final barH = _barH;
    const minLeft = 6.0;
    final maxLeft = size.width - barW - 6.0;
    final minTop = padding.top + 6.0;
    const bottomInset = 12.0;
    final batchLift = ref.read(batchBarLiftProvider);
    final maxTop =
        size.height - padding.bottom - barH - bottomInset - batchLift;
    final current = _pos ?? Offset(_defaultLeft, _defaultTop);
    _setState(() {
      _pos = Offset(
        (current.dx + d.delta.dx).clamp(minLeft, maxLeft),
        (current.dy + d.delta.dy).clamp(minTop, maxTop),
      );
    });
  }

  void _defaultPanEnd(DragEndDetails d) {
    final current = _pos ?? Offset(_defaultLeft, _defaultTop);
    final defaultPos = Offset(_defaultLeft, _defaultTop);
    if ((current - defaultPos).distance < 60.0) {
      _setState(() => _pos = null);
    }
    // 记忆（含持久化）当前方向拖放位；贴近默认位时记 null 回默认
    MiniBarPositionStore.set(_isLandscape, _pos);
  }

  void _handlePanStart(DragStartDetails d) {
    setGlobalDragging(true);
    widget.onPanStart?.call(d);
  }

  void _handlePanUpdate(DragUpdateDetails d) {
    if (widget.onPanUpdate != null) {
      widget.onPanUpdate!(d);
    } else {
      _defaultPanUpdate(d);
    }
  }

  void _handlePanEnd(DragEndDetails d) {
    releaseGlobalDragging();
    if (widget.onPanEnd != null) {
      widget.onPanEnd!(d);
    } else {
      _defaultPanEnd(d);
    }
    // 拖拽期间 chrome 抓帧被门控拦截，松手后补抓一帧让滚动条带覆盖
    // mini 条新位置（裁剪条随位置重裁，帧区域须同步跟上）
    schedule();
  }

  void _handlePanCancel() {
    releaseGlobalDragging();
    widget.onPanCancel?.call();
    schedule();
  }
}
