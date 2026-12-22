import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/account_api.dart';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_subscriptions.dart';
import '../plugin/plugin_sync_crypto.dart';
import '../plugin/plugin_user_vars.dart';
import '../core/plugin_sync_state.dart';
import '../rust/api.dart' as rust;
import '../i18n/i18n.dart';
import 'sync_provider.dart';

/// http(s) URL 前缀判定（大小写不敏感，对齐桌面端正则）
final RegExp _httpPrefixRe = RegExp(r'^https?://', caseSensitive: false);

/// 链接型插件判定：导入来源为 http(s) URL（sourceUrl 优先，兼容未转正的
/// URL filePath）。这类插件云同步只传链接元数据不传脚本本体，云端恢复时
/// 从源链接现拉脚本（对齐桌面端 pluginHasHttpSource）
bool _pluginHasHttpSource(String sourceUrl, String filePath) =>
    _httpPrefixRe.hasMatch(sourceUrl) || _httpPrefixRe.hasMatch(filePath);

/// 插件内容指纹：脚本全文 + 用户变量（键排序）联合哈希，用于增量同步跳过
/// 判定（算法对齐桌面端 contentHash）
String _pluginContentHash(String script, Map<String, String> userVars) {
  final keys = userVars.keys.toList()..sort();
  final payload =
      '$script\u0000${[for (final k in keys) '$k=${userVars[k]}'].join('\u0001')}';
  return sha256.convert(utf8.encode(payload)).toString();
}

// 仅供测试：Core sync_fingerprint 单点 fixture（sync_fingerprint.json）锁定入口
String pluginContentHashForTest(String script, Map<String, String> userVars) =>
    _pluginContentHash(script, userVars);

bool pluginHasHttpSourceForTest(String sourceUrl, String filePath) =>
    _pluginHasHttpSource(sourceUrl, filePath);

/// 插件同步服务：由 [SyncNotifier] 装配，状态经 [SyncDomainLens] 读写。
class PluginsSyncService {
  PluginsSyncService(this.stateRef, this.lens);

  final Ref stateRef;
  final SyncDomainLens lens;

  AccountApi get api => stateRef.read(accountApiProvider);

  Future<String> _dataDir() => stateRef.read(appDataDirProvider.future);

