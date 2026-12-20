part of 'xianyu_glass.dart';

extension RenderLiquidBackingPart1 on RenderLiquidBacking {
  ui.FragmentShader get shader => _shader;

  set shader(ui.FragmentShader value) {
    if (_shader == value) return;
    _shader = value;
    markNeedsPaint();
  }

  double get radius => _radius;

  set radius(double value) {
    if (_radius == value) return;
    _radius = value;
    markNeedsPaint();
  }

  double get refract => _refract;

  set refract(double value) {
    if (_refract == value) return;
    _refract = value;
    markNeedsPaint();
  }

  double get chroma => _chroma;

  set chroma(double value) {
    if (_chroma == value) return;
    _chroma = value;
    markNeedsPaint();
  }

  double get blurSigma => _blurSigma;

  set blurSigma(double value) {
    if (_blurSigma == value) return;
    _blurSigma = value;
    markNeedsPaint();
  }

  Color get backgroundColor => _backgroundColor;

  set backgroundColor(Color value) {
    if (_backgroundColor == value) return;
    _backgroundColor = value;
    markNeedsPaint();
  }

  double get specular => _specular;

  set specular(double value) {
    if (_specular == value) return;
    _specular = value;
    markNeedsPaint();
  }

  double get edgeAmount => _edgeAmount;

  set edgeAmount(double value) {
    if (_edgeAmount == value) return;
    _edgeAmount = value;
    markNeedsPaint();
  }

  double get saturation => _saturation;

  set saturation(double value) {
    if (_saturation == value) return;
    _saturation = value;
    markNeedsPaint();
  }

  double get depthEffect => _depthEffect;

  set depthEffect(double value) {
    if (_depthEffect == value) return;
    _depthEffect = value;
    markNeedsPaint();
  }

  GlassDropletLens? get dropletLens => _dropletLens;

  set dropletLens(GlassDropletLens? value) {
    if (_dropletLens == value) return;
    _dropletLens = value;
    markNeedsPaint();
  }

  ui.Image? get frozen => _frozen;

  set frozen(ui.Image? value) {
    if (_frozen == value) return;
    _frozen = value;
    markNeedsPaint();
  }

  double get fadeBlend => _fadeBlend;

  set fadeBlend(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    if (_fadeBlend == v) return;
    _fadeBlend = v;
    markNeedsPaint();
  }

  double get bootBlend => _bootBlend;

  set bootBlend(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    if (_bootBlend == v) return;
    _bootBlend = v;
    markNeedsPaint();
  }

  bool get freshBackdrop => _freshBackdrop;

  set freshBackdrop(bool value) {
    if (_freshBackdrop == value) return;
    _freshBackdrop = value;
    markNeedsPaint();
  }

  bool get solidOnly => _solidOnly;

  set solidOnly(bool value) {
    if (_solidOnly == value) return;
    _solidOnly = value;
    markNeedsPaint();
  }

  bool get useChromeFrame => _useChromeFrame;

  set useChromeFrame(bool value) {
    if (_useChromeFrame == value) return;
    _useChromeFrame = value;
    // 登记状态随开关同步：缓存帧面进出登记表与 attach/detach 口径一致
    if (attached) {
      value ? registerChromeFace(this) : unregisterChromeFace(this);
    }
    markNeedsPaint();
  }

  bool get frozenIsChromeFrame => _frozenIsChromeFrame;

  set frozenIsChromeFrame(bool value) {
    if (_frozenIsChromeFrame == value) return;
    _frozenIsChromeFrame = value;
    markNeedsPaint();
  }

  Rect? get frozenChromeRegion => _frozenChromeRegion;

  set frozenChromeRegion(Rect? value) {
    if (_frozenChromeRegion == value) return;
    _frozenChromeRegion = value;
    markNeedsPaint();
  }

  // chrome 缓存帧当前是否可用作本面的裁剪源：
  // 存在、抓帧 dpr 与真实视图 dpr 一致（抓帧侧用真实 dpr）、抓帧逻辑
  // 尺寸与当前屏一致（旋转/分屏后失效）
  bool _chromeFrameUsable() {
    final frame = chromeGlassFrame.value;
    if (frame == null) return false;
    if ((frame.dpr - _viewDpr).abs() > 0.01) return false;
    final screen = _screenSize;
    if ((frame.logicalSize.width - screen.width).abs() > 0.5 ||
        (frame.logicalSize.height - screen.height).abs() > 0.5) {
      return false;
    }
    return true;
  }

  double get devicePixelRatio => _devicePixelRatio;

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  double get viewDpr => _viewDpr;

  set viewDpr(double value) {
    if (_viewDpr == value) return;
    _viewDpr = value;
    markNeedsPaint();
  }

