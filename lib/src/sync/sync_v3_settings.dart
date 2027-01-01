/// Sync V3 设置域：record_id = 分节键，payload = 分节原值（不包 value/ts）。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../core/settings_sync_extras.dart';
import '../core/settings_sync_maps.dart';
import '../core/settings_sync_sections.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.settings;

Future<Map<String, Object?>> _localSections(Ref ref) async {
  final app = await ref.read(settingsProvider.future);
  return <String, Object?>{
    ...commonSettingsToSyncMap(app),
    ...settingsToSyncMap(app),
  };
}

Future<Map<String, String>> settingsV3Snapshot(Ref ref) async {
  final map = await _localSections(ref);
  return <String, String>{
    for (final e in map.entries) e.key: syncV3PayloadHash(e.value),
  };
}

Future<void> stageSettingsV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  final synced = await support.readSnapshot(_domain);
  final map = await _localSections(ref);
  for (final entry in map.entries) {
    final id = entry.key;
    final hash = syncV3PayloadHash(entry.value);
    if (!overwrite && synced[id] == hash) continue;
    final baseRev = engine.state.revOf(_domain, id);
    engine.stageMutation(
      mutationId: syncV3MutationId('st', id, baseRev, hash),
      domain: _domain,
      recordId: id,
      op: 'upsert',
      payload: entry.value,
      baseRev: baseRev,
    );
  }
}

/// 纯函数：计算冲突时各分节应 rebase 重推还是采纳服务端值。
/// [localTs] 为本地分节最后修改/采纳时间；[lastRemoteMs] 为上次对齐服务端时间。
Map<String, bool> settingsConflictDecisions(
  Iterable<String> conflictKeys, {
  required Map<String, int> localTs,
  required Map<String, int> lastRemoteMs,
}) => <String, bool>{
  for (final key in conflictKeys)
    key: syncV3ShouldRebaseLocal(
      localMs: localTs[key] ?? 0,
      lastRemoteMs: lastRemoteMs[key] ?? 0,
    ),
};

Future<void> applySettingsV3Records(
  Ref ref,
  List<SyncV3Record> records, {
  Map<String, int>? knownLocalTs,
}) async {
  final items = records
      .where((r) => r.domain == _domain && !r.deleted)
      .toList();
  if (items.isEmpty) return;
  final loaded = await ref.read(settingsProvider.future);
  AppSettings current = ref.read(settingsProvider).valueOrNull ?? loaded;
  final commonPatch = <String, Object?>{};
  final platformPatch = <String, Object?>{};
  final adoptedTs = <String, int>{};
  final now = DateTime.now().millisecondsSinceEpoch;
  for (final rec in items) {
    final value = rec.payload;
    if (value == null) continue;
    final localMap = <String, Object?>{
      ...commonSettingsToSyncMap(current),
      ...settingsToSyncMap(current),
    };
    if (!localMap.containsKey(rec.recordId)) continue;
    if (syncV3PayloadHash(localMap[rec.recordId]) == syncV3PayloadHash(value)) {
      adoptedTs[rec.recordId] = now;
      continue;
    }
    if (isCommonSettingKey(rec.recordId)) {
      commonPatch[rec.recordId] = value;
    } else {
      // 平台层 audio/mobileExtras 或扁平分节键
      platformPatch[rec.recordId] = value;
      if (rec.recordId == 'audio' && value is Map) {
        final audio = jsonMap(value) ?? const <String, dynamic>{};
        audio.forEach((k, v) => platformPatch[k] = v);
      }
      if (rec.recordId == 'mobileExtras' && value is Map) {
        platformPatch['mobileExtras'] = value;
      }
    }
    adoptedTs[rec.recordId] = now;
  }
  if (commonPatch.isEmpty && platformPatch.isEmpty) return;
  try {
    if (commonPatch.isNotEmpty) {
      current = applyCommonSettings(current, commonPatch);
    }
    if (platformPatch.isNotEmpty) {
      current = applySyncedSettings(current, platformPatch);
      current = current.copyWith(
        crossfadeEnabled:
            jsonNullableBool(platformPatch['crossfadeEnabled']) ??
            current.crossfadeEnabled,
        crossfadeSeconds:
            jsonNullableInt(platformPatch['crossfadeSeconds']) ??
            current.crossfadeSeconds,
        skipSilenceEnabled:
            jsonNullableBool(platformPatch['skipSilenceEnabled']) ??
            current.skipSilenceEnabled,
        skipSilenceThresholdDb:
            jsonNullableDouble(platformPatch['skipSilenceThresholdDb']) ??
            current.skipSilenceThresholdDb,
        skipSilenceKeepMs:
            jsonNullableInt(platformPatch['skipSilenceKeepMs']) ??
            current.skipSilenceKeepMs,
      );
    }
    await ref.read(settingsProvider.notifier).saveAll(current);
    await writeSettingsSectionTs(adoptedTs);
    await writeCommonSectionTs(adoptedTs);
  } catch (e) {
    AppLog.warn('sync', '写回 v3 设置失败: $e');
  }
}
