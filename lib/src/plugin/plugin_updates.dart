import '../core/json_safe.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import '../auth/account_api.dart';
import '../rust/api.dart' as rust;
import '../core/plugin_sync_state.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';
import 'plugin_preferences.dart';
import 'plugin_provider.dart';
import 'plugin_subscriptions.dart';
import '../i18n/i18n.dart';
import 'package:xianyu_client_shared/plugin_update_core.dart';

export 'package:xianyu_client_shared/plugin_update_core.dart'
    show PluginUpdateCheckResult;

// 版本比较：优先调 Rust（Core version::compare_versions 单点实现），
// Rust 不可用时回退共享包 Dart 实现（行为对齐 Core，prerelease < stable）。
Future<int> compareVersionsWithCore(String a, String b) async {
  try {
    return await rust.compareVersions(a: a, b: b);
  } catch (e) {
    AppLog.debug('plugin', 'Core compareVersions 失败，回退 Dart: $e');
    return comparePluginVersionsFallback(a, b);
  }
}

/// 供测试使用：直接走 Dart fallback 比较（绕过 Rust 桥），配合
/// test/fixtures/core/version_vectors.json 防 Core 漂移。
@visibleForTesting
int compareVersionsFallbackForTest(String a, String b) =>
    comparePluginVersionsFallback(a, b);

// MF 版本/srcUrl 提取：Core 优先，native 库未加载或未命中时回退共享 fallback。
String? _extractMusicFreeVersion(String script) {
  try {
    return rust.extractMusicfreeVersion(script: script);
  } catch (_) {
    // native 库未加载：走本地 fallback
  }
  return extractMusicFreeVersionFallback(script);
}

String? _extractMusicFreeSrcUrl(String script) {
  try {
    return rust.extractMusicfreeSrcUrl(script: script);
  } catch (_) {
    // native 库未加载：走本地 fallback
  }
  return extractMusicFreeSrcUrlFallback(script);
}

class PluginUpdateService {
  final PluginEngine engine;
  final PluginManager manager;
  final List<PluginSubscription> Function()? subscriptionsReader;
  final AccountApi? api;

  PluginUpdateService(
    this.engine,
    this.manager, {
    this.subscriptionsReader,
    this.api,
  });

  late final PluginSubscriptionResolver _subscriptionResolver =
      PluginSubscriptionResolver(
        fetchScript: _fetchScript,
        serverResolve: _resolveSubscriptionServer,
      );

  /// 服务端订阅解析（plugin_subscription_resolve）优先：bakav2 拼包与格式
  /// 采样判定由服务端完成。失败返回 null（回退本地实现）。
  Future<PluginSubscriptionResolution?> _resolveSubscriptionServer(
    String subUrl,
  ) async {
    final a = api;
    if (a == null) return null;
    try {
      final data = await a.pluginSubscriptionResolve(subUrl);
      final items = <PluginSubscriptionItem>[];
      for (final it in jsonMapList(data['items'])) {
        final url = (it['url'] ?? '').toString().trim();
        if (url.isEmpty) continue;
        final version = (it['version'] ?? '').toString().trim();
        final name = (it['name'] ?? '').toString();
        items.add((
          url: url,
          version: version.isEmpty ? null : version,
          name: name.isEmpty ? null : name,
        ));
      }
      return (items: items, isBakav2: data['isBakav2'] == true);
    } catch (e) {
      AppLog.debug('plugin', '服务端订阅解析失败($subUrl): $e');
      return null;
    }
  }

  Future<
    ({
      String url,
      String? version,
      String? name,
      String subscriptionUrl,
      bool subscriptionIsBakav2,
    })?
  >
  _findSubscriptionPlugin(String filePath, String pluginName) => _subscriptionResolver
      .findPlugin(
        subscriptions: subscriptionsReader?.call() ?? const [],
        filePath: filePath,
        pluginName: pluginName,
      );


