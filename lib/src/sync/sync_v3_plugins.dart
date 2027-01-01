/// Sync V3 插件域：record_id = plugin.id，payload 为原插件 JSON（含加密用户变量）。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../core/plugin_sync_state.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_sync_crypto.dart';
import '../plugin/plugin_user_vars.dart';
import '../rust/api.dart' as rust;
import 'sync_provider.dart';
import 'sync_v3_rules.dart';
import 'sync_v3_support.dart';

const _domain = SyncV3Domain.plugins;
final RegExp _httpRe = RegExp(r'^https?://', caseSensitive: false);

bool _isLinkOnly(String sourceUrl, String filePath) =>
    _httpRe.hasMatch(sourceUrl) || _httpRe.hasMatch(filePath);

Future<Map<String, Object?>?> _pluginPayload(
  Ref ref,
  String dir,
  String uid,
  PluginSource p,
) async {
  try {
    final scriptPath = p.filePath.isNotEmpty
        ? p.filePath
        : '$dir/plugins/${p.id}.js';
    final linkOnly = _isLinkOnly(p.sourceUrl, scriptPath);
    var script = '';
    if (!linkOnly) {
      script = await rust.readPluginFile(path: scriptPath);
      if (script.trim().isEmpty) return null;
    }
    final userVars = await ref
        .read(pluginUserVarValuesProvider.notifier)
        .valuesOf(p.id);
    final map = <String, Object?>{
      'id': p.id,
      'name': p.name,
      'version': p.version,
      'author': p.author,
      'description': p.description,
      'enabled': p.enabled,
      'enabledUpdatedAt': p.enabledUpdatedAt,
      'sources': p.sources,
      'filePath': scriptPath,
      'sourceUrl': p.sourceUrl,
      'script': linkOnly ? '' : SyncNotifier.encodeRevBase64(script),
      'scriptEncoded': !linkOnly,
    };
    if (uid.isNotEmpty && userVars.isNotEmpty) {
      final block = PluginUserVarCrypto.encrypt(uid, userVars);
      if (block != null) map['userVariablesEncrypted'] = block;
    }
    return map;
  } catch (e) {
    AppLog.warn('sync', '读取插件 v3 载荷失败(${p.id}): $e');
    return null;
  }
}

Future<List<Map<String, Object?>>> _localPluginPayloads(Ref ref) async {
  final sources = ref.read(pluginManagerProvider).sources;
  final dir = await ref.read(appDataDirProvider.future);
  final uid = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
  final out = <Map<String, Object?>>[];
  for (final p in sources) {
    if (p.isBuiltin) continue;
    final payload = await _pluginPayload(ref, dir, uid, p);
    if (payload != null) out.add(payload);
  }
  return out;
}

Future<Map<String, String>> pluginsV3Snapshot(Ref ref) async {
  final list = await _localPluginPayloads(ref);
  final out = <String, String>{};
  for (final m in list) {
    final id = jsonNullableString(m['id']);
    if (id != null && id.isNotEmpty) out[id] = syncV3PayloadHash(m);
  }
  return out;
}

Future<void> stagePluginsV3(
  Ref ref,
  SyncV3Engine engine,
  SyncV3Support support, {
  bool overwrite = false,
}) async {
  if (ref.read(pluginManagerProvider).sources.isEmpty) {
    await ref.read(pluginManagerProvider.notifier).refresh();
  }
  final synced = await support.readSnapshot(_domain);
  final uploadSkip = overwrite
      ? const <String>{}
      : await PluginSyncState.uploadSkipIds();
  final payloads = await _localPluginPayloads(ref);
  final byId = <String, Map<String, Object?>>{};
  for (final m in payloads) {
    final id = jsonNullableString(m['id']);
    if (id != null && id.isNotEmpty) byId[id] = m;
  }
  for (final entry in byId.entries) {
    if (uploadSkip.contains(entry.key)) continue;
    final hash = syncV3PayloadHash(entry.value);
    if (!overwrite && synced[entry.key] == hash) continue;
    final baseRev = engine.state.revOf(_domain, entry.key);
    engine.stageMutation(
      mutationId: syncV3MutationId('pg', entry.key, baseRev, hash),
      domain: _domain,
      recordId: entry.key,
      op: 'upsert',
      payload: entry.value,
      baseRev: baseRev,
    );
  }
  for (final oldId in synced.keys) {
    if (byId.containsKey(oldId) || uploadSkip.contains(oldId)) continue;
    final baseRev = engine.state.revOf(_domain, oldId);
    engine.stageMutation(
      mutationId: syncV3MutationId('pg', oldId, baseRev, 'del'),
      domain: _domain,
      recordId: oldId,
      op: 'delete',
      baseRev: baseRev,
    );
  }
}

