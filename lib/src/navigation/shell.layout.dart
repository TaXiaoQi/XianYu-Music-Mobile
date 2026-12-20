part of 'shell.dart';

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
