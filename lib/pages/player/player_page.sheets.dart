import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/settings.dart';
import '../../src/player/mv_source.dart';
import '../../src/player/mv_provider.dart';
import '../../src/download/download_provider.dart';
import '../../src/player/player_provider.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/modern_dialog.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/i18n/i18n.dart';
import 'dart:async';
import 'player_page.controls.audio.dart';
import 'player_page.controls.dart';
import 'player_page.sheets.quality.dart';

class MvDownloadSheet extends ConsumerStatefulWidget {
  const MvDownloadSheet({super.key, required this.song});

  final QueueItem song;

  @override
  ConsumerState<MvDownloadSheet> createState() => _MvDownloadSheetState();
}

class _MvDownloadSheetState extends ConsumerState<MvDownloadSheet> {
  bool _downloading = false;

  Future<void> _download(BuildContext ctx, MvQuality q) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    final overlay = Overlay.of(ctx, rootOverlay: true);
    final mvNotifier = ref.read(mvProvider.notifier);
    final dlNotifier = ref.read(downloadProvider.notifier);
    if (!await dlNotifier.requireDownloadDir(ctx)) {
      if (mounted) setState(() => _downloading = false);
      return;
    }
    if (!ctx.mounted) return;
    Navigator.of(ctx).pop();
    _runDownload(overlay, mvNotifier, dlNotifier, q);
  }

  Future<void> _runDownload(
    OverlayState overlay,
    MvNotifier mvNotifier,
    DownloadManager dlNotifier,
    MvQuality q,
  ) async {
    final quality = q.key.toUpperCase();
    try {
      final source = await mvNotifier.resolveDownloadSource(widget.song, q.key);
      if (source == null || source.url.isEmpty) {
        throw StateError(tr('此歌曲无 MV 或画质不支持'));
      }
      await dlNotifier.downloadMvVideo(
        item: widget.song,
        source: source,
        qualityKey: quality,
      );
      showXianYuToastByOverlay(
        overlay,
        tr('MV 已下载（{quality}），保存到下载目录', {'quality': quality}),
      );
    } catch (e) {
      showXianYuToastByOverlay(overlay, tr('MV 下载失败：{e}', {'e': e.toString()}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final mv = ref.watch(mvProvider);
    final qualities = mv.source?.availableVideoQualities ?? const <MvQuality>[];
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text(
                tr('下载 MV'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (qualities.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(child: Text(tr('暂无可下载画质'))),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final q in qualities) ...[
                      ModernOptionTile<String>(
                        option: ModernChoiceOption(
                          label: mvQualityTileLabel(q),
                          value: q.key,
                        ),
                        isSelected: false,
                        onTap: _downloading
                            ? () {}
                            : () => _download(context, q),
                      ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DownloadQualitySheet extends ConsumerStatefulWidget {
  const DownloadQualitySheet({
    super.key,
    required this.notifier,
    required this.song,
  });

  final PlayerNotifier notifier;
  final QueueItem song;

  @override
  ConsumerState<DownloadQualitySheet> createState() =>
      _DownloadQualitySheetState();
}

class _DownloadQualitySheetState extends ConsumerState<DownloadQualitySheet>
    with QualitySheetProbeState<DownloadQualitySheet> {
  @override
  PlayerNotifier get sheetNotifier => widget.notifier;

  @override
  Future<List<String>> loadQualityOptions() =>
      widget.notifier.downloadQualityOptions();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playingPath = ref.watch(
      playerProvider.select((s) => s.current?.path),
    );
    final cur = ref.watch(playerProvider.select((s) => s.currentQuality));
    final settings = ref.watch(settingsProvider.select((s) => s.valueOrNull));
    final isPlayingSong =
        widget.song.path.isNotEmpty &&
        widget.song.path == playingPath &&
        cur != null &&
        cur.isNotEmpty;
    final String initial;
    final settingQuality = settings?.downloadQuality;
    if (settingQuality != null && settingQuality.isNotEmpty) {
      initial = settingQuality;
    } else if (isPlayingSong) {
      initial = cur;
    } else {
      initial = '320k';
    }
    final fallbackBehavior =
        settings?.downloadQualityFallbackBehavior ?? 'lower';
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text(
                tr('下载音质'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<String>>(
              future: future,
              builder: (ctx, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  );
                }
                final opts = snap.data ?? const <String>[];
                final fallbackOpts = ref.watch(
                  playerProvider.select((s) => s.availableQualities),
                );
                final probed = opts.isNotEmpty ? opts : fallbackOpts;
                final probing = ref.watch(
                  playerProvider.select((s) => s.qualityMenuProbing),
                );
                final shown = probing || coverSizes.isEmpty || !isPlayingSong
                    ? probed
                    : dropFakeQualities(probed, {cur});
                final sizes = coverSizes;
                final defaultQ = nearestAvailable(
                  initial,
                  shown,
                  fallbackBehavior,
                );
                final options = shown.isNotEmpty ? shown : const <String>[''];
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (shown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            tr('未能探测到可用音质，将以默认音质下载'),
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      for (final q in options) ...[
                        ModernOptionTile<String>(
                          option: ModernChoiceOption(
                            label: shown.isEmpty
                                ? '${qualityLabel(initial)} · ${tr('默认')}'
                                : '${qualityLabel(q)}${qualitySizeSuffix(q, sizes)}',
                            value: shown.isEmpty ? '' : q,
                          ),
                          isSelected: shown.isEmpty ? true : q == defaultQ,
                          onTap: () async {
                            final overlay = Overlay.of(ctx, rootOverlay: true);
                            if (!await ref
                                .read(downloadProvider.notifier)
                                .requireDownloadDir(ctx)) {
                              return;
                            }
                            if (!ctx.mounted) return;
                            Navigator.of(ctx).pop();
                            ref
                                .read(downloadProvider.notifier)
                                .download(
                                  widget.song,
                                  quality: q.isEmpty ? null : q,
                                );
                            showXianYuToastByOverlay(
                              overlay,
                              tr('开始下载：{title}（{quality}），请留意通知查看下载进度', {
                                'title': widget.song.title,
                                'quality': qualityLabel(q.isEmpty ? null : q),
                              }),
                            );
                          },
                        ),
                        const SizedBox(height: 6),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

void seekAudioWithMv(WidgetRef ref, PlayerNotifier notifier, double secs) {
  notifier.seek(secs);
  ref.read(mvProvider.notifier).alignToAudioSeconds(secs);
}

class QueueSheet extends ConsumerStatefulWidget {
  const QueueSheet({super.key, required this.player});

  final PlaybackState player;

  @override
  ConsumerState<QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends ConsumerState<QueueSheet> {
  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerProvider);
    final scheme = Theme.of(context).colorScheme;
    final queue = player.queue;
    final currentIndex = player.queueIndex;

    ref.listen(playerProvider.select((s) => s.queue.isEmpty), (prev, empty) {
      if (prev == false && empty == true && mounted) {
        final nav = Navigator.of(context);
        if (nav.canPop()) nav.pop();
        if (nav.canPop()) nav.pop();
      }
    });

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
          child: Row(
            children: [
              Text(
                tr('播放队列'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                tr('{n} 首', {'n': queue.length}),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              const Spacer(),
              PressableScale(
                pressScale: 0.88,
                swing: true,
                child: IconButton(
                  icon: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: tr('清空播放队列'),
                  onPressed: queue.isEmpty
                      ? null
                      : () async {
                          try {
                            await ref
                                .read(playerProvider.notifier)
                                .clearQueue();
                          } catch (e) {
                            AppLog.warn('ui', '清空播放队列失败: $e');
                          }
                        },
                ),
              ),
            ],
          ),
        ),
        if (queue.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Text(
              tr('队列为空'),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          )
        else
          Flexible(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              itemCount: queue.length,
              proxyDecorator: (child, index, animation) =>
                  Material(type: MaterialType.transparency, child: child),
              onReorderItem: (oldIndex, newIndex) {
                ref
                    .read(playerProvider.notifier)
                    .reorderQueue(oldIndex, newIndex);
              },
              itemBuilder: (context, index) {
                final item = queue[index];
                final isCurrent = index == currentIndex;
                return ReorderableDelayedDragStartListener(
                  key: ValueKey('${item.path}_$index'),
                  index: index,
                  child: PressableScale(
                    child: ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.only(
                        left: 16,
                        top: 0,
                        right: 12,
                        bottom: 0,
                      ),
                      leading: isCurrent
                          ? const Icon(
                              Icons.graphic_eq,
                              size: 18,
                              color: Color(0xFFEC4141),
                            )
                          : Icon(
                              Icons.music_note,
                              size: 18,
                              color: scheme.outline,
                            ),
                      title: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: isCurrent
                              ? const Color(0xFFEC4141)
                              : scheme.onSurface,
                          fontWeight: isCurrent
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      subtitle: Text(
                        item.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SourceTag(
                            path: item.path,
                            isOnline: item.isOnline,
                            source: item.source,
                            onlineSongJson: item.onlineSongJson,
                          ),
                          const SizedBox(width: 4),
                          PressableScale(
                            pressScale: 0.88,
                            swing: true,
                            child: IconButton(
                              icon: Icon(
                                Icons.close,
                                size: 18,
                                color: scheme.outline,
                              ),
                              onPressed: () => ref
                                  .read(playerProvider.notifier)
                                  .removeFromQueue(index),
                            ),
                          ),
                        ],
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        ref.read(playerProvider.notifier).playQueueItem(index);
                      },
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );

    return SafeArea(
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: content,
      ),
    );
  }
}

class SheetSegmentButton extends StatelessWidget {
  const SheetSegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.14)
          : scheme.onSurface.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(10),
      child: PressableScale(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            height: 34,
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
