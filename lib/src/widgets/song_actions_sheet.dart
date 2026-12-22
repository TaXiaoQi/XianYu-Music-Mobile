import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../download/download_provider.dart';
import '../favorites/favorites_provider.dart';
import '../player/player_provider.dart';
import '../core/settings.dart';
import 'add_to_playlist_sheet.dart';
import '../share/share_sheet.dart';
import '../ui/sheet_dialog.dart';
import 'song_info_dialog.dart';
import '../ui/app_toast.dart';
import '../ui/press_scale.dart';
import '../i18n/i18n.dart';

Future<void> showSongActionsSheet(
  BuildContext context, {
  required WidgetRef ref,
  required QueueItem item,
  VoidCallback? onPlay,
  // 传入时菜单追加「移除」项（多选栏同款语义）：由调用方决定该页是否
  // 可移除（如歌单详情页从歌单移除），共享菜单不感知页面上下文
  VoidCallback? onRemove,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final favorites = ref.read(favoritesProvider.notifier);
  final isFav = favorites.isFavorite(item.path);

  await showSheetDialog<void>(
    context,
    (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              item.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              item.artist.isEmpty ? tr('未知歌手') : item.artist,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(
                isFav ? Icons.favorite : Icons.favorite_border,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(isFav ? tr('取消收藏') : tr('收藏')),
              onTap: () {
                Navigator.pop(ctx);
                favorites.toggle(item);
              },
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(
                Icons.playlist_play,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(tr('下一首播放')),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(playerProvider.notifier).playNextShare(item);
                showXianYuToast(ctx, tr('已添加至下一首播放'));
              },
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(
                Icons.playlist_add,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(tr('添加到歌单')),
              onTap: () {
                Navigator.pop(ctx);
                showAddToPlaylistSheet(ctx, ref, [
                  importedSongFromQueueItem(item),
                ]);
              },
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(
                Icons.share_outlined,
                color: scheme.primary,
                size: 22,
              ),
              title: Text(tr('分享')),
              onTap: () {
                Navigator.pop(ctx);
                showSongShareSheet(context, ref: ref, song: item);
              },
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(
                Icons.info_outline,
                color: scheme.onSurfaceVariant,
                size: 22,
              ),
              title: Text(tr('歌曲信息')),
              onTap: () {
                Navigator.pop(ctx);
                showSongInfoDialog(ctx, ref, item);
              },
            ),
          ),
          if (item.isOnline)
            PressableScale(
              child: ListTile(
                leading: Icon(
                  Icons.download_outlined,
                  color: scheme.primary,
                  size: 22,
                ),
                title: Text(tr('下载')),
                onTap: () async {
                  final dn = ref.read(downloadProvider.notifier);
                  if (!await dn.requireDownloadDir(ctx)) {
                    return;
                  }
                  if (!ctx.mounted) return;
                  final behavior =
                      ref
                          .read(settingsProvider)
                          .valueOrNull
                          ?.downloadBehavior ??
                      'default';
                  if (behavior == 'ask') {
                    Navigator.pop(ctx);
                    final quality = await _pickDownloadQuality(context, ref);
                    if (quality == null || !context.mounted) return;
                    ref
                        .read(downloadProvider.notifier)
                        .download(item, quality: quality);
                    showXianYuToast(
                      context,
                      tr('开始下载：{title}，请留意通知查看下载进度', {'title': item.title}),
                    );
                    return;
                  }
                  Navigator.pop(ctx);
                  dn.download(item);
                  showXianYuToast(
                    context,
                    tr('开始下载：{title}，请留意通知查看下载进度', {'title': item.title}),
                  );
                },
              ),
            ),
          // cloud 歌曲的 isOnline 恒为 false，与上方在线下载项条件互斥
          if (!item.isOnline && item.path.startsWith('cloud://'))
            PressableScale(
              child: ListTile(
                leading: Icon(
                  Icons.download_outlined,
                  color: scheme.primary,
                  size: 22,
                ),
                title: Text(tr('下载')),
                onTap: () async {
                  final dn = ref.read(downloadProvider.notifier);
                  if (!await dn.requireDownloadDir(ctx)) {
                    return;
                  }
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  try {
                    await dn.downloadCloud(item);
                    if (context.mounted) {
                      showXianYuToast(
                        context,
                        tr('开始下载：{title}，请留意通知查看下载进度', {'title': item.title}),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      showXianYuToast(context, e.toString());
                    }
                  }
                },
              ),
            ),
          if (onRemove != null)
            PressableScale(
              child: ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: scheme.error,
                  size: 22,
                ),
                title: Text(tr('移除'), style: TextStyle(color: scheme.error)),
                onTap: () {
                  Navigator.pop(ctx);
                  onRemove();
                },
              ),
            ),
          if (onPlay != null)
            PressableScale(
              child: ListTile(
                leading: Icon(
                  Icons.play_arrow,
                  color: scheme.primary,
                  size: 22,
                ),
                title: Text(tr('播放')),
                onTap: () {
                  Navigator.pop(ctx);
                  onPlay();
                },
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

Future<String?> _pickDownloadQuality(BuildContext ctx, WidgetRef ref) async {
  final current =
      ref.read(settingsProvider).valueOrNull?.downloadQuality ?? '320k';
  final options = <(String, String, String)>[
    (tr('低清'), 'mgg', tr('96k · 极速云端试听')),
    ('128k', '128k', '128k'),
    ('192k', '192k', '192k'),
    ('HQ', '320k', tr('高品质 · 320k')),
    ('SQ', 'flac', tr('无损 · FLAC')),
    ('Hi-Res', 'flac24bit', tr('高解析 · FLAC 24bit')),
    (tr('高解析度'), 'hires', tr('Hi-Res 高解析无损')),
    (tr('黑胶'), 'vinyl', tr('黑胶音色 · 无损')),
    (tr('杜比全景声'), 'dolby', tr('Dolby Atmos 沉浸环绕')),
    (tr('DTS音质'), 'dts', tr('DTS 沉浸声场')),
    (tr('臻品音质'), 'atmos', tr('臻品立体空间声场')),
    (tr('臻品全景声'), 'atmos_plus', tr('臻品全空间沉浸声')),
    (tr('臻品全景声 916'), 'atmos_pro', tr('臻品全景声 916 声道')),
    (tr('臻品母带'), 'master', tr('母带级无损臻品')),
  ];
  return showSheetDialog<String>(
    ctx,
    (dialogContext) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.6,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, value, subtitle) in options)
              PressableScale(
                child: ListTile(
                  title: Text(label),
                  subtitle: Text(subtitle),
                  trailing: value == current
                      ? Icon(
                          Icons.check,
                          color: Theme.of(dialogContext).colorScheme.primary,
                        )
                      : null,
                  selected: value == current,
                  onTap: () => Navigator.pop(dialogContext, value),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
