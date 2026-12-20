import 'dart:math' as math;
import 'dart:ui';
import '../widgets/ui_image_safe_dispose.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
// 仅引入 tabRow 纹理捕获所需的类型：rendering 全量导出会与 material 的
// Image 等撞名（shell 部件内 dart:ui 为无前缀导入）
import 'package:flutter/rendering.dart'
    show PipelineOwner, RenderProxyBox, RenderRepaintBoundary;
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
// 顶层水滴下沉机制（快照/通道/配方）：底栏与顶栏 tab 水滴共用库内
// 顶层宿主与按压动力学配方
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show
        DropletOverlaySnapshot,
        DropletDeformSpring,
        bottomBarDropletChannel,
        topTabDropletChannel,
        dropletBand,
        dropletHoleActive,
        dropletRefractBase,
        dropletVelocityMf,
        kDropletBulge,
        kDropletDeformCompY,
        kDropletDeformX,
        kDropletPressCap,
        kDropletPressGain,
        kDropletRefractBoost,
        kDropletVelocityGain;
import 'package:shared_preferences/shared_preferences.dart';
import '../core/application_logger.dart';
import '../core/app_colors.dart';
import '../core/haptics.dart';
import '../core/settings.dart';
import '../core/system_ui.dart';
import '../theme/theme_icon.dart';
import '../theme/theme_tint.dart';
import '../auth/auth_provider.dart';
import '../widgets/glass_settings.dart';
import '../widgets/landscape_page_fade.dart';
import 'landscape_tab_switcher.dart';
import 'page_switch_tab_view.dart'
    show tabSwipePageFraction, tabSwipeReleasePage;
import '../widgets/blur_budget.dart';
import '../widgets/orientation_transition.dart';
import '../widgets/app_toast.dart';
import '../widgets/predictive_dialog_route.dart';
import '../notifications/notification_service.dart';
import '../sync/auto_sync.dart';
import '../sync/sync_provider.dart' show syncProvider;
import '../widgets/mini_player_bar.dart' show LiveLiquidSurface;
import '../widgets/liquid_glass_tab_indicator.dart' show DropletEdgePainter;
import '../widgets/page_search_bar.dart';
import '../widgets/press_scale.dart';
import '../widgets/xianyu_glass.dart';
import '../widgets/chrome_glass_frame.dart';
import 'mini_player_overlay.dart'
    show miniBarMeasureKey, miniBarVisibleForCapture;
import '../widgets/custom_background.dart'
    show CustomBackgroundLayer, PageWallpaperScope;
import '../../pages/library/library_page.dart';
import '../../pages/library/library_folder_page.dart';
import '../../pages/library/song_list_page.dart';
import '../../pages/home/online_detail_page.dart';
import '../library/library_provider.dart' show Song;
import '../player/player_provider.dart' show QueueItem;
import '../../pages/cloud/cloud_disk_page.dart';
import '../cloud/cloud_registry.dart';
import '../../pages/favorites/favorites_page.dart';
import '../../pages/recent/recent_page.dart';
import '../../pages/playlist/playlists_page.dart';
import '../widgets/floating_search_bar.dart';
import '../widgets/skin_icon.dart';
import '../widgets/glass_appbar.dart' show GlassTopBar;
import '../widgets/landscape_top_bar.dart';
import '../../pages/account/account_page.dart';
import '../../pages/download/download_page.dart';
import '../../pages/settings/folder_picker_page.dart';
import '../../pages/remote/remote_library_page.dart';
import '../../pages/cloud/cloud_bind_page.dart';
import '../../pages/cloud/cloud_folder_picker_page.dart';
import '../../pages/home/daily_recommend_page.dart';
import '../../pages/home/top_lists_page.dart';
import '../../pages/home/recommend_sheets_page.dart';
import '../../pages/leaderboard/leaderboard_page.dart';
import '../../pages/leaderboard/leaderboard_prefetch.dart';
import '../../pages/search/search_page.dart';
import 'routes.dart';
import '../i18n/i18n.dart';
import 'dart:async';

part 'shell_mini_bar.dart';
part 'shell_back.dart';
part 'shell_landscape.dart';
part 'shell_bottom_bar.dart';
part 'shell_sliding_nav.dart';
part 'shell_side_rail.dart';
part 'shell_sliding_nav.ext1.dart';
part 'shell_sliding_nav.ext2.dart';

part 'shell_sliding_nav.widgets.dart';

/// 横屏右容器二级详情载荷：从一级面板（本地/网盘/搜索等）下钻的
/// 歌手/专辑/歌单详情内嵌右容器展示（替换当前面板内容，返回即清空
/// 回到一级面板）；竖屏仍走原路由全屏页，不受影响。
part 'shell.layout.dart';
part 'shell.types.dart';
part 'shell.app.dart';
part 'shell.ext1.dart';
part 'shell.ext2.dart';
part 'shell.ext3.dart';

