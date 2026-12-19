part of 'cloud_disk_page.dart';

class CloudGroupSongsPage extends ConsumerWidget {
  const CloudGroupSongsPage({
    super.key,
    required this.title,
    required this.items,
    this.paneEmbedded = false,
  });

  final String title;
  final List<QueueItem> items;
  final bool paneEmbedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bottomPad =
        (ref.watch(playerProvider.select((s) => s.current != null))
            ? 92.0
            : 16.0) +
        MediaQuery.of(context).padding.bottom;
    final list = ListView.builder(
      padding: EdgeInsets.only(bottom: bottomPad),
      itemCount: items.length,
      itemBuilder: (context, i) => _CloudTrackRow(items: items, index: i),
    );
    if (paneEmbedded) {
      // 面板态：外层 FlatTopBar 占位，内容铺满
      return Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        body: list,
      );
    }
    // 命令式路由（MaterialPageRoute）不经过 go_router 的 RoutePageBackdrop
    // 挂载点，页面透明 Scaffold 转场时会透出下层的网盘页——此处自垫底图
    //（不传 location，回落全局壁纸语义，与本地页下钻观感一致）
    return RoutePageBackdrop(
      child: Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        body: Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(top: GlassTopBar.height(context)),
              child: list,
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                leading: const BackButton(),
                title: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「全部」列表排序方式（云端条目无入库时间，省去 addedAt）
enum _CloudSort { none, title, artist, album }

String _cloudSortLabel(_CloudSort s) => switch (s) {
  _CloudSort.none => tr('默认排序'),
  _CloudSort.title => tr('按 A-Z'),
  _CloudSort.artist => tr('按歌手'),
  _CloudSort.album => tr('按专辑'),
};

/// 有方向语义的排序类型（默认排序 = 网盘原始序，降序即倒序展示）
bool _cloudSortDirectional(_CloudSort s) => true;

/// 云端排序类型默认升序
bool _cloudSortDefaultAsc(_CloudSort s) => true;

/// 网盘列表排序（中文按拼音 A-Z；歌手/专辑序内再按标题稳定排）
void _sortQueueItems(List<QueueItem> items, _CloudSort sort, bool asc) {
  // 排序键预计算：中文按拼音 A-Z（QueueItem 无稳定唯一键，按对象身份建表）
  final titleKeys = Map<QueueItem, String>.fromIterables(
      items, [for (final it in items) pinyinSortKey(it.title)]);
  final artistKeys = Map<QueueItem, String>.fromIterables(
      items, [for (final it in items) pinyinSortKey(it.artist)]);
  final albumKeys = Map<QueueItem, String>.fromIterables(
      items, [for (final it in items) pinyinSortKey(it.album)]);
  switch (sort) {
    case _CloudSort.none:
      // 默认排序反向：网盘原始序倒序展示
      if (!asc) {
        final reversed = items.reversed.toList();
        items
          ..clear()
          ..addAll(reversed);
      }
    case _CloudSort.title:
      items.sort(
        (a, b) => asc
            ? titleKeys[a]!.compareTo(titleKeys[b]!)
            : titleKeys[b]!.compareTo(titleKeys[a]!),
      );
    case _CloudSort.artist:
      items.sort((a, b) {
        final c = asc
            ? artistKeys[a]!.compareTo(artistKeys[b]!)
            : artistKeys[b]!.compareTo(artistKeys[a]!);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a]!.compareTo(titleKeys[b]!)
                  : titleKeys[b]!.compareTo(titleKeys[a]!));
      });
    case _CloudSort.album:
      items.sort((a, b) {
        final c = asc
            ? albumKeys[a]!.compareTo(albumKeys[b]!)
            : albumKeys[b]!.compareTo(albumKeys[a]!);
        return c != 0
            ? c
            : (asc
                  ? titleKeys[a]!.compareTo(titleKeys[b]!)
                  : titleKeys[b]!.compareTo(titleKeys[a]!));
      });
  }
}

/// 「全部」列表顶部操作行：左侧排序入口 + 右侧批量按钮（与本地页同款），
/// 随列表滚动；仅竖屏路由态使用（横屏面板态入口在头部 tab 行）；
/// 歌手/专辑分组视图与搜索态不显示
class _CloudToolbarRow extends StatelessWidget {
  const _CloudToolbarRow({
    required this.sort,
    required this.sortAsc,
    required this.batchMode,
    this.hideDuplicates = false,
    this.onSortChanged,
    this.onToggleDedup,
    this.onToggleBatch,
  });

  final _CloudSort sort;

  /// 排序方向（true=升序）
  final bool sortAsc;

  final bool batchMode;

  /// 去重开关态（与本地页同款图标：重复歌曲只留首条）
  final bool hideDuplicates;

  final void Function(_CloudSort type, bool asc)? onSortChanged;
  final VoidCallback? onToggleDedup;
  final VoidCallback? onToggleBatch;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subColor = scheme.onSurfaceVariant;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 8),
          // 桌面端同款锚定排序下拉（非居中弹窗）
          SortMenuButton<_CloudSort>(
            options: [
              for (final s in _CloudSort.values)
                SortOption(value: s, label: _cloudSortLabel(s)),
            ],
            current: sort,
            ascending: sortAsc,
            isDirectional: _cloudSortDirectional,
            defaultAscending: _cloudSortDefaultAsc,
            onChanged: (t, a) => onSortChanged?.call(t, a),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort_rounded, size: 18, color: subColor),
                  const SizedBox(width: 4),
                  Text(
                    _cloudSortLabel(sort),
                    style: TextStyle(fontSize: 13, color: subColor),
                  ),
                  Icon(Icons.expand_more, size: 16, color: subColor),
                ],
              ),
            ),
          ),
          const Spacer(),
          if (onToggleDedup != null)
            Tooltip(
              message: hideDuplicates
                  ? tr('已隐藏重复歌曲')
                  : tr('隐藏重复歌曲'),
              child: IconButton(
                icon: Icon(
                  hideDuplicates ? Icons.flip_to_front : Icons.flip_to_back,
                  color: hideDuplicates ? scheme.primary : subColor,
                ),
                onPressed: onToggleDedup,
              ),
            ),
          IconButton(
            tooltip: batchMode ? tr('完成') : tr('批量'),
            onPressed: onToggleBatch,
            icon: Icon(
              batchMode ? Icons.check_rounded : Icons.checklist_rounded,
              size: 22,
              color: batchMode ? scheme.primary : subColor,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}
