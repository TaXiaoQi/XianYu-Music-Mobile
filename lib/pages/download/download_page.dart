import 'package:xianyu_music_mobile/src/ui/predictive_dialog_route.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/download/download_provider.dart';
import '../../src/theme/app_colors.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/settings.dart';
import '../../src/navigation/shell.dart';
import '../../src/player/player_provider.dart';
import '../../src/ui/app_toast.dart';
import '../../src/ui/cover_image.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/list_metrics.dart';
import '../../src/ui/press_scale.dart';
import '../../src/widgets/song_list_view.dart';
import '../../src/i18n/i18n.dart';

class DownloadPage extends ConsumerWidget {
  const DownloadPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadProvider);
    final notifier = ref.read(downloadProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final portraitFloating =
        !embedded &&
        MediaQuery.orientationOf(context) != Orientation.landscape &&
        (ref.watch(
              settingsProvider.select(
                (s) => s.valueOrNull?.floatingSearchBar ?? false,
              ),
            ) ==
            true);

    return HideShellChrome(
      child: Scaffold(
        backgroundColor: appScaffoldBackground(context, ref),
        body: Stack(
          children: [
            if (portraitFloating && !state.loading)
              Positioned.fill(
                child: _DownloadList(
                  state: state,
                  notifier: notifier,
                  scheme: scheme,
                  contentTop: GlassTopBar.height(context) + 6,
                ),
              )
            else
              Padding(
                padding: EdgeInsets.only(top: GlassTopBar.height(context)),
                child: state.loading
                    ? const Center(child: CircularProgressIndicator())
                    : _DownloadList(
                        state: state,
                        notifier: notifier,
                        scheme: scheme,
                      ),
              ),
            if (!embedded)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: GlassTopBar(
                  leading: const BackButton(),
                  title: Text(tr('下载管理')),
                  actions: [
                    if (state.history.isNotEmpty)
                      PressableScale(
                        pressScale: 0.88,
                        child: IconButton(
                          icon: const Icon(Icons.delete_sweep_outlined),
                          tooltip: tr('清空记录'),
                          onPressed: () => _confirmClear(context, notifier),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _confirmClear(BuildContext context, DownloadManager notifier) {
    bool deleteFiles = false;
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(tr('清空下载记录')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('确定要清空全部下载记录吗？')),
                const SizedBox(height: 12),
                PressableScale(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      setState(() {
                        deleteFiles = !deleteFiles;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: Checkbox(
                              value: deleteFiles,
                              onChanged: (v) {
                                setState(() {
                                  deleteFiles = v ?? false;
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            tr('同时删除本地文件'),
                            style: TextStyle(
                              fontSize: 14,
                              color: Theme.of(ctx).colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              PressableScale(
                pressScale: 0.92,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(tr('取消')),
                ),
              ),
              PressableScale(
                pressScale: 0.92,
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    notifier.clearHistory(deleteFiles: deleteFiles);
                    showXianYuToast(
                      context,
                      deleteFiles ? tr('已清空记录并删除本地文件') : tr('已清空下载记录'),
                    );
                  },
                  child: Text(tr('清空')),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ==================== 下载列表 ====================

/// 裸内容版下载列表（供本地页「下载」tab 内嵌复用）：无自带顶栏与
/// 清空按钮，顶部留白由宿主按自身头部高度经 [topInset] 传入。
class DownloadContent extends ConsumerWidget {
  const DownloadContent({super.key, this.topInset = 0});

  final double topInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadProvider);
    final notifier = ref.read(downloadProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    if (state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return _DownloadList(
      state: state,
      notifier: notifier,
      scheme: scheme,
      contentTop: topInset,
    );
  }
}

class _DownloadList extends ConsumerWidget {
  const _DownloadList({
    required this.state,
    required this.notifier,
    required this.scheme,
    this.contentTop,
  });

  final DownloadState state;
  final DownloadManager notifier;
  final ColorScheme scheme;

  final double? contentTop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasSong = ref.watch(playerProvider.select((s) => s.current != null));
    final active = state.tasks
        .where(
          (t) =>
              t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.downloading,
        )
        .toList();
    final finished = state.tasks
        .where(
          (t) =>
              t.status == DownloadStatus.done ||
              t.status == DownloadStatus.failed,
        )
        .toList();

    // 懒构建分区：避免 4000+ 下载记录一次性构造全部 Widget 与回调闭包。
    final hasActive = active.isNotEmpty;
    final hasFinished = finished.isNotEmpty;
    final activeCount = hasActive ? 2 + active.length + (hasFinished ? 1 : 0) : 0;
    final finishedCount = hasFinished ? 2 + finished.length : 0;
    final historyHeaderIndex = activeCount + finishedCount;
    final historyOffset = historyHeaderIndex + 1;
    final totalCount =
        historyOffset + (state.history.isEmpty ? 1 : state.history.length);

    Widget itemBuilder(BuildContext ctx, int index) {
      if (index < activeCount) {
        if (index == 0) return _dlSectionHeader(ctx, tr('下载中'));
        if (index == active.length + 1) {
          return const Divider(height: 24);
        }
        return _ActiveTaskTile(task: active[index - 1]);
      }
      final fIndex = index - activeCount;
      if (fIndex < finishedCount) {
        if (fIndex == 0) return _dlSectionHeader(ctx, tr('最近完成'));
        if (fIndex == finished.length + 1) return const Divider(height: 24);
        final t = finished[fIndex - 1];
        return _FinishedTaskTile(
          task: t,
          onDismiss: () => notifier.removeTask(t.songPath),
        );
      }
      if (index == historyHeaderIndex) {
        return _dlSectionHeader(ctx, tr('下载记录'));
      }
      if (state.history.isEmpty) return _dlEmpty(ctx, scheme);
      final e = state.history[index - historyOffset];
      return _HistoryTile(
        entry: e,
        onPlay: () => _dlPlay(ctx, ref, e),
        onRemove: () => notifier.removeHistory(e.songPath),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.only(
        top: contentTop ?? 0,
        bottom: (hasSong ? 92.0 : 24.0) + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: totalCount,
      itemBuilder: itemBuilder,
    );
  }
}

Future<void> _dlPlay(
  BuildContext context,
  WidgetRef ref,
  DownloadHistoryEntry e,
) async {
  final exists = await File(e.filePath).exists();
  if (!context.mounted) return;
  if (!exists) {
    showXianYuToast(context, tr('文件不存在：{name}', {'name': e.fileName}));
    return;
  }
  ref.read(playerProvider.notifier).playQueue([e.toQueueItem()], startIndex: 0);
}

Widget _dlSectionHeader(BuildContext context, String title) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
  child: Text(
    title,
    style: TextStyle(
      fontSize: 13,
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w600,
    ),
  ),
);

Widget _dlEmpty(BuildContext context, ColorScheme scheme) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 48),
  child: Column(
    children: [
      Icon(
        Icons.download_outlined,
        size: 48,
        color: scheme.onSurface.withValues(alpha: 0.25),
      ),
      const SizedBox(height: 12),
      Text(
        tr('暂无下载记录\n在搜索结果或播放页点击下载按钮即可下载'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
      ),
    ],
  ),
);

class _ActiveTaskTile extends StatelessWidget {
  const _ActiveTaskTile({required this.task});
  final DownloadTask task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      leading: SizedBox(
        width: 36,
        height: 36,
        child: Stack(
          alignment: Alignment.center,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            Icon(Icons.download, size: 16, color: scheme.primary),
          ],
        ),
      ),
      title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        task.status == DownloadStatus.waiting
            ? tr('排队中 · {quality}', {'quality': task.quality})
            : '${task.artist} · ${task.quality}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
    );
  }
}

class _FinishedTaskTile extends StatelessWidget {
  const _FinishedTaskTile({required this.task, required this.onDismiss});
  final DownloadTask task;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ok = task.status == DownloadStatus.done;
    return ListTile(
      dense: true,
      leading: Icon(
        ok ? Icons.check_circle : Icons.error_outline,
        size: 22,
        color: ok ? const Color(0xFF4CAF50) : scheme.error,
      ),
      title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        ok ? tr('下载完成') : (task.error ?? tr('下载失败')),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          color: ok ? scheme.onSurfaceVariant : scheme.error,
        ),
      ),
      trailing: PressableScale(
        pressScale: 0.88,
        child: IconButton(
          icon: Icon(Icons.close, size: 18, color: scheme.outline),
          tooltip: tr('移除'),
          onPressed: onDismiss,
        ),
      ),
    );
  }
}

class _HistoryTile extends ConsumerStatefulWidget {
  const _HistoryTile({
    required this.entry,
    required this.onPlay,
    required this.onRemove,
  });

  final DownloadHistoryEntry entry;
  final VoidCallback onPlay;
  final VoidCallback onRemove;

  @override
  ConsumerState<_HistoryTile> createState() => _HistoryTileState();
}

class _HistoryTileState extends ConsumerState<_HistoryTile> {
  bool _exists = true;

  @override
  void initState() {
    super.initState();
    _checkExists();
  }

  @override
  void didUpdateWidget(covariant _HistoryTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.filePath != widget.entry.filePath) {
      _checkExists();
    }
  }

  Future<void> _checkExists() async {
    final path = widget.entry.filePath;
    var exists = false;
    try {
      exists = await File(path).exists();
    } catch (e) {
      AppLog.debug('ui', '检查下载文件失败: $e');
    }
    if (!mounted || widget.entry.filePath != path || exists == _exists) {
      return;
    }
    setState(() => _exists = exists);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final onPlay = widget.onPlay;
    final onRemove = widget.onRemove;
    final scheme = Theme.of(context).colorScheme;
    final m = ListMetrics.ofRef(ref);
    final exists = _exists;
    BuildContext? coverCtx;
    final play = exists
        ? () async {
            final ok = await launchFlyCover(
              context,
              coverContext: coverCtx,
              coverSize: m.songCover,
              vPad: m.vPad,
              songPath: entry.filePath,
              radius: m.songRadius,
            );
            if (ok) onPlay();
          }
        : null;
    return PressableScale(
      child: CoverRow(
        horizontalPadding: 16,
        verticalPadding: m.vPad,
        onTap: play,
        cover: Builder(
          builder: (c) {
            coverCtx = c;
            return CoverImage(
              songPath: entry.filePath,
              width: m.songCover,
              height: m.songCover,
              radius: m.songRadius,
              icon: Icons.music_note,
            );
          },
        ),
        title: Text(
          entry.title ?? entry.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: m.titleSize, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${entry.artist ?? ''}${entry.artist?.isNotEmpty == true ? ' · ' : ''}${entry.quality}${exists ? '' : ' · ${tr('文件缺失')}'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: m.subtitleSize,
            color: exists ? scheme.onSurfaceVariant : scheme.error,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: Icon(Icons.play_arrow, size: 20, color: scheme.primary),
                tooltip: tr('播放'),
                onPressed: play,
              ),
            ),
            PressableScale(
              pressScale: 0.88,
              child: IconButton(
                icon: Icon(Icons.close, size: 18, color: scheme.outline),
                tooltip: tr('移除记录'),
                onPressed: onRemove,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
