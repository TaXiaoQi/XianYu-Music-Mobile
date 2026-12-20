part of 'routes.dart';

Page<void> _coverBackPage(
  BuildContext context,
  WidgetBuilder builder, {
  LocalKey? key,
  String? location,
}) {
  final predictiveBack =
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(settingsProvider).valueOrNull?.enablePredictiveBack ??
      true;
  return _CoverBackPage(
    key: key,
    builder: builder,
    predictiveBack: predictiveBack,
    location: location,
  );
}

bool _enablePredictiveBack(BuildContext context) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(settingsProvider).valueOrNull?.enablePredictiveBack ??
    true;

bool _livePredictiveBack(BuildContext? context, bool fallback) {
  if (context == null) return fallback;
  return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(settingsProvider).valueOrNull?.enablePredictiveBack ??
      true;
}

/// iOS 无系统预测返回事件源，左边缘滑动由应用内触摸驱动合成事件
/// （ios_edge_back_driver）。「预测返回」设置约束的是 Android 系统手势
/// 入口，iOS 边缘返回不应被它连坐禁用（否则默认关闭时全线失效）。
bool get _edgeBackAlwaysOn =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

PageTransitionStyle _pageTransitionStyle(BuildContext context) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(settingsProvider).valueOrNull?.pageTransitionStyle ??
    PageTransitionStyle.cover;

bool _isSmooth(BuildContext context) =>
    _pageTransitionStyle(context) == PageTransitionStyle.smooth;

bool _isZoom(BuildContext context) =>
    _pageTransitionStyle(context) == PageTransitionStyle.zoom;

/// 缩放展开动画的点击原点：全局最近一次指针按下/抬起位置（屏幕全局坐标）。
/// 由 [ZoomOriginRecorder] 在 MaterialApp builder 层采集——按下时机恒早于
/// 任何 onTap 回调（抬起帧才触发），push 时刻读到的必是触发这次导航的那
/// 次点击。路由在 install 时把该值冻结进实例（zoomOrigin），pop 收回用的
/// 是打开时的原点，与用户在新页里的后续点击无关。
final ValueNotifier<Offset?> zoomTransitionOrigin = ValueNotifier(null);

/// 缩放展开动画的点击目标控件矩形（屏幕全局坐标）：按下时对整树 hit-test，
/// 取最深一层「合理大小」的 RenderBox——即用户实际点中的那个控件（设置行
/// 卡片、按钮、图标），展开起点 = 控件真实包围盒（App 打开观感），缺失
/// （键盘/系统导航触发）时由转场回落点击点小方块。
final ValueNotifier<Rect?> zoomTransitionRect = ValueNotifier(null);

/// 全局点击原点采集器：挂在 MaterialApp builder 最外层（translucent 不
/// 参与命中消费，纯旁路观察）。缩放展开样式专用，其他样式零开销（仅
/// 一次回调写 ValueNotifier）。按下与抬起都写：按下保证 tap 回调前就绪，
/// 抬起兼容滚动结束后程序化导航的场景（二者对 tap 同坐标）。
class ZoomOriginRecorder extends StatefulWidget {
  const ZoomOriginRecorder({super.key, required this.child});

  final Widget child;

  @override
  State<ZoomOriginRecorder> createState() => _ZoomOriginRecorderState();
}

class _ZoomOriginRecorderState extends State<ZoomOriginRecorder> {
  final GlobalKey _rootKey = GlobalKey();

  void _capture(PointerEvent event) {
    zoomTransitionOrigin.value = event.position;
    // 目标控件矩形：以采集层自身 RenderBox 为根做命中测试，路径最深处
    // （hitTest 默认子先于自身入列）即被点中的最内层控件。阈值过滤极小
    // 叶子（文字 span 等），取第一个宽≥48 且高≥32 的盒子——行卡片/按钮
    // 尺寸量级；全命中都过小则保留上次矩形（点击目标通常不变）
    final box = _rootKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final result = BoxHitTestResult();
    if (!box.hitTest(result, position: box.globalToLocal(event.position))) {
      return;
    }
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderBox && target.hasSize) {
        final size = target.size;
        if (size.width >= 48 && size.height >= 32) {
          zoomTransitionRect.value = target.localToGlobal(Offset.zero) & size;
          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      key: _rootKey,
      behavior: HitTestBehavior.translucent,
      onPointerDown: _capture,
      onPointerUp: _capture,
      child: widget.child,
    );
  }
}

