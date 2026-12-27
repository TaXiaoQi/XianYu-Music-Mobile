import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show
        DropletTexture,
        GlassDropletLens,
        LiquidGlassPanel,
        RenderLiquidGlass,
        bottomBarDropletChannel,
        ensureSamplerPlaceholder,
        liquidGlassSquirclePath,
        loadLiquidGlassProgram,
        samplerPlaceholder;

import '../ui/blur_budget.dart';
import 'chrome_glass_frame.dart';
import 'liquid_wave.dart';
import 'ui_image_safe_dispose.dart';

export 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show GlassDropletLens, liquidGlassShell;

/// 兼容回调类型（旧面板 backing 叠加层签名）。
typedef BackingOverlayCallback =
    void Function(PaintingContext context, Offset offset);

/// 旧底层 RenderObject 类型名兼容：实现已统一为公开库 [RenderLiquidGlass]。
typedef RenderLiquidBacking = RenderLiquidGlass;

/// 栏内容捕获纹理（旧名兼容）：公开库 DropletTexture。
typedef NavDropletTabTexture = DropletTexture;

/// 底栏通道纹理槽（旧名兼容）：公开库 bottomBarDropletChannel。
final navDropletTabTexture = bottomBarDropletChannel.barTexture;

/// 页面原始内容捕获纹理槽（旧名兼容）：公开库 bottomBarDropletChannel。
final navDropletPageTexture = bottomBarDropletChannel.pageTexture;

/// 预热公开库共享的 1×1 采样器占位纹理（sampler 1/2/3 非空兜底）。
/// shader 本身由公开库内置 `flutter.shaders` 资产自动加载，无需宿主注入。
Future<void> ensureIconSamplerPlaceholder() => ensureSamplerPlaceholder();

/// 公开库共享 1×1 采样器占位图（兼容旧导出符号）。
ui.Image? get iconSamplerPlaceholder => samplerPlaceholder;

/// 玻璃侧连续曲率路径：委托公开库统一 squircle 实现。
Path squircleGlassPath(Rect rect, double radius, {double radiusScale = 0.92}) =>
    liquidGlassSquirclePath(rect, radius, radiusScale: radiusScale);

/// Mobile 业务薄壳：保持原有 14 个构造参数不变，仅负责把 chrome 缓存帧、
/// 交叉淡变生命周期、滚动/转场全局信号映射为公开库 [LiquidGlassPanel] 的
/// 纯参数。所有 RenderObject 绘制与 shader uniform 组装均在公开库内。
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
  final GlassDropletLens? dropletLens;
  final bool alwaysLive;
  final bool freshBackdrop;
  final bool useChromeFrame;
  final Widget child;

  @override
  State<XianyuGlass> createState() => _XianyuGlassState();
}

