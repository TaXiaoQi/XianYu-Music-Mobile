import '../../src/core/json_safe.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:xianyu_music_mobile/src/widgets/predictive_dialog_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/navigation/shell.dart';
import '../../src/cloud/cloud_filename.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/page_sort_prefs.dart';
import '../../src/core/pinyin_key.dart';
import '../../src/core/settings.dart';
import '../../src/responsive/landscape.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/player/player_provider.dart';
import '../../src/recent/recent_provider.dart';
import '../../src/widgets/cover_image.dart';
import '../../src/widgets/drag_handle.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/stagger_in.dart';
import '../../src/widgets/floating_letter_index.dart';
import '../../src/widgets/sort_dropdown.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/widgets/song_list_scroll_fabs.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/i18n/i18n.dart';
import '../../src/core/application_logger.dart';

part 'recent_page.list.dart';

class RecentPage extends ConsumerStatefulWidget {
  const RecentPage({super.key, this.paneEmbedded = false});

  /// 横屏音乐库面板专用：锁定面板态布局，与 landscapeLibraryProvider
  /// 解耦（切导航分支时该状态先于退场动画清空，会导致淡出中重建成
  /// 路由态头部闪烁），见 LibraryPage.paneEmbedded
  final bool paneEmbedded;

  @override
  ConsumerState<RecentPage> createState() => _RecentPageState();
}

class _RecentPageState extends ConsumerState<RecentPage> with HidesShellChrome {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  List<RecentEntry>? _result;
  Timer? _debounce;
  int _req = 0;
  _RecentSort _sort = _RecentSort.none;
  bool _sortAsc = true;

  @override
  void initState() {
    super.initState();
    // 恢复上次排序档/方向（退出页面不再回落默认）
    unawaited(
      guardFuture(
        _loadSortPrefs(),
        tag: 'lib/pages/recent/recent_page.dart:65',
      ),
    );
  }

  Future<void> _loadSortPrefs() async {
    // 默认排序 = 播放时间新→旧（降序），与列表源序一致
    final (idx, asc) = await PageSortPrefs.load('recent', defaultAsc: false);
    if (!mounted) return;
    setState(() {
      _sort = _RecentSort.values[idx.clamp(0, _RecentSort.values.length - 1)];
      _sortAsc = asc;
    });
    // 记录可能尚未加载完：非默认展示先算一次，数据到达后由 build 内
    // listen 重算兜底
    if (_filtering && ref.read(recentProvider).entries.isNotEmpty) {
      _runFilter();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// 走 filter+sort 管线的条件：默认排序（none）降序与升序展示不同
  ///（升序 = 旧→新），也需管线计算
  bool get _filtering =>
      _query.isNotEmpty || _sort != _RecentSort.none || !_sortAsc;

  void _onSearchChanged(String v) {
    setState(() => _query = v.trim().toLowerCase());
    _onCriteriaChanged();
  }

  void _onCriteriaChanged() {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 160), _runFilter);
  }

  Future<void> _runFilter() async {
    final gen = ++_req;
    final entries = ref.read(recentProvider).entries;
    final rows = [
      for (final e in entries)
        (
          title: _recentTitle(e),
          artist: _recentArtist(e),
          playedAt: e.playedAt,
        ),
    ];
    final out = await compute(_filterSortRecent, (
      rows,
      _query,
      _sort.index,
      _sortAsc,
    ));
    if (!mounted || gen != _req) return;
    setState(() {
      _result = [for (final i in out) entries[i]];
    });
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _query = '');
    _debounce?.cancel();
    _runFilter();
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

  void _applySort(_RecentSort type, bool asc) {
    _sort = type;
    _sortAsc = asc;
    unawaited(
      guardFuture(
        PageSortPrefs.save('recent', type.index, asc),
        tag: 'lib/pages/recent/recent_page.dart:191',
      ),
    );
    _onCriteriaChanged();
  }

