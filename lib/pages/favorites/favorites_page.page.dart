part of 'favorites_page.dart';

class FavoritesPage extends ConsumerStatefulWidget {
  const FavoritesPage({
    super.key,
    this.initialTab = 0,
    this.paneEmbedded = false,
  });

  final int initialTab;

  /// 横屏音乐库面板专用：锁定面板态布局，与 landscapeLibraryProvider
  /// 解耦（切导航分支时该状态先于退场动画清空，会导致淡出中重建成
  /// 路由态头部闪烁），见 LibraryPage.paneEmbedded
  final bool paneEmbedded;

  @override
  ConsumerState<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends ConsumerState<FavoritesPage>
    with SingleTickerProviderStateMixin, HidesShellChrome {
  void _pageSetState(VoidCallback fn) => setState(fn);
  late final TabController _tab;
  final SongBatchController _batch = SongBatchController();

  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  List<FavoriteEntry>? _result;
  Timer? _debounce;
  int _req = 0;
  _FavSort _sort = _FavSort.none;
  bool _sortAsc = true;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _tab.index = widget.initialTab.clamp(0, 2);
    _batch.addListener(_onBatchChanged);
    // 恢复上次排序档/方向（退出页面不再回落默认）
    unawaited(
      guardFuture(
        _loadSortPrefs(),
        tag: 'lib/pages/favorites/favorites_page.page.dart:42',
      ),
    );
  }

  Future<void> _loadSortPrefs() async {
    final (idx, asc) = await PageSortPrefs.load('favorites');
    if (!mounted) return;
    final sort = _FavSort.values[idx.clamp(0, _FavSort.values.length - 1)];
    setState(() {
      _sort = sort;
      _sortAsc = asc;
    });
    // 收藏可能尚未加载完：非默认展示先算一次，数据到达后由既有
    // favoritesProvider listen 重算兜底
    if ((sort != _FavSort.none || !asc) &&
        ref.read(favoritesProvider).entries.isNotEmpty) {
      _runFilter();
    }
  }

