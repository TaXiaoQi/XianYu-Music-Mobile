import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:xianyu_music_mobile/src/ui/predictive_dialog_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/favorites/favorites_provider.dart';
import '../../src/favorites/favorites_delete.dart';
import '../../src/theme/app_colors.dart';
import '../../src/core/page_sort_prefs.dart';
import '../../src/core/pinyin_key.dart';
import '../../src/core/settings.dart';
import '../../src/responsive/landscape.dart';
import '../../src/theme/theme_tint.dart';
import '../../src/download/download_provider.dart';
import '../../src/navigation/shell.dart';
import '../../src/player/player_provider.dart';
import '../../src/plugin/plugin_provider.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';
import '../../src/ui/app_toast.dart';
import '../../src/widgets/batch_action_bar.dart';
import '../../src/ui/cover_image.dart';
import '../../src/widgets/drag_handle.dart';
import '../../src/widgets/floating_search_bar.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/widgets/stagger_in.dart';
import '../../src/widgets/mini_player_bar.dart';
import '../../src/widgets/floating_letter_index.dart';
import '../../src/ui/online_cover.dart';
import '../../src/widgets/sort_dropdown.dart';
import '../../src/widgets/song_actions_sheet.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/widgets/song_list_scroll_fabs.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/widgets/scrolling_text.dart';
import '../home/online_detail_page.dart';
import '../../src/i18n/i18n.dart';
import '../../src/core/time_format.dart';
import '../../src/core/async_guard.dart';
import 'favorites_playback.dart';
part 'favorites_page.search_sort.dart';
part 'favorites_page.songs.dart';
part 'favorites_page.collections.dart';

part 'favorites_page.page.dart';

