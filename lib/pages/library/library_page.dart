import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/theme/app_colors.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/page_sort_prefs.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/pinyin_key.dart';
import '../../src/core/settings.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/library/library_provider.dart';
import '../../src/core/saf_channel.dart';
import '../../src/library/song_removal.dart';
import '../../src/navigation/routes.dart' show coverPageRoute;
import '../../src/navigation/shell.dart';
import '../../src/responsive/landscape.dart';
import '../../src/player/player_provider.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/ui/cover_image.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/mini_player_bar.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';
import '../../src/ui/app_toast.dart';
import '../../src/widgets/batch_action_bar.dart';
import '../../src/ui/sheet_dialog.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/widgets/song_removal_sheet.dart';
import '../../src/widgets/letter_index_song_list.dart';
import '../../src/widgets/sort_dropdown.dart';
import '../download/download_page.dart';
import 'song_list_page.dart';
import 'hidden_songs_page.dart';
import 'trash_page.dart';
import '../../src/i18n/i18n.dart';

part 'library_page.tabs.dart';
part 'library_page.ext1.dart';
part 'library_page.ext2.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({
    super.key,
    this.initialTab = 0,
    this.paneEmbedded = false,
  });

  final int initialTab;

  /// 横屏音乐库面板专用：锁定面板态布局。切导航分支时
  /// landscapeLibraryProvider 先于 LandscapeTabSwitcher 退场动画清空，
  /// 若继续 watch 它，淡出中的本页会当场重建成路由态头部（全宽
  /// tab pill + 排序行）造成闪烁；传入 true 后面板态不再依赖该状态
  final bool paneEmbedded;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage>
    with TickerProviderStateMixin, HidesShellChrome {
  void _setState(VoidCallback fn) => setState(fn);

  late final TabController _tab;

  final TextEditingController _searchCtrl = TextEditingController();

  String _query = '';

  List<Song>? _searchResult;

  Timer? _searchDebounce;

  int _searchReq = 0;

  _SongSort _sort = _SongSort.none;

  bool _sortAsc = true;

  bool _hideDuplicates = false;

  // 顶栏「本地/下载」主切换：0=本地曲库，1=下载（下载管理内容内嵌本页）。
  // 显隐规则：有启用插件或已绑定网盘才展示该行（两者皆无时不占顶栏）。
  // 样式与下方「全部/歌手/专辑」同款：等宽分段 TabBar，二等分铺满整行。
  int _mainTab = 0;

  late final TabController _mainTabCtrl;

  List<Song>? _result;

  Timer? _debounce;

  int _req = 0;

  final SongBatchController _batch = SongBatchController();

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _tab.index = widget.initialTab.clamp(0, 2);
    _tab.addListener(_onTabChanged);
    _mainTabCtrl = TabController(length: 2, vsync: this);
    _batch.addListener(_onBatchChanged);
    // 恢复上次排序档/方向（退出页面不再回落默认）
    unawaited(
      guardFuture(
        _loadSortPrefs(),
        tag: 'lib/pages/library/library_page.dart:113',
      ),
    );
  }

  @override
  void dispose() {
    _tab.removeListener(_onTabChanged);
    _tab.dispose();
    _mainTabCtrl.dispose();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _debounce?.cancel();
    _batch.removeListener(_onBatchChanged);
    _batch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    // 排序/去重生效期间曲库数据到达（或变化）：重算结果集防止陈旧
    //（initState 恢复排序档时曲库可能尚未加载完）
    ref.listen(libraryProvider, (prev, next) {
      if ((_sort != _SongSort.none || _hideDuplicates) &&
          _query.isEmpty &&
          !next.loading) {
        _runFilter();
      }
    });
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final statusBar = MediaQuery.paddingOf(context).top;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    // paneEmbedded 短路时不订阅 landscapeLibraryProvider：面板态布局与
    // 该状态解耦（见 paneEmbedded 注释）
    final inMusicPane =
        widget.paneEmbedded || ref.watch(landscapeLibraryProvider) != null;
    // 顶栏「本地/下载」切换行显隐：有启用插件或已绑定网盘才展示（隐藏规则
    // 延续原「我的」下载入口逻辑，两者皆无时不占顶栏）；横屏面板态同样
    // 展示——切换行垫在面板 tab 行上方，切到下载时 tab 行整行隐藏、右容器
    // 内嵌下载管理内容
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );
    final hasCloud = ref.watch(
      boundCloudProvidersProvider.select(
        (a) => a.valueOrNull?.isNotEmpty ?? false,
      ),
    );
    final showSwitch = hasPlugin || hasCloud;
    final inDownloadTab = showSwitch && _mainTab == 1;

    if (inMusicPane) {
      ref.listen(landscapeLibraryQueryProvider, (prev, next) {
        if (_searchCtrl.text != next) _searchCtrl.text = next;
        _onSearchChanged(next);
      });
    }

    String fmt(int n) => n >= 10000
        ? '${(n / 10000).toStringAsFixed(n >= 100000 ? 0 : 1)}万'
        : '$n';

    final tabBar = TabBar(
      controller: _tab,
      isScrollable: false,
      tabs: [
        Tab(text: '全部 ${fmt(lib.songs.length)}'),
        Tab(text: '歌手 ${fmt(lib.artists.length)}'),
        Tab(text: '专辑 ${fmt(lib.albums.length)}'),
      ],
    );

    final paneTop = (inMusicPane && floating) ? statusBar + 66 : 0.0;

    final Widget header;
    final double headerTop;
    if (inMusicPane) {
      headerTop = paneTop;
      header = _buildPaneHeader(
        context,
        tabBar,
        floating,
        showSwitch: showSwitch,
        inDownloadTab: inDownloadTab,
      );
    } else if (floating || landscape) {
      // 悬浮态：贴顶悬浮 chrome。横屏固定态：shell 固定带（带内全局
      // chrome）盖住顶部，页面 header 整体下移到带下，沿用同款玻璃
      // 搜索/动作/tab 胶囊，不另画贴顶顶栏
      headerTop =
          (floating ? statusBar : GlassTopBar.height(context, topInset: 8)) + 8;
      header = FloatingSearchTopBar(
        onBack: () => context.pop(),
        field: FloatingGlassSearchField(
          controller: _searchCtrl,
          onChanged: _onSearchChanged,
          showClear: _query.isNotEmpty,
          onClear: _clearSearch,
          hint: tr('搜索歌曲、歌手、专辑'),
        ),
        action: PlatformCaps.showsLibraryAddEntry
            ? XianyuIconButton(
                icon: Icons.add,
                tooltip: tr('文件夹'),
                // 横屏音乐库容器内：切换右侧容器到文件夹管理页；竖屏走路由
                onTap: ref.watch(landscapeLibraryProvider) != null
                    ? () =>
                          ref.read(landscapeLibraryProvider.notifier).state = 5
                    : () => context.push('/library/folders'),
              )
            : const SizedBox.shrink(),
        // 有插件/网盘时 tabPill 位放「本地/下载」切换（同款胶囊分段）；
        // 选中本地时 tab 行退到 bottomPill，选中下载时 tab 行整行隐藏
        tabPill: showSwitch
            ? FloatingTabPill(
                controller: _mainTabCtrl,
                child: _buildMainSwitchTabBar(),
              )
            : FloatingTabPill(controller: _tab, child: tabBar),
        bottomPill: showSwitch && !inDownloadTab
            ? FloatingTabPill(controller: _tab, child: tabBar)
            : null,
      );
    } else {
      headerTop = 0;
      // 固定态：有插件/网盘时把切换行垫在 tab 行上方（选中下载时 tab
      // 行整行隐藏），无则维持原样
      final fixedBottom = showSwitch
          ? PreferredSizeProxy(
              height: 48 + (inDownloadTab ? 0.0 : tabBar.preferredSize.height),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildMainSwitchTabBar(),
                  if (!inDownloadTab) tabBar,
                ],
              ),
            )
          : tabBar;
      header = GlassTopBar(
        leading: const BackButton(),
        titleSpacing: 4,
        title: _buildSearchField(context),
        actions: [
          if (PlatformCaps.showsLibraryAddEntry)
            IconButton(
              tooltip: tr('文件夹'),
              // 横屏音乐库容器内：切换右侧容器到文件夹管理页；竖屏走路由
              onPressed: ref.watch(landscapeLibraryProvider) != null
                  ? () => ref.read(landscapeLibraryProvider.notifier).state = 5
                  : () => context.push('/library/folders'),
              icon: const Icon(Icons.add, size: 24),
            ),
        ],
        bottom: fixedBottom,
      );
    }

    // 悬浮 chrome 行高：搜索行 44；切换行（showSwitch=true 时显示）+58；
    // tab 行在 !inDownloadTab 时恒显示（showSwitch=false 时 tabPill 槽放的也
    // 是 _tab 分段胶囊），切到下载才整行隐藏——漏算这 58 会让下方排序工具栏
    // Positioned(top: topInset) 直接叠到分段胶囊上（透过玻璃看到图标重影）。
    final chromeH =
        44.0 + (showSwitch ? 58.0 : 0.0) + (!inDownloadTab ? 58.0 : 0.0);
    // 面板头部高：切换行（有插件/网盘时）+ tab 行（切到下载时整行隐藏）；
    // 悬浮态两行气泡拆独立，中间再留 10 间距
    final paneHeaderH =
        (showSwitch ? _kPaneHeaderHeight : 0.0) +
        (inDownloadTab ? 0.0 : _kPaneHeaderHeight) +
        (floating && showSwitch && !inDownloadTab ? 10.0 : 0.0);
    final topInset = inMusicPane
        ? paneTop + (floating ? 10 : 4) + paneHeaderH + 8
        : (floating || landscape
              ? (floating
                        ? statusBar
                        : GlassTopBar.height(context, topInset: 8)) +
                    8 +
                    chromeH +
                    14
              : GlassTopBar.height(context) +
                    (showSwitch
                        ? 48 +
                              (inDownloadTab
                                  ? 0.0
                                  : tabBar.preferredSize.height)
                        : tabBar.preferredSize.height));

    return HideShellChrome(
      child: PopScope(
        canPop: !_batch.batchMode,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) _batch.exit();
        },
        child: Scaffold(
          backgroundColor: appScaffoldBackground(context, ref),
          resizeToAvoidBottomInset: false,
          body: RepaintBoundary(
            child: Stack(
              children: [
                // 下载 tab 优先于曲库 loading：下载管理与曲库加载互不阻塞
                if (inDownloadTab)
                  DownloadContent(topInset: topInset)
                else if (lib.loading)
                  const Center(child: CircularProgressIndicator())
                else if (lib.error != null)
                  _ErrorView(
                    message: lib.error!,
                    onRetry: () => ref.read(libraryProvider.notifier).load(),
                  )
                else if (_query.isNotEmpty)
                  _buildSearchResults(topInset)
                else
                  TabBarView(
                    controller: _tab,
                    children: [
                      _AllSongsTab(
                        topInset: topInset,
                        sort: _sort,
                        ascending: _sortAsc,
                        hideDuplicates: _hideDuplicates,
                        result: _result,
                        batch: _batch,
                        inPane: inMusicPane,
                        onToggleDedup: () {
                          _hideDuplicates = !_hideDuplicates;
                          _onCriteriaChanged();
                        },
                        onSortChanged: _applySort,
                        onShowStats: _showStats,
                      ),
                      _ArtistsTab(topInset: topInset),
                      _AlbumsTab(topInset: topInset),
                    ],
                  ),
                Positioned(
                  top: headerTop,
                  left: (inMusicPane || floating) && floating ? 12 : 0,
                  right: (inMusicPane || floating) && floating ? 12 : 0,
                  child: header,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const double _kPaneHeaderHeight = 48.0;

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(tr('重试')),
          ),
        ],
      ),
    );
  }
}

