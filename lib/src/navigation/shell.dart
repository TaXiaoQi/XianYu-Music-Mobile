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
    unawaited(
      guardFuture(
        _restoreRailWidth(),
        tag: 'lib/src/navigation/shell.dart:193',
      ),
    );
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

const double kLandscapeRailWidth = 210;

const double kLandscapeRailIconWidth = 60;

const double kLandscapeRailCollapseAt = 120;

/// 品牌胶囊「弦予」短档最小 rail 宽：再窄直接隐藏
const double kLandscapeBrandShortMinRail = 100;

/// 品牌胶囊全称档最小 rail 宽：低于此降「弦予」短档（100-150 区间）
const double kLandscapeBrandFullMinRail = 150;

final isLandscapeProvider = StateProvider<bool>((ref) => false);

final landscapeLibraryProvider = StateProvider<int?>((ref) => null);

final landscapeLibrarySearchActiveProvider = StateProvider<bool>(
  (ref) => false,
);

final landscapeLibraryQueryProvider = StateProvider<String>((ref) => '');

final landscapeLibrarySearchCtrlProvider = Provider<TextEditingController>((
  ref,
) {
  final ctrl = TextEditingController();
  ref.onDispose(ctrl.dispose);
  return ctrl;
});

final landscapeLibrarySearchFocusProvider = Provider<FocusNode>((ref) {
  final node = FocusNode();
  ref.onDispose(node.dispose);
  return node;
});

final landscapeAccountOpenProvider = StateProvider<bool>((ref) => false);

final landscapeDownloadOpenProvider = StateProvider<bool>((ref) => false);

final landscapePlaylistOpenProvider = StateProvider<String?>((ref) => null);

final landscapeContentPathProvider = StateProvider<String?>((ref) => null);

final landscapeDetailProvider = StateProvider<LandscapeDetail?>((ref) => null);

final musicLibraryPageKeys = List<GlobalKey>.generate(6, (_) => GlobalKey());

final landscapePaneOpenProvider = Provider<bool>((ref) {
  return ref.watch(landscapeAccountOpenProvider) ||
      ref.watch(landscapeDownloadOpenProvider) ||
      ref.watch(landscapeDetailProvider) != null ||
      ref.watch(landscapePlaylistOpenProvider) != null ||
      ref.watch(landscapeSearchOpenProvider) ||
      ref.watch(landscapeContentPathProvider) != null;
});

final landscapeSettingsCategoryProvider = StateProvider<String?>((ref) => null);

const Set<String> kLandscapeSettingPaths = <String>{
  '/settings/account',
  '/settings/general',
  '/settings/appearance',
  '/settings/lyrics',
  '/settings/playback',
  '/settings/download',
  '/settings/watch',
  '/settings/dlna',
  '/settings/tools',
  '/settings/advanced',
  '/about',
  '/plugin',
  '/plugin-manage',
  '/nav-manage',
  '/theme',
  '/wallpaper',
};

final navBarInsetProvider = Provider<double>((ref) {
  final landscape = ref.watch(isLandscapeProvider);
  // select 出本次实际用到的三字段，任一无关设置 setter 不再触发壳层重算
  final (position, floating) = ref.watch(
    settingsProvider.select(
      (s) => (
        s.valueOrNull?.navBarPosition,
        s.valueOrNull?.floatingNavBar ?? false,
      ),
    ),
  );
  if (landscape || position == NavBarPosition.side) return 82;
  // 顶部导航没有底栏：页面只需给 mini 播放条留白
  if (position == NavBarPosition.top) return 82;
  // 悬浮底栏是覆盖式，页面需多留白避让；固定底栏占位在布局内，只需留 mini 播放条。
  return floating ? 165 : 82;
});

final navBarHiddenProvider = StateProvider<int>((ref) => 0);

/// 当前是否处于根路径（'/'、'/home'、'/mine'）：底栏 hidden = 计数 >0 ||
/// 非 root 路径，设置等未混 HidesShellChrome 的二级页面靠后者隐藏；
/// 顶层水滴宿主（DropletOverlayHost，app.dart 传 hidden）据此对齐底栏显隐
final navOnRootPathProvider = StateProvider<bool>((ref) => true);

