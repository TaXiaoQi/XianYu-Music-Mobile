import 'ui_image_safe_dispose.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../core/application_logger.dart';
// 顶层水滴下沉机制：纹理类型与底栏通道来自液态水滴效果库
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletTexture, bottomBarDropletChannel;
import '../ui/blur_budget.dart';
import 'chrome_glass_frame.dart';
import '../ui/squircle.dart';
import '../ui/glass_settings.dart';
import 'liquid_wave.dart';
part 'xianyu_glass.backing.dart';
part 'xianyu_glass.rim.dart';
part 'xianyu_glass.backing.ext1.dart';
part 'xianyu_glass.backing.ext2.dart';

typedef BackingOverlayCallback =
    void Function(PaintingContext context, Offset offset);

/// 栏内容捕获纹理（旧名兼容）：实现已下沉液态水滴效果库的
/// DropletTexture——底栏/顶栏水滴共用（底栏液态期间低频 toImage
/// tabRow 喂透镜采样器 1，Xianyu tabsBackdrop 等价物）
typedef NavDropletTabTexture = DropletTexture;

/// 底栏通道纹理槽（旧名兼容）：库内 bottomBarDropletChannel 的
/// 栏内容纹理，顶层 DropletOverlayHost 消费渲染
final navDropletTabTexture = bottomBarDropletChannel.barTexture;

/// 页面原始内容捕获纹理槽（旧名兼容）：app 内容（背景色+页面，不含
/// chrome/玻璃效果）的 RepaintBoundary toImageSync 产物，喂底栏水滴
/// 透镜采样器 2 —— Xianyu materialBackdrop 等价物。null=未捕获
///（uPageOn=0，shader 退回玻璃面分支）
final navDropletPageTexture = bottomBarDropletChannel.pageTexture;

/// ImageFilter.shader 的引擎校验（ReusableFragmentShader::ValidateImageFilter）
/// 要求索引 ≥1 的采样器在创建滤镜前已绑定（索引 0 由引擎绑 backdrop 输入）。
/// 栏内容纹理未捕获时绑定 1×1 透明占位图，保证采样器 1 永不为 null——
/// 漏绑会抛 "missing a sampler uniform"（shader 侧 uIconOn=0 时从不采样
/// 该纹理，占位图无视觉副作用）。main() 在 runApp 前 await 预热
ui.Image? _iconSamplerPlaceholder;
bool _iconPlaceholderPending = false;

Future<void> ensureIconSamplerPlaceholder() async {
  if (_iconSamplerPlaceholder != null || _iconPlaceholderPending) return;
  _iconPlaceholderPending = true;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 1, 1),
      Paint()..color = const Color(0x00000000),
    );
    final picture = recorder.endRecording();
    // toImageSync（纹理驻留 GPU，立即返回句柄）：toImage 读回型在部分
    // Impeller 设备上静默失败（本机真机实证），失败即占位图恒 null，
    // 「占位图恒非空」的全部下游推理（sampler 兜底链等）失真
    final img = picture.toImageSync(1, 1);
    picture.dispose();
    _iconSamplerPlaceholder = img;
  } catch (e) {
    // 占位图创建失败：_paintLive 的 useShader 门回退纯 blur/tint 路径
    // （sampling 兜底链见 backing fallbackTex）；失败必须留痕——静默吞掉
    // 会让「占位图恒非空」的所有下游推理失真（真机排查过一次）
    AppLog.warn('glass', 'iconSamplerPlaceholder 预热失败: $e');
  } finally {
    _iconPlaceholderPending = false;
  }
}

ui.Image? get iconSamplerPlaceholder => _iconSamplerPlaceholder;

/// 水滴透镜参数（逻辑屏幕坐标，backing 统一乘 viewDpr 转物理像素）。
/// 底栏玻璃专用：shader 在该圆内对玻璃面自身采样做放大+边带折射
///（Xianyu LiquidLens 同构），圆外像素不变。null=透镜关闭。
class GlassDropletLens {
  const GlassDropletLens({
    required this.center,
    required this.radius,
    required this.depth,
    required this.band,
    required this.refract,
    required this.chroma,
    this.iconImage,
    this.iconOrigin = Offset.zero,
    this.iconSize = Size.zero,
  });

  /// 水滴圆心（逻辑屏幕坐标）
  final Offset center;

  /// 水滴半径（逻辑像素）
  final double radius;

  /// 全表面放大深度（0..1）
  final double depth;

  /// 边带厚度（逻辑像素）
  final double band;

