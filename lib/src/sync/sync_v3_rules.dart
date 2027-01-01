/// Sync V3 跨端纯函数规则：record_id、mutation_id、载荷哈希与冲突判定。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:xianyu_client_shared/sync_v3.dart';

String syncV3Md5Hex(String text) => md5.convert(utf8.encode(text)).toString();

bool syncV3IsOnlinePath(String path) =>
    path.startsWith('lx://') ||
    path.startsWith('plugin://') ||
    path.startsWith('http://') ||
    path.startsWith('https://') ||
    path.startsWith('remote://');

String syncV3PayloadHash(Object? payload) => syncV3Md5Hex(jsonEncode(payload));

String syncV3SubscriptionRecordId(String url) => 'sub_${syncV3Md5Hex(url)}';

String syncV3HistoryRecordId(Map<String, Object?> item) {
  final id = 'hist:${syncV3Md5Hex(jsonEncode(item))}';
  return id.length <= 64 ? id : id.substring(0, 64);
}

String syncV3PlaylistSongRecordId(String playlistCloudId, String songHash) {
  final id = 'ps:$playlistCloudId:$songHash';
  return id.length <= 191 ? id : id.substring(0, 191);
}

String syncV3PlaylistRecordId(String? cloudId, String localId) {
  final cloud = cloudId?.trim() ?? '';
  final raw = cloud.isNotEmpty ? cloud : localId.trim();
  return raw.length <= 191 ? raw : raw.substring(0, 191);
}

/// 播放列表所属歌曲分组的稳定 key（无 cloudId 的本地歌单用本地 id）。
String syncV3PlaylistGroupId(String? cloudId, String localId) {
  final cloud = cloudId?.trim() ?? '';
  return cloud.isNotEmpty ? cloud : localId.trim();
}

String syncV3MutationId(
  String prefix,
  String recordId,
  int baseRev,
  String tag,
) {
  final hash = syncV3Md5Hex('$recordId|$baseRev|$tag');
  return '${prefix}_$hash';
}

/// 冲突时本端是否重推：本端最近一次修改晚于最近一次成功对齐的远端记录时刻。
/// 远端未提供业务 HLC 字段（payload 严格为分节原值），因此用本地落账的
/// last_remote_ms 与 HLC 本端时刻比较；返回 false 时采用服务端 current。
bool syncV3ShouldRebaseLocal({
  required int localMs,
  required int lastRemoteMs,
}) => localMs > lastRemoteMs;

/// 纯 HLC 比较入口（ms + deviceId 字典序），供单测锁定口径。
bool syncV3HlcLocalWins(
  int localMs,
  String localDevice,
  int remoteMs,
  String remoteDevice,
) => SyncV3Hlc.localWins(
  SyncV3Hlc(localMs, localDevice),
  SyncV3Hlc(remoteMs, remoteDevice),
);

Map<String, String> stringMapFromJson(Object? raw) {
  final out = <String, String>{};
  if (raw is! Map) return out;
  raw.forEach((k, v) {
    if (k is String && v is String) out[k] = v;
  });
  return out;
}

Map<String, int> intMapFromJson(Object? raw) {
  final out = <String, int>{};
  if (raw is! Map) return out;
  raw.forEach((k, v) {
    if (k is String && v is num) out[k] = v.toInt();
  });
  return out;
}

Object? tryDecodeJson(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  return jsonDecode(raw);
}

/// 从一次全量 V3 拉取记录中还原各域当前 active 的 record_id 集合：
/// 同一 record_id 取 seq 最大的一条，墓碑记录视为不存在。
Map<String, Set<String>> syncV3ActiveIdsByDomain(
  Iterable<SyncV3Record> records,
) {
  final latest = <String, Map<String, SyncV3Record>>{};
  for (final rec in records) {
    final byId = latest.putIfAbsent(rec.domain, () => <String, SyncV3Record>{});
    final old = byId[rec.recordId];
    if (old == null || rec.seq >= old.seq) byId[rec.recordId] = rec;
  }
  return <String, Set<String>>{
    for (final entry in latest.entries)
      entry.key: <String>{
        for (final rec in entry.value.values)
          if (!rec.deleted) rec.recordId,
      },
  };
}

/// 覆盖下载时本地需要清理的 record_id：本地有、云端全量 active 集合里没有。
/// [onlyIds] 非空时只允许清理其中的 id（如歌单仅清理同步基线跟踪项，
/// 保护外部只读导入的歌单）。
Set<String> syncV3IdsToDeleteOnDownload({
  required Iterable<String> localIds,
  required Set<String> cloudActiveIds,
  Set<String>? onlyIds,
}) => <String>{
  for (final id in localIds)
    if (!cloudActiveIds.contains(id) &&
        (onlyIds == null || onlyIds.contains(id)))
      id,
};