class _XianyuGlassState extends State<XianyuGlass>
    with TickerProviderStateMixin {
  ui.FragmentShader? _shader;
  ui.Image? _frozen;
  Rect? _frozenRegion;
  double _frozenDpr = 0;
  bool _routeTransition = false;
  Timer? _adoptGuard;
  late final AnimationController _fade;

  @override
  void initState() {
    super.initState();
    _routeTransition = globalIsTransitioning.value;
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: 0,
    )..addListener(_onFadeTicked);
    globalIsScrolling.addListener(_onGlobalState);
    globalIsTransitioning.addListener(_onTransitionChanged);
    globalIsTabSwitching.addListener(_onTabSwitchingChanged);
    globalIsDragging.addListener(_onGlobalState);
    globalScrollTick.addListener(_onOwnerScrollTick);
    if (widget.useChromeFrame) {
      chromeGlassFrame.addListener(_onChromeFrameChanged);
    }
    if (ui.ImageFilter.isShaderFilterSupported) _load();
  }

  @override
  void didUpdateWidget(covariant XianyuGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.useChromeFrame != widget.useChromeFrame) {
      if (widget.useChromeFrame) {
        chromeGlassFrame.addListener(_onChromeFrameChanged);
      } else {
        chromeGlassFrame.removeListener(_onChromeFrameChanged);
        _clearFrozen();
      }
    }
  }

  Future<void> _load() async {
    try {
      final program = await loadLiquidGlassProgram();
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (e) {
      // 公开库加载失败时保留纯色降级，不抛未捕获异常。
      debugPrint('[xianyu_glass] shader load failed: $e');
    }
  }

  void _disposeFrozenLater(ui.Image? old) {
    if (old == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      disposeImageSafe(old);
    });
  }

  void _adoptChromeFrame({required bool animateBack}) {
    final frame = chromeGlassFrame.value;
    if (frame == null) return;
    final old = _frozen;
    _frozen = frame.image.clone();
    _frozenRegion = frame.region;
    _frozenDpr = frame.dpr;
    if (animateBack) {
      _fade.value = 1;
      _fade.reverse();
      _adoptGuard?.cancel();
      _adoptGuard = Timer(const Duration(milliseconds: 500), () {
        if (!mounted) return;
        if (_fade.value > 0) {
          _fade.stop();
          _fade.value = 0;
        }
      });
    } else {
      _adoptGuard?.cancel();
      _fade.stop();
      _fade.value = 1;
    }
    _disposeFrozenLater(old);
  }

  void _clearFrozen() {
    final old = _frozen;
    _frozen = null;
    _frozenRegion = null;
    _frozenDpr = 0;
    _fade.stop();
    _fade.value = 0;
    _disposeFrozenLater(old);
  }

  void _onFadeTicked() {
    if (mounted) setState(() {});
  }

  void _onTransitionChanged() {
    if (!mounted) return;
    final next = globalIsTransitioning.value;
    if (_routeTransition == next) return;
    setState(() {
      _routeTransition = next;
      if (!next && widget.useChromeFrame) {
        _adoptChromeFrame(animateBack: true);
      }
    });
  }

  void _onTabSwitchingChanged() {
    if (!mounted) return;
    if (globalIsTabSwitching.value && widget.useChromeFrame) {
      if (_frozen == null) {
        setState(() => _adoptChromeFrame(animateBack: false));
      }
    } else {
      _onGlobalState();
    }
  }

  void _onOwnerScrollTick() {
    if (!mounted || !widget.useChromeFrame) return;
    if (globalIsTabSwitching.value) {
      if (_frozen == null) {
        setState(() => _adoptChromeFrame(animateBack: false));
      }
      return;
    }
    if (!_routeTransition &&
        (globalIsScrolling.value || globalIsDragging.value) &&
        chromeGlassFrame.value != null &&
        _fade.value < 0.999) {
      setState(() => _adoptChromeFrame(animateBack: false));
    }
  }

  void _onChromeFrameChanged() {
    if (!mounted || !widget.useChromeFrame) return;
    if (_frozen == null || globalIsTransitioning.value) return;
    // 仅在纯缓存帧稳态跟随低频新帧，交叉淡回途中不换帧以免闪跳。
    if (_fade.value < 0.999) return;
    setState(() => _adoptChromeFrame(animateBack: false));
  }

  void _onGlobalState() {
    if (!mounted || widget.alwaysLive) return;
    final idle =
        !globalIsScrolling.value &&
        !globalIsTransitioning.value &&
        !globalIsDragging.value &&
        !globalIsTabSwitching.value;
    if (idle && _frozen != null && _fade.value > 0.001) {
      _fade.reverse();
    }
  }

  @override
  void dispose() {
    globalIsScrolling.removeListener(_onGlobalState);
    globalIsTransitioning.removeListener(_onTransitionChanged);
    globalIsTabSwitching.removeListener(_onTabSwitchingChanged);
    globalIsDragging.removeListener(_onGlobalState);
    globalScrollTick.removeListener(_onOwnerScrollTick);
    chromeGlassFrame.removeListener(_onChromeFrameChanged);
    _adoptGuard?.cancel();
    _fade.dispose();
    disposeImageSafe(_frozen);
    _shader?.dispose();
    super.dispose();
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

    final frozen =
        (widget.useChromeFrame &&
            !widget.alwaysLive &&
            imageAlive(_frozen) &&
            !globalModalOpen.value)
        ? _frozen
        : null;
    return LiquidGlassPanel(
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
      chromeSnapshot: frozen,
      chromeSnapshotIsRegion: true,
      snapshotRegion: _frozenRegion,
      snapshotDpr: _frozenDpr,
      snapshotBlend: _fade.value,
      forceFreshBackdrop: widget.freshBackdrop,
      alwaysLive: widget.alwaysLive,
      useChromeFrame: widget.useChromeFrame,
      freezeUnregisteredOrigin:
          globalIsTransitioning.value || globalIsTabSwitching.value,
      scrollOffset: globalScrollOffset.value,
      scrollOffsetOf: () => globalScrollOffset.value,
      staticOriginOf: chromeFaceStaticOrigin,
      onBoxAttached: registerChromeFace,
      onBoxDetached: unregisterChromeFace,
      repaintListenable: TickerMode.valuesOf(context).enabled
          ? globalScrollTick
          : null,
      child: widget.child,
    );
  }
}
