part of 'xianyu_glass.dart';

class _LiquidBacking extends SingleChildRenderObjectWidget {
  const _LiquidBacking({
    required this.shader,
    required this.radius,
    required this.refract,
    required this.chroma,
    required this.blurSigma,
    required this.backgroundColor,
    required this.specular,
    required this.edgeAmount,
    required this.saturation,
    required this.depthEffect,
    this.dropletLens,
    this.frozen,
    this.fadeBlend = 1.0,
    this.bootBlend = 1.0,
    this.freshBackdrop = false,
    this.solidOnly = false,
    this.useChromeFrame = false,
    this.frozenIsChromeFrame = false,
    this.frozenChromeRegion,
    this.frozenDpr = 0,
  });

  final ui.FragmentShader shader;
  final double radius;
  final double refract;
  final double chroma;
  final double blurSigma;
  final Color backgroundColor;
  final double specular;
  final double edgeAmount;
  final double saturation;
  final double depthEffect;

  /// 水滴透镜（底栏液态导航专用）：null=关闭
  final GlassDropletLens? dropletLens;

  final ui.Image? frozen;

  final double fadeBlend;

  /// 首烘渐显：0=兜底观感（液态参数归零），1=完整液态
  final double bootBlend;

  final bool freshBackdrop;

  final bool solidOnly;

  final bool useChromeFrame;

  final bool frozenIsChromeFrame;

  /// _frozen 为 chrome 缓存帧时该帧的抓取区域（null=整屏）
  final Rect? frozenChromeRegion;

  /// _frozen 对应缓存帧的抓取 dpr：src 映射必须用帧自己的 dpr，
  /// 不能用本地 MediaQuery 的（UI 缩放时两者不同，见 _paintChromeFrame）
  final double frozenDpr;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return RenderLiquidBacking(
      shader: shader,
      radius: radius,
      refract: refract,
      chroma: chroma,
      blurSigma: blurSigma,
      backgroundColor: backgroundColor,
      specular: specular,
      edgeAmount: edgeAmount,
      saturation: saturation,
      depthEffect: depthEffect,
      dropletLens: dropletLens,
      frozen: frozen,
      fadeBlend: fadeBlend,
      bootBlend: bootBlend,
      freshBackdrop: freshBackdrop,
      solidOnly: solidOnly,
      useChromeFrame: useChromeFrame,
      frozenIsChromeFrame: frozenIsChromeFrame,
      frozenChromeRegion: frozenChromeRegion,
      dpr: MediaQuery.devicePixelRatioOf(context),
      // 采样坐标基准必须用真实视图 dpr：UI 缩放（FittedBox）会让内层
      // MediaQuery 的 dpr 被乘上缩放系数，而 localToGlobal 已包含缩放、
      // backdrop 纹理又是真实物理分辨率——用假 dpr 会让采样偏移随坐标
      // 距离线性放大（顶栏微偏、底栏大偏）
      viewDpr: View.of(context).devicePixelRatio,
      frozenDpr: frozenDpr,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLiquidBacking renderObject,
  ) {
    renderObject
      ..shader = shader
      ..radius = radius
      ..refract = refract
      ..chroma = chroma
      ..blurSigma = blurSigma
      ..backgroundColor = backgroundColor
      ..specular = specular
      ..edgeAmount = edgeAmount
      ..saturation = saturation
      ..depthEffect = depthEffect
      ..dropletLens = dropletLens
      ..frozen = frozen
      ..bootBlend = bootBlend
      ..freshBackdrop = freshBackdrop
      ..solidOnly = solidOnly
      ..useChromeFrame = useChromeFrame
      ..frozenIsChromeFrame = frozenIsChromeFrame
      ..frozenChromeRegion = frozenChromeRegion
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context)
      ..viewDpr = View.of(context).devicePixelRatio
      ..frozenDpr = frozenDpr;
  }
}

