import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform_caps.dart';

import '../core/settings.dart';
import '../i18n/i18n.dart';
import '../library/song_removal.dart';
import 'press_scale.dart';
import 'sheet_dialog.dart';

/// 曲库移除的三段式选择：从曲库移除 / 移入回收站 / 彻底删除文件。
///
/// 默认动作是**非破坏**的「从曲库移除」；彻底删除只有在设置里显式打开
/// 「允许删除本地文件」后才出现，并且还要过一次确认框（Android 11+ 之后
/// 系统还会再弹一次自己的删除确认）。这样误删本地音乐这种最贵的错误，
/// 需要用户主动选择三次才可能发生。
Future<SongRemovalMode?> chooseSongRemovalMode(
  BuildContext context,
  WidgetRef ref, {
  required int count,
  required bool hasSaf,
  required bool hasRealFile,
}) async {
  // 档位可用性来自共享核心的能力矩阵（Android=platform_channel，
  // iOS 鸿蒙=record_only），再叠加用户设置里的显式开关
  final allowDelete = PlatformCaps.libraryCaps.showsDeleteFileEntry &&
      (ref.read(settingsProvider).valueOrNull?.removeFileOnDelete ?? false);
  final scheme = Theme.of(context).colorScheme;
  final picked = await showSheetDialog<SongRemovalMode>(
    context,
    (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              count <= 1 ? tr('移除这首歌') : tr('移除 {n} 首歌曲', {'n': count}),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              tr('请选择处理方式'),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(Icons.playlist_remove, color: scheme.primary),
              title: Text(tr('从曲库移除')),
              subtitle: Text(tr('文件保留，可在「已隐藏的歌曲」里恢复')),
              onTap: () => Navigator.pop(ctx, SongRemovalMode.hideOnly),
            ),
          ),
          PressableScale(
            child: ListTile(
              leading: Icon(Icons.delete_sweep_outlined, color: scheme.primary),
              title: Text(tr('移入回收站')),
              subtitle: Text(tr('可恢复，30 天后自动清理')),
              onTap: () => Navigator.pop(ctx, SongRemovalMode.moveToTrash),
            ),
          ),
          if (allowDelete)
            PressableScale(
              child: ListTile(
                leading: Icon(Icons.delete_forever, color: scheme.error),
                title: Text(
                  tr('彻底删除文件'),
                  style: TextStyle(color: scheme.error),
                ),
                subtitle: Text(
                  hasSaf
                      ? tr('不可恢复；系统授权目录中的歌曲会请求系统删除')
                      : tr('不可恢复，会先弹系统确认'),
                ),
                onTap: () => Navigator.pop(ctx, SongRemovalMode.deleteFile),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Text(
                tr('需要彻底删除文件时，请先在 设置-音乐库 打开「允许删除本地文件」'),
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
            ),
          if (hasSaf)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                tr('系统授权目录里的歌曲只能从曲库移除，文件请用系统文件管理器删除'),
                style: TextStyle(fontSize: 11, color: scheme.outline),
              ),
            ),
          const SizedBox(height: 8),
          PressableScale(
            child: ListTile(
              title: Center(child: Text(tr('取消'))),
              onTap: () => Navigator.pop(ctx),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (picked == null) return null;
  if (picked != SongRemovalMode.deleteFile) return picked;

  // 彻底删除：二次确认（列清单 + 明确不可恢复）
  if (!context.mounted) return null;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('确认永久删除？')),
      content: Text(
        count <= 1
            ? tr('这首歌的文件会从设备上删除，无法恢复。')
            : tr('这 {n} 首歌的文件会从设备上删除，无法恢复。', {'n': count}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(tr('取消')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(
            tr('永久删除'),
            style: TextStyle(color: Theme.of(ctx).colorScheme.error),
          ),
        ),
      ],
    ),
  );
  return (confirm == true) ? SongRemovalMode.deleteFile : null;
}
