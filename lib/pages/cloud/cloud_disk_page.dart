// 网盘页：以在线搜索结果页样式列全部已绑定网盘的音频文件。
//
// 来源栏 = 全部已绑定网盘（相对顺序沿用音源管理页的 sortIndex）；每个
// 来源首次展示时全量遍历（已选文件夹范围，未选 = 全盘）并写入缓存，
// 重进页面/切回来源直接读缓存不重拉；右上角「刷新」强制重拉当前来源
// 并更新缓存。行样式与搜索结果页网盘条目一致（封面懒探测 + 点击播放
// 整列 + 封面飞入）。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/cloud/cloud_credentials_store.dart';
import '../../src/cloud/cloud_filename.dart';
import '../../src/cloud/cloud_folder_selection_store.dart';
import '../../src/cloud/cloud_head_meta.dart';
import '../../src/cloud/cloud_provider.dart';
import '../../src/cloud/cloud_registry.dart';
import '../../src/cloud/cloud_scan_cache_store.dart';
import '../../src/cloud/cloud_scoped_query.dart';
import '../../src/cloud/cloud_types.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/page_sort_prefs.dart';
import '../../src/core/pinyin_key.dart';
import '../../src/core/settings.dart';
import '../../src/navigation/shell.dart'
    show
        landscapeLibraryQueryProvider,
        landscapeDetailProvider,
        LandscapeCloudGroupDetail,
        LandscapeCloudManageDetail;
import '../../src/download/download_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/responsive/landscape.dart';
import '../../src/plugin/plugin_preferences.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/batch_action_bar.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/custom_background.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/online_cover.dart';
import '../../src/widgets/floating_letter_index.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sort_dropdown.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/i18n/i18n.dart';
import '../../src/core/time_format.dart';

/// 单个网盘来源的全量音频缓存状态。
part 'cloud_disk_page.rows.dart';
part 'cloud_disk_page.group_page.dart';

part 'cloud_disk_page.ext1.dart';
part 'cloud_disk_page.ext2.dart';

class CloudDiskSourceState {
  /// 正在拉取（首次或刷新中；刷新时保留旧列表展示）。
  final bool loading;

  /// 成功拉完过一次（含空结果）：重进页面不重拉。
  final bool loaded;
  final String? error;
  final List<QueueItem> items;

  const CloudDiskSourceState({
    this.loading = false,
    this.loaded = false,
    this.error,
    this.items = const [],
  });
}

/// 网盘页全量列表缓存（keep-alive：路由退场后保留，重进直接读）。
final cloudDiskCacheProvider =
    NotifierProvider<CloudDiskCache, Map<String, CloudDiskSourceState>>(
      CloudDiskCache.new,
    );

class CloudDiskCache extends Notifier<Map<String, CloudDiskSourceState>> {
  @override
  Map<String, CloudDiskSourceState> build() => {};

  /// 拉取某网盘全部音频并入缓存；非 force 时已加载/加载中直接跳过。
  Future<void> load(String providerId, {bool force = false}) async {
    final cur = state[providerId];
    if (cur != null && cur.loading) return;
    if (!force && cur != null && cur.loaded) return;
    state = {
      ...state,
      providerId: CloudDiskSourceState(
        loading: true,
        loaded: cur?.loaded ?? false,
        items: cur?.items ?? const [],
      ),
    };
    try {
      final provider = cloudProviderByIdRef(ref, providerId);
      if (provider == null) throw StateError(tr('该网盘暂未支持'));
      final accounts = await ref
          .read(cloudCredentialsStoreProvider)
          .accountsFor(providerId);
      if (accounts.isEmpty) throw StateError(tr('网盘账号未绑定或已失效'));
      // 多账号按绑定顺序逐个尝试：旧账号失效/无文件则换下一个；
      // 先查 24h 落盘缓存（重启免重扫，对应移动端「扫完重启就空」反馈）。
      Object? lastError;
      for (final acc in accounts) {
        if (!force) {
          final cached = await ref
              .read(cloudScanCacheStoreProvider)
              .loadFresh(providerId, acc.accountId);
          if (cached != null) {
            state = {
              ...state,
              providerId: CloudDiskSourceState(
                loaded: true,
                items: cached.files
                    .map(
                      (f) => _queueItem(providerId, acc.accountId, provider, f),
                    )
                    .toList(),
              ),
            };
            return;
          }
        }
        try {
          // 已选文件夹 → 只遍历选定范围；未选 → 全盘遍历
          final roots = await ref
              .read(cloudFolderSelectionStoreProvider)
              .pathsFor(providerId, acc.accountId);
          final files = await cloudListAllAudio(
            provider: provider,
            cred: acc.cred,
            selectedRoots: roots,
          );
          await ref
              .read(cloudScanCacheStoreProvider)
              .save(providerId, acc.accountId, files);
          state = {
            ...state,
            providerId: CloudDiskSourceState(
              loaded: true,
              items: files
                  .map(
                    (f) => _queueItem(providerId, acc.accountId, provider, f),
                  )
                  .toList(),
            ),
          };
          return;
        } catch (e) {
          // 该账号遍历失败（凭据失效/风控）：单账号向上抛，多账号换下一个
          lastError = e;
          if (accounts.length == 1) rethrow;
        }
      }
      throw lastError ?? StateError(tr('网盘账号未绑定或已失效'));
    } catch (e) {
      AppLog.warn('cloud', '网盘全量加载失败 provider=$providerId: $e');
      state = {
        ...state,
        providerId: CloudDiskSourceState(
          loaded: cur?.loaded ?? false,
          error: '$e',
          items: cur?.items ?? const [],
        ),
      };
    }
  }