final shellTopBarOverrideProvider = StateProvider<ShellTopBarOverride?>(
  (ref) => null,
);

/// mini 播放条页面黑名单计数：混入 HideMiniBar 的页面（设置、搜索等）
/// 持有期间 >0，全局播放条在该页面落定后隐藏、离开后恢复
final miniBarHiddenProvider = StateProvider<int>((ref) => 0);

final sideBarExpandedProvider = StateProvider<bool>((ref) => false);

sealed class LandscapeDetail {
  const LandscapeDetail();
}

/// 本地歌曲列表（本地库歌手/专辑下钻、搜索页本地命中下钻）
class LandscapeSongListDetail extends LandscapeDetail {
  const LandscapeSongListDetail({required this.title, required this.loader});

  final String title;
  final Future<List<Song>> Function() loader;
}

/// 在线歌手/专辑/歌单/榜单详情
class LandscapeOnlineDetail extends LandscapeDetail {
  const LandscapeOnlineDetail(this.args);

  final OnlineDetailArgs args;
}

/// 网盘歌手/专辑分组下钻
class LandscapeCloudGroupDetail extends LandscapeDetail {
  const LandscapeCloudGroupDetail({required this.title, required this.items});

  final String title;
  final List<QueueItem> items;
}

/// 本地扫描目录勾选（文件夹页「添加目录」下钻）
class LandscapeFolderPickerDetail extends LandscapeDetail {
  const LandscapeFolderPickerDetail();
}

/// 远程音乐库管理（文件夹页左列入口下钻）
class LandscapeRemoteLibraryDetail extends LandscapeDetail {
  const LandscapeRemoteLibraryDetail();
}

/// 音源管理（文件夹页/网盘页/网盘浏览器入口下钻）
class LandscapeCloudManageDetail extends LandscapeDetail {
  const LandscapeCloudManageDetail();
}

/// 网盘已选文件夹管理（文件夹页网盘树「选择文件夹」下钻）
class LandscapeCloudPickerDetail extends LandscapeDetail {
  const LandscapeCloudPickerDetail({
    required this.providerId,
    required this.accountId,
  });

  final String providerId;
  final String accountId;
}

/// 壳层顶栏分支覆盖：分支页（如插件管理）把标题与右上角动作上交壳层，
/// 页面自身只渲染内容——底栏/顶栏/搜索条全部复用公共容器。
/// 页面 initState 注册、dispose 清除；未注册时顶栏走各分支默认形态
class ShellTopBarAction {
  const ShellTopBarAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
}

class ShellTopBarOverride {
  const ShellTopBarOverride({required this.title, required this.actions});

  final String title;
  final List<ShellTopBarAction> actions;

  /// 值等：重复注册同标题同动作（如横竖屏切换重写）不再触发
  /// shellTopBarOverrideProvider 的监听方（横屏壳 pane）无谓 rebuild。
  /// onPressed 闭包按同一函数实例判等（页面方法引用稳定）。
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ShellTopBarOverride &&
        other.title == title &&
        other.actions.length == actions.length &&
        () {
          for (var i = 0; i < actions.length; i++) {
            final a = actions[i];
            final b = other.actions[i];
            if (a.icon != b.icon || a.tooltip != b.tooltip) return false;
          }
          return true;
        }();
  }

  @override
  int get hashCode => Object.hash(title, actions.length);
}

class EmbeddedShellScope extends InheritedWidget {
  const EmbeddedShellScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EmbeddedShellScope>() != null;

  @override
  bool updateShouldNotify(EmbeddedShellScope oldWidget) => false;
}

extension _ShellBack on _AppShellState {
  void _handleBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
      return;
    }

    if (widget.navigationShell.currentIndex != 0) {
      widget.navigationShell.goBranch(0);
      return;
    }

    final now = DateTime.now();
    if (_lastBackTime == null ||
        now.difference(_lastBackTime!) > const Duration(seconds: 2)) {
      _lastBackTime = now;
      showXianYuToast(
        context,
        tr('再按一次退出应用'),
        duration: const Duration(seconds: 2),
      );
      return;
    }

    SystemNavigator.pop();
  }
}