  @override
  Widget build(BuildContext context) {
    final recent = ref.watch(recentProvider);
    // 排序/过滤生效期间记录数据到达（或变化）：重算结果集防止陈旧
    //（initState 恢复排序档时记录可能尚未加载完）
    ref.listen(recentProvider, (_, _) {
      if (_filtering) _runFilter();
    });
    final inMusicPane =
        widget.paneEmbedded || ref.watch(landscapeLibraryProvider) != null;
    final filter = inMusicPane
        ? ref.watch(landscapeLibraryQueryProvider).trim().toLowerCase()
        : '';
    final notifier = ref.read(recentProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final floating = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final statusBar = MediaQuery.paddingOf(context).top;
    final paneTop = (floating && inMusicPane) ? statusBar + 66 : 0.0;
    final hasHeader = inMusicPane && recent.entries.isNotEmpty;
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
    final floatHeaderTop = portraitFloating
        ? statusBar + 8
        : GlassTopBar.height(context, topInset: 8) + 8;
    final floatContentTop = floatHeaderTop + 44 + 14;

    final items = (!inMusicPane && _filtering) ? _result : null;
    final showControls = !inMusicPane;

    return HideShellChrome(
      child: Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        body: Stack(
          children: [
            if (floatHeader && !recent.loading && recent.entries.isNotEmpty)
              SizedBox.expand(
                child: _RecentList(
                  recent: recent,
                  notifier: notifier,
                  filter: filter,
                  contentTop: floatContentTop,
                  items: items,
                  showSortBar: showControls,
                  sort: _sort,
                  sortAsc: _sortAsc,
                  onSortChanged: _applySort,
                ),
              )
            else
              Padding(
                padding: EdgeInsets.only(
                  top: inMusicPane
                      ? paneTop + (hasHeader ? 48 : 8)
                      : (floatHeader
                            ? floatContentTop
                            : GlassTopBar.height(context)),
                ),
                child: recent.loading
                    ? const Center(child: CircularProgressIndicator())
                    : recent.entries.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.history,
                              size: 48,
                              color: scheme.onSurface.withValues(alpha: 0.25),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              tr('暂无播放记录'),
                              style: TextStyle(
                                fontSize: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    : _RecentList(
                        recent: recent,
                        notifier: notifier,
                        filter: filter,
                        items: items,
                        showSortBar: showControls,
                        sort: _sort,
                        sortAsc: _sortAsc,
                        onSortChanged: _applySort,
                      ),
              ),
            if (inMusicPane)
              Positioned(
                top: paneTop,
                left: (inMusicPane && floating) ? 12 : 0,
                right: (inMusicPane && floating) ? 12 : 0,
                child: hasHeader
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          icon: const Icon(Icons.delete_sweep_outlined),
                          tooltip: tr('清空'),
                          onPressed: () => _confirmClear(context, notifier),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            if (!inMusicPane)
              Positioned(
                top: floatHeader ? floatHeaderTop : 0,
                left: floatHeader ? 12 : 0,
                right: floatHeader ? 12 : 0,
                child: floatHeader
                    ? FloatingSearchTopBar(
                        onBack: () => context.pop(),
                        field: FloatingGlassSearchField(
                          controller: _searchCtrl,
                          onChanged: _onSearchChanged,
                          showClear: _query.isNotEmpty,
                          onClear: _clearSearch,
                          hint: tr('搜索歌曲、歌手、专辑'),
                        ),
                        action: recent.entries.isNotEmpty
                            ? XianyuIconButton(
                                icon: Icons.delete_sweep_outlined,
                                tooltip: tr('清空'),
                                onTap: () => _confirmClear(context, notifier),
                              )
                            : null,
                      )
                    : GlassTopBar(
                        leading: const BackButton(),
                        title: _buildSearchField(context),
                        actions: [
                          if (recent.entries.isNotEmpty)
                            IconButton(
                              icon: const Icon(Icons.delete_sweep_outlined),
                              tooltip: tr('清空'),
                              onPressed: () => _confirmClear(context, notifier),
                            ),
                        ],
                      ),
              ),
          ],
        ),
      ),
    );
  }

  void _confirmClear(BuildContext context, RecentManager notifier) {
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('清空最近播放')),
        content: Text(tr('确定要清空全部播放记录吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              notifier.clear();
            },
            child: Text(tr('清空')),
          ),
        ],
      ),
    );
  }
}