class _SongsTabState extends ConsumerState<_SongsTab> {
  final ScrollController _controller = ScrollController();
  final ScrollController _batchController = ScrollController();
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
    _batchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.batch,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final hasSong = ref.watch(
          playerProvider.select((s) => s.current != null),
        );
        final entries = widget.fav.entries;
        final batch = widget.batch;
        final inBatch = batch.batchMode;
        final filter = widget.filter;
        final filtering =
            widget.query.isNotEmpty ||
            widget.sort != _FavSort.none ||
            // 默认排序降序（倒序展示）同样走 _runFilter 结果集
            !widget.sortAsc;
        final songs = filtering ? (widget.result ?? entries) : entries;
        if (entries.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.favorite_border,
                  size: 48,
                  color: scheme.onSurface.withValues(alpha: 0.25),
                ),
                const SizedBox(height: 12),
                Text(
                  tr('暂无收藏歌曲'),
                  style: TextStyle(
                    fontSize: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        }
        final m = ListMetrics.ofRef(ref);
        final rowExtent = m.songCover + 2 * m.vPad;
        final toolPad = (widget.showControls && !inBatch) ? 54.0 : 0.0;

        void onReorder(int oldIndex, int newIndex) {
          // 拖拽落点按最新 entries 计算：背景重扫/同步可能在拖拽期间换血，
          // 用 build 期快照会算出错序或漏项
          final entries = ref.read(favoritesProvider).entries;
          if (newIndex < 0 ||
              newIndex >= entries.length ||
              newIndex == oldIndex) {
            return;
          }
          final paths = entries.map((e) => e.path).toList();
          final moved = paths.removeAt(oldIndex);
          paths.insert(newIndex.clamp(0, paths.length), moved);
          widget.notifier.reorderEntries(paths);
        }

        final bottomPad =
            (hasSong ? 92.0 : 24.0) + MediaQuery.paddingOf(context).bottom;

        Widget sortBar() {
          final sc = Theme.of(context).colorScheme;
          return ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              child: Align(
                alignment: Alignment.centerLeft,
                // 桌面端同款锚定排序下拉（非居中弹窗）
                child: SortMenuButton<_FavSort>(
                  options: _favSortOptions(),
                  current: widget.sort,
                  ascending: widget.sortAsc,
                  isDirectional: _favSortDirectional,
                  defaultAscending: _favSortDefaultAsc,
                  onChanged: widget.onSortChanged,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 11,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort, size: 18, color: sc.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _favSortLabel(widget.sort),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: sc.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.arrow_drop_down,
                          size: 18,
                          color: sc.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        Widget rowFor(int i) {
          final entry = entries[i];
          if (inBatch) {
            final row = Opacity(
              opacity: entry.stale ? 0.45 : 1.0,
              child: CoverRow(
                background: useLandscape(ref)
                    ? themeTintOrNull(ref, 'ls-lib.row')
                    : null,
                cover: CoverImage(
                  songPath: entry.path,
                  networkUrl: entry.coverUrl,
                  width: m.songCover,
                  height: m.songCover,
                  radius: m.songRadius,
                  icon: Icons.music_note,
                ),
                title: Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: m.titleSize,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  entry.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: m.subtitleSize,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                verticalPadding: m.vPad,
                trailing: SourceTag(
                  path: entry.path,
                  isOnline: entry.isOnline,
                  source: entry.source,
                  onlineSongJson: entry.onlineSongJson,
                  stale: entry.stale,
                ),
                onTap: () => batch.toggle(entry.path),
              ),
            );
            return wrapBatchRow(
              context,
              row: row,
              selected: batch.isSelected(entry.path),
              onToggle: () => batch.toggle(entry.path),
            );
          }
          return _FavoriteTile(
            entry: entry,
            onPlay: () => _playEntry(entry),
            onRemove: () => widget.notifier.remove(entry.path),
          );
        }

        // 面板态简易过滤（编号行 + 悬浮跳转）仅在未选排序且默认升序时走；
        // 已选排序或默认降序则交由下方 filtering 分支（_runFilter 结果集：
        // 搜索词 + 排序合并计算）
        if (filter.isNotEmpty &&
            widget.sort == _FavSort.none &&
            widget.sortAsc) {
          final visible = entries
              .where(
                (e) =>
                    e.title.toLowerCase().contains(filter) ||
                    e.artist.toLowerCase().contains(filter),
              )
              .toList();
          if (visible.isEmpty) {
            return Center(child: Text(tr('没有找到相关歌曲')));
          }
          return Stack(
            children: [
              ListView.builder(
                controller: _controller,
                padding: EdgeInsets.only(
                  top: widget.topInset,
                  bottom: bottomPad,
                ),
                itemExtent: rowExtent,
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
                          child: _FavoriteTile(
                            entry: entry,
                            onPlay: () => _playEntry(entry),
                            onRemove: () => widget.notifier.remove(entry.path),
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
                              songPath: entry.path,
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
                paths: visible.map((e) => e.path).toList(),
                rowTopOf: (i) => widget.topInset + i * rowExtent,
                itemExtent: rowExtent,
                bottom: bottomPad + 8,
                right: 12,
              ),
            ],
          );
        }

        if (filtering) {
          final visible = songs;
          if (visible.isEmpty) {
            return Center(child: Text(tr('没有找到相关歌曲')));
          }
          return Stack(
            children: [
              if (inBatch)
                ListView.builder(
                  controller: _batchController,
                  padding: EdgeInsets.only(
                    top: widget.topInset + toolPad,
                    bottom: bottomPad + 140,
                  ),
                  itemExtent: rowExtent,
                  addAutomaticKeepAlives: false,
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final entry = visible[i];
                    final row = Opacity(
                      opacity: entry.stale ? 0.45 : 1.0,
                      child: CoverRow(
                        background: useLandscape(ref)
                            ? themeTintOrNull(ref, 'ls-lib.row')
                            : null,
                        cover: CoverImage(
                          songPath: entry.path,
                          networkUrl: entry.coverUrl,
                          width: m.songCover,
                          height: m.songCover,
                          radius: m.songRadius,
                          icon: Icons.music_note,
                        ),
                        title: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: m.titleSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          entry.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: m.subtitleSize,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        verticalPadding: m.vPad,
                        trailing: SourceTag(
                          path: entry.path,
                          isOnline: entry.isOnline,
                          source: entry.source,
                          onlineSongJson: entry.onlineSongJson,
                          stale: entry.stale,
                        ),
                        onTap: () => batch.toggle(entry.path),
                      ),
                    );
                    return RepaintBoundary(
                      key: ValueKey('batch_${entry.path}_$i'),
                      child: wrapBatchRow(
                        context,
                        row: row,
                        selected: batch.isSelected(entry.path),
                        onToggle: () => batch.toggle(entry.path),
                      ),
                    );
                  },
                )
              else if (_FavSort.values[widget.sort.index] == _FavSort.title ||
                  widget.sort == _FavSort.artist ||
                  widget.sort == _FavSort.album)
                // A-Z 排序视图：右侧悬浮字母索引（滑动滑入，停 2s 滑出）
                FloatingLetterIndex(
                  controller: _controller,
                  itemExtent: rowExtent,
                  topInset: widget.topInset + toolPad,
                  letters: [
                    for (final e in visible)
                      letterOfPinyinKey(
                        widget.sort == _FavSort.artist
                            ? e.artist
                            : widget.sort == _FavSort.album
                            ? e.album
                            : e.title,
                      ),
                  ],
                  child: ListView.builder(
                    controller: _controller,
                    padding: EdgeInsets.only(
                      top: widget.topInset + toolPad,
                      bottom: bottomPad,
                    ),
                    itemExtent: rowExtent,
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
                              child: _FavoriteTile(
                                entry: entry,
                                onPlay: () => _playEntry(entry),
                                onRemove: () =>
                                    widget.notifier.remove(entry.path),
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
                                  songPath: entry.path,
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
                    top: widget.topInset + toolPad,
                    bottom: bottomPad,
                  ),
                  itemExtent: rowExtent,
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
                            child: _FavoriteTile(
                              entry: entry,
                              onPlay: () => _playEntry(entry),
                              onRemove: () =>
                                  widget.notifier.remove(entry.path),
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
                                songPath: entry.path,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              if (!inBatch)
                SongListScrollFabs(
                  controller: _controller,
                  paths: visible.map((e) => e.path).toList(),
                  rowTopOf: (i) => widget.topInset + toolPad + i * rowExtent,
                  itemExtent: rowExtent,
                  bottom: bottomPad + 8,
                  right: 12,
                ),
              if (widget.showControls && !inBatch)
                Positioned(
                  top: widget.topInset,
                  left: 0,
                  right: 0,
                  child: sortBar(),
                ),
            ],
          );
        }

        return Stack(
          children: [
            if (inBatch)
              ListView.builder(
                controller: _batchController,
                padding: EdgeInsets.only(
                  top: widget.topInset + toolPad,
                  bottom: bottomPad + 140,
                ),
                itemExtent: rowExtent,
                addAutomaticKeepAlives: false,
                itemCount: entries.length,
                itemBuilder: (context, i) => RepaintBoundary(
                  key: ValueKey('batch_${entries[i].path}_$i'),
                  child: rowFor(i),
                ),
              )
            else
              ReorderableListView.builder(
                scrollController: _controller,
                padding: EdgeInsets.only(
                  top: widget.topInset + toolPad,
                  bottom: bottomPad,
                ),
                buildDefaultDragHandles: false,
                proxyDecorator: (child, index, animation) =>
                    Material(type: MaterialType.transparency, child: child),
                itemCount: entries.length,
                onReorderItem: onReorder,
                itemBuilder: (context, i) {
                  final entry = entries[i];
                  return RepaintBoundary(
                    key: ValueKey(entry.path),
                    child: _stagger.wrap(
                      i,
                      Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 34),
                            child: _FavoriteTile(
                              entry: entry,
                              onPlay: () => _playEntry(entry),
                              onRemove: () =>
                                  widget.notifier.remove(entry.path),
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
                                songPath: entry.path,
                                draggable: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            if (inBatch)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: BatchActionBar(
                  selectedCount: batch.selectedCount,
                  totalCount: entries.length,
                  showPlay: true,
                  showPlaylist: true,
                  showDownload: true,
                  showRemove: true,
                  onSelectAll: () =>
                      batch.toggleSelectAll({for (final e in entries) e.path}),
                  onPlay: () => _batchPlay(entries, batch),
                  onPlaylist: () => _batchAddToPlaylist(entries, batch),
                  onDownload: () => _batchDownload(entries, batch),
                  onRemove: () => _confirmBatchRemove(entries, batch),
                  onDone: batch.exit,
                ),
              ),
            if (!inBatch)
              SongListScrollFabs(
                controller: _controller,
                paths: entries.map((e) => e.path).toList(),
                rowTopOf: (i) => widget.topInset + toolPad + i * rowExtent,
                itemExtent: rowExtent,
                bottom: bottomPad + 8,
                right: 12,
              ),
            if (widget.showControls && !inBatch)
              Positioned(
                top: widget.topInset,
                left: 0,
                right: 0,
                child: sortBar(),
              ),
          ],
        );
      },
    );
  }
}

extension _FavoritesPageToolbar on _FavoritesPageState {
  void _onBatchChanged() {
    if (!_batch.batchMode) {
      ref.read(batchBarLiftProvider.notifier).state = 0;
    }
  }

  Widget _batchToggle(BuildContext context, {bool floating = false}) {
    return ListenableBuilder(
      listenable: _batch,
      builder: (context, _) {
        final active = _batch.batchMode;
        // 与网盘/本地页面板批量钮统一（checklist/check 切换）
        final icon = active ? Icons.check_rounded : Icons.checklist_rounded;
        final tip = active ? tr('完成') : tr('批量');
        void onTap() => active ? _batch.exit() : _batch.enter();
        if (floating) {
          return XianyuIconButton(
            icon: icon,
            tooltip: tip,
            color: active ? Theme.of(context).colorScheme.primary : null,
            onTap: onTap,
          );
        }
        return IconButton(
          icon: Icon(icon, size: 22),
          tooltip: tip,
          onPressed: onTap,
        );
      },
    );
  }

  /// 面板态排序入口（tab 行图标式，与网盘/本地页面板同款锚定下拉）
  Widget _paneSortToggle(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SortMenuButton<_FavSort>(
      options: _favSortOptions(),
      current: _sort,
      ascending: _sortAsc,
      isDirectional: _favSortDirectional,
      defaultAscending: _favSortDefaultAsc,
      onChanged: _applySort,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 2),
            if (_sort != _FavSort.none)
              Icon(
                Icons.arrow_drop_down,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }

  Widget _tabHost(bool floating, double dockedTop, Widget child) {
    if (floating) return SizedBox.expand(child: child);
    return Padding(
      padding: EdgeInsets.only(top: dockedTop),
      child: child,
    );
  }

  Widget _tabBarStrip(BuildContext context, Widget tabBar) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: scheme.onSurface.withValues(alpha: 0.06)),
        ),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(
          tabBarTheme: const TabBarThemeData(dividerColor: Colors.transparent),
        ),
        child: SizedBox(height: 48, child: tabBar),
      ),
    );
  }

  Future<void> _confirmClear(
    BuildContext context,
    FavoritesManager notifier,
  ) async {
    final paths = ref
        .read(favoritesProvider)
        .entries
        .map((e) => e.path)
        .toList();
    if (await shouldAskFavoriteDeleteScope(ref, paths)) {
      if (!context.mounted) return;
      final scope = await resolveFavoriteDeleteScope(context, ref, paths);
      if (!context.mounted) return;
      if (scope == null) return;
      await applyFavoriteDeleteScope(
        context,
        ref,
        scope,
        paths,
        onLocalRemove: () => notifier.clear(),
      );
      return;
    }
    if (!context.mounted) return;
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('清空收藏')),
        content: Text(tr('确定要清空全部收藏歌曲吗？收藏的歌单与专辑不受影响。')),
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
