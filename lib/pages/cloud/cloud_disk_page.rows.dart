part of 'cloud_disk_page.dart';

class _CloudSourceList extends ConsumerWidget {
  const _CloudSourceList({
    required this.provider,
    this.query = '',
    this.viewTab = 0,
    this.sort = _CloudSort.none,
    this.sortAsc = true,
    this.hideDuplicates = false,
    this.inPane = false,
    this.onSortChanged,
    this.onToggleDedup,
    this.onToggleBatch,
    this.batch,
  });

  final CloudProvider provider;

  /// 顶栏搜索词：非空时对已缓存列表做客户端过滤（歌名/歌手/专辑包含匹配）
  final String query;

  /// 分段视图：0=全部，1=歌手分组，2=专辑分组
  final int viewTab;

  /// 「全部」列表排序（与本地页同款菜单）；分组视图自带排序不受影响
  final _CloudSort sort;

  /// 排序方向（true=升序）
  final bool sortAsc;

  /// 去重开关（歌名+歌手重复只留首条，与本地页同款）
  final bool hideDuplicates;

  /// 横屏面板态：排序/批量入口上移到面板头部 tab 行，列表内不再带操作行
  final bool inPane;

  /// 排序变更回调（操作行左入口下拉选中）
  final void Function(_CloudSort type, bool asc)? onSortChanged;

  /// 切换去重显示（操作行按钮）
  final VoidCallback? onToggleDedup;

  /// 进入/退出批量模式（操作行右按钮）
  final VoidCallback? onToggleBatch;

  /// 批量多选控制器（页面级共享，切来源/切视图由页面侧退出）
  final SongBatchController? batch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(cloudDiskCacheProvider)[provider.id];
    final scheme = Theme.of(context).colorScheme;
    final bottomPad =
        (ref.watch(playerProvider.select((s) => s.current != null))
            ? 92.0
            : 16.0) +
        MediaQuery.paddingOf(context).bottom;