  /// 解绑/来源消失后清理对应缓存。
  void prune(Set<String> aliveIds) {
    if (state.keys.any((k) => !aliveIds.contains(k))) {
      state = {
        for (final e in state.entries)
          if (aliveIds.contains(e.key)) e.key: e.value,
      };
    }
  }
}

/// 网盘文件 → 播放队列条目（缓存命中与实扫共用）。
QueueItem _queueItem(
  String providerId,
  String accountId,
  CloudProvider provider,
  CloudFile f,
) {
  final ctx = CloudPlayContext(
    provider: providerId,
    accountId: accountId,
    file: f,
  );
  final parts = parseCloudFileName(f.name);
  return cloudPlayQueueItem(
    ctx,
    title: parts.title,
    artist: parts.artist ?? provider.displayName,
  );
}

class CloudDiskPage extends ConsumerStatefulWidget {
  const CloudDiskPage({super.key, this.paneEmbedded = false});

  /// 横屏音乐库面板专用：内嵌右侧容器。去 GlassTopBar（返回/搜索由壳层
  /// 全局顶栏承担，搜索词与本地/收藏面板同源 landscapeLibraryQueryProvider），
  /// 头部为面板式「全部/歌手/专辑」tab 行（右侧排序/批量入口 + 刷新钮）+
  /// 来源 pill 行
  final bool paneEmbedded;

  @override
  ConsumerState<CloudDiskPage> createState() => _CloudDiskPageState();
}

