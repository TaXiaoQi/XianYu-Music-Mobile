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
    unawaited(_loadSortPrefs());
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
    unawaited(PageSortPrefs.save('recent', type.index, asc));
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
        MediaQuery.of(context).orientation != Orientation.landscape &&
        floating;
    // 横屏固定态：shell 固定带盖住顶部（带内全局 chrome），页面沿用悬浮
    // 玻璃 header 整体下移到带下，不另画贴顶顶栏
    final landscapeFixed =
        !inMusicPane &&
        MediaQuery.of(context).orientation == Orientation.landscape &&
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

class _RecentList extends ConsumerStatefulWidget {
  const _RecentList({
    required this.recent,
    required this.notifier,
    this.filter = '',
    this.contentTop,
    this.items,
    this.showSortBar = false,
    this.sort = _RecentSort.none,
    this.sortAsc = true,
    required this.onSortChanged,
  });

  final RecentState recent;
  final RecentManager notifier;

  final double? contentTop;

  final String filter;

  final List<RecentEntry>? items;

  final bool showSortBar;

  final _RecentSort sort;

  /// 排序方向（true=升序）
  final bool sortAsc;

  final void Function(_RecentSort type, bool asc) onSortChanged;

  @override
  ConsumerState<_RecentList> createState() => _RecentListState();
}

class _RecentListState extends ConsumerState<_RecentList> {
  final ScrollController _controller = ScrollController();
  late final StaggerWindow _stagger = StaggerWindow(
    onClosed: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _stagger.start();
  }

  @override
  void dispose() {
    _stagger.dispose();
    _controller.dispose();
    super.dispose();
  }

  bool _match(RecentEntry e, String f) {
    if (f.isEmpty) return true;
    final item = e.toQueueItem();
    final title = item?.title ?? _titleFromPath(e.songPath);
    final artist = item?.artist ?? '';
    return title.toLowerCase().contains(f) ||
        artist.toLowerCase().contains(f) ||
        e.songPath.toLowerCase().contains(f);
  }

