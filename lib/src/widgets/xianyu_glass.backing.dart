part of 'xianyu_glass.dart';

class _LiquidBacking extends SingleChildRenderObjectWidget {
  const _LiquidBacking({
    super.key,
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

  double _radius;

  double _refract;

  double _chroma;

  double _blurSigma;

  Color _backgroundColor;

  double _specular;

  double _edgeAmount;

  double _saturation;

  double _depthEffect;

  GlassDropletLens? _dropletLens;

  ui.Image? _frozen;

  double _fadeBlend;

  // 首烘渐显：0=兜底观感（液态参数归零），1=完整液态
  double _bootBlend = 1.0;

  bool _freshBackdrop;

  bool _solidOnly = false;

  bool _useChromeFrame = false;

  bool _frozenIsChromeFrame = false;

  // _frozen 为 chrome 缓存帧时该帧的抓取区域（逻辑坐标；null=整屏）。
  // 滚动补帧只抓 chrome 面并集区域，源矩形换算须减去区域原点，与图像
  // 成对更新（State 侧 adopt 时随 _frozen 一起赋值）
  Rect? _frozenChromeRegion;

  double uiTime = 0;

  double _devicePixelRatio;

  /// 真实视图 dpr（不受 UI 缩放 MediaQuery 覆盖影响）：采样原点与
  /// 全屏物理尺寸的换算基准。localToGlobal 与 backdrop 纹理都在真实
  /// 坐标系里，只有面自身局部尺寸（FittedBox 内逻辑值）才用缩放 dpr
  double _viewDpr;

  /// 当前 _frozen 缓存帧的抓取 dpr（chrome 帧裁剪 src 映射用）
  double _frozenDpr = 0;

  @override
  bool get alwaysNeedsCompositing => true;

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

  /// 最近一次真实 paint 时刻：ripple tick 以此判定实例可见性——keepAlive
  /// 页签的 offstage 实例（PageView 缓存页）attached 但不被绘制，若仍
  /// 逐 tick markNeedsPaint，访问页签越多隐藏重采样实例越多的累积型卡顿
  /// （主页左右滑动越滑越卡根因）。paint 是可见性的地面真值。
  DateTime _lastPaintAt = DateTime.fromMillisecondsSinceEpoch(0);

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