  Future<void> upload({bool overwrite = false, SyncManualCtx? manual}) async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    try {
      var sources = stateRef.read(pluginManagerProvider).sources;
      if (sources.isEmpty) {
        await stateRef.read(pluginManagerProvider.notifier).refresh();
        sources = stateRef.read(pluginManagerProvider).sources;
      }
      // 覆盖上传：忽略「仅保留本地」墓碑，全部用户插件参与上传
      final uploadSkip = await PluginSyncState.uploadSkipIds();
      final targets = overwrite
          ? sources.where((p) => !p.isBuiltin).toList()
          : sources.where((p) => !uploadSkip.contains(p.id)).toList();
      final subs = stateRef
          .read(pluginSubscriptionsProvider)
          .map((s) => s.toJson())
          .toList();
      if (overwrite) {
        // 批量覆盖上传：先读全部脚本与用户变量，全部可读 → 一次
        // plugin_sync_upload_batch 把云端替换为本地全集（多余项删除广播
        // 由服务端处理）；任一脚本读不出来或批量请求失败 → 回退旧两步流程
        final dir = await _dataDir();
        final ciyuanxiId = api.ciyuanxiId;
        final items = <Map<String, dynamic>>[];
        final batchHashes = <String, String>{};
        var readFailed = false;
        final batchErrors = <String>[];
        for (final p in targets) {
          try {
            // 链接型插件只同步链接元数据；仅本地文件导入的插件同步脚本本体
            final isLinkOnly = _pluginHasHttpSource(p.sourceUrl, p.filePath);
            var script = '';
            if (!isLinkOnly) {
              script = await rust.readPluginFile(
                path: '$dir/plugins/${p.id}.js',
              );
              if (script.trim().isEmpty) {
                batchErrors.add(tr('插件 "{name}" 脚本读取失败，已跳过', {'name': p.name}));
                readFailed = true;
                continue;
              }
            }
            final userVars = await stateRef
                .read(pluginUserVarValuesProvider.notifier)
                .valuesOf(p.id);
            if (!isLinkOnly) {
              batchHashes[p.id] = _pluginContentHash(script, userVars);
            }
            final plugin = <String, dynamic>{
              'id': p.id,
              'name': p.name,
              'version': p.version,
              'author': p.author,
              'description': p.description,
              'enabled': p.enabled,
              'enabledUpdatedAt': p.enabledUpdatedAt,
              'sources': p.sources,
              'filePath': '$dir/plugins/${p.id}.js',
              'sourceUrl': p.sourceUrl,
              'script': isLinkOnly ? '' : SyncNotifier.encodeRevBase64(script),
              'scriptEncoded': !isLinkOnly,
            };
            if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
              if (userVars.isNotEmpty) {
                final block = PluginUserVarCrypto.encrypt(ciyuanxiId, userVars);
                if (block != null) plugin['userVariablesEncrypted'] = block;
              }
            }
            items.add(plugin);
          } catch (e) {
            AppLog.warn('sync', '批量上传预读插件 ${p.name} 失败: $e');
            batchErrors.add(tr('插件 "{name}" 脚本读取失败，已跳过', {'name': p.name}));
            readFailed = true;
          }
        }
        if (targets.isNotEmpty && items.isEmpty) {
          // 全部脚本读不出来：中止覆盖（避免把云端清成空集）
          lens.item = lens.item.copyWith(
            syncing: false,
            lastSummary: tr('覆盖上传已中止'),
            lastTime: DateTime.now(),
            errors: batchErrors,
          );
          return;
        }
        if (!readFailed && manual?.cancelled != true) {
          try {
            await api.uploadPluginsBatch(items, subscriptions: subs);
            await PluginSyncState.setSyncedIds(
              items.map((p) => jsonString(p['id'])).toList(),
            );
            await PluginSyncState.recordUploadedScriptHashes(batchHashes);
            lens.item = lens.item.copyWith(
              syncing: false,
              lastSummary: items.isNotEmpty
                  ? tr('已上传 {n} 个插件{subs}', {
                      'n': items.length,
                      'subs': subs.isNotEmpty
                          ? tr('、{n} 个订阅', {'n': subs.length})
                          : '',
                    })
                  : (subs.isNotEmpty
                        ? tr('已上传 {n} 个订阅链接', {'n': subs.length})
                        : tr('本地暂无可上传的插件')),
              lastTime: DateTime.now(),
            );
            return;
          } catch (e) {
            AppLog.warn('sync', '插件批量上传失败，回退逐个上传: $e');
            batchErrors.add(tr('批量上传失败，已回退逐个上传'));
          }
        }
        // 回退旧两步流程：以本地为准清理云端多余插件/订阅；清理失败则中止，
        // 否则继续上传会得到既非本地也非云端的混合状态
        if (!await _cleanCloudExtraForOverwrite(
          targets.map((p) => p.id).toSet(),
          subs,
          batchErrors,
        )) {
          lens.item = lens.item.copyWith(
            syncing: false,
            lastSummary: tr('覆盖上传已中止'),
            lastTime: DateTime.now(),
            errors: batchErrors,
          );
          return;
        }
      }
      if (targets.isEmpty) {
        if (subs.isNotEmpty) {
          try {
            await api.uploadPlugin({}, isFirst: true, subscriptions: subs);
            lens.item = lens.item.copyWith(
              syncing: false,
              lastSummary: tr('已上传 {n} 个订阅链接', {'n': subs.length}),
              lastTime: DateTime.now(),
            );
          } catch (e) {
            fail(e is AuthException ? e.message : tr('订阅上传失败: {e}', {'e': e}));
          }
        } else {
          lens.item = lens.item.copyWith(
            syncing: false,
            lastSummary: tr('本地暂无可上传的插件'),
            lastTime: DateTime.now(),
          );
        }
        await PluginSyncState.setSyncedIds(const <String>[]);
        return;
      }
      final dir = await _dataDir();
      final errors = <String>[];
      var uploaded = 0;
      final uploadedIds = <String>[];
      final ciyuanxiId = api.ciyuanxiId;
      final uploadedHashes = await PluginSyncState.uploadedScriptHashes();
      final newHashes = <String, String>{};
      for (var i = 0; i < targets.length; i++) {
        // 软取消：下一项边界停止，已完成项保留（对齐桌面端）
        if (manual?.cancelled == true) break;
        final p = targets[i];
        manual?.onStep?.call(i + 1, targets.length, p.name);
        final scriptPath = '$dir/plugins/${p.id}.js';
        try {
          // 链接型插件只同步链接元数据；仅本地文件导入的插件同步脚本本体
          final isLinkOnly = _pluginHasHttpSource(p.sourceUrl, p.filePath);
          var script = '';
          if (!isLinkOnly) {
            script = await rust.readPluginFile(path: scriptPath);
            if (script.trim().isEmpty) {
              errors.add(tr('插件 "{name}" 脚本读取失败，已跳过', {'name': p.name}));
              continue;
            }
          }
          final userVars = await stateRef
              .read(pluginUserVarValuesProvider.notifier)
              .valuesOf(p.id);
          String? hash;
          if (!isLinkOnly) {
            // 增量跳过：脚本与用户变量均未变化（与上次成功上传一致）则不再重传
            hash = _pluginContentHash(script, userVars);
            if (uploadedHashes[p.id] == hash) {
              uploadedIds.add(p.id);
              continue;
            }
          }
          final plugin = <String, dynamic>{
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
            'script': isLinkOnly ? '' : SyncNotifier.encodeRevBase64(script),
            'scriptEncoded': !isLinkOnly,
          };
          if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
            if (userVars.isNotEmpty) {
              final block = PluginUserVarCrypto.encrypt(ciyuanxiId, userVars);
              if (block != null) plugin['userVariablesEncrypted'] = block;
            }
          }
          await api.uploadPlugin(plugin, isFirst: i == 0, subscriptions: subs);
          uploaded++;
          uploadedIds.add(p.id);
          if (hash != null) newHashes[p.id] = hash;
        } catch (e) {
          AppLog.warn('sync', '插件 ${p.name} 上传失败: $e');
          errors.add(tr('插件 "{name}" 上传失败', {'name': p.name}));
        }
      }
      await PluginSyncState.setSyncedIds(uploadedIds);
      await PluginSyncState.recordUploadedScriptHashes(newHashes);
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: uploaded > 0
            ? tr('已上传 {n} 个插件{subs}', {
                'n': uploaded,
                'subs': subs.isNotEmpty
                    ? tr('、{n} 个订阅', {'n': subs.length})
                    : '',
              })
            : tr('没有插件被上传'),
        lastTime: DateTime.now(),
        errors: errors,
      );
    } catch (e) {
      AppLog.warn('sync', '插件上传失败: $e');
      fail(e is AuthException ? e.message : tr('上传失败: {e}', {'e': e}));
    }
  }

  Future<void> download({bool overwrite = false, SyncManualCtx? manual}) async {
    lens.item = lens.item.copyWith(syncing: true, errors: []);
    // 覆盖下载的事务回滚：清空本地后任何异常整体写回覆盖前状态
    Future<void> Function()? overwriteRollback;
    try {
      final snapshot = await api.downloadPluginSnapshot();

      // 云端删除广播裁剪：其他端「删除全部/删除云端」的插件与订阅真删本地
      // （覆盖下载不裁剪：云端快照即本地目标状态，账本无意义）
      if (!overwrite) {
        await trimCloudDeleted(
          ((jsonList(
            snapshot['deleted_plugin_ids'],
          ))).whereType<String>().toSet(),
          ((jsonList(
            snapshot['deleted_subscription_urls'],
          ))).whereType<String>().toSet(),
        );
      }

      // 覆盖下载：先缓存本地用户插件（含脚本内容与用户变量）、订阅与同步账本，
      // 再清空本地（不记墓碑），随后按云端重装；脚本读不出来即中止覆盖
      //（清空后无法复原），清空后任何异常走回滚，本地完全回到覆盖前
      if (overwrite) {
        final rollback = await _snapshotForOverwrite();
        if (rollback == null) {
          lens.item = lens.item.copyWith(
            syncing: false,
            lastSummary: tr('覆盖下载已中止：本地插件脚本读取失败'),
            lastTime: DateTime.now(),
            errors: [tr('覆盖下载已中止：本地插件脚本读取失败')],
          );
          return;
        }
        overwriteRollback = rollback;
        final pluginManager = stateRef.read(pluginManagerProvider.notifier);
        for (final p in stateRef.read(pluginManagerProvider).sources) {
          if (p.isBuiltin) continue;
          try {
            await pluginManager.remove(p.id);
          } catch (e) {
            AppLog.warn('sync', '覆盖下载移除本地插件 ${p.name} 失败: $e');
          }
        }
        final localSubUrls = stateRef
            .read(pluginSubscriptionsProvider)
            .map((s) => s.url)
            .toList();
        if (localSubUrls.isNotEmpty) {
          await stateRef
              .read(pluginSubscriptionsProvider.notifier)
              .removeByUrls(localSubUrls);
        }
        AppLog.info('sync', '覆盖下载已清空本地插件与订阅');
      }

      final cloudSubs = jsonMapList(snapshot['subscriptions']);
      var mergedSubs = 0;
      if (cloudSubs.isNotEmpty) {
        mergedSubs = await stateRef
            .read(pluginSubscriptionsProvider.notifier)
            .mergeFromCloud(cloudSubs);
      }

      final items = ((jsonList(
        snapshot['plugins'],
      ))).whereType<Map<String, dynamic>>().toList();
      if (items.isEmpty) {
        if (overwrite) {
          // 云端无插件：本地已清空，同步账本随之重置为空
          await PluginSyncState.setSyncedIds(const <String>[]);
        }
        lens.item = lens.item.copyWith(
          syncing: false,
          lastSummary: mergedSubs > 0
              ? tr('已同步 {n} 个订阅链接', {'n': mergedSubs})
              : (overwrite ? tr('云端暂无插件数据，本地已清空') : tr('云端暂无插件数据')),
          lastTime: DateTime.now(),
        );
        return;
      }
      final errors = <String>[];
      var installed = 0;
      final restoredIds = <String>[];
      final restoredHashes = <String, String>{};
      // 覆盖下载忽略「仅删本地」墓碑：云端快照即本地目标状态
      final downloadSkip = overwrite
          ? const <String>{}
          : await PluginSyncState.downloadSkipIds();
      final pluginManager = stateRef.read(pluginManagerProvider.notifier);
      for (var idx = 0; idx < items.length; idx++) {
        final item = items[idx];
        // 软取消：下一项边界停止（清空本地后的覆盖下载同样适用——
        // 已恢复项保留、账本按实际恢复集重置，下次同步续齐剩余）
        if (manual?.cancelled == true) break;
        final cloudId = (jsonNullableString(item['id']))?.trim() ?? '';
        if (cloudId.isNotEmpty && downloadSkip.contains(cloudId)) {
          continue;
        }
        final cloudName = (jsonNullableString(item['name']))?.trim() ?? '';
        final name = cloudName.isNotEmpty ? cloudName : tr('未知插件');
        manual?.onStep?.call(idx + 1, items.length, name);
        var script = (jsonString(item['script']));
        if (item['scriptEncoded'] == true && script.isNotEmpty) {
          try {
            script = SyncNotifier.decodeRevBase64(script);
          } catch (_) {
            errors.add(tr('插件 "{name}" 脚本解码失败', {'name': name}));
            continue;
          }
        }
        // 链接型插件（云端只存链接元数据，script 为空）：从源链接现拉脚本，
        // 拉取失败报错跳过（对齐桌面端）
        if (script.trim().isEmpty) {
          final srcUrl =
              ((jsonNullableString(item['sourceUrl'])) ??
                      (jsonString(item['filePath'])))
                  .trim();
          if (_httpPrefixRe.hasMatch(srcUrl)) {
            AppLog.info('sync', '恢复 $name：链接型插件，从源链接拉取脚本');
            final fetched = await fetchPluginScriptWithRetry(srcUrl);
            if (fetched != null && fetched.trim().isNotEmpty) script = fetched;
          }
          if (script.trim().isEmpty) {
            errors.add(tr('插件 "{name}" 为链接型且源链接拉取失败（源可能已失效）', {'name': name}));
            continue;
          }
        }
        try {
          final version = (jsonNullableString(item['version']))?.trim() ?? '';
          final source = await pluginManager.installFromScript(
            script,
            nameOverride: cloudName.isEmpty ? null : cloudName,
            versionOverride: version.isEmpty ? null : version,
            sourceUrl: (jsonNullableString(item['sourceUrl']))?.trim() ?? '',
          );
          // enabled LWW：云端 enabledUpdatedAt 不小于本地（缺省 0）才应用，
          // 旧端快照缺省视为 0，不会覆盖本端未同步的开关切换
          final cloudEnabled = jsonBool(item['enabled'], true);
          final cloudEnabledTs = (jsonInt(item['enabledUpdatedAt']));
          if (cloudEnabledTs >= source.enabledUpdatedAt &&
              cloudEnabled != source.enabled) {
            await pluginManager.toggleEnabled(source.id);
          }
          final encBlock = item['userVariablesEncrypted'];
          if (encBlock is Map) {
            final ciyuanxiId = api.ciyuanxiId;
            if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
              final values = PluginUserVarCrypto.decrypt(
                ciyuanxiId,
                (jsonMap(encBlock) ?? const <String, dynamic>{}),
              );
              if (values != null && values.isNotEmpty) {
                await stateRef
                    .read(pluginUserVarValuesProvider.notifier)
                    .save(source.id, values);
                await pluginManager.syncBilibiliCookiesFromVars(
                  source.id,
                  values,
                );
              } else {
                errors.add(tr('插件 "{name}" 用户变量解密失败', {'name': name}));
              }
            }
          }
          installed++;
          restoredIds.add(source.id);
          // 登记内容指纹：本机刚从云端恢复的内容与云端一致，
          // 下次自动同步无需将其再回传（增量跳过，对齐桌面端）
          try {
            restoredHashes[source.id] = _pluginContentHash(
              script,
              await stateRef
                  .read(pluginUserVarValuesProvider.notifier)
                  .valuesOf(source.id),
            );
          } catch (_) {
            // 哈希登记失败仅影响下次增量跳过，不阻断恢复
          }
        } catch (e) {
          AppLog.warn('sync', '插件 $name 恢复失败: $e');
          errors.add(tr('插件 "{name}" 恢复失败：{e}', {'name': name, 'e': e}));
        }
      }
      await PluginSyncState.recordUploadedScriptHashes(restoredHashes);
      if (overwrite) {
        // 覆盖下载后本机与云端一致：同步账本重置为云端快照，并清掉这些插件
        // 的「仅保留本地/仅删本地」墓碑残留，避免阻断后续同步（快照即弃）
        await PluginSyncState.setSyncedIds(restoredIds);
        await PluginSyncState.clearTombstones(restoredIds);
        overwriteRollback = null;
      } else {
        await PluginSyncState.addSyncedIds(restoredIds);
      }
      lens.item = lens.item.copyWith(
        syncing: false,
        lastSummary: installed > 0
            ? tr('已恢复 {n} 个插件{subs}', {
                'n': installed,
                'subs': mergedSubs > 0 ? tr('、{n} 个订阅', {'n': mergedSubs}) : '',
              })
            : (mergedSubs > 0
                  ? tr('已同步 {n} 个订阅链接', {'n': mergedSubs})
                  : tr('没有插件被恢复')),
        lastTime: DateTime.now(),
        errors: errors,
      );
    } catch (e) {
      AppLog.warn('sync', '插件下载失败: $e');
      if (overwriteRollback != null) {
        // 清空后的异常整体回滚，避免本地残留在半覆盖状态
        try {
          await overwriteRollback();
        } catch (re) {
          AppLog.warn('sync', '覆盖下载回滚失败: $re');
        }
      }
      fail(e is AuthException ? e.message : tr('下载失败: {e}', {'e': e}));
    }
  }

  /// 覆盖下载前的事务快照：读出每个用户插件的脚本内容与用户变量、订阅全集、
  /// 同步账本，返回清空后异常时的回滚闭包（移除已恢复项 → 写回快照）。
  /// 任一脚本读不出来即返回 null（中止覆盖，避免清空后无法复原）。
  Future<Future<void> Function()?> _snapshotForOverwrite() async {
    try {
      final dir = await _dataDir();
      final sources = stateRef
          .read(pluginManagerProvider)
          .sources
          .where((p) => !p.isBuiltin)
          .toList();
      final scripts = <String, String>{};
      final userVars = <String, Map<String, String>>{};
      for (final p in sources) {
        scripts[p.id] = await rust.readPluginFile(
          path: '$dir/plugins/${p.id}.js',
        );
        try {
          final values = await stateRef
              .read(pluginUserVarValuesProvider.notifier)
              .valuesOf(p.id);
          if (values.isNotEmpty) userVars[p.id] = values;
        } catch (_) {
          // 用户变量快照失败不阻断：回滚时插件本体与订阅仍完整
        }
      }
      final subs = stateRef
          .read(pluginSubscriptionsProvider)
          .map((s) => s.toJson())
          .toList();
      final synced = await PluginSyncState.syncedIds();
      return () async {
        AppLog.warn('sync', '覆盖下载中断，开始回滚到覆盖前状态');
        final manager = stateRef.read(pluginManagerProvider.notifier);
        for (final p in stateRef.read(pluginManagerProvider).sources) {
          if (p.isBuiltin) continue;
          try {
            await manager.remove(p.id);
          } catch (_) {
            // 已不存在则忽略
          }
        }
        final curUrls = stateRef
            .read(pluginSubscriptionsProvider)
            .map((s) => s.url)
            .toList();
        if (curUrls.isNotEmpty) {
          await stateRef
              .read(pluginSubscriptionsProvider.notifier)
              .removeByUrls(curUrls);
        }
        for (final p in sources) {
          try {
            final source = await manager.installFromScript(
              scripts[p.id]!,
              nameOverride: p.name,
              versionOverride: p.version,
              sourceUrl: p.sourceUrl,
            );
            if (!p.enabled && source.enabled) {
              await manager.toggleEnabled(source.id);
            }
            final values = userVars[p.id];
            if (values != null && values.isNotEmpty) {
              await stateRef
                  .read(pluginUserVarValuesProvider.notifier)
                  .save(source.id, values);
            }
          } catch (e) {
            AppLog.warn('sync', '覆盖下载回滚插件 ${p.name} 失败: $e');
          }
        }
        if (subs.isNotEmpty) {
          await stateRef
              .read(pluginSubscriptionsProvider.notifier)
              .mergeFromCloud(subs);
        }
        await PluginSyncState.setSyncedIds(synced);
        AppLog.info(
          'sync',
          '覆盖下载已回滚（插件 ${sources.length} 个, 订阅 ${subs.length} 个）',
        );
      };
    } catch (e) {
      AppLog.warn('sync', '覆盖下载快照失败: $e');
      return null;
    }
  }

  /// 覆盖上传前置清理：以本地全集为准删除云端多余的插件与订阅。
  /// 任一清理失败即返回 false（中止上传，避免混合状态）。
  Future<bool> _cleanCloudExtraForOverwrite(
    Set<String> localIds,
    List<Map<String, dynamic>> localSubs,
    List<String> errors,
  ) async {
    try {
      final cloud = await api.downloadPluginSnapshot();
      final cloudIds = jsonMapList(cloud['plugins'])
          .map((e) => (jsonString(e['id'])))
          .where((id) => id.isNotEmpty && !localIds.contains(id))
          .toList();
      final localSubUrls = localSubs
          .map((s) => (jsonString(s['url'])))
          .where((u) => u.isNotEmpty)
          .toSet();
      final cloudSubUrls = jsonMapList(cloud['subscriptions'])
          .map((e) => (jsonString(e['url'])))
          .where((u) => u.isNotEmpty && !localSubUrls.contains(u))
          .toList();
      var ok = true;
      if (cloudIds.isNotEmpty) {
        try {
          await api.deleteCloudPlugins(cloudIds);
          AppLog.info('sync', '覆盖上传清理云端多余插件 ${cloudIds.length} 个');
        } catch (e) {
          AppLog.warn('sync', '覆盖上传清理云端多余插件失败: $e');
          errors.add(tr('云端多余插件清理失败（{n} 个）', {'n': cloudIds.length}));
          ok = false;
        }
      }
      if (cloudSubUrls.isNotEmpty) {
        try {
          await api.deleteCloudSubscriptions(cloudSubUrls);
          AppLog.info('sync', '覆盖上传清理云端多余订阅 ${cloudSubUrls.length} 个');
        } catch (e) {
          AppLog.warn('sync', '覆盖上传清理云端多余订阅失败: $e');
          errors.add(tr('云端多余订阅清理失败（{n} 个）', {'n': cloudSubUrls.length}));
          ok = false;
        }
      }
      return ok;
    } catch (e) {
      AppLog.warn('sync', '覆盖上传云端清理失败: $e');
      errors.add(tr('覆盖上传云端清理失败: {e}', {'e': e}));
      return false;
    }
  }

  /// 云端删除广播裁剪：按 id 卸载插件、按 url 移除订阅。
  /// 本机「仅保留本地」(uploadSkip) 或已删 (downloadSkip) 墓碑中的插件跳过；
  /// 裁剪后从 syncedIds 清除，避免下次删除弹窗误判「已同步到云端」。
  Future<void> trimCloudDeleted(
    Set<String> pluginIds,
    Set<String> subUrls,
  ) async {
    if (pluginIds.isNotEmpty) {
      final uploadSkip = await PluginSyncState.uploadSkipIds();
      final downloadSkip = await PluginSyncState.downloadSkipIds();
      final victims = pluginIds
          .where((id) => id.isNotEmpty && !uploadSkip.contains(id))
          .where((id) => !downloadSkip.contains(id))
          .toList();
      if (victims.isNotEmpty) {
        final manager = stateRef.read(pluginManagerProvider.notifier);
        for (final id in victims) {
          try {
            await manager.remove(id);
          } catch (e) {
            AppLog.warn('sync', '插件 $id 云端删除裁剪失败: $e');
          }
        }
        await PluginSyncState.removeSyncedIds(victims);
      }
    }
    if (subUrls.isNotEmpty) {
      await stateRef
          .read(pluginSubscriptionsProvider.notifier)
          .removeByUrls(subUrls);
    }
  }

  void fail(String err) {
    lens.item = lens.item.copyWith(syncing: false, errors: [err]);
  }
}
