import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/core/app_colors.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/page_sort_prefs.dart';
import '../../src/core/pinyin_key.dart';
import '../../src/core/settings.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/library/library_provider.dart';
import '../../src/library/saf_channel.dart';
import '../../src/library/song_removal.dart';
import '../../src/navigation/routes.dart' show coverPageRoute;
import '../../src/navigation/shell.dart';
import '../../src/responsive/landscape.dart';
import '../../src/player/player_provider.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/cover_image.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/mini_player_bar.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/batch_action_bar.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/widgets/song_removal_sheet.dart';
import '../../src/widgets/letter_index_song_list.dart';
import '../../src/widgets/sort_dropdown.dart';
import '../download/download_page.dart';
import 'song_list_page.dart';
import 'hidden_songs_page.dart';
import 'trash_page.dart';
import '../../src/i18n/i18n.dart';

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

  void _setMainTab(int i) {
    if (_mainTab == i) return;
    setState(() => _mainTab = i);
    // 批量模式是本地曲库专属，切到下载时退出
    if (i == 1 && _batch.batchMode) _batch.exit();
  }

  Widget _buildMainSwitchTabBar() {
    return TabBar(
      controller: _mainTabCtrl,
      onTap: _setMainTab,
      isScrollable: false,
      tabs: [
        Tab(text: tr('本地')),
        Tab(text: tr('下载')),
      ],
    );
  }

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
    unawaited(_loadSortPrefs());
  }

  Future<void> _loadSortPrefs() async {
    final (idx, asc) = await PageSortPrefs.load('library');
    if (!mounted) return;
    final sort = _SongSort.values[idx.clamp(0, _SongSort.values.length - 1)];
    setState(() {
      _sort = sort;
      _sortAsc = asc;
    });
    // 曲库可能尚未加载完：非默认档先算一次，数据到达后由 build 内
    // listen 重算兜底
    if ((sort != _SongSort.none || _hideDuplicates) &&
        ref.read(libraryProvider).songs.isNotEmpty) {
      _runFilter();
    }
  }

  void _onBatchChanged() {
    if (!_batch.batchMode) {
      ref.read(batchBarLiftProvider.notifier).state = 0;
    }
  }

  void _onTabChanged() {
    if (!_tab.indexIsChanging) {
      setState(() {});
    }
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

  void _onCriteriaChanged() {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), _runFilter);
  }

  Future<void> _runFilter() async {
    final gen = ++_req;
    final songs = ref.read(libraryProvider).songs;
    final out = await compute(_filterSortSongs, (
      songs,
      '',
      _sort.index,
      _hideDuplicates,
      _sortAsc,
    ));
    if (!mounted || gen != _req) return;
    setState(() => _result = out);
  }

  void _applySort(_SongSort type, bool asc) {
    _sort = type;
    _sortAsc = asc;
    unawaited(PageSortPrefs.save('library', type.index, asc));
    _onCriteriaChanged();
  }

  void _showStats(BuildContext context, LibraryState lib) {
    final total = lib.songs.length;
    final durationMs = lib.songs.fold<int>(
      0,
      (sum, s) => sum + s.duration * 1000,
    );
    final formatMap = <String, int>{};
    for (final s in lib.songs) {
      final f = s.format.isEmpty ? tr('未知') : s.format.toUpperCase();
      formatMap[f] = (formatMap[f] ?? 0) + 1;
    }
    final formats = formatMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    showSheetDialog<void>(
      context,
      (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('曲库统计'),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 14),
            _StatRow(label: tr('歌曲总数'), value: '$total 首'),
            _StatRow(label: tr('总时长'), value: _fmtDuration(durationMs)),
            _StatRow(label: tr('歌手'), value: '${lib.artists.length} 位'),
            _StatRow(label: tr('专辑'), value: '${lib.albums.length} 张'),
            _StatRow(label: tr('文件夹'), value: '${lib.folders.length} 个'),
            if (formats.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final f in formats)
                _StatRow(label: f.key, value: '${f.value} 首'),
            ],
            const SizedBox(height: 8),
            Icon(
              Icons.info_outline,
              size: 14,
              color: Theme.of(ctx).colorScheme.outline,
            ),
            const SizedBox(height: 4),
            Text(
              tr('统计基于本地曲库'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(ctx).colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtDuration(int ms) {
    final sec = (ms / 1000).round();
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    if (h > 0) return '$h 小时 $m 分钟';
    return '$m 分钟';
  }

  Widget _buildSongsActions(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (PlatformCaps.showsLibraryAddEntry) ...[
          IconButton(
            tooltip: tr('文件夹'),
            // 横屏音乐库容器内：切换右侧容器到文件夹管理页；竖屏走路由
            onPressed: ref.watch(landscapeLibraryProvider) != null
                ? () => ref.read(landscapeLibraryProvider.notifier).state = 5
                : () => context.push('/library/folders'),
            icon: const Icon(Icons.add, size: 22),
          ),
          const SizedBox(width: 2),
        ],
        Tooltip(
          message: _hideDuplicates ? tr('已隐藏重复歌曲') : tr('隐藏重复歌曲'),
          child: IconButton(
            icon: Icon(
              _hideDuplicates ? Icons.flip_to_front : Icons.flip_to_back,
              color: _hideDuplicates ? scheme.primary : null,
            ),
            onPressed: () {
              _hideDuplicates = !_hideDuplicates;
              _onCriteriaChanged();
            },
          ),
        ),
        IconButton(
          icon: const Icon(Icons.bar_chart),
          tooltip: tr('曲库统计'),
          onPressed: () => _showStats(context, ref.read(libraryProvider)),
        ),
        // ListenableBuilder 跟随批量控制器：enter/exit 不走页面 setState，
        // 按钮图标与回调需自行监听刷新，否则闭包持旧 inBatch 再点只会
        // 重复 enter（批量无法点击退出）
        ListenableBuilder(
          listenable: _batch,
          builder: (context, _) {
            final inBatch = _batch.batchMode;
            return IconButton(
              // 图标与网盘页面板 tab 行批量钮统一（checklist/check 切换）
              icon: Icon(
                inBatch ? Icons.check_rounded : Icons.checklist_rounded,
                size: 22,
                color: inBatch ? scheme.primary : null,
              ),
              tooltip: inBatch ? tr('完成') : tr('批量'),
              onPressed: () => inBatch ? _batch.exit() : _batch.enter(),
            );
          },
        ),
        const SizedBox(width: 2),
        // 桌面端同款锚定排序下拉（非居中弹窗）
        SortMenuButton<_SongSort>(
          options: [
            for (final s in _SongSort.values)
              SortOption(value: s, label: _songSortLabel(s)),
          ],
          current: _sort,
          ascending: _sortAsc,
          isDirectional: _songSortDirectional,
          defaultAscending: _songSortDefaultAsc,
          onChanged: _applySort,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.sort, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 2),
                if (_sort != _SongSort.none)
                  Icon(
                    Icons.arrow_drop_down,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _onSearchChanged(String v) {
    setState(() => _query = v.trim().toLowerCase());
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 160), _runSearch);
  }

  Future<void> _runSearch() async {
    final gen = ++_searchReq;
    final q = _query;
    final songs = ref.read(libraryProvider).songs;
    if (q.isEmpty) {
      if (mounted) setState(() => _searchResult = null);
      return;
    }
    final out = await compute(_filterSortSongs, (
      songs,
      q,
      _SongSort.none.index,
      false,
      true,
    ));
    if (!mounted || gen != _searchReq) return;
    setState(() => _searchResult = out);
  }

  void _clearSearch() {
    _searchCtrl.clear();
    _searchDebounce?.cancel();
    setState(() {
      _query = '';
      _searchResult = null;
    });
  }

  Widget _buildSearchField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 40,
      child: TextField(
        controller: _searchCtrl,
        onChanged: _onSearchChanged,
        textInputAction: TextInputAction.search,
        style: TextStyle(fontSize: 14.5, color: scheme.onSurface),
        decoration: InputDecoration(
          hintText: tr('搜索歌曲、歌手、专辑'),
          hintStyle: TextStyle(fontSize: 14.5, color: scheme.onSurfaceVariant),
          prefixIcon: Icon(
            Icons.search,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 40,
            minHeight: 40,
          ),
          suffixIcon: _query.isNotEmpty
              ? InkWell(
                  onTap: _clearSearch,
                  child: Icon(
                    Icons.close,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : null,
          suffixIconConstraints: const BoxConstraints(
            minWidth: 40,
            minHeight: 40,
          ),
          isDense: true,
          filled: true,
          fillColor: isDark ? const Color(0x14FFFFFF) : const Color(0x14000000),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 0,
            horizontal: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResults(double topInset) {
    final result = _searchResult;
    if (result == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (result.isEmpty) {
      return Center(child: Text(tr('没有找到相关歌曲')));
    }
    return SongsListView(
      songs: result,
      highlight: _query,
      enableScrollFabs: true,
      padding: EdgeInsets.only(
        top: topInset,
        bottom:
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.of(context).padding.bottom,
      ),
      onPlay: (list, i) => ref.read(libraryProvider.notifier).playList(list, i),
    );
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
        MediaQuery.of(context).orientation == Orientation.landscape;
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

    // 悬浮 chrome 行高：搜索行 44；切换行 +58（含 10 间距）；tab 行在
    // 切到下载时整行隐藏，不再计入占位
    final chromeH =
        44.0 + (showSwitch ? 58 : 0) + (showSwitch && !inDownloadTab ? 58 : 0);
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

  Widget _buildPaneHeader(
    BuildContext context,
    Widget tabBar,
    bool floating, {
    required bool showSwitch,
    required bool inDownloadTab,
  }) {
    final scheme = Theme.of(context).colorScheme;
    // 行内容（不带高度）：悬浮态交给 FloatingTabPill 控高并注入胶囊指示
    // 块主题，内层严禁再包 Theme 覆盖 tabBarTheme——copyWith 传 tabBarTheme
    // 是整体替换、且 Theme.of 在外层 context 立即求值，会抹掉胶囊回落
    // 下划线；固定态无胶囊可保，仅去 divider
    Widget themed(Widget child) => floating
        ? child
        : Theme(
            data: Theme.of(context).copyWith(
              tabBarTheme: Theme.of(context).tabBarTheme.copyWith(
                    dividerColor: Colors.transparent,
                  ),
            ),
            child: child,
          );
    final switchRow = themed(_buildMainSwitchTabBar());
    final tabRow = Row(
      children: [
        Expanded(child: themed(tabBar)),
        _buildSongsActions(context),
        const SizedBox(width: 4),
      ],
    );
    if (floating) {
      // 悬浮态两行各套收藏页同款玻璃胶囊条，行间留 10 间距；
      // 切到下载时 tab 行（含曲库动作）整行隐藏，右容器内嵌下载管理
      // 玻璃水滴指示器要求 pill 只包纯 TabBar（指示器按 pill 宽均分
      // tab 槽），曲库动作按钮挪出 pill 右侧外挂（FloatingSearchTopBar
      // 同款 action 布局）
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSwitch) ...[
            FloatingTabPill(controller: _mainTabCtrl, child: switchRow),
            if (!inDownloadTab) const SizedBox(height: 10),
          ],
          if (!inDownloadTab)
            Row(
              children: [
                Expanded(child: FloatingTabPill(controller: _tab, child: tabBar)),
                _buildSongsActions(context),
                const SizedBox(width: 4),
              ],
            ),
        ],
      );
    }
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.06)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSwitch) SizedBox(height: _kPaneHeaderHeight, child: switchRow),
          if (!inDownloadTab)
            SizedBox(height: _kPaneHeaderHeight, child: tabRow),
        ],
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

class _AllSongsTab extends ConsumerStatefulWidget {
  const _AllSongsTab({
    required this.topInset,
    required this.sort,
    required this.ascending,
    required this.hideDuplicates,
    required this.result,
    required this.batch,
    required this.inPane,
    required this.onToggleDedup,
    required this.onSortChanged,
    required this.onShowStats,
  });

  final double topInset;

  final _SongSort sort;
  final bool ascending;
  final bool hideDuplicates;

  final List<Song>? result;

  final SongBatchController batch;

  final bool inPane;

  final VoidCallback onToggleDedup;
  final void Function(_SongSort type, bool asc) onSortChanged;
  final void Function(BuildContext, LibraryState) onShowStats;

  @override
  ConsumerState<_AllSongsTab> createState() => _AllSongsTabState();
}

class _AllSongsTabState extends ConsumerState<_AllSongsTab> {
  /// 从曲库移除（长按单曲 / 批量栏共用）。
  /// 三段式：仅出库（默认，可恢复）、移入回收站（可恢复）、彻底删除
  /// （需设置开关 + 二次确认，Android 11+ 还有系统确认框）。
  Future<void> _removeSongs(List<Song> target) async {
    if (target.isEmpty) return;
    final hasSaf = target.any((s) => SafChannel.isSafPath(s.path));
    final hasReal = target.any((s) => !SafChannel.isSafPath(s.path));
    final mode = await chooseSongRemovalMode(
      context,
      ref,
      count: target.length,
      hasSaf: hasSaf,
      hasRealFile: hasReal,
    );
    if (mode == null || !mounted) return;
    final outcome = await ref.read(songRemovalProvider).apply(target, mode);
    if (!mounted) return;
    widget.batch.exit();
    _notifyRemoval(outcome);
  }

  void _notifyRemoval(SongRemovalOutcome outcome) {
    final n = outcome.removed.length;
    final failed = outcome.failed.length;
    final base = switch (outcome.mode) {
      SongRemovalMode.hideOnly => tr('已从曲库移除 {n} 首', {'n': n}),
      SongRemovalMode.moveToTrash => tr('已移入回收站 {n} 首', {'n': n}),
      SongRemovalMode.deleteFile => tr('已删除 {n} 首', {'n': n}),
    };
    final msg = failed > 0 ? '$base · ${tr('{n} 首失败', {'n': failed})}' : base;
    final note = outcome.note;
    showXianYuToast(context, note == null ? msg : '$msg\n$note');
    // 彻底删除不可撤销，不给撤销入口（避免误导）；其余两档给 Snackbar 撤销
    if (outcome.mode == SongRemovalMode.deleteFile) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.clearSnackBars();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(msg),
        action: SnackBarAction(
          label: tr('撤销'),
          onPressed: () {
            ref.read(songRemovalProvider).undo(outcome);
          },
        ),
      ),
    );
  }

  /// 曲库页「更多」：删除开关 + 已隐藏歌曲 + 回收站入口。
  /// 删除开关默认关闭——不打开时移除流程里不会出现「彻底删除文件」。
  Future<void> _showLibraryMore(BuildContext context) async {
    var allow =
        ref.read(settingsProvider).valueOrNull?.removeFileOnDelete ?? false;
    await showSheetDialog<void>(
      context,
      (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.delete_forever_outlined),
                title: Text(tr('允许删除本地文件')),
                subtitle: Text(tr('开启后，移除歌曲时可选择彻底删除文件（会再次确认）')),
                value: allow,
                onChanged: (v) async {
                  setLocal(() => allow = v);
                  await ref
                      .read(settingsProvider.notifier)
                      .setRemoveFileOnDelete(v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: Text(tr('已隐藏的歌曲')),
                subtitle: Text(tr('从曲库移除但文件仍保留的条目')),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    coverPageRoute<void>(
                      context,
                      (_) => const HiddenSongsPage(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(tr('回收站')),
                subtitle: Text(tr('移入回收站的歌曲文件，可恢复或永久删除')),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    coverPageRoute<void>(
                      context,
                      (_) => const SongTrashPage(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _batchPlay(List<Song> songs) async {
    final sel = songs
        .where((s) => widget.batch.selected.contains(s.path))
        .toList();
    if (sel.isEmpty) return;
    final items = sel.map((s) => s.toQueueItem()).toList();
    await ref.read(playerProvider.notifier).playQueue(items, startIndex: 0);
    widget.batch.exit();
  }

  Future<void> _batchAddToFavorites(List<Song> songs) async {
    final sel = songs
        .where((s) => widget.batch.selected.contains(s.path))
        .toList();
    if (sel.isEmpty) return;
    final fav = ref.read(favoritesProvider.notifier);
    await fav.addAll(sel.map((s) => s.toQueueItem()).toList());
    if (!mounted) return;
    showXianYuToast(context, tr('已收藏 {n} 首歌曲', {'n': sel.length}));
    widget.batch.exit();
  }

  Future<void> _batchAddToPlaylist(List<Song> songs) async {
    final sel = songs
        .where((s) => widget.batch.selected.contains(s.path))
        .toList();
    if (sel.isEmpty) return;
    final imported = sel.map(importedSongFromLocal).toList();
    await showAddToPlaylistSheet(context, ref, imported);
    widget.batch.exit();
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final songs = widget.result ?? lib.songs;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: widget.batch,
      builder: (context, _) {
        final inBatch = widget.batch.batchMode;
        final bottomPad =
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.of(context).padding.bottom +
            (inBatch ? 140 : 0);

        final topPad = widget.topInset + (widget.inPane ? 8 : 54);

        final list = songs.isEmpty
            ? Center(child: Text(tr('没有匹配的歌曲')))
            : widget.sort == _SongSort.none
            ? SongsListView(
                themeSlot: 'ls-lib.row',
                songs: songs,
                staggerEnter: true,
                enableScrollFabs: true,
                batch: widget.batch,
                padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
                onRemoveSong: (s) => _removeSongs([s]),
                onPlay: (list, i) =>
                    ref.read(libraryProvider.notifier).playList(list, i),
                onReorder: (oldIndex, newIndex) {
                  if (newIndex < 0 ||
                      newIndex >= songs.length ||
                      newIndex == oldIndex) {
                    return;
                  }
                  final paths = [for (final s in songs) s.path];
                  final moved = paths.removeAt(oldIndex);
                  paths.insert(newIndex.clamp(0, paths.length), moved);
                  ref.read(libraryProvider.notifier).reorderLocalSongs(paths);
                },
              )
            : LetterIndexSongList(
                songs: songs,
                staggerEnter: true,
                indexField: switch (widget.sort) {
                  _SongSort.title => (Song s) => s.title,
                  _SongSort.artist => (Song s) => s.artist,
                  _SongSort.album => (Song s) => s.album,
                  _SongSort.none || _SongSort.addedAt => null,
                },
                enableScrollFabs: true,
                batch: widget.batch,
                padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
                onRemoveSong: (s) => _removeSongs([s]),
                onPlay: (list, i) =>
                    ref.read(libraryProvider.notifier).playList(list, i),
              );

        return Stack(
          children: [
            Positioned.fill(child: list),
            if (!widget.inPane)
              Positioned(
                top: widget.topInset,
                left: 0,
                right: 0,
                child: ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 3, 12, 3),
                    child: Row(
                      children: [
                        Expanded(
                          // 桌面端同款锚定排序下拉（非居中弹窗）
                          child: SortMenuButton<_SongSort>(
                            options: [
                              for (final s in _SongSort.values)
                                SortOption(value: s, label: _songSortLabel(s)),
                            ],
                            current: widget.sort,
                            ascending: widget.ascending,
                            isDirectional: _songSortDirectional,
                            defaultAscending: _songSortDefaultAsc,
                            onChanged: widget.onSortChanged,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 11,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.sort,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      _songSortLabel(widget.sort),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.arrow_drop_down,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Tooltip(
                          message: widget.hideDuplicates
                              ? tr('已隐藏重复歌曲')
                              : tr('隐藏重复歌曲'),
                          child: IconButton(
                            icon: Icon(
                              widget.hideDuplicates
                                  ? Icons.flip_to_front
                                  : Icons.flip_to_back,
                              color: widget.hideDuplicates
                                  ? scheme.primary
                                  : null,
                            ),
                            onPressed: widget.onToggleDedup,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.bar_chart),
                          tooltip: tr('曲库统计'),
                          onPressed: () => widget.onShowStats(context, lib),
                        ),
                        IconButton(
                          icon: Icon(
                            inBatch
                                ? Icons.check_rounded
                                : Icons.library_add_check_outlined,
                            size: 22,
                            color: inBatch ? scheme.primary : null,
                          ),
                          tooltip: inBatch ? tr('完成') : tr('批量'),
                          onPressed: () => inBatch
                              ? widget.batch.exit()
                              : widget.batch.enter(),
                        ),
                        IconButton(
                          icon: const Icon(Icons.more_vert, size: 22),
                          tooltip: tr('更多'),
                          onPressed: () => _showLibraryMore(context),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (inBatch)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: BatchActionBar(
                  selectedCount: widget.batch.selectedCount,
                  totalCount: songs.length,
                  showPlay: true,
                  showFavorite: true,
                  showPlaylist: true,
                  showDownload: false,
                  showRemove: true,
                  onSelectAll: () => widget.batch.toggleSelectAll({
                    for (final s in songs) s.path,
                  }),
                  onPlay: () => _batchPlay(songs),
                  onFavorite: () => _batchAddToFavorites(songs),
                  onPlaylist: () => _batchAddToPlaylist(songs),
                  onRemove: () => _removeSongs(
                    songs
                        .where((s) => widget.batch.selected.contains(s.path))
                        .toList(),
                  ),
                  onDone: widget.batch.exit,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 有方向语义的排序类型（默认排序 = 库序，降序即倒序展示；按添加时间
/// 沿用库序无方向）
bool _songSortDirectional(_SongSort s) => s != _SongSort.addedAt;

bool _songSortDefaultAsc(_SongSort s) => true;

enum _SongSort { none, title, artist, album, addedAt }

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13.5)),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistsTab extends ConsumerWidget {
  const _ArtistsTab({required this.topInset});

  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artists = ref.watch(libraryProvider.select((s) => s.artists));
    if (artists.isEmpty) return Center(child: Text(tr('暂无歌手')));
    final m = ListMetrics.ofRef(ref);
    return ListView.builder(
      padding: EdgeInsets.only(
        top: topInset,
        bottom:
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.of(context).padding.bottom,
      ),
      itemExtent: m.artistCover + 2 * m.vPad,
      addAutomaticKeepAlives: false,
      itemCount: artists.length,
      itemBuilder: (context, i) {
        final a = artists[i];
        final scheme = Theme.of(context).colorScheme;
        return RepaintBoundary(
          key: ValueKey('artist_${a.name}'),
          child: CoverRow(
            cover: CoverImage(
              songPath: a.firstSongPath,
              width: m.artistCover,
              height: m.artistCover,
              radius: m.artistCover / 2,
              icon: Icons.person,
              placeholder: _letterAvatar(context, a.name, scheme),
            ),
            title: Text(
              a.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.titleSize,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              '${a.count} 首',
              style: TextStyle(
                fontSize: m.subtitleSize,
                color: scheme.onSurfaceVariant,
              ),
            ),
            verticalPadding: m.vPad,
            trailing: Icon(Icons.chevron_right, color: scheme.outline),
            onTap: () {
              loader() =>
                  ref.read(libraryProvider.notifier).songsByArtist(a.name);
              // 横屏：下钻内嵌右容器二级面板；竖屏走原路由
              if (useLandscape(ref)) {
                ref.read(landscapeDetailProvider.notifier).state =
                    LandscapeSongListDetail(title: a.name, loader: loader);
                return;
              }
              context.push(
                '/song-list',
                extra: SongListArgs(title: a.name, loader: loader),
              );
            },
          ),
        );
      },
    );
  }
}

Widget _letterAvatar(BuildContext context, String name, ColorScheme scheme) {
  return DecoratedBox(
    decoration: BoxDecoration(
      color: scheme.primaryContainer,
      shape: BoxShape.circle,
    ),
    child: Center(
      child: Text(
        name.isEmpty ? '?' : String.fromCharCode(name.runes.first),
        style: TextStyle(color: scheme.onPrimaryContainer),
      ),
    ),
  );
}

class _AlbumsTab extends ConsumerWidget {
  const _AlbumsTab({required this.topInset});

  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(libraryProvider.select((s) => s.albums));
    if (albums.isEmpty) return Center(child: Text(tr('暂无专辑')));
    final m = ListMetrics.ofRef(ref);
    return ListView.builder(
      padding: EdgeInsets.only(
        top: topInset,
        bottom:
            (ref.watch(playerProvider.select((s) => s.current != null))
                ? 92.0
                : 16.0) +
            MediaQuery.of(context).padding.bottom,
      ),
      itemExtent: m.songCover + 2 * m.vPad,
      addAutomaticKeepAlives: false,
      itemCount: albums.length,
      itemBuilder: (context, i) {
        final a = albums[i];
        final scheme = Theme.of(context).colorScheme;
        return RepaintBoundary(
          key: ValueKey('album_${a.key}'),
          child: CoverRow(
            cover: CoverImage(
              songPath: a.firstSongPath,
              width: m.songCover,
              height: m.songCover,
              radius: m.songRadius,
              icon: Icons.album,
            ),
            title: Text(
              a.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.titleSize,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              '${a.artist} · ${a.count} 首',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: m.subtitleSize,
                color: scheme.onSurfaceVariant,
              ),
            ),
            verticalPadding: m.vPad,
            trailing: Icon(Icons.chevron_right, color: scheme.outline),
            onTap: () {
              loader() =>
                  ref.read(libraryProvider.notifier).songsByAlbum(a.key);
              // 横屏：下钻内嵌右容器二级面板；竖屏走原路由
              if (useLandscape(ref)) {
                ref.read(landscapeDetailProvider.notifier).state =
                    LandscapeSongListDetail(title: a.name, loader: loader);
                return;
              }
              context.push(
                '/song-list',
                extra: SongListArgs(title: a.name, loader: loader),
              );
            },
          ),
        );
      },
    );
  }
}