  @override
  void dispose() {
    _batch.removeListener(_onBatchChanged);
    _batch.dispose();
    _tab.dispose();
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fav = ref.watch(favoritesProvider);
    final inMusicPane =
        widget.paneEmbedded || ref.watch(landscapeLibraryProvider) != null;
    final filter = inMusicPane
        ? ref.watch(landscapeLibraryQueryProvider).trim().toLowerCase()
        : '';
    final notifier = ref.read(favoritesProvider.notifier);
    final showBatch = fav.entries.isNotEmpty && _tab.index == 0;
    // 面板态搜索词来自壳层全局顶栏：变化即重跑 filter+sort 管线
    ref.listen(landscapeLibraryQueryProvider, (_, _) {
      if (widget.paneEmbedded || ref.read(landscapeLibraryProvider) != null) {
        _onCriteriaChanged();
      }
    });
    // 过滤/排序生效期间收藏列表变化：重算结果集防止陈旧（移除后行仍显示）
    ref.listen(favoritesProvider, (_, _) {
      if (_sort != _FavSort.none || !_sortAsc || _query.isNotEmpty) {
        _runFilter();
      }
    });
    final tabBar = TabBar(
      controller: _tab,
      onTap: (_) => setState(() {}),
      tabs: [
        Tab(text: tr('单曲')),
        Tab(text: tr('歌单')),
        Tab(text: tr('专辑')),
      ],
    );
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final statusBar = MediaQuery.paddingOf(context).top;
    final paneTop = (floating && inMusicPane) ? statusBar + 66 : 0.0;
    const tabBarHeight = 48.0;
    final paneTabBar = showBatch
        ? Row(
            children: [
              Expanded(child: tabBar),
              // 面板态与网盘/本地页统一：tab 右侧带批量 + 排序入口
              // 面板 tab 行已内嵌玻璃面，批量钮用普通图标（不加气泡）
              _batchToggle(context),
              _paneSortToggle(context),
              const SizedBox(width: 4),
            ],
          )
        : tabBar;

    final portraitFloating =
        !inMusicPane &&
        MediaQuery.orientationOf(context) != Orientation.landscape &&
        floating;
    // 横屏固定态：shell 固定带盖住顶部（带内全局 chrome），页面沿用悬浮
    // 玻璃 header 整体下移到带下，不另画贴顶顶栏
    final landscapeFixed =
        !inMusicPane &&
        MediaQuery.orientationOf(context) == Orientation.landscape &&
        !floating;
    final floatHeader = portraitFloating || landscapeFixed;
    final topInset = portraitFloating
        ? statusBar + 8 + 44 + 10 + tabBar.preferredSize.height + 14
        : landscapeFixed
        ? GlassTopBar.height(context, topInset: 8) +
              8 +
              44 +
              10 +
              tabBar.preferredSize.height +
              14
        : 0.0;

    return HideShellChrome(
      child: Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        body: Stack(
          children: [
            _tabHost(
              portraitFloating,
              inMusicPane
                  ? paneTop + tabBarHeight + 2
                  : (floatHeader
                        ? topInset
                        : GlassTopBar.height(context, bottom: tabBar)),
              fav.loading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tab,
                      children: [
                        _SongsTab(
                          fav: fav,
                          notifier: notifier,
                          batch: _batch,
                          filter: filter,
                          topInset: topInset,
                          query: inMusicPane ? '' : _query,
                          // 面板态排序同样生效（头部下拉入口）：结果集由 _runFilter
                          // 以壳层搜索词 + 排序档统一计算
                          sort: _sort,
                          sortAsc: _sortAsc,
                          result: _result,
                          showControls: !inMusicPane,
                          onSortChanged: _applySort,
                        ),
                        _CollectionsTab(
                          fav: fav,
                          kind: 'playlist',
                          filter: filter,
                          topInset: topInset,
                        ),
                        _CollectionsTab(
                          fav: fav,
                          kind: 'album',
                          filter: filter,
                          topInset: topInset,
                        ),
                      ],
                    ),
            ),
            Positioned(
              top: inMusicPane
                  ? paneTop
                  : (portraitFloating
                        ? statusBar + 8
                        : landscapeFixed
                        ? GlassTopBar.height(context, topInset: 8) + 8
                        : 0),
              left: (inMusicPane || floatHeader) ? 12 : 0,
              right: (inMusicPane || floatHeader) ? 12 : 0,
              child: inMusicPane
                  ? (floating
                        // 玻璃水滴指示器要求 pill 只包纯 TabBar，批量/排序
                        // 钮挪出 pill 右侧外挂（网盘/本地页同款布局）
                        ? Row(
                            children: [
                              Expanded(
                                child: FloatingTabPill(
                                  controller: _tab,
                                  child: tabBar,
                                ),
                              ),
                              if (showBatch) ...[
                                _batchToggle(context),
                                _paneSortToggle(context),
                                const SizedBox(width: 4),
                              ],
                            ],
                          )
                        : _tabBarStrip(context, paneTabBar))
                  : (floatHeader
                        ? FloatingSearchTopBar(
                            onBack: () => context.pop(),
                            field: FloatingGlassSearchField(
                              controller: _searchCtrl,
                              onChanged: (v) {
                                _query = v.trim().toLowerCase();
                                _onCriteriaChanged();
                              },
                              showClear: _query.isNotEmpty,
                              onClear: _clearSearch,
                              hint: tr('搜索歌曲、歌手、专辑'),
                            ),
                            action: showBatch
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _batchToggle(context, floating: true),
                                      if (!_batch.batchMode) ...[
                                        const SizedBox(width: 10),
                                        XianyuIconButton(
                                          icon: Icons.delete_sweep_outlined,
                                          tooltip: tr('清空'),
                                          onTap: () =>
                                              _confirmClear(context, notifier),
                                        ),
                                      ],
                                    ],
                                  )
                                : null,
                            tabPill: FloatingTabPill(
                              controller: _tab,
                              child: tabBar,
                            ),
                          )
                        : GlassTopBar(
                            leading: const BackButton(),
                            title: _buildSearchField(context),
                            actions: [
                              if (showBatch) _batchToggle(context),
                              if (showBatch && !_batch.batchMode)
                                IconButton(
                                  icon: const Icon(Icons.delete_sweep_outlined),
                                  tooltip: tr('清空'),
                                  onPressed: () =>
                                      _confirmClear(context, notifier),
                                ),
                            ],
                            bottom: tabBar,
                            bottomTabController: _tab,
                          )),
            ),
          ],
        ),
      ),
    );
  }
}