  double get frozenDpr => _frozenDpr;

  set frozenDpr(double value) {
    if (_frozenDpr == value) return;
    _frozenDpr = value;
    markNeedsPaint();
  }

  Size get _screenSize {
    final root = owner?.rootNode;
    if (root is RenderView) return root.size;
    return size;
  }

  void _onTransitionBlurSync() {
    // 转场边沿必须各重绘一次：即使 Dart 侧不重绘，retained 的旧图层树
    // 每帧仍会在合成期重新采样 backdrop——转场动画中 ImageFilter.shader
    // 的 backdrop 采样在部分设备/Impeller 上失效（毛玻璃普通 blur 同场景
    // 正常，液态玻璃整段色块且因静态帧"不更新"）。上升沿换纯 blur 层
    // （=毛玻璃路径，已验证可用），下降沿恢复 shader。
    // 换页横移（PageView 拖拽/点按）同口径：此前的口径只静默重绘、
    // retained shader 层仍逐帧重采样 backdrop（安卓 GPU 硬扛无感），iOS
    // Impeller/Metal 上全屏背板 shader 采样每帧全量执行是首页横移掉帧
    // 主源——横移窗口与路由转场同语言降级（chromeFrame 面画缓存帧裁剪、
    // 页内面纯 tint 平涂），落定沿恢复
    _liveUseShader =
        !globalIsTransitioning.value && !globalIsTabSwitching.value;
    markNeedsPaint();
  }

  void _onScrollChanged() {
    // 转场中完全静默：滚动信号（含转场动画/IME 视口变化驱动）持续到来
    // 时若每帧 markNeedsPaint，静态帧被反复重绘、兜底 blur+tint 每帧生效，
    // 玻璃条整段失去静态帧——静默才能让旧 layer 静态帧真正保留。
    // 换页滑动（PageView）同口径：retained 层由合成器持续采样 backdrop
    if (globalIsTransitioning.value || globalIsTabSwitching.value) return;
    if (_frozen == null) markNeedsPaint();
  }

  void _onScrollTick() {
    // 转场中保帧（同上）：滚动信号来自 IME 弹起等视口变化，
    // 炸图/重绘都会破坏静态帧
    // 换页滑动同口径静默：chrome 面的帧模式切换由 State 层首拍处理，
    // 这里不再逐帧 markNeedsPaint（每帧重建 blur+shader 两层 backdrop
    // 是换页卡顿主源）
    if (globalIsTransitioning.value || globalIsTabSwitching.value) return;
    // chrome 缓存帧保留：滚动中玻璃改画帧裁剪（帧由抓帧侧低频刷新），
    // 只有普通烘焙图才需要炸图切实时渲染
    if (_frozen != null && !_frozenIsChromeFrame) {
      _frozen = null;
      _fadeBlend = 0;
    }
    // chrome 缓存帧纯帧显示稳态（fade=1）：画面恒定——帧只在抓帧侧
    // ~20Hz 刷新，换帧路径（State._onChromeFrameChanged）自带重绘；
    // 滚动 tick 逐帧 markNeedsPaint 会让全部 chrome 面在滚动/换页窗口
    // 每帧重建 squircle 裁剪+裁剪图层（paint 输出逐帧相同），是首页
    // 横移掉帧主源之一，稳态直接跳过
    if (_frozen != null && _frozenIsChromeFrame && _fadeBlend >= 0.999) {
      return;
    }
    // offstage 实例（keepAlive 页签缓存页）不驱动重绘：滚动信号全局广播，
    // 隐藏页实例逐帧 markNeedsPaint 是滑动窗口累积型开销（同 ripple tick
    // 的 recentlyPainted 门控口径）
    if (!recentlyPainted) return;
    markNeedsPaint();
  }

  /// 400ms 内未被绘制视为不可见（66ms ripple 步进下 = 连续 6 个 tick 无
  /// 重绘；可见实例每帧都被 paint，不会误伤）
  bool get recentlyPainted =>
      DateTime.now().difference(_lastPaintAt) <
      const Duration(milliseconds: 400);

