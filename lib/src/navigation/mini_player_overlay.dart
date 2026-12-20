import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/settings.dart';
import '../core/system_ui.dart';
import '../widgets/blur_budget.dart';
import '../widgets/chrome_glass_frame.dart'
    show
        addChromeFrameRollingExtraRegion,
        removeChromeFrameRollingExtraRegion,
        schedule;
import '../widgets/mini_player_bar.dart';
import '../widgets/predictive_cover_return.dart';
import 'routes.dart';
import 'shell.dart';

/// mini 播放条测量键：供 shell 侧 localToGlobal 量取屏幕矩形（水滴页面
/// 纹理抓帧区域并集覆盖 mini 条带）与滚动补帧额外覆盖区（见
/// _miniRollingRegion）。挂在 MiniPlayerBar 上，不产生任何 layer——
/// mini 条玻璃 backdrop 走 chrome 帧预模糊裁剪条快照（包侧
/// LiquidGlassSurface uSnapOn 路径），在根层捕获边界内被安全采样
final GlobalKey miniBarMeasureKey = GlobalKey();

/// mini 条当前是否实际可见、应纳入抓帧区域并集：隐藏/淡出/恢复窗口
/// （opacity 0.01 至整树停绘前 320ms）内不纳入，避免取景区域被放大。
/// 由 MiniPlayerOverlay.build 同步（普通字段：抓帧回调读取时取当前值）。
bool miniBarVisibleForCapture = false;

/// mini 播放条顶层宿主：
/// 挂载在 MaterialApp.builder 中 Navigator 之上的兄弟层级，
/// 让播放条成为全局唯一、常驻最上层的 chrome——所有页面（含播放页）
/// 的转场都从播放条背后滑过，页面不再内嵌自己的播放条。
/// 显隐与位置档位（底栏上方/屏幕底）实时跟随当前页面，变化通过与
/// 切换动画同节奏的隐式动画过渡，与页面转场同步完成。
/// 拖动松手时若停在底部停靠带内则吸附归位，恢复档位跟随。
class MiniPlayerOverlay extends ConsumerStatefulWidget {
  const MiniPlayerOverlay({super.key});

  @override
  ConsumerState<MiniPlayerOverlay> createState() => _MiniPlayerOverlayState();
}

class _MiniPlayerOverlayState extends ConsumerState<MiniPlayerOverlay> {
  double? _playerTop;
  double? _playerLeft;

  /// 宿主常驻注册的预测返回目标（封面落点）：取条的实际位置（含用户
  /// 拖拽自定义位置）。注册挂在宿主而非条子树——播放页打开期间条子树
  /// 会被 _barGone 整树卸载，手势飞回时目标不能跟着消失（否则落进
  /// PredictiveCoverReturnView 的左下兜底）
  double _returnLeft = 12;
  double _returnTop = 100;

  Rect _returnTargetProvider() =>
      Rect.fromLTWH(_returnLeft, _returnTop, 46, 46);

  Offset? _lastSeenShared;

  bool? _lastFloating;
  bool? _lastSide;

  bool _isPlayerDragging = false;

  /// 淡入淡出窗口标记：黑名单页显隐与播放页开合期间播放条透明度<1
  /// （saveLayer 生效），LiveLiquidSurface 的 shader 在其中采样图层自身
  /// 内容（空）→ 黑底；窗口内降级磨砂卡，动画结束后恢复实时液态
  bool _barFading = false;
  Timer? _barFadeTimer;

  /// 完全隐藏（淡出动画结束后）卸载播放条子树：Impeller 下 Opacity(0.01)
  /// 常绘子树的 alpha 泄漏——子树内容以 ~10% 亮度透出成二级页幽灵 bar
  /// （消融实验证实与 BackdropFilter 无关）。淡出结束后整树停绘，恢复
  /// 显示时先挂回子树再从 0.01 淡入；恢复首帧即进磨砂降级窗口，shader
  /// 在 saveLayer 内不活跃，无黑闪
  bool _barGone = false;