class RenderLiquidBacking extends RenderBox {
  RenderLiquidBacking({
    required ui.FragmentShader shader,
    required double radius,
    required double refract,
    required double chroma,
    required double blurSigma,
    required Color backgroundColor,
    required double specular,
    required double edgeAmount,
    required double saturation,
    required double depthEffect,
    GlassDropletLens? dropletLens,
    required ui.Image? frozen,
    required double fadeBlend,
    double bootBlend = 1.0,
    required bool freshBackdrop,
    required bool solidOnly,
    required bool useChromeFrame,
    required bool frozenIsChromeFrame,
    Rect? frozenChromeRegion,
    required double dpr,
    required double viewDpr,
    double frozenDpr = 0,
  }) : _shader = shader,
       _radius = radius,
       _refract = refract,
       _chroma = chroma,
       _blurSigma = blurSigma,
       _backgroundColor = backgroundColor,
       _specular = specular,
       _edgeAmount = edgeAmount,
       _saturation = saturation,
       _depthEffect = depthEffect,
       _dropletLens = dropletLens,
       _frozen = frozen,
       _fadeBlend = fadeBlend,
       _bootBlend = bootBlend,
       _freshBackdrop = freshBackdrop,
       _solidOnly = solidOnly,
       _useChromeFrame = useChromeFrame,
       _frozenIsChromeFrame = frozenIsChromeFrame,
       _frozenChromeRegion = frozenChromeRegion,
       _devicePixelRatio = dpr,
       _viewDpr = viewDpr,
       _frozenDpr = frozenDpr;

  ui.FragmentShader _shader;
  ui.FragmentShader get shader => _shader;
  set shader(ui.FragmentShader value) {
    if (_shader == value) return;
    _shader = value;
    markNeedsPaint();
  }

  double _radius;
  double get radius => _radius;
  set radius(double value) {
    if (_radius == value) return;
    _radius = value;
    markNeedsPaint();
  }

  double _refract;
  double get refract => _refract;
  set refract(double value) {
    if (_refract == value) return;
    _refract = value;
    markNeedsPaint();
  }

  double _chroma;
  double get chroma => _chroma;
  set chroma(double value) {
    if (_chroma == value) return;
    _chroma = value;
    markNeedsPaint();
  }

  double _blurSigma;
  double get blurSigma => _blurSigma;
  set blurSigma(double value) {
    if (_blurSigma == value) return;
    _blurSigma = value;
    markNeedsPaint();
  }

  Color _backgroundColor;
  Color get backgroundColor => _backgroundColor;
  set backgroundColor(Color value) {
    if (_backgroundColor == value) return;
    _backgroundColor = value;
    markNeedsPaint();
  }

  double _specular;
  double get specular => _specular;
  set specular(double value) {
    if (_specular == value) return;
    _specular = value;
    markNeedsPaint();
  }

  double _edgeAmount;
  double get edgeAmount => _edgeAmount;
  set edgeAmount(double value) {
    if (_edgeAmount == value) return;
    _edgeAmount = value;
    markNeedsPaint();
  }

  double _saturation;
  double get saturation => _saturation;
  set saturation(double value) {
    if (_saturation == value) return;
    _saturation = value;
    markNeedsPaint();
  }

  double _depthEffect;
  double get depthEffect => _depthEffect;
  set depthEffect(double value) {
    if (_depthEffect == value) return;
    _depthEffect = value;
    markNeedsPaint();
  }

  GlassDropletLens? _dropletLens;
  GlassDropletLens? get dropletLens => _dropletLens;
  set dropletLens(GlassDropletLens? value) {
    if (_dropletLens == value) return;
    _dropletLens = value;
    markNeedsPaint();
  }

  ui.Image? _frozen;
  ui.Image? get frozen => _frozen;
  set frozen(ui.Image? value) {
    if (_frozen == value) return;
    _frozen = value;
    markNeedsPaint();
  }

  double _fadeBlend;
  double get fadeBlend => _fadeBlend;
  set fadeBlend(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    if (_fadeBlend == v) return;
    _fadeBlend = v;
    markNeedsPaint();
  }