    if (st == null || (st.loading && st.items.isEmpty)) {
      return const Center(child: CircularProgressIndicator());
    }
    if (st.error != null && st.items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(st.error!),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => ref
                  .read(cloudDiskCacheProvider.notifier)
                  .load(provider.id, force: true),
              icon: const Icon(Icons.refresh),
              label: Text(tr('重试')),
            ),
          ],
        ),
      );
    }
    if (st.items.isEmpty) {
      return Center(
        child: Text(
          tr('该网盘暂无音频文件'),
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
      );
    }
    // 搜索过滤：只过滤展示，不动缓存；播放队列 = 过滤后的列表。
    // 一律拷贝后再排序/去重——直接持 st.items 原列表排序是既有行为，
    // 但去重若 removeWhere 到原列表会永久删缓存条目，开关关不掉
    final q = query.toLowerCase();
    final filtered = q.isEmpty
        ? st.items
        : st.items
              .where(
                (it) =>
                    it.title.toLowerCase().contains(q) ||
                    it.artist.toLowerCase().contains(q) ||
                    it.album.toLowerCase().contains(q),
              )
              .toList();
    final items = [...filtered];
    if (hideDuplicates) {
      final seen = <String>{};
      items.removeWhere((it) {
        final key = '${it.title.toLowerCase()}|${it.artist.toLowerCase()}';
        if (seen.contains(key)) return true;
        seen.add(key);
        return false;
      });
    }
    if (items.isEmpty) {
      return Center(
        child: Text(
          tr('没有找到相关歌曲'),
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
        ),
      );
    }
    _sortQueueItems(items, sort, sortAsc);
    // 歌手/专辑分组视图：按解析字段聚组，点进组看该组全部歌曲
    if (viewTab == 1 || viewTab == 2) {
      final unknownAlbum = tr('未知专辑');
      final groups = <String, List<QueueItem>>{};
      for (final it in items) {
        final key = viewTab == 1
            ? it.artist
            : (it.album.isEmpty ? unknownAlbum : it.album);
        (groups[key] ??= []).add(it);
      }
      final names = groups.keys.toList()
        ..sort((a, b) {
          final c = groups[b]!.length.compareTo(groups[a]!.length);
          return c != 0 ? c : a.compareTo(b);
        });
      return ListView.builder(
        padding: EdgeInsets.only(bottom: bottomPad),
        itemCount: names.length,
        itemBuilder: (context, i) {
          final name = names[i];
          final groupItems = groups[name]!;
          return _CloudGroupRow(
            name: name,
            count: groupItems.length,
            isArtist: viewTab == 1,
            onTap: () {
              // 横屏：下钻内嵌右容器二级面板；竖屏走原命令式路由
              if (useLandscape(ref)) {
                ref.read(landscapeDetailProvider.notifier).state =
                    LandscapeCloudGroupDetail(title: name, items: groupItems);
                return;
              }
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      CloudGroupSongsPage(title: name, items: groupItems),
                ),
              );
            },
          );
        },
      );
    }
    // 「全部」列表：排序/批量操作行仅竖屏路由态随列表滚动（面板态入口
    // 已上移头部 tab 行）；搜索态不显示；批量模式底栏挂本页 Stack 底部；
    // ListenableBuilder 驱动勾选态/计数实时刷新（buildAll 每次重求值）
    Widget buildAll() {
      final batchMode = batch?.batchMode ?? false;
      final m = ListMetrics.ofRef(ref);
      final rowExtent = m.songCover + 2 * m.vPad;
      // A-Z 排序且非搜索态：右侧悬浮字母索引（滑动滑入，停 2s 滑出）
      final azSort =
          q.isEmpty &&
          (sort == _CloudSort.title ||
              sort == _CloudSort.artist ||
              sort == _CloudSort.album);
      final showToolbarRow = q.isEmpty && !inPane;
      final list = ListView.builder(
        padding: EdgeInsets.only(bottom: bottomPad),
        itemCount: items.length + (showToolbarRow ? 1 : 0),
        itemBuilder: (context, i) {
          if (showToolbarRow && i == 0) {
            return _CloudToolbarRow(
              sort: sort,
              sortAsc: sortAsc,
              hideDuplicates: hideDuplicates,
              onSortChanged: onSortChanged,
              onToggleDedup: onToggleDedup,
              batchMode: batchMode,
              onToggleBatch: onToggleBatch,
            );
          }
          final index = showToolbarRow ? i - 1 : i;
          return _CloudTrackRow(
            items: items,
            index: index,
            batch: batchMode ? batch : null,
          );
        },
      );
      return Stack(
        children: [
          if (azSort)
            _CloudScrollHost(
              builder: (context, ctrl) => FloatingLetterIndex(
                controller: ctrl,
                itemExtent: rowExtent,
                topInset: 44,
                letters: [
                  for (final it in items)
                    letterOfPinyinKey(
                      sort == _CloudSort.artist
                          ? it.artist
                          : sort == _CloudSort.album
                          ? it.album
                          : it.title,
                    ),
                ],
                child: list,
              ),
            )
          else
            list,
          if (batch != null && batchMode)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: BatchActionBar(
                selectedCount: batch!.selectedCount,
                totalCount: items.length,
                showPlay: true,
                showDownload: true,
                showRemove: false,
                onSelectAll: () =>
                    batch!.toggleSelectAll(items.map((e) => e.path).toSet()),
                onPlay: () {
                  final picked = [
                    for (final it in items)
                      if (batch!.isSelected(it.path)) it,
                  ];
                  ref
                      .read(playerProvider.notifier)
                      .playQueue(picked, startIndex: 0);
                  batch!.exit();
                },
                onDownload: () async {
                  final dn = ref.read(downloadProvider.notifier);
                  if (!await dn.requireDownloadDir(context)) return;
                  final picked = [
                    for (final it in items)
                      if (batch!.isSelected(it.path)) it,
                  ];
                  var queued = 0;
                  for (final it in picked) {
                    try {
                      await dn.downloadCloud(it);
                      queued++;
                    } catch (e) {
                      AppLog.debug('app', 'cloud_disk_page.rows 忽略异常: $e');
                    }
                  }
                  batch!.exit();
                  if (context.mounted && queued > 0) {
                    showXianYuToast(
                      context,
                      tr('已加入下载队列 {n} 首', {'n': queued}),
                    );
                  }
                },
                onRemove: () {},
                onDone: batch!.exit,
              ),
            ),
        ],
      );
    }

    if (batch != null) {
      return ListenableBuilder(
        listenable: batch!,
        builder: (_, _) => buildAll(),
      );
    }
    return buildAll();
  }
}

