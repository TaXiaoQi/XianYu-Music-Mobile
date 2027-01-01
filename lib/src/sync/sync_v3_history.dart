/// Sync V3 播放历史域：record_id = hist:md5(jsonEncode(item))，仅增量补缺。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../recent/recent_provider.dart';
import '../rust/api.dart' as rust;
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.history;

Map<String, Object?> historyV3Item(String songPath, int playedAt) =>
    <String, Object?>{'songPath': songPath, 'playedAt': playedAt};

Future<Map<String, String>> _localHistorySnapshot(String dbPath) async {
  final raw = await rust.statsGetRecentHistory(
    dbPath: dbPath,
    limit: BigInt.from(500),
  );
  final out = <String, String>{};
  for (final e in jsonMapList(jsonDecode(raw))) {
    final path = jsonString(e['songPath']);
    if (path.isEmpty) continue;
    final item = historyV3Item(path, jsonInt(e['playedAt']));
    out[syncV3HistoryRecordId(item)] = jsonEncode(item);
  }
  return out;
}

Future<Map<String, String>> historyV3LocalSnapshot(Ref ref) async {
  final dbPath = await ref.read(dbPathProvider.future);
  final map = await _localHistorySnapshot(dbPath);
  return map.map((k, v) => MapEntry(k, syncV3PayloadHash(jsonDecode(v))));
}

Future<void> stageHistoryV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  try {
    final dbPath = await ref.read(dbPathProvider.future);
    final local = await _localHistorySnapshot(dbPath);
    final synced = await support.readSnapshot(_domain);
    for (final entry in local.entries) {
      if (!overwrite && synced.containsKey(entry.key)) continue;
      final item = jsonMap(tryDecodeJson(entry.value));
      if (item == null) continue;
      final baseRev = engine.state.revOf(_domain, entry.key);
      engine.stageMutation(
        mutationId: syncV3MutationId('hs', entry.key, baseRev, entry.key),
        domain: _domain,
        recordId: entry.key,
        op: 'upsert',
        payload: item,
        baseRev: baseRev,
      );
    }
  } catch (e) {
    AppLog.warn('sync', '收集 v3 播放历史失败: $e');
  }
}

Future<void> applyHistoryV3Records(Ref ref, List<SyncV3Record> records) async {
  final items = records
      .where((r) => r.domain == _domain && !r.deleted)
      .toList();
  if (items.isEmpty) return;
  try {
    final dbPath = await ref.read(dbPathProvider.future);
    final existingJson = await rust.statsGetRecentHistory(
      dbPath: dbPath,
      limit: BigInt.from(5000),
    );
    final existing = <String, int>{};
    final exactIds = <String>{};
    for (final e in jsonMapList(jsonDecode(existingJson))) {
      final p = jsonString(e['songPath']);
      if (p.isEmpty) continue;
      final t = jsonInt(e['playedAt']);
      existing[p] = t;
      exactIds.add(syncV3HistoryRecordId(historyV3Item(p, t)));
    }
    final sorted = List<SyncV3Record>.of(items)
      ..sort((a, b) {
        final ma = a.payload is Map
            ? jsonInt(jsonMap(a.payload)?['playedAt'])
            : 0;
        final mb = b.payload is Map
            ? jsonInt(jsonMap(b.payload)?['playedAt'])
            : 0;
        return ma.compareTo(mb);
      });
    var added = 0;
    for (final rec in sorted) {
      final map = rec.payload is Map ? jsonMap(rec.payload) : null;
      if (map == null) continue;
      final path = (jsonNullableString(map['songPath']) ?? '').trim();
      final playedAt = jsonInt(map['playedAt']);
      if (path.isEmpty || playedAt <= 0) continue;
      if (exactIds.contains(rec.recordId)) continue;
      if ((existing[path] ?? 0) >= playedAt) continue;
      await rust.statsAddToHistory(dbPath: dbPath, songPath: path);
      existing[path] = playedAt;
      added++;
    }
    if (added > 0) await ref.read(recentProvider.notifier).refresh();
  } catch (e) {
    AppLog.warn('sync', '应用 v3 播放历史失败: $e');
  }
}
