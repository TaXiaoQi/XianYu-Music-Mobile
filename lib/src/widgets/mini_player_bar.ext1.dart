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

  void _onChromeFrameChanged() {
    if (!mounted) return;
    _updateSnapBackdrop();
  }

  LiquidGlassQuality _readQuality() =>
      ref.read(settingsProvider).valueOrNull?.liquidGlassQuality ??
      LiquidGlassQuality.medium;

  void _scheduleSnapCheck() {
    if (_snapCheckScheduled) return;
    _snapCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _snapCheckScheduled = false;
      if (!mounted) return;
      _syncSnapGeometry();
    });
  }

  /// 位置/尺寸/旋转/材质档位变化后按当前几何重裁快照条带，并安排 chrome
  /// 补抓——滚动补帧区域由 mini 条当前位置决定，帧本身也须跟上
  void _syncSnapGeometry() {
    final ro = _glassMeasureKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) {
      return;
    }
    final global = ro.localToGlobal(Offset.zero) & ro.size;
    if (global.isEmpty) return;
    final sigma = xianyuBackdropBlurOf(_readQuality());
    if (global == _snapGlobal && sigma == _snapSigma) return;
    _updateSnapBackdrop();
    // 隐式位移动画/拖动中几何逐帧变化：继续在每帧后复核直到稳定
    _scheduleSnapCheck();
    schedule();
  }

  void _dropSnapBackdrop() {
    final old = _snapTex;
    final hadSnap = old != null || !_snapRect.isEmpty;
    _snapTex = null;
    _snapRect = Rect.zero;
    _snapDpr = 0;
    if (hadSnap && mounted) _setState(() {});
    if (old != null) {
      // 两帧延迟释放（口径同更新路径与 chrome 帧链：paint/raster 可能
      // 仍持旧引用）
      SchedulerBinding.instance.addPostFrameCallback((_) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          disposeImageSafe(old);
        });
      });
    }
  }

  /// chrome 帧常驻 backdrop 裁剪条生产：从最新缓存帧裁出本面屏幕区域
  /// （外扩模糊采样余量）预模糊成小图。调用沿 = 帧更新沿（帧侧 50ms 滚动
  /// 节流/落定补抓/冷启动首抓）+ 本面位置/尺寸/档位变化沿。mini 条在 UI
  /// 缩放子树外，屏幕矩形与帧区域同口径（外层逻辑坐标）
  void _updateSnapBackdrop() {
    final ro = _glassMeasureKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) {
      return;
    }
    final global = ro.localToGlobal(Offset.zero) & ro.size;
    if (global.isEmpty) return;
    // 本面 blur sigma 与 LiquidGlassSurface 同源（液态材质档位）；非 build
    // 路径用 read，避免在监听/帧回调中 watch 依赖
    final sigma = xianyuBackdropBlurOf(_readQuality());
    final geomSame = global == _snapGlobal && sigma == _snapSigma;
    _snapGlobal = global;
    _snapSigma = sigma;
    final frame = chromeGlassFrame.value;
    final frameRegion = frame?.region;
    if (frame == null ||
        !imageAlive(frame.image) ||
        (frameRegion != null && frameRegion.isEmpty)) {
      // 帧失效（换页签清帧/尚未抓到）：旧条带是上一稳态内容，宁缺勿错，
      // 清空走实时/兜底路径，待新帧到达再恢复
      _dropSnapBackdrop();
      return;
    }
    final frameBounds = frameRegion != null
        ? frameRegion.intersect(Offset.zero & frame.logicalSize)
        : Offset.zero & frame.logicalSize;
    if (frameBounds.isEmpty) {
      _dropSnapBackdrop();
      return;
    }
    final frameOrigin = frameRegion?.topLeft ?? Offset.zero;
    // 外扩余量：blur 在裁剪边缘向外读透明产生暗边——外扩带把伪影推出
    // 玻璃矩形（shader 折射向内采样，玻璃矩形内读不到外扩带）
    final pad = sigma * 2 + 12.0;
    // 与帧有效范围求交（整屏帧边界 = logicalSize；区域帧 = frameRegion），
    // 防止贴边 mini 条外扩带越出源图产生透明/暗边
    final clipped = global.inflate(pad).intersect(frameBounds);
    if (clipped.isEmpty || clipped.width < 4 || clipped.height < 4) {
      _dropSnapBackdrop();
      return;
    }
    final dpr = frame.dpr;
    final w = (clipped.width * dpr).round();
    final h = (clipped.height * dpr).round();
    if (w <= 0 || h <= 0) return;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        frame.image,
        Rect.fromLTWH(
          (clipped.left - frameOrigin.dx) * dpr,
          (clipped.top - frameOrigin.dy) * dpr,
          clipped.width * dpr,
          clipped.height * dpr,
        ),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()
          ..filterQuality = FilterQuality.medium
          // 裁剪条为物理分辨率画布（无变换），sigma 须乘 dpr 才与 live
          // 路径 BackdropFilterLayer 的逻辑 sigma 观感一致
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma * dpr,
            sigmaY: sigma * dpr,
          ),
      );
      // Picture 用完即弃（toImageSync 产物已驻留 GPU，光栅不依赖录制
      // 记录）：不 dispose 会在滚动 50ms 高频生产下堆积原生资源
      final picture = recorder.endRecording();
      final ui.Image img;
      try {
        img = picture.toImageSync(w, h);
      } finally {
        picture.dispose();
      }
      assert(() {
        _dbgSnaps++;
        if (_dbgSnaps <= 3 || _dbgSnaps % 30 == 0) {
          AppLog.debug(
            'glass-diag',
            '[mini-bar-snap] strip#$_dbgSnaps clipped=$clipped dpr=$dpr '
                'frame=${frame.image.width}x${frame.image.height} '
                'frameRegion=${frame.region} global=$global sigma=$sigma',
          );
        }
        return true;
      }());
      final old = _snapTex;
      _setState(() {
        _snapTex = img;
        _snapRect = clipped;
        _snapDpr = dpr;
      });
      if (old != null) {
        // 两帧延迟释放（口径同 chrome 帧链：paint 可能仍持旧引用）
        SchedulerBinding.instance.addPostFrameCallback((_) {
          SchedulerBinding.instance.addPostFrameCallback((_) {
            disposeImageSafe(old);
          });
        });
      }
    } catch (_) {
      // 同几何下生产失败保留旧条，无条时 surface 回退实时路径；
      // 位置/档位已变时旧条已错位，必须清掉等下一帧
      if (!geomSame) _dropSnapBackdrop();
    }
  }
}