/// 网盘列表滚动控制器托底：Stateful 持有 ScrollController 生命周期，
/// 供悬浮字母索引与列表共用（_CloudSourceList 本身保持无状态）
class _CloudScrollHost extends StatefulWidget {
  const _CloudScrollHost({required this.builder});

  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  @override
  State<_CloudScrollHost> createState() => _CloudScrollHostState();
}

class _CloudScrollHostState extends State<_CloudScrollHost> {
  late final ScrollController _ctrl = ScrollController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _ctrl);
}

class _CloudTrackRow extends ConsumerWidget {
  const _CloudTrackRow({required this.items, required this.index, this.batch});

  final List<QueueItem> items;
  final int index;

  /// 非空 = 批量模式：行首勾选框、点击行切换选中（播放业务让位）
  final SongBatchController? batch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = items[index];
    final scheme = Theme.of(context).colorScheme;
    final m = ListMetrics.ofRef(ref);
    final meta = ref.watch(cloudHeadMetaProvider.select((m) => m[item.path]));
    final batchMode = batch != null && batch!.batchMode;
    if (meta == null) {
      // 懒调度头部元数据探测（幂等/限并发）：滚动进视口才排队，避免全量
      // 列表一次性发起大量探测；provider 常驻，notifier 生命周期长于行
      final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
      final notifier = ref.read(cloudHeadMetaProvider.notifier);
      if (ctx != null) {
        unawaited(
          guardFuture(
            Future.microtask(() => notifier.scheduleCloudContext(ctx)),
            tag: 'lib/pages/cloud/cloud_disk_page.rows.dart:338',
          ),
        );
      }
    }
    BuildContext? coverCtx;
    final row = CoverRow(
      cover: Builder(
        builder: (c) {
          coverCtx = c;
          return OnlineCover(
            url: item.coverUrl,
            filePath: meta?.coverPath,
            size: m.songCover,
            radius: m.songRadius,
          );
        },
      ),
      title: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: m.titleSize, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        [
          item.artist,
          item.album,
          if (meta?.durationSecs != null)
            formatClockDuration(meta!.durationSecs!),
        ].where((s) => s.isNotEmpty).join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: m.subtitleSize,
          color: scheme.onSurfaceVariant,
        ),
      ),
      verticalPadding: m.vPad,
      trailing: SongTrailingMeta(
        path: item.path,
        isOnline: true,
        durationText: meta?.durationSecs != null
            ? formatClockDuration(meta!.durationSecs!)
            : null,
        fontSize: m.subtitleSize,
      ),
      onTap: () async {
        if (batchMode) {
          batch!.toggle(item.path);
          return;
        }
        final ok = await launchFlyCover(
          context,
          coverContext: coverCtx,
          coverSize: m.songCover,
          vPad: m.vPad,
          songPath: item.path,
          networkUrl: item.coverUrl,
          thumbPath: meta?.coverPath,
          radius: m.songRadius,
        );
        if (ok && context.mounted) {
          ref.read(playerProvider.notifier).playQueue(items, startIndex: index);
        }
      },
    );
    if (batchMode) {
      // wrapBatchRow 自带按压反馈，行不再包 PressableScale 防双缩放
      return wrapBatchRow(
        context,
        row: row,
        selected: batch!.isSelected(item.path),
        onToggle: () => batch!.toggle(item.path),
      );
    }
    return PressableScale(child: row);
  }
}

/// 歌手/专辑分组行：图标块 + 名称 + 曲目数，点进组内歌曲列表。
class _CloudGroupRow extends StatelessWidget {
  const _CloudGroupRow({
    required this.name,
    required this.count,
    required this.isArtist,
    required this.onTap,
  });

  final String name;
  final int count;
  final bool isArtist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      child: ListTile(
        onTap: onTap,
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            isArtist ? Icons.person_outline : Icons.album_outlined,
            color: scheme.primary,
            size: 22,
          ),
        ),
        title: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          tr('{n} 首', {'n': count}),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        trailing: Icon(
          Icons.chevron_right,
          size: 20,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// 组内歌曲列表页（歌手/专辑下钻）：行样式与主列表一致，播放队列 = 该组。
/// 横屏下面板内嵌（paneEmbedded，由 _LandscapeDetailPane 承载返回与标题），
/// 竖屏走命令式路由全屏页。