mixin HidesShellChrome<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// 缓存 StateController 而非 ProviderContainer：本页可能被每页壁纸的
  /// 嵌套 ProviderScope 包住（RoutePageBackdrop/PageWallpaperScope），pop
  /// 后该子 container 已销毁，dispose 的 postFrame 若再经 container.read
  /// 会抛 "ProviderContainer already disposed" 且丢失减量——计数泄漏后
  /// chrome 永久隐藏。未 override 的全局 provider 状态挂在根 container
  /// 上，缓存 notifier 跨卸载读取始终安全且指向同一份计数。
  StateController<int>? _navBarHidden;

  bool _counted = false;

  bool get hidesChrome => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !hidesChrome) return;
      if (EmbeddedShellScope.of(context)) return;
      _navBarHidden = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(navBarHiddenProvider.notifier);
      _counted = true;
      _navBarHidden!.state++;
    });
  }

  @override
  void dispose() {
    if (_counted) {
      final controller = _navBarHidden;
      _counted = false;
      if (controller != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (controller.state > 0) controller.state--;
        });
      }
    }
    super.dispose();
  }
}

/// 页面级 mini 播放条黑名单：混入的页面（设置、搜索等）持有期间
/// miniBarHiddenProvider >0，全局播放条在该页面落定后隐藏、离开后恢复；
/// 转场期间不生效（条不受切换动画影响，落定后才淡出/淡入）

mixin HideMiniBar<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// 缓存 StateController 而非 ProviderContainer，原因同 HidesShellChrome：
  /// 嵌套 ProviderScope 包住的页面 pop 后子 container 已销毁，dispose 的
  /// postFrame 经 container.read 会抛 fatal 且丢失减量，miniBarHiddenProvider
  /// 计数泄漏 >0 → 全局 mini 播放条被永久隐藏（重启前不再恢复）
  StateController<int>? _miniBarHidden;

  bool _miniBarCounted = false;

  /// 本页被上层路由覆盖（push 了详情/子页）时是否继续压住播放条。
  /// 默认 true 维持整树隐藏（设置体系等依赖父级计数连坐）；
  /// 榜单页等"详情页应恢复播放条"的页面覆写为 false。
  bool get hideMiniBarWhenCovered => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (EmbeddedShellScope.of(context)) return;
      _miniBarHidden = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(miniBarHiddenProvider.notifier);
      _miniBarCounted = true;
      _miniBarHidden!.state++;
      if (hideMiniBarWhenCovered) return;
      // 监听被覆盖状态：覆盖层落定（secondaryAnimation completed）释放
      // 计数让播放条回归，覆盖层 pop 回来（dismissed）后重新压住
      final coverAnim = ModalRoute.of(context)?.secondaryAnimation;
      coverAnim?.addStatusListener(_onCoverStatusChanged);
      // 极端情况：页面创建时已被覆盖（如状态恢复），直接释放
      if (coverAnim?.status == AnimationStatus.completed) _releaseCount();
    });
  }

  void _onCoverStatusChanged(AnimationStatus status) {
    if (hideMiniBarWhenCovered) return;
    if (status == AnimationStatus.completed) {
      // 覆盖层落定：本页不可见，释放计数（已释放时幂等）
      _releaseCount();
    } else if (status == AnimationStatus.dismissed) {
      // 覆盖层离开、本页重新可见：重新压住
      if (_miniBarCounted || !mounted) return;
      _miniBarHidden?.state++;
      _miniBarCounted = true;
    }
    // forward/reverse 为转场途中，保持前一状态不动
  }

  void _releaseCount() {
    if (!_miniBarCounted) return;
    _miniBarCounted = false;
    final controller = _miniBarHidden;
    if (controller != null && controller.state > 0) controller.state--;
  }

  @override
  void dispose() {
    if (_miniBarCounted) {
      final controller = _miniBarHidden;
      _miniBarCounted = false;
      if (controller != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (controller.state > 0) controller.state--;
        });
      }
    }
    super.dispose();
  }
}

class HideShellChrome extends ConsumerStatefulWidget {
  const HideShellChrome({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<HideShellChrome> createState() => _HideShellChromeState();
}

class _HideShellChromeState extends ConsumerState<HideShellChrome>
    with HidesShellChrome {
  @override
  Widget build(BuildContext context) => widget.child;
}
