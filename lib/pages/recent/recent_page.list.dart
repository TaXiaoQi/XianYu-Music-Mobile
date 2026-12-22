part of 'recent_page.dart';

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
  Future<void> _playEntry(RecentEntry entry) async {
    final items = widget.recent.entries
        .map((e) => e.toQueueItem())
        .whereType<QueueItem>()
        .toList();
    if (items.isEmpty) return;
    final index = items.indexWhere((q) => q.path == entry.songPath);
    if (index < 0) return;
    await ref.read(playerProvider.notifier).playQueue(items, startIndex: index);
  }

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
        (hasSong ? 92.0 : 24.0) + MediaQuery.paddingOf(context).bottom;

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
              scrollCacheExtent: const ScrollCacheExtent.pixels(500),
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
                          onPlay: () => _playEntry(entry),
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
            scrollCacheExtent: const ScrollCacheExtent.pixels(500),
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
                        onPlay: () => _playEntry(entry),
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
            return parseCloudFileName(jsonString(j['name'])).title;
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