  /// 服务端批量更新检查（plugin_update_check）单插件入口。
  /// 迁移豁免与版本比较信任服务端结果；服务端不可达/结果不完整时返回
  /// null 回退本地实现。有更新时本端再拉取新脚本（服务端不回传脚本）。
  Future<PluginUpdateCheckResult?> _serverCheckUpdate(
    PluginSource source,
  ) async {
    final a = api;
    if (a == null) return null;
    try {
      final subs = subscriptionsReader?.call() ?? const [];
      final subPlugin = await _findSubscriptionPlugin(
        source.sourceUrl,
        source.name,
      );
      final subUrl =
          subPlugin?.subscriptionUrl ??
          (subs.isNotEmpty && subs.first.url.isNotEmpty
              ? subs.first.url
              : null);
      final data = await a.pluginUpdateCheck([
        {
          'id': source.id,
          'name': source.name,
          'version': source.version,
          'format': source.format.value,
          'subscriptionUrl': ?subUrl,
          if (source.sourceUrl.startsWith('http')) 'srcUrl': source.sourceUrl,
        },
      ]);
      final results = data['results'];
      if (results is! List || results.isEmpty) return null;
      final r = results.first;
      if (r is! Map) return null;
      final hasUpdate = r['hasUpdate'] == true;
      final newVersion = (r['newVersion'] ?? '').toString();
      final updateUrl = (r['updateUrl'] ?? '').toString();
      // 单条失败（hasUpdate=false 且 newVersion/newFormat 为空）：服务端
      // 结果不可信，回退本地实现
      if (!hasUpdate &&
          newVersion.isEmpty &&
          (r['newFormat'] ?? '').toString().isEmpty) {
        return null;
      }
      if (!hasUpdate) {
        return PluginUpdateCheckResult(
          hasUpdate: false,
          currentVersion: source.version,
          newVersion: newVersion.isEmpty ? source.version : newVersion,
          updateUrl: updateUrl.isEmpty ? source.sourceUrl : updateUrl,
        );
      }
      final url = updateUrl.isNotEmpty ? updateUrl : source.sourceUrl;
      if (!url.startsWith('http')) return null;
      final newScript = await _fetchScript(url);
      if (newScript == null || newScript.isEmpty) return null;
      return PluginUpdateCheckResult(
        hasUpdate: true,
        currentVersion: source.version,
        newVersion: newVersion,
        newScript: newScript,
        updateUrl: url,
      );
    } catch (e) {
      AppLog.debug('plugin', '服务端更新检查失败(${source.id}): $e');
      return null;
    }
  }

  Future<PluginUpdateCheckResult?> checkPluginUpdate(
    PluginSource source,
  ) async {
    if (await PluginPreferences.getSkipUpdateCheck(source.id)) {
      return null;
    }

    // 服务端更新检查优先（bakav2 迁移豁免信任服务端判定）
    final serverResult = await _serverCheckUpdate(source);
    if (serverResult != null) return serverResult;

    final subPlugin = await _findSubscriptionPlugin(
      source.sourceUrl,
      source.name,
    );
    return resolveLocalPluginUpdateCandidate(
      source: source,
      readScript: engine.store.readScript,
      fetchScript: _fetchScript,
      compareVersions: compareVersionsWithCore,
      isBakaV2PluginScript: engine.isBakaV2PluginScript,
      parseLxScriptInfo: engine.parseLxScriptInfo,
      extractVersion: _extractMusicFreeVersion,
      extractSrcUrl: _extractMusicFreeSrcUrl,
      contentHash: (script) => sha256.convert(utf8.encode(script)).toString(),
      subscriptionVersion: subPlugin?.version,
      subscriptionUpdateUrl: subPlugin?.url,
      subscriptionIsBakav2: subPlugin?.subscriptionIsBakav2 ?? false,
    );
  }