/// 缩放展开入场（BiliPai SettingsContainerTransition 同款容器变换）：
/// 页面**始终按最终全屏尺寸渲染**，容器边界从点击控件矩形移动到全屏——
/// 内容不缩放形变，只有视口裁剪 + 平移（BiliPai「页面按原始大小渲染，
/// 容器边界移动而不是反复测量页面」）。pop 沿同一几何路径收回控件原位；
/// 预测返回手势期控制器直改 value，几何逐帧跟手（单一时钟）。
/// 下层页面由 [_ZoomRecede] 缩退让位。
/// 通用 CurvedAnimation 缓存：buildTransitions 在手势期会高频重建，
/// 每次 build 都新建 CurvedAnimation 会向路由动画挂累积监听器。
/// 这类动画只与 parent/curve 相关，因此在 State 里按动画实例缓存。
class _CurvedCache extends StatefulWidget {
  const _CurvedCache({
    required this.parent,
    required this.curve,
    required this.reverseCurve,
    required this.builder,
  });

  final Animation<double> parent;
  final Curve curve;
  final Curve? reverseCurve;
  final Widget Function(BuildContext context, CurvedAnimation curved) builder;

  @override
  State<_CurvedCache> createState() => _CurvedCacheState();
}

class _CurvedCacheState extends State<_CurvedCache> {
  late CurvedAnimation _curved;

  CurvedAnimation _buildCurved() => CurvedAnimation(
    parent: widget.parent,
    curve: widget.curve,
    reverseCurve: widget.reverseCurve,
  );

  @override
  void initState() {
    super.initState();
    _curved = _buildCurved();
  }