  // 首烘渐显：0=兜底观感（液态参数归零），1=完整液态
  double _bootBlend = 1.0;
  double get bootBlend => _bootBlend;
  set bootBlend(double value) {
    final v = value.clamp(0.0, 1.0).toDouble();
    if (_bootBlend == v) return;
    _bootBlend = v;
    markNeedsPaint();
  }

  bool _freshBackdrop;
  bool get freshBackdrop => _freshBackdrop;
  set freshBackdrop(bool value) {
    if (_freshBackdrop == value) return;
    _freshBackdrop = value;
    markNeedsPaint();
  }

  bool _solidOnly = false;
  bool get solidOnly => _solidOnly;
  set solidOnly(bool value) {
    if (_solidOnly == value) return;
    _solidOnly = value;
    markNeedsPaint();
  }

  bool _useChromeFrame = false;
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

  bool _frozenIsChromeFrame = false;
  bool get frozenIsChromeFrame => _frozenIsChromeFrame;
  set frozenIsChromeFrame(bool value) {
    if (_frozenIsChromeFrame == value) return;
    _frozenIsChromeFrame = value;
    markNeedsPaint();
  }

  // _frozen 为 chrome 缓存帧时该帧的抓取区域（逻辑坐标；null=整屏）。
  // 滚动补帧只抓 chrome 面并集区域，源矩形换算须减去区域原点，与图像
  // 成对更新（State 侧 adopt 时随 _frozen 一起赋值）
  Rect? _frozenChromeRegion;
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

  double uiTime = 0;

  double _devicePixelRatio;
  double get devicePixelRatio => _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  /// 真实视图 dpr（不受 UI 缩放 MediaQuery 覆盖影响）：采样原点与
  /// 全屏物理尺寸的换算基准。localToGlobal 与 backdrop 纹理都在真实
  /// 坐标系里，只有面自身局部尺寸（FittedBox 内逻辑值）才用缩放 dpr
  double _viewDpr;
  double get viewDpr => _viewDpr;
  set viewDpr(double value) {
    if (_viewDpr == value) return;
    _viewDpr = value;
    markNeedsPaint();
  }