  /// 重挂载恢复帧：隐式动画（AnimatedOpacity/AnimatedScale）首建不播动画，
  /// 若挂回当帧目标值已是 1.0/1.0，露出会硬切。挂回首帧先以隐藏目标
  /// （0.01/0.92）渲染，帧末翻回真实目标，让淡入/缩放从隐藏值起步
  bool _barRecovering = false;
  bool? _lastHidden;
  Timer? _barGoneTimer;

  /// 预测返回手势进行中：mini 条提前现身接应飞回的封面（飞回落点即条
  /// 位置），手势取消则收回；pop commit 后 playerOpen 翻 false 自然接管
  bool _returnPeek = false;

  /// 滚动补帧额外区域登记回调（存字段：dispose 时按同一引用移除）
  Rect? Function()? _rollingRegionProvider;

  void _onReturnChanged() {
    if (!mounted) return;
    _returnPeek = ref.read(predictiveCoverReturnProvider).returning.value;
    if (playerOpenNotifier.value) setState(() {});
  }

  /// 位置档位（是否坐在页面底部低位）：实时跟随当前页面，
  /// 变化通过与页面切换同节奏的隐式动画同步过渡
  bool _lowState = false;

  /// 与 _FixedChrome 的塌缩判据同源：根路径之外一律低位档。
  /// HidesShellChrome 计数保留作 OR 输入，但不再单独兜底——
  /// pushReplacement 等特殊入口下计数可能丢失，路由位置是可靠信号
  // 与 shell.dart 的根路径白名单同口径：分支页都算根路径（mini 条坐
  // 高位档配合展开的固定底栏），新增分支必须同步这里
  static const _rootPaths = {'/', '/home', '/mine', '/plugin'};

  /// mini 播放条页面黑名单（HideMiniBar 混入页）的路由路径：
  /// 持有期间播放条抹除吸附位置——原位淡出、不滑向低位档；
  /// 退出后路径离开集合，档位自动恢复常规跟随
  static const _barHiddenPaths = {
    '/settings',
    '/wallpaper',
    '/library/folders',
    '/search',
    '/home/toplists',
    '/home/recommend-sheets',
    '/account',
    '/leaderboard',
    '/scan',
  };

  static bool _routeHidesBarOnly(String path) => _barHiddenPaths.contains(path);

  static String _routerTopPath(RouteMatchList config) {
    final last = config.matches.lastOrNull;
    if (last is ImperativeRouteMatch) return last.matches.uri.path;
    if (last is RouteMatch) return last.matchedLocation;
    if (last is ShellRouteMatch) return last.matchedLocation;
    return config.uri.path;
  }

  bool get _routeLow => !_rootPaths.contains(
    _routerTopPath(appRouter.routerDelegate.currentConfiguration),
  );

  bool get _routeKeepsBarHidden => _routeHidesBarOnly(
    _routerTopPath(appRouter.routerDelegate.currentConfiguration),
  );

  @override
  void initState() {
    super.initState();
    _lowState = ref.read(navBarHiddenProvider) > 0 || _routeLow;
    if (_routeKeepsBarHidden) _lowState = false;
    // hiddenCount 的增减与路由切换都发生在页面进出（转场）期间，变化立即同步：
    // 档位滑动、显隐淡入淡出与页面切换动画同节奏、同步完成
    ref.listenManual(navBarHiddenProvider, (_, _) => _syncLow());
    ref.listenManual(miniBarHiddenProvider, (_, _) {
      _markBarFading();
      // 黑名单计数归零（pop 回可显示页）后补一次档位同步：routerDelegate
      // 的 pop 通知先于页面 dispose（计数帧末才减），若那次同步被跳过，
      // 档位会卡在隐藏期的值——条停错档
      _syncLow();
    });
    appRouter.routerDelegate.addListener(_syncLow);
    playerOpenNotifier.addListener(_onPlayerOpenChanged);
    // 滚动补帧额外覆盖区接线：mini 条带并入滚动抓帧 region，自由位
    // （远离顶/底栏）时裁剪条也能跟随滚动刷新（按回调身份登记/移除）
    _rollingRegionProvider = _miniRollingRegion;
    addChromeFrameRollingExtraRegion(_rollingRegionProvider!);
    ref
        .read(predictiveCoverReturnProvider)
        .returning
        .addListener(_onReturnChanged);
    ref
        .read(predictiveCoverReturnProvider)
        .registerTarget(_returnTargetProvider);
  }