List<Song> _filterSortSongs((List<Song>, String, int, bool, bool) args) {
  final (songs, query, sortIdx, hideDuplicates, asc) = args;
  List<Song> result = songs;
  if (query.isNotEmpty) {
    result = result
        .where(
          (s) =>
              s.title.toLowerCase().contains(query) ||
              s.artist.toLowerCase().contains(query) ||
              s.album.toLowerCase().contains(query),
        )
        .toList();
  }
  if (hideDuplicates) {
    final seen = <String, String>{};
    result = result.where((s) {
      final key = '${s.title.toLowerCase()}|${s.artist.toLowerCase()}';
      if (seen.containsKey(key)) return false;
      seen[key] = s.path;
      return true;
    }).toList();
  }
  final copy = [...result];
  // 排序键预计算：中文按拼音 A-Z（compute 隔离内运行，不卡 UI）
  final titleKeys = {for (final s in copy) s.path: pinyinSortKey(s.title)};
  final artistKeys = {for (final s in copy) s.path: pinyinSortKey(s.artist)};
  final albumKeys = {for (final s in copy) s.path: pinyinSortKey(s.album)};

  switch (_SongSort.values[sortIdx]) {
    case _SongSort.title:
      copy.sort(
        (a, b) => asc
            ? titleKeys[a.path]!.compareTo(titleKeys[b.path]!)
            : titleKeys[b.path]!.compareTo(titleKeys[a.path]!),
      );
    case _SongSort.artist:
      copy.sort((a, b) {
        final c = asc
            ? artistKeys[a.path]!.compareTo(artistKeys[b.path]!)
            : artistKeys[b.path]!.compareTo(artistKeys[a.path]!);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a.path]!.compareTo(titleKeys[b.path]!)
                  : titleKeys[b.path]!.compareTo(titleKeys[a.path]!));
      });
    case _SongSort.album:
      copy.sort((a, b) {
        final c = asc
            ? albumKeys[a.path]!.compareTo(albumKeys[b.path]!)
            : albumKeys[b.path]!.compareTo(albumKeys[a.path]!);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a.path]!.compareTo(titleKeys[b.path]!)
                  : titleKeys[b.path]!.compareTo(titleKeys[a.path]!));
      });
    case _SongSort.addedAt:
      break;
    case _SongSort.none:
      // 默认排序反向：手动/扫描序倒序展示
      if (!asc) {
        final reversed = copy.reversed.toList();
        copy
          ..clear()
          ..addAll(reversed);
      }
  }
  return copy;
}

String _songSortLabel(_SongSort s) => switch (s) {
  _SongSort.none => tr('默认排序'),
  _SongSort.title => tr('按 A-Z'),
  _SongSort.artist => tr('按歌手'),
  _SongSort.album => tr('按专辑'),
  _SongSort.addedAt => tr('按添加时间'),
};