  /// 当前 _frozen 缓存帧的抓取 dpr（chrome 帧裁剪 src 映射用）
  double _frozenDpr = 0;
  double get frozenDpr => _frozenDpr;
  set frozenDpr(double value) {
    if (_frozenDpr == value) return;
    _frozenDpr = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  Size get _screenSize {
    final root = owner?.rootNode;
    if (root is RenderView) return root.size;
    return size;
  }

  final LayerHandle<BackdropFilterLayer> _blurHandle =
      LayerHandle<BackdropFilterLayer>();
  final LayerHandle<BackdropFilterLayer> _shaderHandle =
      LayerHandle<BackdropFilterLayer>();
  // 快照模式专用层（非 backdrop）：shader 转采整屏快照纹理，合成期
  // 零 backdrop 物化
  final LayerHandle<ImageFilterLayer> _snapShaderHandle =
      LayerHandle<ImageFilterLayer>();
  final LayerHandle<ClipPathLayer> _clipHandle = LayerHandle<ClipPathLayer>();

  ui.ImageFilter? _cachedBlurFilter;
  double _cachedBlurSigma = -1;

  @override
  void performLayout() {
    size = constraints.biggest;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    // 仅缓存帧面登记：登记表供转场裁剪（_paintChromeFrame）查表与抓帧
    // 遍历登记原点，不画缓存帧的实例（播放条 alwaysLive 满血、播放页
    // 液态等）登记无意义，白耗每次抓帧的 localToGlobal——从离屏缓存
    // 体系摘出
    if (_useChromeFrame) {
      registerChromeFace(this);
    }
    globalScrollOffset.addListener(_onScrollChanged);
    globalScrollTick.addListener(_onScrollTick);
    globalIsTransitioning.addListener(_onTransitionBlurSync);
    globalIsTabSwitching.addListener(_onTransitionBlurSync);
    _liveUseShader =
        !globalIsTransitioning.value && !globalIsTabSwitching.value;
  }

  @override
  void detach() {
    if (_useChromeFrame) {
      unregisterChromeFace(this);
    }
    globalScrollOffset.removeListener(_onScrollChanged);
    globalScrollTick.removeListener(_onScrollTick);
    globalIsTransitioning.removeListener(_onTransitionBlurSync);
    globalIsTabSwitching.removeListener(_onTransitionBlurSync);
    super.detach();
  }

  // 转场/换页中 shader 降级开关（由 _onTransitionBlurSync 维护）
  bool _liveUseShader = true;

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

  /// 最近一次真实 paint 时刻：ripple tick 以此判定实例可见性——keepAlive
  /// 页签的 offstage 实例（PageView 缓存页）attached 但不被绘制，若仍
  /// 逐 tick markNeedsPaint，访问页签越多隐藏重采样实例越多的累积型卡顿
  /// （主页左右滑动越滑越卡根因）。paint 是可见性的地面真值。
  DateTime _lastPaintAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 400ms 内未被绘制视为不可见（66ms ripple 步进下 = 连续 6 个 tick 无
  /// 重绘；可见实例每帧都被 paint，不会误伤）
  bool get recentlyPainted =>
      DateTime.now().difference(_lastPaintAt) <
      const Duration(milliseconds: 400);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    _lastPaintAt = DateTime.now();
    final frozen = _frozen;
    final fade = _fadeBlend;
    // 转场降级窗口（_liveUseShader=false）：shader 采样失效，但 chrome
    // 缓存帧是上次正常合成的液态输出——直接画自己区域的裁剪即可复现
    // 上次观感，无任何采样。优先级最高（覆盖兜底/交叉淡入分支）。
    // 弹窗打开中不裁帧：帧里烘的旧 chrome 文字会与实时文字叠成重影
    if (_useChromeFrame &&
        !_liveUseShader &&
        !globalModalOpen.value &&
        _chromeFrameUsable()) {
      // 判空后二次读取：抓帧侧在滚动/换页沿可能把 value 置 null，
      // `!` 直取会在 paint 期抛空断言（每帧重绘时即每帧一条）
      final frame = chromeGlassFrame.value;
      if (frame == null) {
        _paintLive(context, offset);
        return;
      }
      if (_paintChromeFrame(
        context,
        offset,
        frame.image,
        region: frame.region,
        frameDpr: frame.dpr,
      )) {
        return;
      }
      // 缓存帧裁剪不可用（见 _paintChromeFrame 内守卫）时退回实时渲染，
      // 宁可短暂毛玻璃也不把转场中的脏坐标烙进采样
      _paintLive(context, offset);
      return;
    }
    if (frozen != null && fade > 0.001) {
      if (fade >= 0.999) {
        _paintFrozen(context, offset, frozen);
      } else {
        _paintCrossfade(context, offset, frozen, fade);
      }
    } else {
      // 所有实例（含未验证新实例）实时渲染，与毛玻璃行为对齐：毛玻璃
      // 全程无守卫、实时采样 backdrop，转场从不出问题——因为快照层
      // 的 live 子树恒定完整渲染，backdrop 任何时刻都有内容可采。此前的
      // transitionSolid（transitioning && !snapshotReady）会把整个转场打成
      // 纯色块：globalSnapshotReady 只在「img 上屏且 moving」的 build 里置
      // true，而 capture 普遍晚于动画结束（debug 首帧阻塞下必然如此），
      // pop 又从 dismissed 起步 moving 恒 false——ready 转场中恒 false，
      // 任何一次被迫重绘都会把静态帧换成色块并因静默一直挂到转场结束。
      // 未验证新实例不再画不透明实底（色块阶段可见），而是走同一条
      // live 路径的纯 blur+tint 兜底，shader 由 _paintLive 内部禁用
      _paintLive(context, offset);
    }
  }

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