  String _titleFromPath(String p) {
    final name = p.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  @override
  Widget build(BuildContext context) {
    final hasSong = ref.watch(playerProvider.select((s) => s.current != null));
    final m = ListMetrics.ofRef(ref);
    final rowExtent = m.songCover + 2 * m.vPad;
    final bottomPad =
        (hasSong ? 92.0 : 24.0) + MediaQuery.of(context).padding.bottom;

    final topExtent = widget.contentTop ?? 0;
    final sortPad = widget.showSortBar ? 54.0 : 0.0;

    final all = widget.recent.entries;
    final filter = widget.filter;
    final items = widget.items;
    final visible =
        items ??
        (filter.isEmpty ? all : all.where((e) => _match(e, filter)).toList());

    if (visible.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off,
              size: 40,
              color: scheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 12),
            Text(
              items != null || filter.isNotEmpty
                  ? tr('没有找到相关歌曲')
                  : tr('暂无播放记录'),
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        if (widget.sort == _RecentSort.title ||
            widget.sort == _RecentSort.artist)
          // A-Z 排序视图：右侧悬浮字母索引（滑动滑入，停 2s 滑出）
          FloatingLetterIndex(
            controller: _controller,
            itemExtent: rowExtent,
            topInset: topExtent + sortPad,
            letters: [
              for (final e in visible)
                letterOfPinyinKey(
                  widget.sort == _RecentSort.artist
                      ? _recentArtist(e)
                      : _recentTitle(e),
                ),
            ],
            child: ListView.builder(
              controller: _controller,
              padding: EdgeInsets.only(
                top: topExtent + sortPad,
                bottom: bottomPad,
              ),
              itemExtent: rowExtent,
              scrollCacheExtent: ScrollCacheExtent.pixels(500),
              addAutomaticKeepAlives: false,
              itemCount: visible.length,
              itemBuilder: (context, i) {
                final entry = visible[i];
                return _stagger.wrap(
                  i,
                  Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 34),
                        child: _RecentTile(
                          entry: entry,
                          onPlay: () => widget.notifier.playEntry(entry),
                          onRemove: () =>
                              widget.notifier.remove(entry.songPath),
                        ),
                      ),
                      Positioned(
                        left: 8,
                        top: 0,
                        bottom: 0,
                        width: 36,
                        child: Center(
                          child: SongRowLeading(
                            index: i,
                            songPath: entry.songPath,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          )
        else
          ListView.builder(
            controller: _controller,
            padding: EdgeInsets.only(
              top: topExtent + sortPad,
              bottom: bottomPad,
            ),
            itemExtent: rowExtent,
            scrollCacheExtent: ScrollCacheExtent.pixels(500),
            addAutomaticKeepAlives: false,
            itemCount: visible.length,
            itemBuilder: (context, i) {
              final entry = visible[i];
              return _stagger.wrap(
                i,
                Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 34),
                      child: _RecentTile(
                        entry: entry,
                        onPlay: () => widget.notifier.playEntry(entry),
                        onRemove: () => widget.notifier.remove(entry.songPath),
                      ),
                    ),
                    Positioned(
                      left: 8,
                      top: 0,
                      bottom: 0,
                      width: 36,
                      child: Center(
                        child: SongRowLeading(
                          index: i,
                          songPath: entry.songPath,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        SongListScrollFabs(
          controller: _controller,
          paths: visible.map((e) => e.songPath).toList(),
          rowTopOf: (i) => topExtent + sortPad + i * rowExtent,
          itemExtent: rowExtent,
          bottom: bottomPad + 8,
          right: 12,
        ),
        if (widget.showSortBar)
          Positioned(
            top: topExtent,
            left: 0,
            right: 0,
            child: _buildSortBar(context),
          ),
      ],
    );
  }

  Widget _buildSortBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        child: Align(
          alignment: Alignment.centerLeft,
          // 桌面端同款锚定排序下拉（非居中弹窗）
          child: SortMenuButton<_RecentSort>(
            options: [
              for (final s in _RecentSort.values)
                SortOption(value: s, label: _recentSortLabel(s)),
            ],
            current: widget.sort,
            ascending: widget.sortAsc,
            isDirectional: _recentSortDirectional,
            defaultAscending: _recentSortDefaultAsc,
            onChanged: widget.onSortChanged,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort, size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _recentSortLabel(widget.sort),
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
      ),
    );
  }
}

class _RecentTile extends ConsumerWidget {
  const _RecentTile({
    required this.entry,
    required this.onPlay,
    required this.onRemove,
  });

  final RecentEntry entry;
  final VoidCallback onPlay;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final m = ListMetrics.ofRef(ref);
    final item = entry.toQueueItem();
    final title = item?.title ?? _titleFromPath(entry.songPath);
    final artist = item?.artist ?? '';

    BuildContext? coverCtx;
    final g = songRowPlay(
      ref,
      onPlay: () async {
        final ok = await launchFlyCover(
          context,
          coverContext: coverCtx,
          coverSize: m.songCover,
          vPad: m.vPad,
          songPath: entry.songPath,
          networkUrl: item?.coverUrl,
          radius: m.songRadius,
        );
        if (ok) onPlay();
      },
    );
    return g.wrap(
      CoverRow(
        background: useLandscape(ref)
            ? themeTintOrNull(ref, 'ls-lib.row')
            : null,
        horizontalPadding: 16,
        verticalPadding: m.vPad,
        onTap: g.onTap,
        onLongPress: () => onRemove(),
        cover: Builder(
          builder: (c) {
            coverCtx = c;
            return CoverImage(
              songPath: entry.songPath,
              networkUrl: item?.coverUrl,
              width: m.songCover,
              height: m.songCover,
              radius: m.songRadius,
              icon: Icons.music_note,
            );
          },
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: m.titleSize, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          artist.isEmpty
              ? _timeText(entry.playedAt)
              : '$artist · ${_timeText(entry.playedAt)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: m.subtitleSize,
            color: scheme.onSurfaceVariant,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SourceTag(
              path: entry.songPath,
              isOnline: item?.isOnline ?? _isOnlinePath(entry.songPath),
              source: item?.source,
              onlineSongJson: item?.onlineSongJson,
            ),
            const SizedBox(width: 4),
            IconButton(
              icon: Icon(Icons.close, size: 18, color: scheme.outline),
              tooltip: tr('移除'),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }

  bool _isOnlinePath(String p) =>
      p.startsWith('lx://') ||
      p.startsWith('plugin://') ||
      p.startsWith('cloud://');

  String _titleFromPath(String p) {
    // 网盘播放标识 cloud://<provider>/<accountId>/<urlEncodedFileJson>：
    // 无 meta 的存量记录反解文件名兜底，避免整段编码串上屏
    if (p.startsWith('cloud://')) {
      try {
        final segs = p.split('/');
        if (segs.length >= 5) {
          final raw = Uri.decodeComponent(segs.sublist(4).join('/'));
          final j = jsonDecode(raw);
          if (j is Map && j['name'] is String) {
            return parseCloudFileName(j['name'] as String).title;
          }
        }
      } catch (e) {
        AppLog.debug('ui', 'recent_page 忽略异常: $e');
      }
      return p;
    }
    final name = p.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  String _timeText(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(day).inDays;
    final hm =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    if (diff == 0) return tr('今天 {hm}', {'hm': hm});
    if (diff == 1) return tr('昨天 {hm}', {'hm': hm});
    if (diff < 7) {
      return tr('{m}月{d}日 {hm}', {'m': dt.month, 'd': dt.day, 'hm': hm});
    }
    return tr('{y}年{m}月{d}日', {'y': dt.year, 'm': dt.month, 'd': dt.day});
  }
}

enum _RecentSort { none, title, artist, time }

String _recentSortLabel(_RecentSort s) => switch (s) {
  _RecentSort.none => tr('默认排序'),
  _RecentSort.time => tr('按播放时间'),
  _RecentSort.title => tr('按 A-Z'),
  _RecentSort.artist => tr('按歌手'),
};

String _recentTitle(RecentEntry e) {
  final item = e.toQueueItem();
  final t = item?.title;
  if (t != null && t.isNotEmpty) return t;
  final name = e.songPath.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

String _recentArtist(RecentEntry e) => e.toQueueItem()?.artist ?? '';

List<int> _filterSortRecent(
  (List<({String title, String artist, int playedAt})>, String, int, bool) args,
) {
  final (rows, query, sortIdx, asc) = args;
  final indices = List<int>.generate(rows.length, (i) => i);
  List<int> result = indices;
  if (query.isNotEmpty) {
    result = indices.where((i) {
      final r = rows[i];
      return r.title.toLowerCase().contains(query) ||
          r.artist.toLowerCase().contains(query);
    }).toList();
  }
  // 排序键预计算：中文按拼音 A-Z（索引 → key）
  final titleKeys = [for (final r in rows) pinyinSortKey(r.title)];
  final artistKeys = [for (final r in rows) pinyinSortKey(r.artist)];
  result.sort((a, b) {
    final A = rows[a];
    final B = rows[b];
    switch (_RecentSort.values[sortIdx]) {
      case _RecentSort.title:
        return asc
            ? titleKeys[a].compareTo(titleKeys[b])
            : titleKeys[b].compareTo(titleKeys[a]);
      case _RecentSort.artist:
        final c = asc
            ? artistKeys[a].compareTo(artistKeys[b])
            : artistKeys[b].compareTo(artistKeys[a]);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a].compareTo(titleKeys[b])
                  : titleKeys[b].compareTo(titleKeys[a]));
      case _RecentSort.time:
      case _RecentSort.none:
        // 默认新→旧（desc）；翻转后旧→新
        final c = asc
            ? A.playedAt.compareTo(B.playedAt)
            : B.playedAt.compareTo(A.playedAt);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a].compareTo(titleKeys[b])
                  : titleKeys[b].compareTo(titleKeys[a]));
    }
  });
  return result;
}

/// 有方向语义的排序类型（默认排序 = 播放时间序，降序即新→旧）
bool _recentSortDirectional(_RecentSort s) => true;

/// 播放时间与默认排序（同为时间序）默认新→旧（desc），其余默认升序
bool _recentSortDefaultAsc(_RecentSort s) =>
    s == _RecentSort.time || s == _RecentSort.none ? false : true;
