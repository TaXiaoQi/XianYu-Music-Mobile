import 'dart:convert';

import '../core/json_safe.dart';
import '../core/queue_item.dart';
import '../plugin/plugin_backup_import.dart';

/// 在线/本地队列条目 → 歌单导入模型（纯转换，供歌单域/页面/组件共用）。
ImportedSong importedSongFromQueueItem(QueueItem item) {
  Map<String, dynamic>? musicInfo;
  String? pluginId;
  String? source;
  String? format;
  final infoJson = item.onlineSongJson;
  if (infoJson != null && infoJson.isNotEmpty) {
    try {
      final j = (jsonMap(jsonDecode(infoJson)) ?? const <String, dynamic>{});
      musicInfo = j['musicInfo'] is Map
          ? (jsonMap(j['musicInfo']) ?? const <String, dynamic>{})
          : null;
      pluginId = jsonNullableString(j['pluginId']);
      source = jsonNullableString(j['source']);
      format = jsonNullableString(j['format']);
    } catch (_) {
      // 解析失败按默认值处理
    }
  }
  // 网盘条目：path 是 cloud:// 播放标识，不能当本地文件存（isLocal 会让
  // 播放走本地管线失败）；localPath 置空，歌单重建时按 cloud:// 分支还原
  final isCloudPath = item.path.startsWith('cloud://');
  final isLocal = !isCloudPath && (infoJson == null || infoJson.isEmpty);
  return ImportedSong(
    title: item.title,
    artist: item.artist,
    album: item.album,
    duration: (item.durationMs ~/ 1000),
    coverUrl: item.coverUrl,
    coverThumbPath: item.coverPath,
    localPath: isLocal ? item.path : null,
    pluginId: pluginId,
    source: source,
    format: format,
    musicInfo: musicInfo,
    path: item.path,
  );
}