  void _paintLive(
    PaintingContext context,
    Offset offset, {
    BackingOverlayCallback? overlay,
  }) {
    if (!attached) return;
    final dpr = _devicePixelRatio;
    final screen = _screenSize;

    final globalPos = localToGlobal(Offset.zero);
    // 采样原点用真实视图 dpr：localToGlobal 已包含 FittedBox 缩放，
    // backdrop 纹理是真实物理分辨率——用缩放 dpr 会双重缩放，偏移随
    // 坐标距离线性放大
    final glassOrigin = Offset(
      globalPos.dx * _viewDpr,
      globalPos.dy * _viewDpr,
    );
    // 面尺寸在 FittedBox 内的逻辑值，物理尺寸 = 逻辑 × 缩放 dpr
    final glassSize = Size(size.width * dpr, size.height * dpr);

    final bg = _backgroundColor;

    // 转场窗口 blur 层静默：BackdropFilter 采样在合成期逐帧重执行，
    // 转场动画每帧 backdrop 变化 = 每帧全量 blur（设置页 3 个新液态
    // 实例的兜底 blur+chrome 条兜底不可用面，是「我的→设置」push 转
    // 场中段 raster 卡主源；毛玻璃链路有 blurBudget 转场降级而此处
    // 恒全量，同场景毛玻璃流畅液态掉帧即此差异）。动画中 blur+tint
    // 与半透明 tint 平涂不可分辨，降级为纯 tint；落定沿
    // _onTransitionBlurSync 重绘自动恢复。chromeFrame 实例已在 paint
    // 入口走缓存帧裁剪，不进此路径
    final skipBlur = !_liveUseShader;

    // 转场静默窗口的快照模式：整屏合成帧（chrome_glass_frame 静默沿抓取，
    // 含上一稳态的玻璃外观与模糊背板）替代 live backdrop——转场期
    // ImageFilter.shader 的 backdrop 采样在部分 Impeller 设备上失效（整段
    // 色块），此前降级为纯 tint 平涂 =「转场掉玻璃效果」；快照模式下
    // shader 改采静态纹理（uSnapOn=1，BiliPai 转场快照模糊同构），液态
    // 折射照常输出、内容定格在切页前，合成期零 backdrop 依赖
    final snapImage = skipBlur ? globalGlassSnapshot : null;
    final snapshotMode =
        snapImage != null &&
        !_solidOnly &&
        globalGlassSnapshotDpr == _viewDpr &&
        (iconSamplerPlaceholder != null || _dropletLens?.iconImage != null);

    final forceFresh = _freshBackdrop || globalIsDragging.value;
    final targetSigma = _blurSigma;
    _cachedBlurFilter = forceFresh
        ? cheapBackdropBlurFresh(targetSigma)
        : (_cachedBlurFilter != null && _cachedBlurSigma == targetSigma
              ? _cachedBlurFilter!
              : cheapBackdropBlur(targetSigma));
    _cachedBlurSigma = targetSigma;
    final BackdropFilterLayer? blurLayer;
    if (skipBlur) {
      _blurHandle.layer = null;
      blurLayer = null;
    } else {
      // retained 层复用（RenderAnimatedOpacity 同款官方模式）：层实例跨
      // 帧保活，sigma 未变时不新建——此前每 paint new BackdropFilterLayer
      // 迫使引擎逐帧重建该子树；复用后仅 filter 引用更新，合成器沿用
      // 同一层的采样缓存。sigma 变化/上一帧被静默摘除时才重建
      var layer = _blurHandle.layer;
      if (layer == null || _cachedBlurSigma != targetSigma) {
        layer = BackdropFilterLayer();
      }
      layer.filter = _cachedBlurFilter!;
      _blurHandle.layer = layer;
      blurLayer = layer;
    }

    // 与 shader SDF/rim/内容裁剪四方同款：超椭圆连续曲率。胶囊指数取
    // n=2（退化圆），非胶囊恒 2.2（与 appSquirclePath 同公式，见
    // squircle.dart 的曲率标定注释）
    final shortest = math.min(size.width, size.height);
    // 胶囊/超大半径钳到半短边再传 shader（复刻旧 RRect 自动钳制语义）：
    // radius 999 原值传给 SDF 会让零线远在玻璃外（sd≈-2.8k），折射带
    // 整圈失效——「液态感消失」；钳到半短边后 SDF 恰为 stadium，边带
    // 折射在胶囊上恢复生效
    final effRadius = math.min(_radius, shortest / 2);
    final squircleN = effRadius >= shortest / 2 - 0.5 ? 2.0 : 2.2;
    final clipPath = squircleGlassPath(Offset.zero & size, _radius);

    final a = bg.a;
    final refractPx =
        math.min(_refract, math.min(size.width, size.height) * 0.375) * dpr;
    // 转场中降级为纯 blur（毛玻璃路径）：转场动画里 ImageFilter.shader
    // 的 backdrop 采样在部分设备/Impeller 上失效——毛玻璃同场景正常、
    // 液态玻璃整段色块。合成期会拿 retained 的旧 shader 层持续产出坏帧，
    // 所以必须由 _onTransitionBlurSync 在边沿重绘换层。
    // 未验证实例（_solidOnly）一律禁 shader：backdrop 未经烘焙确认，
    // 裸采样有闪黑风险；纯 blur（毛玻璃路径）无此风险——不透明实底
    // 兜底由此替换为 blur+tint 兜底，首烘完成后才启用液态 shader。
    // 占位图未就绪时同样禁 shader：ImageFilter.shader 校验要求采样器 1
    // 已绑定（占位图失败会抛 "missing a sampler uniform"），回退纯 blur
    final useShader =
        _liveUseShader &&
        !_solidOnly &&
        (iconSamplerPlaceholder != null || _dropletLens?.iconImage != null);
    // 首烘渐显：boot=0 时液态参数归零、观感与兜底 blur+tint 一致，
    // 1.0 为完整液态；平面 tint 以 (1-boot) 反向退场与 shader 内 tint
    // 接力（总 tint 恒定），折射/高光/边缘平滑浮现——替代烘焙完成的
    // 下一帧突变。不可用 opacity 包 shader：saveLayer 内采样黑底
    final boot = _bootBlend;
    // 水滴透镜 uniform：快照几何为逻辑屏幕坐标（与 glassOrigin 同一
    // localToGlobal 坐标系），乘 viewDpr 转物理像素；深度/边带随首烘
    // boot 渐显。null 时 radius=0 → shader 透镜关闭，其余实例不受影响
    final lens = _dropletLens;
    final lensCx = (lens?.center.dx ?? 0.0) * _viewDpr;
    final lensCy = (lens?.center.dy ?? 0.0) * _viewDpr;
    final lensR = (lens?.radius ?? 0.0) * _viewDpr;
    final lensDepth = (lens?.depth ?? 0.0) * boot;
    final lensBand = (lens?.band ?? 0.0) * _viewDpr * boot;
    final lensRefract = (lens?.refract ?? 0.0) * _viewDpr * boot;
    final lensChroma = lens?.chroma ?? 0.0;
    // 快照模式走非 backdrop 的 ImageFilterLayer：shader 不采样 backdrop
    // （uSnapTex 全屏快照），合成期不再物化 backdrop 纹理——静默窗口
    // 的逐实例 backdrop 采样成本同布归零；uImage 绑定 child 层内容但
    // 快照分支不读它
    final ContainerLayer? shaderLayer;
    if (useShader || snapshotMode) {
      _shader
        // 全屏物理尺寸用真实视图 dpr（backdrop 纹理的真实分辨率）
        ..setFloat(0, screen.width * _viewDpr)
        ..setFloat(1, screen.height * _viewDpr)
        ..setFloat(2, globalScrollOffset.value)
        ..setFloat(3, refractPx * boot)
        ..setFloat(4, _chroma)
        ..setFloat(5, 0.0)
        ..setFloat(6, bg.r * a * boot)
        ..setFloat(7, bg.g * a * boot)
        ..setFloat(8, bg.b * a * boot)
        ..setFloat(9, a * boot)
        ..setFloat(10, _specular * boot)
        ..setFloat(11, effRadius * dpr)
        ..setFloat(12, glassOrigin.dx)
        ..setFloat(13, glassOrigin.dy)
        ..setFloat(14, glassSize.width)
        ..setFloat(15, glassSize.height)
        ..setFloat(
          16,
          math.min(_edgeAmount, math.min(size.width, size.height) * 0.42) *
              dpr *
              boot,
        )
        ..setFloat(17, 1.0 + (_saturation - 1.0) * boot)
        ..setFloat(18, _depthEffect * boot)
        ..setFloat(19, uiTime)
        ..setFloat(20, squircleN.toDouble())
        // 水滴透镜（槽 21-27，见 xianyu_liquid.frag）
        ..setFloat(21, lensCx)
        ..setFloat(22, lensCy)
        ..setFloat(23, lensR)
        ..setFloat(24, lensDepth)
        ..setFloat(25, lensBand)
        ..setFloat(26, lensRefract)
        ..setFloat(27, lensChroma)
        // 栏内容捕获纹理（槽 28-32，采样器 1）：Xianyu tabsBackdrop 等价
        // 物，透镜折射「整个底部栏」的图标供给。逻辑屏幕坐标统一乘 viewDpr
        ..setFloat(
          28,
          lens != null && lens.iconImage != null && lens.iconSize.width > 0
              ? 1.0
              : 0.0,
        )
        ..setFloat(29, (lens?.iconOrigin.dx ?? 0.0) * _viewDpr)
        ..setFloat(30, (lens?.iconOrigin.dy ?? 0.0) * _viewDpr)
        ..setFloat(31, (lens?.iconSize.width ?? 0.0) * _viewDpr)
        ..setFloat(32, (lens?.iconSize.height ?? 0.0) * _viewDpr)
        // 槽 35 tint 动态反色：栏面壳走 uBackgroundColor 栏面 tint，恒关
        ..setFloat(35, 0.0)
        // 槽 47 快照模式开关（转场静默窗口：uImage 改读采样器 3 的整屏
        // 合成快照，见 xianyu_liquid.frag tapRGB 分支）
        ..setFloat(47, snapshotMode ? 1.0 : 0.0);
      // 释放竞态守卫：透镜纹理（栏内容捕获/快照图）替换后旧图两帧延迟
      // 释放，极端时序下 paint 仍持已释放引用——debug 下 setImageSampler
      // 断言「Image has been disposed」（painting.dart 6490，真机点击
      // 换页 toast）。绑定前逐个校验，disposed 视同缺失走兜底链
      ui.Image? alive(ui.Image? img) => imageAlive(img) ? img : null;
      // 采样器 1 永久绑定：引擎 ValidateImageFilter 要求索引 ≥1 的采样器
      // 非 null（索引 0 由引擎绑 backdrop），纹理未捕获时绑占位图；
      // uIconOn 只认真实图标纹理，占位图不会被采样
      final hasIconTex =
          lens != null &&
          alive(lens.iconImage) != null &&
          lens.iconSize.width > 0;
      // 兜底纹理链：占位图缺失（预热失败）时回退栏内容捕获图——
      // useShader/snapshotMode 守卫通过时本链恒非 null。若直接
      // 用可空的 iconSamplerPlaceholder，槽 2/3 会漏绑，引擎
      // ValidateImageFilter 每帧抛 "missing a sampler uniform"（真机
      // 红屏：mini 条/底栏玻璃面整块报错）
      final fallbackTex =
          alive(iconSamplerPlaceholder) ?? alive(_dropletLens?.iconImage);
      final iconTex = hasIconTex ? lens.iconImage : fallbackTex;
      if (iconTex != null) {
        _shader.setImageSampler(1, iconTex);
      }
      // 采样器 2（页面原始内容纹理）：栏面壳实例不喂页面纹理（槽 37-41
      // 保持默认 0 = uPageOn 关），仅绑占位图满足引擎校验
      if (fallbackTex != null) {
        _shader.setImageSampler(2, fallbackTex);
      }
      // 采样器 3（整屏合成快照）：快照模式下的折射背板。所有已声明采样
      // 器在两种模式下都必须非 null（引擎 ValidateImageFilter），快照
      // 缺失时绑兜底纹理（uSnapOn=0 不会采样）
      final snapTex = snapshotMode ? snapImage : fallbackTex;
      if (snapTex != null) {
        _shader.setImageSampler(3, snapTex);
      }
      if (snapshotMode) {
        // 快照模式：非 backdrop 的 ImageFilterLayer——shader 只读采样
        // 器 3（整屏快照），合成期零 backdrop 物化；uImage（child 层）
        // 不参与采样。同时清掉 live 的 BackdropFilterLayer（retained
        // 残留会在合成期持续物化 backdrop）
        _shaderHandle.layer = null;
        _snapShaderHandle.layer =
            (_snapShaderHandle.layer ?? ImageFilterLayer())
              ..imageFilter = ui.ImageFilter.shader(_shader);
        shaderLayer = _snapShaderHandle.layer;
      } else {
        _snapShaderHandle.layer = null;
        shaderLayer = _shaderHandle.layer =
            (_shaderHandle.layer ?? BackdropFilterLayer())
              ..filter = ui.ImageFilter.shader(_shader);
      }
    } else {
      _shaderHandle.layer = null;
      _snapShaderHandle.layer = null;
      shaderLayer = null;
    }
    _clipHandle.layer = context.pushClipPath(
      needsCompositing,
      offset,
      Offset.zero & size,
      clipPath,
      (context, offset) {
        if (forceFresh) {
          final parity = (uiTime * 1000).toInt().isEven;
          context.canvas.drawRect(
            offset.translate(size.width / 2, size.height / 2) &
                const Size(1, 1),
            Paint()
              ..color = (parity ? Colors.black : Colors.white).withValues(
                alpha: 1 / 255,
              ),
          );
        }
        void paintFlatTint(PaintingContext context, Offset offset) {
          // 兜底面 tint：未验证实例全强度（shader 关闭，boot 不参与）；
          // 首烘渐显期以 (1-boot) 反向退场，与 shader 内 tint 接力使
          // 总 tint 恒定；已烘焙实例的非渐显态不画（与原行为一致）。
          // 转场静默窗口：纯 tint 平涂补位；快照模式下 shader 已输出
          // 玻璃面（底色混合在 shader 内），平涂归零——液态观感保持
          final flatTint = skipBlur
              ? (snapshotMode ? 0.0 : 1.0)
              : (_solidOnly ? 1.0 : (useShader ? 1.0 - boot : 0.0));
          if (flatTint > 0.001) {
            context.canvas.drawRect(
              offset & size,
              Paint()
                ..color = _backgroundColor.withValues(
                  alpha: _backgroundColor.a * flatTint,
                ),
            );
          }
        }

        if (blurLayer != null) {
          context.pushLayer(blurLayer, paintFlatTint, offset);
        } else {
          paintFlatTint(context, offset);
        }
        if (shaderLayer != null) {
          context.pushLayer(shaderLayer, (context, offset) {}, offset);
        }
        overlay?.call(context, offset);
      },
    );
  }

  @override
  void dispose() {
    _blurHandle.layer?.filter = ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    _shaderHandle.layer?.filter = ui.ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    _snapShaderHandle.layer?.imageFilter = ui.ImageFilter.blur(
      sigmaX: 0,
      sigmaY: 0,
    );
    _blurHandle.layer = null;
    _shaderHandle.layer = null;
    _snapShaderHandle.layer = null;
    _clipHandle.layer = null;
    _cachedBlurFilter = null;
    super.dispose();
  }
}