  @override
  void didUpdateWidget(covariant _CurvedCache old) {
    super.didUpdateWidget(old);
    if (old.parent != widget.parent ||
        old.curve != widget.curve ||
        old.reverseCurve != widget.reverseCurve) {
      _curved.dispose();
      _curved = _buildCurved();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _curved);
}

class _ZoomExpandForwards extends StatelessWidget {
  const _ZoomExpandForwards({
    required this.animation,
    required this.secondaryAnimation,
    required this.bounds,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;

  /// 打开本路由时被点中控件的包围盒（push 时刻冻结）：入场从该控件矩形
  /// 放大铺满（App 打开观感——从所在位置展开），pop 收回同一矩形——返回
  /// 缩回的必须是出发点而非返回那一下的点击位置。
  final Rect? bounds;

  final Widget child;

  // BiliPai resolveSettingsContainerContentAlpha：入场 0.22 起 0.28 跨度、
  // 返回 0.45 起 0.30 跨度的 smoothstep——容器早期先露出卡片底色，
  // 内容在小视口阶段不挤压可见，中段开始浮现。
  static double _contentAlpha(double open, bool returning) {
    final start = returning ? 0.45 : 0.22;
    final span = returning ? 0.30 : 0.28;
    final u = ((open - start) / span).clamp(0.0, 1.0);
    return u * u * (3 - 2 * u);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 目标矩形缺失（键盘/系统触发导航等）回退屏幕中心 56dp 小方块
    const fallbackEdge = 56.0;
    final raw =
        bounds ??
        Rect.fromCenter(
          center: screen.center(Offset.zero),
          width: fallbackEdge,
          height: fallbackEdge * 1.4,
        );
    // 钳制进屏幕并轻微外扩 6px（控件紧贴内容时展开更从容）
    final source = Rect.fromLTWH(
      (raw.left - 6).clamp(0.0, screen.width),
      (raw.top - 6).clamp(0.0, screen.height),
      math.min(raw.width + 12, screen.width),
      math.min(raw.height + 12, screen.height),
    );
    // 源卡片圆角：设置行卡片 ~16dp，钳到短边一半
    final sourceRadius = math
        .min(source.shortestSide / 2, 20.0)
        .clamp(4.0, 24.0);
    return _CurvedCache(
      parent: animation,
      curve: Curves.easeInOutCubicEmphasized,
      reverseCurve: Curves.easeInOutCubicEmphasized.flipped,
      builder: (context, curved) => AnimatedBuilder(
        animation: Listenable.merge([animation, secondaryAnimation]),
        builder: (context, child) {
          final open = curved.value.clamp(0.0, 1.0);
          // 返回方向（pop/手势收回）：alpha 窗口与底色节奏换返回档
          final returning =
              animation.status == AnimationStatus.reverse ||
              animation.value > open + 0.001;
          final radius = (sourceRadius * (1 - open)).clamp(0.0, 44.0);
          final contentAlpha = _contentAlpha(open, returning).clamp(0.0, 1.0);
          // 容器几何插值（BiliPai resolveSettingsContainerFrame 同构）：
          // 被点控件矩形 → 全屏；页面恒按最终尺寸布局，随容器左上角平移，
          // 只动视口不做形变。此前漏掉位移——裁剪恒全屏只剩圆角+淡入，
          // 观感即「闪一下切换」
          final frame = Rect.lerp(source, Offset.zero & screen, open)!;
          return _ZoomRecede(
            secondaryAnimation: secondaryAnimation,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: frame,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(radius),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 容器底色：卡片色 → 页面色（BiliPai lerp(source.color,
                        // pageColor) 同构）——小视口阶段是卡片延续而非黑洞
                        ColoredBox(
                          color: Color.lerp(
                            isDark
                                ? const Color(0xFF2A2A2E)
                                : const Color(0xFFF6F6F8),
                            isDark
                                ? const Color(0xFF121212)
                                : const Color(0xFFFAFAFA),
                            open,
                          )!,
                        ),
                        // 页面按全屏原始尺寸渲染，左上角对齐当前视口（平移进裁剪，
                        // 无缩放形变）；内容 alpha 与容器共用一个透明度时钟
                        if (contentAlpha > 0)
                          IgnorePointer(
                            ignoring: contentAlpha < 1,
                            child: Opacity(
                              opacity: contentAlpha,
                              child: OverflowBox(
                                alignment: Alignment.topLeft,
                                minWidth: screen.width,
                                maxWidth: screen.width,
                                minHeight: screen.height,
                                maxHeight: screen.height,
                                child: SizedBox(
                                  width: screen.width,
                                  height: screen.height,
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
        child: child,
      ),
    );
  }
}

/// 缩放样式的「被覆盖」次级过渡：本页被新路由盖上时缩小退后（iOS 分层
/// 纵深感），pop 回来自动还原。cover/smooth 不套此层，行为零变化。
class _ZoomRecede extends StatelessWidget {
  const _ZoomRecede({required this.secondaryAnimation, required this.child});

  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _CurvedCache(
      parent: secondaryAnimation,
      curve: Curves.easeInOutCubicEmphasized,
      reverseCurve: Curves.easeInOutCubicEmphasized.flipped,
      builder: (context, curved) => AnimatedBuilder(
        animation: curved,
        builder: (context, child) {
          final t = curved.value.clamp(0.0, 1.0);
          final scale = 1.0 - 0.10 * t;
          return Opacity(
            // 下限 0.45：转场完成即由上层 opaque 路由接管，半程内保持可辨
            opacity: 1.0 - 0.55 * t,
            child: Transform.scale(scale: scale, child: child),
          );
        },
        child: child,
      ),
    );
  }
}

Page<void> _coverPage(
  BuildContext context,
  WidgetBuilder builder, {
  LocalKey? key,
  String? location,
}) {
  return _CoverPage(
    key: key,
    builder: builder,
    predictiveBack: _enablePredictiveBack(context),
    location: location,
  );
}

PageRoute<T> coverPageRoute<T>(
  BuildContext context,
  WidgetBuilder builder, {
  RouteSettings? settings,
}) {
  return _CoverRoute<T>(
    settings: settings ?? RouteSettings(),
    builder: builder,
    predictiveBack: _enablePredictiveBack(context),
    // 播放 Navigator 上的命令式覆盖页（如音效页）经 settings.name 携带
    // matchedLocation，喂给 RoutePageBackdrop 解析主题包每页壁纸
    location: settings?.name,
  );
}

class _CoverPage extends Page<void> {
  const _CoverPage({
    super.key,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  @override
  Route<void> createRoute(BuildContext context) {
    return _CoverRoute(
      settings: this,
      builder: builder,
      predictiveBack: predictiveBack,
      location: location,
    );
  }
}

mixin _CoverGestureCommit<T> on PageRoute<T> {
  @override
  void handleCommitBackGesture() {
    final AnimationController? ctrl = controller;
    navigator?.pop();
    if (ctrl != null && ctrl.isAnimating) {
      late final AnimationStatusListener listener;
      listener = (AnimationStatus status) {
        navigator?.didStopUserGesture();
        ctrl.removeStatusListener(listener);
      };
      ctrl.addStatusListener(listener);
    } else {
      navigator?.didStopUserGesture();
    }
  }
}

class _CoverRoute<T> extends PageRoute<T> with _CoverGestureCommit<T> {
  _CoverRoute({
    required super.settings,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  /// 缩放展开原点（push 时刻冻结）：install 即入栈沿，读全局采集器当下
  /// 的值存进实例——pop 收回用同一原点，不受新页内后续点击污染
  Offset? zoomOrigin;

  /// 缩放展开起点矩形（push 时刻冻结）：被点中控件的包围盒，见
  /// [zoomTransitionRect]
  Rect? zoomBounds;

  /// 缩放样式标记（install 时刻按全局样式冻结）：true 时转场进行中下层
  /// 路由保持可见（App 打开分层观感的必要条件），落定后恢复 opaque 省掉
  /// 下层持续绘制
  bool _zoomStyle = false;

  @override
  bool get popGestureEnabled =>
      isCurrent &&
      (_edgeBackAlwaysOn ||
          _livePredictiveBack(navigator?.context, predictiveBack));

  // 时间戳打点：didPush（动画 forward 起点）与 defer init（buildPage
  // 首帧）的时间差与各自状态。实测 gap≈9ms 且 init 已 completed
  // value=1.00——非首帧阻塞，而是 ModalRoute 入场首帧 offstage 代理
  // 指向 kAlwaysCompleteAnimation（详见 buildPage 注释）
  @override
  TickerFuture didPush() {
    final c = controller;
    AppLog.debug(
      'nav',
      'cover didPush t=${DateTime.now().millisecondsSinceEpoch % 1000000} '
          'status=${c?.status} v=${c?.value.toStringAsFixed(2)}',
    );
    return super.didPush();
  }

  @override
  void install() {
    zoomOrigin = zoomTransitionOrigin.value;
    zoomBounds = zoomTransitionRect.value;
    super.install();
    final ctx = navigator?.context;
    _zoomStyle =
        ctx != null && _pageTransitionStyle(ctx) == PageTransitionStyle.zoom;
    // 缩放样式入场即非 opaque（下层可见）；其余样式维持原全 opaque。
    // 落定/退出后由 _onZoomTick 按动画值同步，保证静止态下层零绘制开销
    overlayEntries.first.opaque = !_zoomStyle;
    if (_zoomStyle) {
      controller?.addListener(_onZoomTick);
      _onZoomTick();
    }
  }

  /// 缩放样式 opaque 同步：动画值 >=0.999（完全落定）才恢复不透明；
  /// 转场中/返回手势拖拽中（值 <1）下层持续可见。控制器在此路由 dispose
  /// 前随路由销毁，无需显式移除监听
  void _onZoomTick() {
    final c = controller;
    final want = (c?.value ?? 1.0) >= 0.999;
    final entry = overlayEntries.first;
    if (entry.opaque != want) entry.opaque = want;
  }

  @override
  void dispose() {
    if (_zoomStyle) controller?.removeListener(_onZoomTick);
    super.dispose();
  }

  @override
  bool get opaque => true;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is PageRoute && nextRoute.opaque;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get barrierDismissible => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _zoomStyle
      ? const Duration(milliseconds: 340)
      : const Duration(milliseconds: 250);

  // 缩放展开的「完整动画」时长：入场 340ms 给足容器变换观感；
  // cover/smooth 保持原 250ms 不变
  @override
  Duration get reverseTransitionDuration => _zoomStyle
      ? const Duration(milliseconds: 300)
      : const Duration(milliseconds: 250);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // 转场期间维持内容渲染（用户否决空壳方案：离屏缓存+渲显分离架构下
    // 页面观感完整，性能由 stagger 推迟/液态垫降级/信号静默承担）。
    // _RouteDeferredBody 恒即时落定，仅保留时间戳打点作诊断。
    return AppPageBackground(
      child: _RouteDeferredBody(builder: builder, animation: animation),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (kFrameworkPredictiveCompare) {
      return const PredictiveBackPageTransitionsBuilder(
        fallbackColor: Colors.transparent,
      ).buildTransitions(this, context, animation, secondaryAnimation, child);
    }
    // iOS 左缘返回手势覆盖条：包在转场层外侧，成为 hit-test 最内层
    // （先于页面内识别器收事件与 sweep，见 EdgeBackGestureScope）
    return EdgeBackGestureScope(
      child: PredictiveBackGestureDetector(
        route: this,
        builder: (context, phase, startBackEvent, currentBackEvent) {
          // 缩放展开样式：新页从最近一次点击处放大铺满，pop 反向收回。
          // 纯值驱动（AnimatedBuilder 直读 animation），预测返回手势期
          // 控制器直接改 value 同样跟手，无需 DualTransitionBuilder。
          if (_isZoom(context)) {
            return _ZoomExpandForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              bounds: zoomBounds,
              child: RoutePageBackdrop(
                completion: animation,
                location: location,
                child: child,
              ),
            );
          }
          if (_isSmooth(context)) {
            final smooth = _SmoothFadeForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: child,
            );
            if (phase == PredictiveBackPhase.idle) return smooth;
            // 手势期不能用 smooth：DualTransitionBuilder 按 animation.status
            // 切换正反向，预测返回期间控制器直接改 value、status 停在
            // completed，正向分支一动不动（松手 pop 才开始动画）。
            // 手势期直接用值驱动反向退出（平移+淡出）：_fadeOut/
            // _backwardTranslation 的曲线以「pop 开始 t=0」为基准，须套
            // ReverseAnimation 翻转时间轴——直喂原始 animation 会在拖拽
            // 起手就算出 opacity=0（页面瞬间消失，看似丢上一页）。
            // 内容与 cover 同款走离屏快照：实时渲染会让液态玻璃逐帧
            // 重抓背板与平移竞速产生抽搐。不套 TransitionBackdrop：cover
            // 样式下层页被转场隐藏需实底兜底，平移样式下层页真实渲染。
            final rev = ReverseAnimation(animation);
            return FadeTransition(
              opacity: _SmoothFadeForwards._gestureFadeOut.animate(rev),
              child: SlideTransition(
                position: _SmoothFadeForwards._backwardTranslation.animate(rev),
                // 页面底色/壁纸（RoutePageBackdrop）在统一包装段，提前
                // return 会绕过它——手势期页面变透明直接透下层。包在
                // 平移/淡出内侧，底色随页面一起位移淡出。
                child: RoutePageBackdrop(
                  completion: animation,
                  location: location,
                  child: RouteStaticSnapshot(
                    animation: animation,
                    child: child,
                  ),
                ),
              ),
            );
          }
          final isPortrait =
              MediaQuery.orientationOf(context) == Orientation.portrait;
          final page = isPortrait
              ? RouteStaticSnapshot(animation: animation, child: child)
              : _CurvedCache(
                  parent: animation,
                  curve: const Interval(0, 0.45, curve: Curves.easeOutCubic),
                  reverseCurve: const Interval(
                    0,
                    0.45,
                    curve: Curves.easeOutCubic,
                  ),
                  builder: (context, curved) =>
                      FadeTransition(opacity: curved, child: child),
                );
          final content = RoutePageBackdrop(
            completion: animation,
            location: location,
            child: page,
          );
          if (isPortrait &&
              phase != PredictiveBackPhase.idle &&
              !_edgeBackAlwaysOn) {
            // 预测返回手势期（含 commit/cancel 收尾）：Android 16 同款整页
            // 缩小卡片（缩放+贴边位移+圆角+纵向跟随），下层页面从缩小露出
            // 的区域透出。此前手势期沿用平移基线，观感是「整页盖走」而非
            // 官方缩小返回。
            // iOS 例外：触摸驱动的边缘返回（ios_edge_back_driver）按 iOS
            // 原生习惯走基线滑动——整页 1:1 跟手平移、下层透出，缩卡是
            // Android 转场语言，iOS 用户从未见过、手感怪异。
            return PredictiveBackSharedElementPageTransition(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              phase: phase,
              startBackEvent: startBackEvent,
              currentBackEvent: currentBackEvent,
              child: content,
            );
          }
          final begin = isPortrait ? const Offset(1, 0) : const Offset(0.25, 0);
          final iosGestureSlide =
              isPortrait &&
              _edgeBackAlwaysOn &&
              phase != PredictiveBackPhase.idle;
          return _CurvedCache(
            parent: animation,
            curve: isPortrait ? Curves.linear : Curves.easeOut,
            reverseCurve: isPortrait ? Curves.linear : Curves.easeOut.flipped,
            builder: (context, curved) => SlideTransition(
              position: Tween<Offset>(
                begin: begin,
                end: Offset.zero,
              ).animate(curved),
              child: iosGestureSlide
                  // iOS 手势期左缘动态阴影：强化两页叠放的层次（原生观感）
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 12,
                            spreadRadius: -2,
                            offset: const Offset(-5, 0),
                          ),
                        ],
                      ),
                      child: content,
                    )
                  : content,
            ),
          );
        },
      ),
    );
  }
}

class _CoverBackPage extends Page<void> {
  const _CoverBackPage({
    super.key,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  @override
  Route<void> createRoute(BuildContext context) {
    return _CoverBackRoute(
      settings: this,
      builder: builder,
      predictiveBack: predictiveBack,
      location: location,
    );
  }
}

class _CoverBackRoute extends PageRoute<void> with _CoverGestureCommit<void> {
  _CoverBackRoute({
    required super.settings,
    required this.builder,
    required this.predictiveBack,
    this.location,
  });

  final WidgetBuilder builder;
  final bool predictiveBack;

  /// matchedLocation：主题包每页壁纸按此解析页面 id
  final String? location;

  /// 缩放展开原点（push 时刻冻结，同 _CoverRoute.zoomOrigin）
  Offset? zoomOrigin;

  /// 缩放展开起点矩形（push 时刻冻结）：被点中控件的包围盒，见
  /// [zoomTransitionRect]
  Rect? zoomBounds;

  /// 缩放样式标记（同 _CoverRoute._zoomStyle）：转场进行中下层可见，
  /// 落定后由 _onZoomTick 恢复 overlay 不透明
  bool _zoomStyle = false;

  @override
  bool get popGestureEnabled =>
      isCurrent &&
      (_edgeBackAlwaysOn ||
          _livePredictiveBack(navigator?.context, predictiveBack));

  // 时间戳打点（同 _CoverRoute）：实测确认 offstage 代理机制，非首帧阻塞
  @override
  TickerFuture didPush() {
    final c = controller;
    AppLog.debug(
      'nav',
      'coverBack didPush t=${DateTime.now().millisecondsSinceEpoch % 1000000} '
          'status=${c?.status} v=${c?.value.toStringAsFixed(2)}',
    );
    return super.didPush();
  }

  @override
  void install() {
    zoomOrigin = zoomTransitionOrigin.value;
    zoomBounds = zoomTransitionRect.value;
    super.install();
    final ctx = navigator?.context;
    _zoomStyle =
        ctx != null && _pageTransitionStyle(ctx) == PageTransitionStyle.zoom;
    overlayEntries.first.opaque = !_zoomStyle;
    if (_zoomStyle) {
      controller?.addListener(_onZoomTick);
      _onZoomTick();
    }
  }

  void _onZoomTick() {
    final c = controller;
    final want = (c?.value ?? 1.0) >= 0.999;
    final entry = overlayEntries.first;
    if (entry.opaque != want) entry.opaque = want;
  }

  @override
  void dispose() {
    if (_zoomStyle) controller?.removeListener(_onZoomTick);
    super.dispose();
  }

  // 缩放样式全程非 opaque（同 _CoverRoute：下层转场中可见）
  @override
  bool get opaque => !_zoomStyle;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is PageRoute && nextRoute.opaque;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get barrierDismissible => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _zoomStyle
      ? const Duration(milliseconds: 340)
      : const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => _zoomStyle
      ? const Duration(milliseconds: 300)
      : const Duration(milliseconds: 250);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // 同 _CoverRoute：转场期间维持内容渲染，_RouteDeferredBody 仅作诊断
    return AppPageBackground(
      child: _RouteDeferredBody(builder: builder, animation: animation),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (kFrameworkPredictiveCompare) {
      return const PredictiveBackPageTransitionsBuilder(
        fallbackColor: Colors.transparent,
      ).buildTransitions(this, context, animation, secondaryAnimation, child);
    }
    // iOS 左缘返回手势覆盖条：同 _CoverRoute（hit-test 最内层先认领）
    return EdgeBackGestureScope(
      child: PredictiveBackGestureDetector(
        route: this,
        builder: (context, phase, startBackEvent, currentBackEvent) {
          // 缩放展开样式：同 _CoverRoute（点击处展开/收回）；返回手势
          // 收尾仍叠 PredictiveCoverReturnView（飞回封面独立于样式）
          if (_isZoom(context)) {
            final zoom = _ZoomExpandForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              bounds: zoomBounds,
              child: RoutePageBackdrop(
                completion: animation,
                location: location,
                child: child,
              ),
            );
            if (phase != PredictiveBackPhase.idle) {
              return Stack(
                children: [
                  zoom,
                  PredictiveCoverReturnView(animation: animation),
                ],
              );
            }
            return zoom;
          }
          if (_isSmooth(context)) {
            final smooth = _SmoothFadeForwards(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: child,
            );
            if (phase == PredictiveBackPhase.idle) return smooth;
            // 手势期不能用 smooth：DualTransitionBuilder 按 status 切换
            // 正反向，预测返回期间 status 停在 completed 不跟手；直接用
            // 值驱动反向退出（同 _CoverRoute：ReverseAnimation 翻转时间
            // 轴 + 离屏快照防玻璃抽搐，不套 TransitionBackdrop 以免盖住
            // 真实渲染的下层页）
            final rev = ReverseAnimation(animation);
            return FadeTransition(
              opacity: _SmoothFadeForwards._gestureFadeOut.animate(rev),
              child: SlideTransition(
                position: _SmoothFadeForwards._backwardTranslation.animate(rev),
                // 同 _CoverRoute：提前 return 绕过了统一包装段的底色
                child: RoutePageBackdrop(
                  completion: animation,
                  location: location,
                  child: RouteStaticSnapshot(
                    animation: animation,
                    child: child,
                  ),
                ),
              ),
            );
          }
          final isPortrait =
              MediaQuery.orientationOf(context) == Orientation.portrait;
          final page = isPortrait
              ? RouteStaticSnapshot(animation: animation, child: child)
              : _CurvedCache(
                  parent: animation,
                  curve: const Interval(0, 0.45, curve: Curves.easeOutCubic),
                  reverseCurve: const Interval(
                    0,
                    0.45,
                    curve: Curves.easeOutCubic,
                  ),
                  builder: (context, curved) =>
                      FadeTransition(opacity: curved, child: child),
                );
          final content = RoutePageBackdrop(
            completion: animation,
            location: location,
            child: page,
          );
          final Widget transition;
          if (isPortrait &&
              phase != PredictiveBackPhase.idle &&
              !_edgeBackAlwaysOn) {
            // 手势期（含 commit/cancel 收尾）：整页缩小卡片，同 _CoverRoute；
            // 飞回封面（PredictiveCoverReturnView）继续叠加在其上。
            // iOS 例外走基线滑动（缩卡是 Android 转场语言）
            transition = PredictiveBackSharedElementPageTransition(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              phase: phase,
              startBackEvent: startBackEvent,
              currentBackEvent: currentBackEvent,
              child: content,
            );
          } else {
            final begin = isPortrait
                ? const Offset(1, 0)
                : const Offset(0.25, 0);
            final iosGestureSlide =
                isPortrait &&
                _edgeBackAlwaysOn &&
                phase != PredictiveBackPhase.idle;
            transition = _CurvedCache(
              parent: animation,
              curve: isPortrait ? Curves.linear : Curves.easeOut,
              reverseCurve: isPortrait ? Curves.linear : Curves.easeOut.flipped,
              builder: (context, curved) => SlideTransition(
                position: Tween<Offset>(
                  begin: begin,
                  end: Offset.zero,
                ).animate(curved),
                child: iosGestureSlide
                    // iOS 手势期左缘动态阴影：同 _CoverRoute
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.18),
                              blurRadius: 12,
                              spreadRadius: -2,
                              offset: const Offset(-5, 0),
                            ),
                          ],
                        ),
                        child: content,
                      )
                    : content,
              ),
            );
          }
          if (phase != PredictiveBackPhase.idle) {
            return Stack(
              children: [
                transition,
                PredictiveCoverReturnView(animation: animation),
              ],
            );
          }
          return transition;
        },
      ),
    );
  }
}

/// cover 覆盖路由页体诊断壳：入转场时打 defer init/settled 时间戳。
/// 空壳延迟构建方案已否决（转场中纯背景滑入，下一页内容缺失）——页面
/// 性能由离屏缓存+渲显分离架构承担（RepaintBoundary retained 帧、
/// StaggerIn 转场后错峰、液态垫/信号静默）。buildPage 传入的 animation
/// 是 ModalRoute 的 offstage 代理（入场首帧指向 kAlwaysCompleteAnimation），
/// initState 恒读到 completed value=1.00 即时落定，内容恒直接构建渲染。
class _RouteDeferredBody extends StatefulWidget {
  const _RouteDeferredBody({required this.builder, required this.animation});

  final WidgetBuilder builder;

  final Animation<double> animation;

  @override
  State<_RouteDeferredBody> createState() => _RouteDeferredBodyState();
}

class _RouteDeferredBodyState extends State<_RouteDeferredBody> {
  late bool _settled = widget.animation.value >= 1.0;
  // 勿改回 late：late 字段首次访问才初始化，唯一访问点在 settled 打点处，
  // 那时才 start() 导致 elapsed 恒 0ms，日志会误导为「转场瞬跳 1.0」
  final Stopwatch _sinceInit = Stopwatch()..start();
  VoidCallback? _listener;

  @override
  void initState() {
    super.initState();
    AppLog.debug(
      'nav',
      'defer init t=${DateTime.now().millisecondsSinceEpoch % 1000000} '
          'status=${widget.animation.status} '
          'value=${widget.animation.value.toStringAsFixed(2)}',
    );
    if (_settled) return;
    _listener = _onTick;
    widget.animation.addListener(_listener!);
  }

  // 值监听即落定真值，不依赖 status 语义边角；逐帧比较只是一次 double 判断
  void _onTick() {
    if (widget.animation.value < 1.0) return;
    _cleanup();
    AppLog.debug('nav', 'defer settled +${_sinceInit.elapsedMilliseconds}ms');
    if (mounted) setState(() => _settled = true);
  }

  void _cleanup() {
    final listener = _listener;
    if (listener != null) widget.animation.removeListener(listener);
    _listener = null;
  }

  @override
  void dispose() {
    _cleanup();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_settled) return widget.builder(context);
    return const SizedBox.expand();
  }
}