  @override
  void dispose() {
    appRouter.routerDelegate.removeListener(_syncLow);
    playerOpenNotifier.removeListener(_onPlayerOpenChanged);
    final regionProvider = _rollingRegionProvider;
    if (regionProvider != null) {
      removeChromeFrameRollingExtraRegion(regionProvider);
      _rollingRegionProvider = null;
    }
    miniBarVisibleForCapture = false;
    ref
        .read(predictiveCoverReturnProvider)
        .returning
        .removeListener(_onReturnChanged);
    ref
        .read(predictiveCoverReturnProvider)
        .unregisterTarget(_returnTargetProvider);
    _barFadeTimer?.cancel();
    _barGoneTimer?.cancel();
    super.dispose();
  }

  /// 滚动补帧额外覆盖区：mini 条带（外扩 32 保住裁剪条 blur 采样余量，
  /// 液态档位最大 sigma 2.75 → pad≈17.5，32 足够）。隐藏/淡出/恢复窗口
  /// 与整树停绘后不纳入；条子树卸载时测量键失联同样返回 null
  Rect? _miniRollingRegion() {
    if (!miniBarVisibleForCapture) return null;
    final ro = miniBarMeasureKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) {
      return null;
    }
    final rect = (ro.localToGlobal(Offset.zero) & ro.size).inflate(32);
    return rect.isEmpty ? null : rect;
  }

  /// hidden 变化时调度子树卸载/挂回：淡出动画（240ms）结束后整树停绘；
  /// 恢复显示立即挂回并同步进磨砂降级窗口（0.01 saveLayer 内 shader 不活跃）
  void _syncBarGone(bool hidden) {
    if (_lastHidden == hidden) return;
    _lastHidden = hidden;
    if (hidden) {
      _barGoneTimer?.cancel();
      _barGoneTimer = Timer(const Duration(milliseconds: 320), () {
        if (mounted) setState(() => _barGone = true);
      });
    } else {
      _barGoneTimer?.cancel();
      if (_barGone) {
        _barGone = false;
        // 挂回首帧以隐藏目标渲染，帧末翻回真实目标 → 隐式动画
        // 从 0.01/0.92 起步，露出恢复淡入+缩放（否则重挂载首建直接 1.0 硬切）
        _barRecovering = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _barRecovering = false);
        });
        _barFadeTimer?.cancel();
        _barFading = true;
        _barFadeTimer = Timer(const Duration(milliseconds: 280), () {
          if (mounted) setState(() => _barFading = false);
        });
      }
    }
  }

  void _syncLow() {
    if (!mounted) return;
    // 档位实时跟随当前页面：变化通过与页面切换同节奏的隐式动画
    // 与转场同步完成，吸附也随切换动画同步执行；mini 播放条黑名单页
    // 持有期间抹除吸附位置（原位淡出，无吸附滑动）
    var low = ref.read(navBarHiddenProvider) > 0 || _routeLow;
    if (_routeKeepsBarHidden) low = false;
    if (low != _lowState) setState(() => _lowState = low);
  }

  void _onPlayerOpenChanged() {
    if (!mounted) return;
    _markBarFading();
    setState(() {});
  }

  /// 淡入淡出窗口内降级磨砂卡（chromeDur 约 240ms，留余量）：推迟到帧末
  /// 置位，确保转场首帧（opacity 恒 1，无 saveLayer）不被降级打断
  void _markBarFading() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _barFadeTimer?.cancel();
      setState(() => _barFading = true);
      _barFadeTimer = Timer(const Duration(milliseconds: 280), () {
        if (!mounted) return;
        setState(() => _barFading = false);
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final floating =
        ref.read(
          settingsProvider.select((s) => s.valueOrNull?.floatingNavBar),
        ) ??
        true;
    final screen = MediaQuery.maybeOf(context);
    final landscape =
        screen == null || screen.size.width >= screen.size.height * 1.05;
    // null 默认必须与 shell 同口径（bottom）：设置未就绪窗口 valueOrNull
    // 为 null，按「非 bottom」处理会让条贴底 12px 停靠，被 shell 正常
    // 渲染的悬浮底栏压在下面（穿透观感）；?? bottom 后与底栏渲染一致，
    // 条稳定停在底栏上方高位档，设置载入后无档位跳变
    final side =
        landscape ||
        ((ref.read(
                  settingsProvider.select((s) => s.valueOrNull?.navBarPosition),
                ) ??
                NavBarPosition.bottom) !=
            NavBarPosition.bottom);
    if ((_lastFloating != null && _lastFloating != floating) ||
        (_lastSide != null && _lastSide != side)) {
      _playerTop = null;
      _playerLeft = null;
    }
    _lastFloating = floating;
    _lastSide = side;
  }

  bool get _currentLandscape {
    final screen = MediaQuery.maybeOf(context);
    return screen == null || screen.size.width >= screen.size.height * 1.05;
  }

  /// 当前方向的位置固定开关（外观设置「mini播放条」分组）：与 shell 条
  /// 共用 store，锁定时 overlay 条同样禁拖（位置即锁定位置）
  bool get _posLockedNow => _posLockedFor(_currentLandscape);

  bool _posLockedFor(bool landscape) {
    final s = ref.read(settingsProvider).valueOrNull;
    return landscape
        ? (s?.miniBarLockLandscape ?? false)
        : (s?.miniBarLockPortrait ?? false);
  }

  void _onPlayerPanStart(DragStartDetails details) {
    if (_posLockedNow) return;
    setState(() {
      _isPlayerDragging = true;
      _playerLeft ??= MiniBarPositionStore.get(_currentLandscape)?.dx;
      _playerTop ??= MiniBarPositionStore.get(_currentLandscape)?.dy;
    });
    setGlobalDragging(true);
  }

  /// 拖拽/停靠纵向上限：让位缩放画布内的悬浮顶栏（间距与栏高都在
  /// 缩放子树内，视觉高度随样式大小放大；安全区 padding 是真实视口
  /// 值不缩放）。尾部 8 是自由呼吸间距，不随缩放
  double _playerMinTop(double paddingTop, bool landscape, double uiScale) =>
      paddingTop + 8.0 * uiScale + (landscape ? 44.0 : 40.0) * uiScale + 8.0;

  void _onPlayerPanUpdate(
    DragUpdateDetails details,
    Size screenSize,
    EdgeInsets padding,
    double defaultLeft,
    double defaultTop,
    double maxTop,
    double miniBarW,
    double landscapeLeftBound,
    double landscapeRightBound,
    bool landscape,
    double uiScale,
  ) {
    if (_posLockedNow) return;
    final currentLeft = _playerLeft ?? defaultLeft;
    final currentTop = _playerTop ?? defaultTop;

    final barW = landscape ? miniBarW : (screenSize.width - 24.0);
    final minLeft = landscape ? landscapeLeftBound : 6.0;
    final maxLeft = landscape
        ? landscapeRightBound
        : (screenSize.width - barW - 6.0);
    final minTop = _playerMinTop(padding.top, landscape, uiScale);

    setState(() {
      _playerLeft = (currentLeft + details.delta.dx).clamp(
        minLeft,
        maxLeft > minLeft ? maxLeft : minLeft,
      );
      _playerTop = (currentTop + details.delta.dy).clamp(
        minTop,
        maxTop > minTop ? maxTop : minTop,
      );
    });
  }

  void _onPlayerPanEnd(
    DragEndDetails details,
    double defaultLeft,
    double defaultTop,
    double maxTop,
  ) {
    setState(() {
      _isPlayerDragging = false;
    });
    setGlobalDragging(false);
    schedule();

    final l = _playerLeft;
    final t = _playerTop;
    if (l == null || t == null) return;
    if (t >= maxTop - 12.0) {
      // 手动贴底（距停靠档 12px 内）才触发吸附归位——清除自定义位置，
      // 条滑回当前页面的停靠档位并恢复档位跟随（store 必须一并清空，
      // 否则 stale 的自定义位置会在 build 回退链中被重新采用，
      // 条永远回不到停靠档）
      _playerLeft = null;
      _playerTop = null;
      MiniBarPositionStore.set(_currentLandscape, null);
      return;
    }
    MiniBarPositionStore.set(_currentLandscape, Offset(l, t));
    _playerLeft = null;
    _playerTop = null;
  }

  void _onPlayerPanCancel() {
    setState(() {
      _isPlayerDragging = false;
    });
    setGlobalDragging(false);
    schedule();
  }

  @override
  Widget build(BuildContext context) {
    miniBarVisibleForCapture = false;
    final screenSize = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final safeBottom = padding.bottom;

    final landscape = screenSize.width >= screenSize.height * 1.05;

    final floating =
        ref.watch(
          settingsProvider.select((s) => s.valueOrNull?.floatingNavBar),
        ) ??
        true;

    // 侧栏与顶部导航模式都没有底栏：mini 条停靠/拖拽下限按无底栏处理
    // （贴底缘 12px），不吃固定底栏的 64px 让位
    final isSide =
        landscape ||
        ((ref.watch(
                  settingsProvider.select((s) => s.valueOrNull?.navBarPosition),
                ) ??
                NavBarPosition.bottom) !=
            NavBarPosition.bottom);

    final accountOpen = landscape && ref.watch(landscapeAccountOpenProvider);

    final playerOpen = playerOpenNotifier.value;

    // 黑名单页（设置/搜索等 HideMiniBar）持有期间隐藏：变化通过与
    // 切换动画同节奏的隐式动画与页面转场同步完成
    final pageHidesBar = ref.watch(miniBarHiddenProvider) > 0;
    final hidden = (playerOpen && !_returnPeek) || pageHidesBar;
    _syncBarGone(hidden);

    final miniBarW = landscape
        ? math.min(screenSize.width * 0.55, 520.0)
        : (screenSize.width - 24.0);

    final leftCutout = landscape ? padding.left : 0.0;
    final rightCutout = landscape ? padding.right : 0.0;

    late final double defaultLeft;
    var landscapeLeftBound = 6.0;
    var landscapeRightBound = 30.0;
    if (landscape) {
      landscapeLeftBound = math.max(leftCutout, 6.0);
      landscapeRightBound =
          screenSize.width -
          miniBarW -
          (rightCutout > 0 ? rightCutout + 12 : 16);
      defaultLeft = landscapeRightBound > landscapeLeftBound
          ? ((screenSize.width - miniBarW) / 2.0).clamp(
              landscapeLeftBound,
              landscapeRightBound,
            )
          : landscapeLeftBound;
    } else {
      defaultLeft = 12.0;
    }
    // 样式大小缩放：路由子树（含顶栏/底栏）在 app.dart 里按 FittedBox
    // 等比放大（逻辑画布 = 视口 / 缩放），mini 条是不参与缩放的系统
    // chrome——对缩放后 chrome 的让位高度必须乘同一缩放因子，否则
    // 大/特大档下底栏实际占位大于预留，mini 条压进底栏/顶栏
    //（口径同 app.dart：跟随系统档乘系统字体缩放因子，固定档查表）
    // select 缩放档：常驻 overlay 不随无关设置 setter 重建
    final uiIndex = ref.watch(
      settingsProvider.select((s) => uiScaleIndexFor(s.valueOrNull, landscape)),
    );
    final uiScale = uiIndex < 0
        ? MediaQuery.textScalerOf(context).scale(100) / 100
        : uiScaleOf(uiIndex);

    // 低位停靠档（二级页/无底栏导航模式）：与悬浮底栏同款下沉留空
    // （8px + 安全区折扣，三键导航不打折），不直接贴在 Home 横条上；
    // 8px 在缩放画布内布局，视觉上随样式大小放大
    final lowGap = 8.0 * uiScale + chromeBottomSink(safeBottom);
    // 高位停靠档让位底栏：必须用 navBarContentHeight（iOS 80pt）而非
    // 硬编码 70——iOS 26 底栏抬到 80 后 70 会让 mini 条压住胶囊顶
    // ~10pt，顶层水滴（居中图标、上缘贴胶囊顶）会叠到 mini 条上；
    // 且乘样式大小缩放（底栏在缩放子树内整体放大）
    final navH = navBarContentHeight * uiScale;
    // 让位间距与悬浮底栏底边距同源（kFloatingNavBarBottomMargin，2026-11-27
    // 8→2 后旧硬编码 8 造成停靠档比底栏顶缘高 6px「贴不住」）；iOS 叠加
    // 基线抬升（12-03 floatingNavBarBaseLift 抬的是底栏顶缘，mini 条须
    // 同步让位，否则压住抬升后的底栏）；固定底栏维持 8px 呼吸间距
    final chromeGap = floating
        ? (kFloatingNavBarBottomMargin + floatingNavBarBaseLift()) * uiScale
        : 8.0 * uiScale;
    final defaultTop = isSide
        ? (screenSize.height - lowGap - 58.0)
        : (floating
              ? (_lowState
                    ? (screenSize.height - lowGap - 58.0)
                    : (screenSize.height -
                          chromeBottomSink(safeBottom) -
                          chromeGap -
                          navH -
                          58.0))
              : (_lowState
                    // 固定底栏在二级页同样塌缩隐藏（_FixedChrome 高度归零），
                    // 低位停靠档与悬浮模式一致
                    ? (screenSize.height - lowGap - 58.0)
                    : (screenSize.height -
                          chromeBottomSink(safeBottom) -
                          chromeGap -
                          navH -
                          58.0)));

    final batchLift = ref.watch(batchBarLiftProvider);
    final liftedDefaultTop = defaultTop - batchLift;

    final dragMaxTop = () {
      final barH = 58.0;
      if (isSide) return screenSize.height - lowGap - barH - batchLift;
      if (floating) {
        return _lowState
            ? (screenSize.height - lowGap - barH)
            : (screenSize.height -
                  chromeBottomSink(safeBottom) -
                  chromeGap -
                  navH -
                  barH -
                  batchLift);
      }
      return _lowState
          ? (screenSize.height - lowGap - barH)
          : (screenSize.height -
                chromeBottomSink(safeBottom) -
                chromeGap -
                navH -
                barH -
                batchLift);
    }();

    // 位置固定开关：watch 触发即时上锁/解锁重建（与 shell 条同语义，
    // 手势层经 _posLockedNow 判定禁拖）
    ref.watch(
      settingsProvider.select((s) {
        final v = s.valueOrNull;
        return landscape
            ? (v?.miniBarLockLandscape ?? false)
            : (v?.miniBarLockPortrait ?? false);
      }),
    );
    final shared = MiniBarPositionStore.get(landscape);
    final shellMinLeft = landscape ? landscapeLeftBound : 6.0;
    final shellMaxLeft = landscape
        ? landscapeRightBound
        : (screenSize.width - (screenSize.width - 24.0) - 6.0);
    final actualLeft = (_playerLeft ?? shared?.dx ?? defaultLeft)
        .clamp(
          shellMinLeft,
          shellMaxLeft > shellMinLeft ? shellMaxLeft : shellMinLeft,
        )
        .toDouble();
    final minTopClamped = _playerMinTop(padding.top, landscape, uiScale);
    // 旧几何记忆位漂移归位：底栏边距/高度历经多次调整（8→2、70 统一、
    // iOS 80），老版本保存的停靠档附近位置在现几何下会悬空 30-50px 读作
    // 「贴不住底栏」。距现停靠档 48px 内（含其下方，下方本就被 clamp
    // 抬回）的记忆视为漂移残留——清存储回落停靠档；贴档 12px 内本就由
    // panEnd 吸附清空，远处自由拖放位不受影响
    var storeTop = shared?.dy;
    if (storeTop != null && !_isPlayerDragging) {
      final drift = dragMaxTop - storeTop;
      if (drift < 0 || drift <= 48.0) {
        MiniBarPositionStore.set(landscape, null);
        storeTop = null;
      }
    }
    final actualTop = (_playerTop ?? storeTop ?? liftedDefaultTop)
        .clamp(minTopClamped, math.max(minTopClamped, dragMaxTop.toDouble()))
        .toDouble();

    final adoptedExternal =
        shared != null && shared != _lastSeenShared && !_isPlayerDragging;
    _lastSeenShared = shared;

    // 飞回落点跟条的实际位置（含拖拽/吸附），供预测返回与飞行封面使用
    _returnLeft = actualLeft;
    _returnTop = actualTop;

    if (accountOpen) return const SizedBox.shrink();

    // 播放页在五级模型中高于播放条：推入时条立即让位（播放页物理盖过，
    // 无需渐隐）；返回露出时走 240ms 渐变
    final chromeDur = playerOpen
        ? Duration.zero
        : const Duration(milliseconds: 240);
    // 重挂载恢复帧沿用隐藏目标（见 _barRecovering），显隐动画从隐藏值起步
    final effHidden = hidden || _barRecovering;
    miniBarVisibleForCapture =
        !effHidden && !_barFading && !_barRecovering && !_barGone;

    return AnimatedPositioned(
      duration: (_isPlayerDragging || adoptedExternal)
          ? Duration.zero
          : const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      left: actualLeft,
      top: actualTop,
      width: miniBarW,
      child: AnimatedOpacity(
        duration: chromeDur,
        curve: Curves.easeOutCubic,
        // 最低 0.01 不归零：opacity=0 会整树停绘，再次显示首帧 backdrop
        // 采样未就绪闪黑；隐去期间保持绘制即无黑闪。Impeller 下 0.01
        // 常绘子树有 alpha 泄漏残影，淡出结束后由 _barGone 整树卸载
        opacity: effHidden ? 0.01 : 1.0,
        child: _barGone
            ? const SizedBox.shrink()
            : AnimatedScale(
                duration: chromeDur,
                curve: Curves.easeOutCubic,
                scale: effHidden ? 0.92 : 1.0,
                child: IgnorePointer(
                  ignoring: effHidden,
                  child: MiniPlayerBar(
                    key: miniBarMeasureKey,
                    degraded: hidden || _barFading,
                    onPanStart: _onPlayerPanStart,
                    onPanUpdate: (d) => _onPlayerPanUpdate(
                      d,
                      screenSize,
                      padding,
                      defaultLeft,
                      defaultTop,
                      dragMaxTop,
                      miniBarW,
                      landscapeLeftBound,
                      landscapeRightBound,
                      landscape,
                      uiScale,
                    ),
                    onPanEnd: (d) =>
                        _onPlayerPanEnd(d, defaultLeft, defaultTop, dragMaxTop),
                    onPanCancel: _onPlayerPanCancel,
                    registerTarget: !hidden,
                    heroTag: hidden ? null : 'player-cover',
                  ),
                ),
              ),
      ),
    );
  }
}
