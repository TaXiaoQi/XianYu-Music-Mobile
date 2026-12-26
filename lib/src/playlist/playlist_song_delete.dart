import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/account_api.dart';
import '../core/application_logger.dart';
import '../i18n/i18n.dart';
import '../plugin/plugin_backup_import.dart';
import '../core/playlist_song_sync_state.dart';
import '../core/sync_trigger.dart';
import '../ui/app_toast.dart';
import '../ui/delete_scope_sheet.dart';
import 'playlist_store.dart';

Future<String?> resolvePlaylistSongDeleteScope(
  BuildContext context,
  WidgetRef ref,
  ImportedPlaylist playlist, {
  required int songCount,
}) async {
  final api = ref.read(accountApiProvider);
  final loggedIn = (api.ciyuanxiId ?? '').isNotEmpty;
  final cloudId = playlist.cloudId ?? '';
  if (!loggedIn || cloudId.isEmpty) return null;
  if (!context.mounted) return null;
  final scope = await showDeleteScopeSheet(
    context,
    tr('歌单已同步到云端'),
    songCount > 1 ? tr('请选择删除范围（共 {n} 首）', {'n': songCount}) : tr('请选择删除范围'),
    false,
  );
  AppLog.info(
    'playlist',
    '[del-scope] 弹窗结果=${scope ?? '<dismissed>'} cloudId=$cloudId n=$songCount',
  );
  return scope;
}

Future<void> applyPlaylistSongDeleteScope(
  BuildContext context,
  WidgetRef ref,
  String scope,
  ImportedPlaylist playlist,
  List<ImportedSong> songs, {
  required Future<void> Function() onLocalRemove,
}) async {
  final cloudId = playlist.cloudId ?? '';
  if (cloudId.isEmpty || songs.isEmpty) {
    await onLocalRemove();
    return;
  }
  AppLog.info(
    'playlist',
    '[del-scope] 执行 scope=$scope cloudId=$cloudId songs=${songs.length}',
  );
  try {
    switch (scope) {
      case 'local':
        final payloads = <String, String>{
          for (final s in songs) s.path: jsonEncode(songToSyncPayload(s)),
        };
        await PlaylistSongSyncState.addCloudKeepSongs(cloudId, payloads);
        await onLocalRemove();
      case 'all':
        await PlaylistSongSyncState.addPendingDeletedSongs(
          cloudId,
          songs.map((s) => s.path),
        );
        await onLocalRemove();
      default:
        await PlaylistSongSyncState.addLocalOnlySongs(
          cloudId,
          songs.map((s) => s.path),
        );
        // 本地列表不变、无 UI 反馈：立即标脏触发上传，把墓碑尽快上报云端，
        // 否则要等下一次同步才生效，用户感知为"点了没反应"
        SyncTrigger.markDirty(const {SyncTrigger.playlists});
        if (context.mounted) {
          showXianYuToast(context, tr('本机保留，云端删除已同步'));
        }
    }
    AppLog.info('playlist', '[del-scope] 完成 scope=$scope');
  } catch (e, st) {
    AppLog.warn('playlist', '[del-scope] 失败 scope=$scope: $e\n$st');
    rethrow;
  }
}

Map<String, dynamic> songToSyncPayload(ImportedSong s) => {
  ...s.toJson(),
  'name': s.title,
  'duration': s.duration * 1000,
  'syncType':
      s.path.startsWith('lx://') ||
          s.path.startsWith('plugin://') ||
          s.path.startsWith('http://') ||
          s.path.startsWith('https://')
      ? 'online'
      : 'local',
};
