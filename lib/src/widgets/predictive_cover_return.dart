import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/cover_image.dart';
import 'flying_cover.dart';

final predictiveCoverReturnProvider = Provider<PredictiveCoverReturn>(
  (ref) => PredictiveCoverReturn(),
);

class PredictiveCoverReturn {
  PredictiveCoverReturn();

  final ValueNotifier<bool> returning = ValueNotifier<bool>(false);

  /// 歌词视图激活中：歌词页的封面区在屏幕外保留（PageView KeepAlive），
  /// 此时关闭播放页一律跳过封面回飞与手势回拨，避免从屏幕外飞入
  final ValueNotifier<bool> lyricsActive = ValueNotifier<bool>(false);

  _ReturnSource? _source;
  Rect Function()? _targetProvider;

  void registerSource({
    String? songPath,
    String? networkUrl,
    String? thumbPath,
    required Rect Function() rectProvider,
    double? radiusHint,
  }) {
    final s = _source ??= _ReturnSource();
    s.rectProvider = rectProvider;
    s.songPath = songPath;
    s.networkUrl = networkUrl;
    s.thumbPath = thumbPath;
    s.radiusHint = radiusHint;
  }

  void updateSource({String? songPath, String? networkUrl, String? thumbPath}) {
    final s = _source;
    if (s == null) return;
    s.songPath = songPath;
    s.networkUrl = networkUrl;
    s.thumbPath = thumbPath;
  }

  void unregisterSource(Rect Function() provider) {
    final s = _source;
    if (s != null && identical(s.rectProvider, provider)) {
      _source = null;
    }
  }

  Rect get sourceRect => _source?.rectProvider?.call() ?? Rect.zero;

  /// 源封面圆角：沉浸式封面为全宽直角图，锚点上报 0；未上报按
  /// min(32, 宽×0.08) 估算（传统列表卡片圆角）。
  double? get sourceRadius => _source?.radiusHint;

  (String?, String?, String?) get coverSource {
    final s = _source;
    return (s?.songPath, s?.networkUrl, s?.thumbPath);
  }

  void registerTarget(Rect Function() provider) {
    _targetProvider = provider;
  }

  void unregisterTarget(Rect Function() provider) {
    if (identical(_targetProvider, provider)) {
      _targetProvider = null;
    }
  }

  Rect? get targetRect => _targetProvider?.call();
}

class _ReturnSource {
  String? songPath;
  String? networkUrl;
  String? thumbPath;
  Rect Function()? rectProvider;
  double? radiusHint;
}

class CoverReturnSource extends ConsumerStatefulWidget {
  const CoverReturnSource({
    super.key,
    required this.child,
    this.songPath,
    this.networkUrl,
    this.thumbPath,
    this.rectOverride,
    this.radiusHint,
  });

  final Widget child;
  final String? songPath;
  final String? networkUrl;
  final String? thumbPath;

  /// 沉浸式封面等「真封面是整块背景」的布局：返回飞行的源矩形取
  /// 该闭包（沉浸式取上半屏顶部全宽正方形），而非整块 child 矩形。
  final Rect Function()? rectOverride;

  /// 源封面圆角提示（沉浸式直角图 = 0），见 [PredictiveCoverReturn.sourceRadius]。
  final double? radiusHint;

  @override
  ConsumerState<CoverReturnSource> createState() => _CoverReturnSourceState();
}

class _CoverReturnSourceState extends ConsumerState<CoverReturnSource> {
  final GlobalKey _key = GlobalKey();
  late final PredictiveCoverReturn _coverReturn;
  bool _registered = false;
  // ignore: prefer_function_declarations_over_variables
  late final Rect Function() _provider = () {
    final over = widget.rectOverride;
    if (over != null) {
      final r = over();
      if (!r.isEmpty) return r;
    }
    final ctx = _key.currentContext;
    if (ctx == null || !ctx.mounted) return Rect.zero;
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize) return Rect.zero;
    try {
      return ro.localToGlobal(Offset.zero) & ro.size;
    } catch (_) {
      return Rect.zero;
    }
  };

  void _sync() {
    if (!_registered) {
      _registered = true;
      _coverReturn.registerSource(
        songPath: widget.songPath,
        networkUrl: widget.networkUrl,
        thumbPath: widget.thumbPath,
        rectProvider: _provider,
        radiusHint: widget.radiusHint,
      );
    } else {
      _coverReturn.updateSource(
        songPath: widget.songPath,
        networkUrl: widget.networkUrl,
        thumbPath: widget.thumbPath,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _coverReturn = ref.read(predictiveCoverReturnProvider);
    _sync();
  }

  @override
  void didUpdateWidget(covariant CoverReturnSource oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _coverReturn.unregisterSource(_provider);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: _key,
      child: ValueListenableBuilder<bool>(
        valueListenable: _coverReturn.returning,
        builder: (context, returning, _) =>
            Opacity(opacity: returning ? 0.0 : 1.0, child: widget.child),
      ),
    );
  }
}