  /// 边带折射量（逻辑像素）
  final double refract;

  /// 色差强度
  final double chroma;

  /// 栏内容捕获纹理（tabRow 的 RepaintBoundary toImage 产物）。Xianyu
  /// combinedBackdrop（materialBackdrop+tabsBackdrop）的 Flutter 等价物：
  /// 嵌套 backdrop 采不到图标，透镜折射「整个底部栏」必须显式喂纹理。
  /// null=纯玻璃面折射（无图标）。
  final ui.Image? iconImage;

  /// 捕获纹理左上角（逻辑屏幕坐标，与 [center] 同一坐标系）
  final Offset iconOrigin;

  /// 捕获纹理逻辑尺寸（捕获 pixelRatio=viewDpr，物理尺寸=逻辑×viewDpr）
  final Size iconSize;

  @override
  bool operator ==(Object other) =>
      other is GlassDropletLens &&
      other.center == center &&
      other.radius == radius &&
      other.depth == depth &&
      other.band == band &&
      other.refract == refract &&
      other.chroma == chroma &&
      identical(other.iconImage, iconImage) &&
      other.iconOrigin == iconOrigin &&
      other.iconSize == iconSize;

  @override
  int get hashCode => Object.hash(
    center,
    radius,
    depth,
    band,
    refract,
    chroma,
    iconImage,
    iconOrigin,
    iconSize,
  );
}

class XianyuGlass extends StatefulWidget {
  const XianyuGlass({
    super.key,
    required this.radius,
    required this.refract,
    required this.chroma,
    required this.blurSigma,
    required this.backgroundColor,
    required this.specular,
    required this.edgeAmount,
    this.saturation = 1.0,
    this.depthEffect = 0.0,
    this.dropletLens,
    this.alwaysLive = false,
    this.freshBackdrop = false,
    this.useChromeFrame = false,
    required this.child,
  });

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

  final bool alwaysLive;

  final bool freshBackdrop;

  // chrome 缓存帧开关：转场降级窗口（shader 采样失效）改为画整屏缓存帧中
  // 自己区域的裁剪（无采样），落定后交叉淡回实时渲染——液态观感全程连续。
  // 仅 shell 常驻 chrome 条开启（底栏/悬浮顶栏/悬浮搜索条）；
  // 页内玻璃不开启（其转场观感由路由快照保护）
  final bool useChromeFrame;

  final Widget child;

  @override
  State<XianyuGlass> createState() => _XianyuGlassState();
}