class _ShellScaffoldState extends ConsumerState<_ShellScaffold>
    with WidgetsBindingObserver {
  void _setState(VoidCallback fn) => setState(fn);

  static final _jellyKey = GlobalKey<State<_JellySwitch>>();

  late final GoRouter _router;

  bool _isRootPath = true;

  double _railWidth = kLandscapeRailWidth;

  /// 拖拽宽度持久化：拖动中防抖落盘，启动时恢复
  static const _railWidthKey = 'landscape.railWidth';

  Timer? _railWidthPersistTimer;

  StreamSubscription<dynamic>? _rotationSub;

  /// 悬浮 chrome（底栏/悬浮顶栏）完全隐藏后整树卸载。Impeller 下
  /// Opacity(0.01) 常绘子树的 alpha 泄漏——内容以约 10% 亮度透出，二级页上
  /// 残留底栏与选中圆形（与 mini 播放条幽灵 bar 同源，那里已用整树卸载修掉）
  bool _chromeGone = false;

  /// 重挂载恢复帧：隐式动画（AnimatedOpacity/AnimatedScale）首建不播动画，
  /// 挂回首帧若目标值已是 1.0/1.0 会硬切，需先以隐藏目标渲染一帧
  bool _chromeRecovering = false;

  /// 恢复窗口：停绘后挂回的首帧 backdrop 采样未就绪，降级磨砂防黑闪
  bool _chromeFading = false;

  bool? _lastChromeHidden;

  Timer? _chromeGoneTimer;

  Timer? _chromeFadeTimer;

  static const _rootPaths = {'/', '/home', '/mine', '/plugin'};

  static bool _isRootPathOf(String path) => _rootPaths.contains(path);

  /// 页面原始内容捕获键：包住「背景色+页面内容」的 RepaintBoundary（见
  /// body Stack 首子层）。液态水滴按压期间逐帧 toImageSync 产 GPU 纹理，
  /// 喂底栏水滴透镜 shader 采样器 2（Xianyu materialBackdrop 等价物）
  // （原 _pageCaptureKey 已撤：页面纹理捕获源迁至根层 appRootCaptureKey）

  /// 最近一次页面原始内容捕获（null=尚未捕获，shader uPageOn=0 退回
  /// 玻璃面分支）
  NavDropletTabTexture? _pageTex;

  bool _pageCaptureScheduled = false;

  /// 上次页面纹理捕获时刻（拖拽换页节流基准，见 _schedulePageCapture）
  DateTime _pageCaptureAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = GoRouter.of(context);
    _isRootPath = _isRootPathOf(
      _routerTopPath(_router.routerDelegate.currentConfiguration),
    );
    ref.read(navOnRootPathProvider.notifier).state = _isRootPath;
    _router.routerDelegate.addListener(_onRouteChanged);
    // 悬浮 chrome 显隐驱动整树卸载/挂回：hidden = 计数 >0 || 非 root 路径，
    // 两路都要监听（二级页靠后者隐藏，计数不增）
    ref.listenManual(navBarHiddenProvider, (_, _) => _syncChromeHidden());
    ref.listenManual(navOnRootPathProvider, (_, _) => _syncChromeHidden());
    // 冷启动直接落在二级页时上面两个监听都不会触发，先同步一次
    _syncChromeGone(ref.read(navBarHiddenProvider) > 0 || !_isRootPath);
    // 液态水滴按压期间逐帧捕获原始页面内容（快照逐帧更新触发）
    navDropletSnapshot.addListener(_schedulePageCapture);
    // 顶栏 pill 液态快照同驱动页面纹理捕获（透镜采样器 2 双通道同源）
    topTabDropletChannel.snapshot.addListener(_schedulePageCapture);
    if (defaultTargetPlatform == TargetPlatform.android) {
      _rotationSub = const EventChannel(
        'xianyu/rotation/events',
      ).receiveBroadcastStream().listen(_onRotationEvent, onError: (_) {});
    }
    unawaited(_restoreRailWidth());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.routerDelegate.removeListener(_onRouteChanged);
    navDropletSnapshot.removeListener(_schedulePageCapture);
    topTabDropletChannel.snapshot.removeListener(_schedulePageCapture);
    // 帧末清理页面纹理：dispose 中同步置空/释放可能仍被当前帧 raster
    // 采样，延迟到下一帧末（同 navDropletTabTexture 清理时序）
    final pageTex = _pageTex;
    _pageTex = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      navDropletPageTexture.value = null;
      topTabDropletChannel.pageTexture.value = null;
      disposeImageSafe(pageTex?.image);
    });
    _libPaneMountTimer?.cancel();
    _rotationSub?.cancel();
    _chromeGoneTimer?.cancel();
    _chromeFadeTimer?.cancel();
    // 拖完立刻退出的场景：取消防抖并直接落盘
    _railWidthPersistTimer?.cancel();
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setDouble(_railWidthKey, _railWidth),
    );
    super.dispose();
  }

  static const Set<String> _noRotateRedirectPaths = <String>{
    '/player',
    '/scan',
    '/recognize',
    '/tv-login-confirm',
    '/shareBridge',
  };

  static String _routerTopPath(RouteMatchList config) {
    final last = config.matches.lastOrNull;
    if (last is ImperativeRouteMatch) return last.matches.uri.path;
    if (last is RouteMatch) return last.matchedLocation;
    if (last is ShellRouteMatch) return last.matchedLocation;
    return config.uri.path;
  }

  String? _rotateBackPath;

  bool? _lastPhysicalLandscape;

  bool _libPaneMountable = true;

  Timer? _libPaneMountTimer;

  // 转场中顶栏复用的旧 widget 实例（identical → 子树跳过 rebuild 保帧）
  Widget? _topBarCache;

  @override
  void didChangeMetrics() => _handleMetricsChanged();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screen = MediaQuery.maybeOf(context);
    final landscape =
        screen == null || screen.size.width >= screen.size.height * 1.05;

    if (_lastImmersive != landscape) {
      _lastImmersive = landscape;
      _applyLandscapeImmersive(landscape);
    }
  }

  bool _lastImmersive = false;

  (bool, bool, bool, Color?, int)? _lastNavBarSent;

  @override
  Widget build(BuildContext context) => _buildShell(context);
}