  /// 画缓存帧中本面区域的裁剪。返回 false 表示本次不应画缓存帧
  /// （原点未登记且正处于转场/换页中），调用方应退回实时渲染。
  ///
  /// 采样原点只信抓帧时登记的静止布局位置（chromeFaceStaticOrigin）：
  /// 新挂载的面登记表为 null 时，若在转场中现测 localToGlobal，会被
  /// 壳层 ±0.25W 平移与 AnimatedScale 0.92 的祖先变换污染——且转场
  /// 上升沿刻意不触发重绘，这个脏坐标会被永久复用，表现为折射内容
  /// 随页面不同向右/右下偏移。静止时现测无变换污染，可以安全回退。
  bool _paintChromeFrame(
    PaintingContext context,
    Offset offset,
    ui.Image image, {
    double alpha = 1.0,
    Rect? region,
    required double frameDpr,
  }) {
    // src 原点必须用缓存帧自己的抓取 dpr（真实视图 dpr）：globalPos 是
    // localToGlobal 产物，已含 FittedBox UI 缩放、处于外层逻辑空间——
    // 帧图正是外层空间 × 真实 dpr 的光栅（缓存帧边界在 FittedBox 外）
    final dpr = frameDpr;
    // src 尺寸侧口径不同：面的 size 是缩放子树内的设计空间值（边界包住
    // FittedBox，缩放变换在帧图里），其在帧图中的物理 extent =
    // size × uiScale × frameDpr = size × 本地 MediaQuery dpr。混用真实
    // dpr 会让读区只有真实范围的 1/uiScale、拉伸铺满玻璃矩形——烘焙
    // 内容相对真实控件放大 uiScale 倍、自面左上角位移线性增长（顶栏
    // 微偏、底栏大偏的内容重影；mini 条在缩放子树外不受影响）。
    // uiScale=1 时两 dpr 相等，此口径与旧实现等价
    final sizeDpr = _devicePixelRatio;
    final staticOrigin = chromeFaceStaticOrigin(this);
    if (staticOrigin == null &&
        (globalIsTransitioning.value || globalIsTabSwitching.value)) {
      return false;
    }
    final globalPos =
        (staticOrigin ?? localToGlobal(Offset.zero)) -
        (region?.topLeft ?? Offset.zero);
    final src = Rect.fromLTWH(
      globalPos.dx * dpr,
      globalPos.dy * dpr,
      size.width * sizeDpr,
      size.height * sizeDpr,
    );
    final imgRect = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final clipped = src.intersect(imgRect);
    if (clipped.isEmpty) return false;
    final canvas = context.canvas;
    canvas.save();
    canvas.clipPath(
      squircleGlassPath(offset & size, _radius, radiusScale: 1),
      doAntiAlias: true,
    );
    canvas.drawImageRect(
      image,
      clipped,
      Rect.fromLTWH(
        offset.dx + (clipped.left - src.left) / sizeDpr,
        offset.dy + (clipped.top - src.top) / sizeDpr,
        clipped.width / sizeDpr,
        clipped.height / sizeDpr,
      ),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Colors.white.withValues(alpha: alpha),
    );
    canvas.restore();
    return true;
  }

  void _paintFrozen(PaintingContext context, Offset offset, ui.Image image) {
    // chrome 缓存帧可能是区域图（滚动补帧）：画本面区域裁剪，整图缩进
    // 玻璃矩形会串页。裁剪不可用时直接不画（实时层已在其下），不能走
    // 整图缩进兜底
    if (_frozenIsChromeFrame) {
      _paintChromeFrame(
        context,
        offset,
        image,
        region: _frozenChromeRegion,
        frameDpr: _frozenDpr > 0 ? _frozenDpr : _viewDpr,
      );
      return;
    }
    final rect = offset & size;
    final canvas = context.canvas;
    canvas.save();
    // doAntiAlias: clipPath 默认关闭 AA，玻璃边在曲线上留下 2-3px 硬阶梯
    // （真机放大实测「连续曲率分辨率不够」）——玻璃曲线路径必须 AA 裁剪
    canvas.clipPath(
      Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(_radius))),
      doAntiAlias: true,
    );
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      rect,
      Paint()..filterQuality = FilterQuality.high,
    );
    canvas.restore();
  }

  void _paintCrossfade(
    PaintingContext context,
    Offset offset,
    ui.Image image,
    double fade,
  ) {
    _paintLive(
      context,
      offset,
      overlay: (context, offset) {
        // chrome 缓存帧可能是区域图：叠加必须裁剪到本面区域——原实现把整图
        // 无裁剪画在玻璃原点上，上一页整屏叠在当前页上。裁剪不可用则跳过
        // 叠加（实时层已完整呈现）
        if (_frozenIsChromeFrame) {
          _paintChromeFrame(
            context,
            offset,
            image,
            alpha: fade,
            region: _frozenChromeRegion,
            frameDpr: _frozenDpr > 0 ? _frozenDpr : _viewDpr,
          );
          return;
        }
        final rect = offset & size;
        context.canvas.drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          rect,
          Paint()
            ..filterQuality = FilterQuality.high
            ..color = Colors.white.withValues(alpha: fade),
        );
      },
    );
  }
}