Future<void> applyPluginsV3Records(
  Ref ref,
  List<SyncV3Record> records,
  String userId,
) async {
  final items = records.where((r) => r.domain == _domain).toList()
    ..sort((a, b) => a.seq.compareTo(b.seq));
  if (items.isEmpty) return;
  final manager = ref.read(pluginManagerProvider.notifier);
  if (ref.read(pluginManagerProvider).sources.isEmpty) await manager.refresh();
  for (final rec in items) {
    try {
      if (rec.deleted) {
        final exists = ref
            .read(pluginManagerProvider)
            .sources
            .any((p) => p.id == rec.recordId && !p.isBuiltin);
        if (exists) {
          await manager.remove(rec.recordId);
          await PluginSyncState.removeSyncedIds([rec.recordId]);
        }
        continue;
      }
      final payload = rec.payload is Map ? jsonMap(rec.payload) : null;
      if (payload == null) continue;
      var script = jsonString(payload['script']);
      if (payload['scriptEncoded'] == true && script.isNotEmpty) {
        script = SyncNotifier.decodeRevBase64(script);
      }
      if (script.trim().isEmpty) {
        final url = (jsonNullableString(payload['sourceUrl']) ?? '').trim();
        if (_httpRe.hasMatch(url)) {
          script = await fetchPluginScriptWithRetry(url) ?? '';
        }
      }
      if (script.trim().isEmpty) {
        AppLog.warn('sync', '插件 v3 脚本不可用，跳过恢复: ${rec.recordId}');
        continue;
      }
      final name = (jsonNullableString(payload['name']) ?? '').trim();
      final source = await manager.installFromScript(
        script,
        nameOverride: name.isEmpty ? null : name,
        versionOverride: (jsonNullableString(payload['version']) ?? '').trim(),
        sourceUrl: (jsonNullableString(payload['sourceUrl']) ?? '').trim(),
      );
      final cloudEnabled = jsonBool(payload['enabled'], true);
      final enabledTs = jsonInt(payload['enabledUpdatedAt']);
      if (enabledTs >= source.enabledUpdatedAt &&
          cloudEnabled != source.enabled) {
        await manager.toggleEnabled(source.id);
      }
      final enc = payload['userVariablesEncrypted'];
      if (enc is Map && userId.isNotEmpty) {
        final values = PluginUserVarCrypto.decrypt(
          userId,
          jsonMap(enc) ?? const <String, dynamic>{},
        );
        if (values != null && values.isNotEmpty) {
          await ref
              .read(pluginUserVarValuesProvider.notifier)
              .save(source.id, values);
          await manager.syncBilibiliCookiesFromVars(source.id, values);
        }
      }
      await PluginSyncState.addSyncedIds([source.id]);
    } catch (e) {
      AppLog.warn('sync', '应用插件 v3 记录失败(${rec.recordId}): $e');
    }
  }
}

/// 覆盖下载（云端为准）后清理本地：移除云端全量 active 集合里不存在的非内置插件。
Future<void> prunePluginsV3NotIn(Ref ref, Set<String> cloudActiveIds) async {
  final manager = ref.read(pluginManagerProvider.notifier);
  final sources = List<PluginSource>.of(
    ref.read(pluginManagerProvider).sources,
  );
  final removed = <String>[];
  for (final p in sources) {
    if (p.isBuiltin || cloudActiveIds.contains(p.id)) continue;
    try {
      await manager.remove(p.id);
      removed.add(p.id);
    } catch (e) {
      AppLog.warn('sync', '覆盖下载移除本地插件 ${p.name} 失败: $e');
    }
  }
  if (removed.isNotEmpty) await PluginSyncState.removeSyncedIds(removed);
}
