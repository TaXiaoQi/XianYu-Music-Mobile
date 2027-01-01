/// Sync V3 订阅域：record_id = `sub_<md5(url)>`，payload = 含 url 的订阅对象。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../plugin/plugin_subscriptions.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.subscriptions;

Map<String, String> subscriptionsV3Snapshot(Ref ref) => <String, String>{
  for (final s in ref.read(pluginSubscriptionsProvider))
    if (s.url.isNotEmpty)
      syncV3SubscriptionRecordId(s.url): syncV3PayloadHash(s.toJson()),
};

Future<void> stageSubscriptionsV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  final synced = await support.readSnapshot(_domain);
  final current = subscriptionsV3Snapshot(ref);
  for (final s in ref.read(pluginSubscriptionsProvider)) {
    if (s.url.isEmpty) continue;
    final id = syncV3SubscriptionRecordId(s.url);
    final hash = current[id]!;
    if (!overwrite && synced[id] == hash) continue;
    final baseRev = engine.state.revOf(_domain, id);
    engine.stageMutation(
      mutationId: syncV3MutationId('sb', id, baseRev, hash),
      domain: _domain,
      recordId: id,
      op: 'upsert',
      payload: s.toJson(),
      baseRev: baseRev,
    );
  }
  for (final oldId in synced.keys) {
    if (current.containsKey(oldId)) continue;
    final baseRev = engine.state.revOf(_domain, oldId);
    engine.stageMutation(
      mutationId: syncV3MutationId('sb', oldId, baseRev, 'del'),
      domain: _domain,
      recordId: oldId,
      op: 'delete',
      baseRev: baseRev,
    );
  }
}

Future<void> applySubscriptionsV3Records(
  Ref ref,
  List<SyncV3Record> records,
) async {
  final items = records.where((r) => r.domain == _domain).toList()
    ..sort((a, b) => a.seq.compareTo(b.seq));
  if (items.isEmpty) return;
  final notifier = ref.read(pluginSubscriptionsProvider.notifier);
  for (final rec in items) {
    try {
      if (rec.deleted) {
        String? url;
        final p = rec.payload is Map ? jsonMap(rec.payload) : null;
        final pu = jsonNullableString(p?['url'])?.trim();
        if (pu != null && pu.isNotEmpty) url = pu;
        for (final s in ref.read(pluginSubscriptionsProvider)) {
          if (syncV3SubscriptionRecordId(s.url) == rec.recordId) url = s.url;
        }
        if (url != null && url.isNotEmpty) await notifier.removeByUrls([url]);
        continue;
      }
      final p = rec.payload is Map ? jsonMap(rec.payload) : null;
      if (p == null) continue;
      final url = (jsonNullableString(p['url']) ?? '').trim();
      if (url.isEmpty) {
        AppLog.warn('sync', '订阅 v3 载荷缺少 url: ${rec.recordId}');
        continue;
      }
      final existing = ref
          .read(pluginSubscriptionsProvider)
          .where((s) => s.url == url)
          .toList();
      if (existing.isNotEmpty) {
        final oldHash = syncV3PayloadHash(existing.first.toJson());
        if (oldHash == syncV3PayloadHash(p)) continue;
        await notifier.removeByUrls([url]);
      }
      await notifier.mergeFromCloud([Map<String, dynamic>.from(p)]);
    } catch (e) {
      AppLog.warn('sync', '应用订阅 v3 记录失败(${rec.recordId}): $e');
    }
  }
}

/// 覆盖下载（云端为准）后清理本地：移除云端全量 active 集合里不存在的订阅。
Future<void> pruneSubscriptionsV3NotIn(
  Ref ref,
  Set<String> cloudActiveIds,
) async {
  final local = ref.read(pluginSubscriptionsProvider);
  final victims = <String>[
    for (final s in local)
      if (s.url.isNotEmpty &&
          !cloudActiveIds.contains(syncV3SubscriptionRecordId(s.url)))
        s.url,
  ];
  if (victims.isEmpty) return;
  await ref.read(pluginSubscriptionsProvider.notifier).removeByUrls(victims);
  AppLog.info('sync', 'v3 覆盖下载已清理本地多余订阅 ${victims.length} 项');
}