class _XianyuGlassState extends State<XianyuGlass>
    with TickerProviderStateMixin {
  ui.FragmentShader? _shader;

  static ui.FragmentProgram? _cachedProgram;
  static Future<ui.FragmentProgram>? _programFuture;

  final GlobalKey _backingKey = GlobalKey();

  ui.Image? _frozen;

  // _frozen 是否为整屏 chrome 缓存帧（决定 frozen 绘制走裁剪还是整图）
  bool _frozenIsChromeFrame = false;

  // _frozen 为 chrome 缓存帧时该帧的抓取区域（null=整屏），与图像成对
  // 更新：滚动补帧只抓 chrome 面并集区域，裁剪源矩形须减区域原点
  Rect? _frozenRegion;

  /// _frozen 对应 chrome 缓存帧的抓取 dpr（裁剪 src 映射基准）
  double _frozenDpr = 0;

  bool _routeTransition = false;

  // adopt 交叉淡回兜底 Timer：异常路径下 fadeBlend 卡住时强制归零
  Timer? _adoptGuard;

  late final AnimationController _fade;

  // boot 恒为 1：取消离屏恒黑首烘后直接使用实时液态 shader（液态参数
  // 不再做 320ms 从 0 到 1 的假渐显）
  late final AnimationController _boot;

  @override
  void initState() {
    super.initState();
    final cached = _cachedProgram;
    if (cached != null) {
      _shader = cached.fragmentShader();
    } else {
      _load();
    }
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: 0,
    );
    _fade.addListener(_onFadeTicked);
    _boot = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
      value: 1,
    );
    _boot.addListener(_onBootTicked);
    globalIsScrolling.addListener(_onGlobalState);
    globalIsTransitioning.addListener(_onTransitionChanged);
    globalIsDragging.addListener(_onGlobalState);
    globalScrollTick.addListener(_onOwnerScrollTick);
    if (widget.useChromeFrame) {
      chromeGlassFrame.addListener(_onChromeFrameChanged);
    }
    _routeTransition = globalIsTransitioning.value;
  }

  void _onTransitionChanged() {
    if (!mounted) return;
    if (_routeTransition == globalIsTransitioning.value) return;
    if (globalIsTransitioning.value) {
      // 转场开始：静默记录，不 setState、不改渲染参数——RepaintBoundary
      // 不重绘，合成器继续使用转场前最后一次正常渲染的 layer（静态帧）。
      // 屏上玻璃观感连续且无采样；任何 toImage 产物一律不参与展示
      _routeTransition = true;
      return;
    }
    setState(() {
      _routeTransition = false;
      // 烘焙图（toImage 离屏采样产物）不可展示：转场结束直接丢图，
      // 恢复实时渲染——此时 backdrop 已就绪，静态帧切 live 观感连续。
      // chrome 缓存帧例外：它是屏上合成产物（非离屏采样），可以展示——
      // 落定后继续画缓存帧，交叉淡回实时渲染，液态观感无缝续展
      final old = _frozen;
      _frozen = null;
      final frame = widget.useChromeFrame ? chromeGlassFrame.value : null;
      if (frame != null) {
        _frozen = frame.image.clone();
        _frozenRegion = frame.region;
        _frozenDpr = frame.dpr;
        _frozenIsChromeFrame = true;
        _fade.value = 1;
        _fade.reverse();
      } else {
        _frozenRegion = null;
        _frozenIsChromeFrame = false;
        _fade.value = 0;
      }
      if (old != null) {
        SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    });
    // adopt 交叉淡回兜底：420ms 后 fade 必须归零回实时渲染。异常路径
    // （监听时序、控制器被抢占）会让 fadeBlend 卡在中间值，缓存帧裁剪
    // 带着旧内容永久叠在实时渲染上（顶/底栏旧页文字残影），且静止抓帧
    // 会把残影烙进新帧自我延续——定时强制归零斩断该循环
    _adoptGuard?.cancel();
    _adoptGuard = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      if (_fade.value > 0) {
        _fade.stop();
        _fade.value = 0;
      }
    });
  }

  void _onOwnerScrollTick() {
    if (!mounted) return;
    // keepAlive 隐藏保活页不被全局滚动信号唤醒重建
    final ro = _backingKey.currentContext?.findRenderObject();
    if (ro is RenderLiquidBacking && !ro.recentlyPainted) return;
    var changed = false;
    // 换页滑动（PageView 整段 320ms）：chrome 面只在首拍切入缓存帧裁剪
    // 模式（无 backdrop 采样），随后整段静默——滚动帧模式依赖的抓帧侧
    // 已被换页门控停掉，逐帧 setState/重建只剩纯开销；其余实例保留
    // retained 层由合成器继续采样，玻璃观感跟随滑动
    if (globalIsTabSwitching.value) {
      if (widget.useChromeFrame &&
          !_routeTransition &&
          (_frozen == null || !_frozenIsChromeFrame)) {
        final frame = chromeGlassFrame.value;
        if (frame != null) {
          final old = _frozen;
          _frozen = frame.image.clone();
          _frozenRegion = frame.region;
          _frozenDpr = frame.dpr;
          _frozenIsChromeFrame = true;
          _fade.stop();
          _fade.value = 1;
          _onFadeTicked();
          changed = true;
          if (old != null) {
            SchedulerBinding.instance.addPostFrameCallback(
              (_) => old.dispose(),
            );
          }
        }
      }
      return;
    }
    // 转场中保图：IME 弹起等视口变化会在转场中产生滚动信号，此时炸图
    // 会让玻璃从烘焙图突变为兜底 blur+tint（跳变）；转场落定后由 resume 接管
    if (!_routeTransition) {
      if (_frozen != null && !_frozenIsChromeFrame) {
        final old = _frozen!;
        _frozen = null;
        _frozenIsChromeFrame = false;
        changed = true;
        SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
      } else if (widget.useChromeFrame) {
        // 滚动中改画 chrome 缓存帧裁剪（无 backdrop 采样）：帧由抓帧侧
        // 50ms 节流低频刷新，透底滞后与液态波动离散化在模糊下无感——
        // 玻璃效果全程在线，滚动中采样成本归零。fadeBlend 拉满=纯帧显示
        final frame = chromeGlassFrame.value;
        if (frame != null && _fade.value < 0.999) {
          final old = _frozen;
          _frozen = frame.image.clone();
          _frozenRegion = frame.region;
          _frozenDpr = frame.dpr;
          _frozenIsChromeFrame = true;
          _fade.stop();
          _fade.value = 1;
          _onFadeTicked();
          changed = true;
          if (old != null) {
            SchedulerBinding.instance.addPostFrameCallback(
              (_) => old.dispose(),
            );
          }
        }
      }
    }
    // RenderLiquidBacking 自身监听 globalScrollTick 按需 markNeedsPaint；
    // 只有 State 持有的模式/缓存帧引用真的变化时才 setState
    if (changed) setState(() {});
  }

  // 滚动中帧模式跟随：抓帧侧低频刷新 chrome 帧后换新图重绘。
  // 只在滚动帧模式稳态（fadeBlend=1）跟随：交叉淡回中换帧会把叠加
  // 内容从旧帧突变为新帧——转场结束 adopt 淡回（420ms）与转场 false
  // 沿安排的 350ms 抓帧几乎必然重叠，帧里透底内容新旧页面不同，
  // 跳变即「切页闪」；fade=0 时帧不显示，换帧无意义
  void _onChromeFrameChanged() {
    if (!mounted || !widget.useChromeFrame) return;
    if (_frozen == null || !_frozenIsChromeFrame) return;
    if (globalIsTransitioning.value) return;
    if (_fade.value < 0.999) return;
    final frame = chromeGlassFrame.value;
    if (frame == null) return;
    final old = _frozen;
    _frozen = frame.image.clone();
    _frozenRegion = frame.region;
    _frozenDpr = frame.dpr;
    setState(() {});
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _onFadeTicked() {
    if (!mounted) return;
    final ro = _backingKey.currentContext?.findRenderObject();
    if (ro is RenderLiquidBacking) ro.fadeBlend = _fade.value;
  }

  void _onBootTicked() {
    if (!mounted) return;
    final ro = _backingKey.currentContext?.findRenderObject();
    if (ro is RenderLiquidBacking) ro.bootBlend = _boot.value;
  }

  Future<void> _load() async {
    try {
      _programFuture ??= ui.FragmentProgram.fromAsset(
        'assets/shaders/xianyu_liquid.frag',
      );
      final program = await _programFuture!;
      _cachedProgram = program;
      if (!mounted) return;
      setState(() {
        _shader = program.fragmentShader();
      });
    } catch (e) {
      AppLog.debug('ui', '加载液态玻璃着色器失败: $e');
    }
  }

  @override
  void dispose() {
    globalIsScrolling.removeListener(_onGlobalState);
    globalIsTransitioning.removeListener(_onTransitionChanged);
    globalIsDragging.removeListener(_onGlobalState);
    globalScrollTick.removeListener(_onOwnerScrollTick);
    chromeGlassFrame.removeListener(_onChromeFrameChanged);
    _adoptGuard?.cancel();
    _fade.dispose();
    _boot.dispose();
    _frozen?.dispose();
    _shader?.dispose();
    super.dispose();
  }

  void _onGlobalState() {
    if (!mounted || widget.alwaysLive) return;
    final idle =
        !globalIsScrolling.value &&
        !globalIsTransitioning.value &&
        !globalIsDragging.value;
    // 滚动/拖拽结束：帧模式交叉淡回实时渲染（_fade 监听直接刷 backing
    // 的 fadeBlend 并 markNeedsPaint，无需重建 widget）
    if (idle && _frozenIsChromeFrame && _fade.value > 0.001) {
      _fade.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    if (!ui.ImageFilter.isShaderFilterSupported || shader == null) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
        child: widget.child,
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: _LiquidBacking(
              key: _backingKey,
              shader: shader,
              radius: widget.radius,
              refract: widget.refract,
              chroma: widget.chroma,
              blurSigma: widget.blurSigma,
              backgroundColor: widget.backgroundColor,
              specular: widget.specular,
              edgeAmount: widget.edgeAmount,
              saturation: widget.saturation,
              depthEffect: widget.depthEffect,
              dropletLens: widget.dropletLens,
              frozen: _frozen,
              fadeBlend: _fade.value,
              bootBlend: _boot.value,
              freshBackdrop: widget.freshBackdrop,
              solidOnly: false,
              useChromeFrame: widget.useChromeFrame,
              frozenIsChromeFrame: _frozenIsChromeFrame,
              frozenChromeRegion: _frozenRegion,
              frozenDpr: _frozenDpr,
            ),
          ),
        ),
        ClipSquircle(radius: widget.radius, child: widget.child),
      ],
    );
  }
}