  Future<({bool success, PluginSource? newSource, String message})>
  performPluginUpdate(
    PluginSource source,
    PluginUpdateCheckResult checkResult,
  ) async {
    if (checkResult.newScript == null) {
      return (success: false, newSource: null, message: tr('无新脚本可更新'));
    }
    try {
      final newSource = await manager.installFromScript(
        checkResult.newScript!,
        fileName: checkResult.updateUrl,
        sourceUrl: checkResult.updateUrl,
      );
      if (newSource.id != source.id) {
        // 更新换 id 后保持原插件在列表中的排序位置（用户反馈：更新即沉底）。
        // 旧记录此时仍在 state 中，先取其 sortOrder（老数据无该字段时用
        // 当前列表位置兜底），再移除旧插件并让新插件继承该位置。
        final oldSources = manager.sources;
        final oldIndex = oldSources.indexWhere((s) => s.id == source.id);
        final oldOrder = oldIndex >= 0
            ? (oldSources[oldIndex].sortOrder ?? oldIndex)
            : null;
        await manager.remove(source.id);
        await manager.linkPluginAlias(source.id, newSource.id);
        if (oldOrder != null) {
          await manager.inheritSortOrder(newSource.id, oldOrder);
        }
        // 同步记账：更新即换 id，云端仍存的旧脚本会被「先拉后推」的
        // download 按 id 原样恢复，旧脚本一跑又自报更新，弹窗因此
        // 反复出现（#666888）。对齐删除流程的云端语义：旧版本从云端
        // 移除，并落下"不再恢复"墓碑兜底云端删除失败/竞态的情况。
        final wasSynced = await PluginSyncState.isSynced(source.id);
        await PluginSyncState.addDownloadSkipIds([source.id]);
        await PluginSyncState.removeSyncedIds([source.id]);
        final ciyuanxiId = api?.ciyuanxiId ?? '';
        if (api != null && wasSynced && ciyuanxiId.isNotEmpty) {
          try {
            await api!.deleteCloudPlugins([source.id]);
          } catch (e) {
            AppLog.warn('plugin', '更新后清理云端旧版本失败(${source.id}): $e');
          }
        }
      }
      return (
        success: true,
        newSource: newSource,
        message: tr('{name} 已更新到 {version}', {
          'name': source.name,
          'version': newSource.version,
        }),
      );
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      return (
        success: false,
        newSource: null,
        message: tr('更新失败: {msg}', {'msg': msg}),
      );
    }
  }

  Future<Map<String, PluginUpdateCheckResult>> checkAll() async {
    final results = <String, PluginUpdateCheckResult>{};
    final sources = manager.sources;
    for (final source in sources) {
      try {
        final result = await checkPluginUpdate(source);
        if (result != null) results[source.id] = result;
      } catch (e) {
        AppLog.debug('plugin', '插件更新检查失败(${source.id}): $e');
      }
    }
    return results;
  }

  Future<int> checkAndInstallAll() async {
    var installed = 0;
    for (final source in manager.sources) {
      if (!source.enabled) continue;
      try {
        final result = await checkPluginUpdate(source);
        if (result == null || !result.hasUpdate) continue;
        final outcome = await performPluginUpdate(source, result);
        if (outcome.success) installed++;
      } catch (e) {
        AppLog.debug('plugin', '插件自动更新失败(${source.id}): $e');
      }
    }
    return installed;
  }

  Future<String?> _fetchScript(String url) => fetchPluginScriptWithRetry(
    url,
    connectionTimeout: const Duration(seconds: 10),
    responseTimeout: const Duration(seconds: 15),
    userAgent: 'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36',
  );
}

Future<void> runPluginAutoUpdateOnStartup(
  ProviderContainer container,
  void Function(String message)? log,
) async {
  try {
    if (!await PluginPreferences.getAutoUpdateOnStartup()) return;
    final engine = await container.read(pluginEngineProvider.future);
    final manager = container.read(pluginManagerProvider.notifier);
    if (manager.sources.isEmpty) await manager.refresh();
    final service = PluginUpdateService(
      engine,
      manager,
      subscriptionsReader: () => container.read(pluginSubscriptionsProvider),
      api: container.read(accountApiProvider),
    );
    final installed = await service.checkAndInstallAll();
    if (installed > 0 && log != null) {
      log(tr('启动自动更新：已更新 {n} 个插件', {'n': installed}));
    }
  } catch (e) {
    AppLog.warn('plugin', '启动插件自动更新失败: $e');
  }
}