class PredictiveCoverReturnView extends ConsumerStatefulWidget {
  const PredictiveCoverReturnView({super.key, required this.animation});

  final Animation<double> animation;

  @override
  ConsumerState<PredictiveCoverReturnView> createState() =>
      _PredictiveCoverReturnViewState();
}

class _PredictiveCoverReturnViewState
    extends ConsumerState<PredictiveCoverReturnView> {
  OverlayEntry? _entry;

  Rect? _anchoredSource;

  /// 缓存 provider 对象：dispose 阶段 context 已 unmounted，不能再走 ref。
  late final PredictiveCoverReturn _coverReturn;

  @override
  void initState() {
    super.initState();
    _coverReturn = ref.read(predictiveCoverReturnProvider);
  }

  Rect _effectiveSource() {
    final anchored = _anchoredSource;
    if (anchored != null) return anchored;
    final src = _coverReturn.sourceRect;
    if (!src.isEmpty) _anchoredSource = src;
    return src;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_entry == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _entry != null) return;
        final entry = OverlayEntry(builder: (ctx) => _buildCover(ctx));
        _entry = entry;
        _coverReturn.returning.value = true;
        Overlay.of(context, rootOverlay: true).insert(entry);
      });
    }
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    _anchoredSource = null;
    // 复位推迟到帧末：unmount 发生在 finalizeTree 锁定期，此刻写 notifier
    // 会触发监听者 setState 直接 fatal；postFrame 后再复位是安全的
    final coverReturn = _coverReturn;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => coverReturn.returning.value = false,
    );
    super.dispose();
  }

  Rect _target(BuildContext context) {
    return ref.read(flyingCoverProvider).targetRect ??
        ref.read(predictiveCoverReturnProvider).targetRect ??
        Rect.fromLTWH(
          20,
          MediaQuery.sizeOf(context).height -
              MediaQuery.paddingOf(context).bottom -
              64,
          46,
          46,
        );
  }

  Widget _buildCover(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: widget.animation,
          builder: (context, _) {
            final src = _effectiveSource();
            if (src.isEmpty) return const SizedBox.shrink();
            final (songPath, networkUrl, thumbPath) = _coverReturn.coverSource;
            final target = _target(context);

            final p0 = src.center;
            final p2 = target.center;
            final s0 = src.width;
            final s1 = target.width;
            // 源圆角：锚点上报优先（沉浸式全宽直角 = 0）；未上报按
            // min(32, 宽×0.08) 估算（传统列表卡片圆角）
            final srcRadius =
                _coverReturn.sourceRadius ?? math.min(32.0, s0 * 0.08);
            final dstRadius = s1 / 2;

            final raw = (1 - widget.animation.value).clamp(0.0, 1.0);
            const startProgress = 1 / 3;
            final t = raw <= startProgress
                ? 0.0
                : (raw - startProgress) / (1 - startProgress);
            final center = Offset.lerp(p0, p2, t)!;
            // 宽高独立插值：沉浸式源是整块非方形背景，副本起飞即与真
            // 封面同位同形，飞行中逐渐形变为目标方形（无起手尺寸硬切）
            final w = s0 + (s1 - s0) * t;
            final h = src.height + (target.height - src.height) * t;
            final radius = srcRadius + (dstRadius - srcRadius) * t;
            final topLeft = center - Offset(w / 2, h / 2);
            double opacity = 1.0;
            if (t > 0.94) opacity = 1 - (t - 0.94) / 0.06;
            opacity = opacity.clamp(0.0, 1.0);
            // 整块背景源（radiusHint=0）无阴影：起飞即与真封面全同，
            // 飞离过程中阴影随卡片化逐渐成形
            final fullBleedSource = _coverReturn.sourceRadius == 0.0;

            return Positioned(
              left: topLeft.dx,
              top: topLeft.dy,
              width: w,
              height: h,
              child: IgnorePointer(
                child: Opacity(
                  opacity: opacity,
                  child: Container(
                    width: w,
                    height: h,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius),
                      // 阴影 alpha≈0 时跳过（整块背景源起飞段免全屏模糊）
                      boxShadow: (fullBleedSource ? 0.25 * t : 0.25) > 0.005
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: fullBleedSource ? 0.25 * t : 0.25,
                                ),
                                blurRadius: 20,
                                offset: const Offset(0, 6),
                              ),
                            ]
                          : null,
                    ),
                    child: CoverImage(
                      songPath: songPath ?? '',
                      networkUrl: networkUrl,
                      thumbPath: thumbPath,
                      width: w,
                      height: h,
                      radius: radius,
                      highQuality: true,
                      cacheWidth: CoverImage.fullCoverDecodePx(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}