class _CloudDiskPageState extends ConsumerState<CloudDiskPage>
    with SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

  List<CloudProvider> _sources = const [];

  String _selectedId = '';

  PageController? _pageCtrl;

  final Map<String, GlobalKey> _sourceKeys = {};

  // 「全部/歌手/专辑」视图切换：与本地页同款分段 tab，装在来源行上方
  late final TabController _viewTabCtrl;

  // 顶栏搜索：客户端过滤当前网盘已缓存列表（歌名/歌手/专辑包含匹配）
  final TextEditingController _searchCtrl = TextEditingController();

  String _query = '';

  // 排序/批量：与本地页同款入口，作用于「全部」列表（歌手/专辑分组自带
  // 排序不受影响）；批量动作 = 播放 + 下载（收藏/歌单按本地 path 匹配，
  // 云端条目不参与，避免数据错位）
  final SongBatchController _batch = SongBatchController();

  _CloudSort _sort = _CloudSort.none;

  bool _sortAsc = true;

  // 去重开关：与本地页同款（歌名+歌手重复只留首条），仅影响展示
  bool _hideDuplicates = false;

  @override
  void initState() {
    super.initState();
    _viewTabCtrl = TabController(length: 3, vsync: this)
      ..addListener(() {
        _exitBatchIfNeeded();
        if (mounted) setState(() {});
      });
    // 首帧用已就绪的绑定列表（异步加载完成由 build 内 listen 补触发）
    _applySources(
      ref.read(boundCloudProvidersProvider).valueOrNull ?? const [],
    );
    // 恢复上次排序档/方向（退出页面不再回落默认）
    unawaited(
      guardFuture(
        _loadSortPrefs(),
        tag: 'lib/pages/cloud/cloud_disk_page.dart:267',
      ),
    );
  }

  @override
  void dispose() {
    _pageCtrl?.dispose();
    _viewTabCtrl.dispose();
    _searchCtrl.dispose();
    _batch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 绑定/解绑实时跟随（登录页完成返回、设置页解绑）
    ref.listen(boundCloudProvidersProvider, (_, next) {
      _applySources(next.valueOrNull ?? const []);
    });
    final scheme = Theme.of(context).colorScheme;
    final cur = _selectedId.isEmpty
        ? null
        : ref.watch(cloudDiskCacheProvider)[_selectedId];
    final refreshing = cur?.loading ?? false;
    final inPane = widget.paneEmbedded;
    // 面板态搜索词来自壳层全局顶栏（与本地/收藏面板同一 provider）；
    // 路由态用页内顶栏搜索框
    final query = inPane
        ? ref.watch(landscapeLibraryQueryProvider).trim()
        : _query;

    // 分段 tab 计数：对当前来源已缓存全量统计（歌手按解析艺术家去重，
    // 专辑空名归并为「未知专辑」）
    final curItems = cur?.items ?? const <QueueItem>[];
    final unknownAlbum = tr('未知专辑');
    final artistCount = {for (final it in curItems) it.artist}.length;
    final albumCount = {
      for (final it in curItems) it.album.isEmpty ? unknownAlbum : it.album,
    }.length;

    final tabs = [
      Tab(text: tr('全部 {n}', {'n': curItems.length})),
      Tab(text: tr('歌手 {n}', {'n': artistCount})),
      Tab(text: tr('专辑 {n}', {'n': albumCount})),
    ];
    // 均分 tab（isScrollable: false）：悬浮面板态在 FloatingTabPill 内
    // 呈现收藏页同款胶囊选中块，路由态顶栏 bottom 同款
    final viewTabBar = TabBar(
      controller: _viewTabCtrl,
      isScrollable: false,
      tabs: tabs,
    );

    if (inPane) {
      final floating = ref.watch(
        settingsProvider.select(
          (s) => s.valueOrNull?.floatingSearchBar ?? false,
        ),
      );
      final statusBar = MediaQuery.paddingOf(context).top;
      final paneTop = floating ? statusBar + 66 : 0.0;
      final hasSources = _sources.isNotEmpty;
      // 面板头部 = tab 行 48（右侧刷新）+ 来源行 48；无来源时不占头部
      final contentTop = hasSources
          ? paneTop + (floating ? 10 : 4) + 96 + 8
          : paneTop;
      return withBatchPop(
        Scaffold(
          backgroundColor: appScaffoldBackground(context, ref),
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(top: contentTop),
                child: _buildBody(query),
              ),
              if (hasSources)
                Positioned(
                  top: paneTop,
                  left: floating ? 12 : 0,
                  right: floating ? 12 : 0,
                  child: _buildPaneHeader(
                    context,
                    viewTabBar,
                    floating,
                    refreshing: refreshing,
                    query: query,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    // 悬浮态：与在线搜索结果页同款 chrome（搜索胶囊 + 红色刷新钮 + tab
    // 胶囊 + 来源 pill 行）。不能靠 GlassTopBar 自动转悬浮——它会把 96 高
    // 的 bottom 整体塞进悬浮 chrome，来源行高度对不上溢出 2px
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    if (floating) {
      final statusBar = MediaQuery.paddingOf(context).top;
      final hasSources = _sources.isNotEmpty;
      // 行高口径对齐搜索结果页：搜索行 44 + tab 胶囊 48 + 来源行 40，行距 10
      final contentTop =
          statusBar + 8 + 44 + (hasSources ? 10 + 48 + 10 + 40 : 0) + 6;
      return withBatchPop(
        Scaffold(
          backgroundColor: appScaffoldBackground(context, ref),
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(top: contentTop),
                child: _buildBody(query),
              ),
              Positioned(
                top: statusBar + 8,
                left: 12,
                right: 12,
                child: FloatingSearchTopBar(
                  onBack: () => context.pop(),
                  field: hasSources
                      ? FloatingGlassSearchField(
                          controller: _searchCtrl,
                          onChanged: _onSearchChanged,
                          showClear: _query.isNotEmpty,
                          onClear: _clearSearch,
                          hint: tr('搜索歌曲、歌手、专辑'),
                        )
                      : FloatingGlassSurface(
                          child: SizedBox(
                            height: 44,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                ),
                                child: Text(
                                  tr('网盘'),
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                  action: hasSources
                      ? _buildRefreshAction(refreshing, floating: true)
                      : null,
                  tabPill: hasSources
                      ? FloatingTabPill(
                          controller: _viewTabCtrl,
                          child: viewTabBar,
                        )
                      : null,
                  bottomPill: hasSources
                      ? _buildSourceBar(horizontalPadding: 2)
                      : null,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 头部 bottom = 分段 tab 行 + 来源 pill 行（顺序对齐搜索结果页）
    final headerBottom = _sources.isEmpty
        ? null
        : PreferredSizeProxy(
            height: 96,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(height: 48, child: viewTabBar),
                SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _buildSourceBar(),
                  ),
                ),
              ],
            ),
          );

    final contentTop = headerBottom == null
        ? GlassTopBar.height(context)
        : GlassTopBar.height(context, bottom: headerBottom);

    return withBatchPop(
      Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(top: contentTop),
              child: _buildBody(query),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                titleSpacing: 4,
                title: _sources.isEmpty
                    ? Text(tr('网盘'))
                    : _buildSearchField(context),
                actions: [
                  if (_sources.isNotEmpty)
                    _buildRefreshAction(refreshing, floating: false),
                ],
                bottom: headerBottom,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
