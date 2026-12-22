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

class PluginUpdateCheckResult {
  final bool hasUpdate;
  final String currentVersion;
  final String newVersion;
  final String? newScript;
  final String updateUrl;

  PluginUpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    required this.newVersion,
    this.newScript,
    required this.updateUrl,
  });
}

// 版本比较：优先调 Rust（Core version::compare_versions 单点实现，桌面
// pluginUpdateVersion 语义：任意段数、[._+] 分隔、数字/字母边界拆分、
// 数值>字符串），Rust 不可用时回退 Dart 实现（行为对齐 Core，
// prerelease < stable）。

Future<int> compareVersionsWithCore(String a, String b) async {
  try {
    return await rust.compareVersions(a: a, b: b);
  } catch (_) {
    return _compareVersionsFallback(a, b);
  }
}

/// Dart fallback（与 Core compare_versions 对齐：前缀 v/V 剥一次、
/// 数字↔字母边界插点、[.\-_+] 任意分段、缺段补数值 0、数值恒大于
/// 字符串 token——字母 token 遇缺段补 0 即数值，故 prerelease < stable）。
int _compareVersionsFallback(String a, String b) {
  final va = _parseVersionTokens(a);
  final vb = _parseVersionTokens(b);
  final maxLen = va.length > vb.length ? va.length : vb.length;
  for (var i = 0; i < maxLen; i++) {
    final ta = i < va.length ? va[i] : _numToken('0');
    final tb = i < vb.length ? vb[i] : _numToken('0');
    final c = _compareVersionToken(ta, tb);
    if (c != 0) return c;
  }
  return 0;
}

/// 数值 token 标记前缀（数值段走数值比较，其余段按小写字符串比较）。
const String _numMark = '\u0000';

String _numToken(String digits) => _numMark + BigInt.parse(digits).toString();

List<String> _parseVersionTokens(String v) {
  var s = v.trim();
  if (s.isNotEmpty && (s[0] == 'v' || s[0] == 'V')) {
    s = s.substring(1).trimLeft();
  }
  // 数字↔字母边界插点（1.2.3b ≡ 1.2.3.b）
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    buf.write(s[i]);
    if (i + 1 < s.length) {
      final isDigitCur = _isDigit(s[i]);
      final isDigitNext = _isDigit(s[i + 1]);
      if ((isDigitCur && _isAlpha(s[i + 1])) ||
          (!isDigitCur && !isDigitNext && _isAlpha(s[i]) && isDigitNext)) {
        buf.write('.');
      }
    }
  }
  return buf
      .toString()
      .split(RegExp(r'[.\-_+]'))
      .where((p) => p.isNotEmpty)
      .map((p) => RegExp(r'^\d+$').hasMatch(p) ? _numToken(p) : p.toLowerCase())
      .toList();
}

bool _isDigit(String c) => c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

/// 供测试使用：直接走 Dart fallback 比较（绕过 Rust 桥），配合
/// test/fixtures/core/version_vectors.json 防 Core 漂移。
@visibleForTesting
int compareVersionsFallbackForTest(String a, String b) =>
    _compareVersionsFallback(a, b);

bool _isAlpha(String c) {
  final u = c.toLowerCase().codeUnitAt(0);
  return u >= 0x61 && u <= 0x7a;
}

/// 数值 > 字符串（对齐 TS compareVersionToken / Core compare_version_token）。
int _compareVersionToken(String a, String b) {
  final aNum = a.startsWith(_numMark);
  final bNum = b.startsWith(_numMark);
  if (aNum && bNum) {
    return BigInt.parse(a.substring(1)).compareTo(BigInt.parse(b.substring(1)));
  }
  if (aNum) return 1;
  if (bNum) return -1;
  return a.compareTo(b);
}

// MF 版本/srcUrl 提取改 Core 优先（mf_script 单点：优先对象属性形态取
// 最后一个，退回赋值形态取首个；支持模板串引号），native 库未加载或未
// 命中时回退下方窄版 Dart 正则 fallback。
String? _extractMusicFreeVersion(String script) {
  try {
    return rust.extractMusicfreeVersion(script: script);
  } catch (_) {
    // native 库未加载：走本地 fallback
  }
  final propMatches = RegExp(
    r'[{,]\s*version\s*:\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).allMatches(script);
  if (propMatches.isNotEmpty) {
    return propMatches.last.group(1);
  }
  final match = RegExp(
    r'version\s*[=:]\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).firstMatch(script);
  return match?.group(1);
}

String? _extractMusicFreeSrcUrl(String script) {
  try {
    return rust.extractMusicfreeSrcUrl(script: script);
  } catch (_) {
    // native 库未加载：走本地 fallback
  }
  final propMatches = RegExp(
    r'[{,]\s*srcUrl\s*:\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).allMatches(script);
  if (propMatches.isNotEmpty) {
    return propMatches.last.group(1);
  }
  final match = RegExp(
    r'srcUrl\s*[=:]\s*[\x27\x22]([^\x27\x22]+)[\x27\x22]',
  ).firstMatch(script);
  return match?.group(1);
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

  final Map<
    String,
    ({
      int at,
      List<({String url, String? version, String? name})> items,
      bool isBakav2,
    })
  >
  _subCache = {};
  final Map<
    String,
    Future<
      ({
        int at,
        List<({String url, String? version, String? name})> items,
        bool isBakav2,
      })
    >
  >
  _subFetchInFlight = {};
  static const int _subCacheTtlMs = 5 * 60 * 1000;

  List<({String url, String? version, String? name})> _parseSubscriptionItems(
    String content,
    String? subUrl,
  ) {
    try {
      final json = jsonDecode(content);
      final list = json is List
          ? json
          : (json is Map
                ? (json['plugins'] ??
                      json['plugin'] ??
                      json['packages'] ??
                      json['items'] ??
                      json['providers'] ??
                      json['platforms'] ??
                      json['sources'])
                : null);
      if (list is! List) {
        return <({String url, String? version, String? name})>[];
      }
      // Baka V2 订阅清单（/bakav2?key=...）：包项可能无 url 只有平台参数，
      // 按 <订阅URL>&p=<平台> 拼出各平台包地址
      final isBakav2Url =
          subUrl != null && RegExp(r'/bakav2(\?|$)').hasMatch(subUrl.trim());
      String? joinP(String p) {
        if (subUrl == null) return null;
        final base = subUrl.trim();
        return '$base${base.contains('?') ? '&' : '?'}p=${Uri.encodeQueryComponent(p)}';
      }

      return [
        for (final it in list)
          if (it is Map)
            if (it['url'] is String &&
                (jsonString(it['url'])).trim().isNotEmpty)
              (
                url: (jsonString(it['url'])).trim(),
                version: it['version'] is String
                    ? (jsonString(it['version'])).trim()
                    : null,
                name: it['name'] is String ? jsonString(it['name']) : null,
              )
            else if (isBakav2Url &&
                (it['p'] ??
                        it['platform'] ??
                        it['platformKey'] ??
                        it['package'])
                    .toString()
                    .trim()
                    .isNotEmpty)
              (
                url: joinP(
                  (it['p'] ??
                          it['platform'] ??
                          it['platformKey'] ??
                          it['package'])
                      .toString()
                      .trim(),
                )!,
                version: it['version'] is String
                    ? (jsonString(it['version'])).trim()
                    : null,
                name: it['name'] is String ? jsonString(it['name']) : null,
              ),
      ];
    } catch (_) {
      return <({String url, String? version, String? name})>[];
    }
  }

  /// 服务端订阅解析（plugin_subscription_resolve）优先：bakav2 拼包与格式
  /// 采样判定由服务端完成。失败返回 null（回退本地实现）。
  Future<
    ({
      List<({String url, String? version, String? name})> items,
      bool isBakav2,
    })?
  >
  _resolveSubscriptionServer(String subUrl) async {
    final a = api;
    if (a == null) return null;
    try {
      final data = await a.pluginSubscriptionResolve(subUrl);
      final items = <({String url, String? version, String? name})>[];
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
      int at,
      List<({String url, String? version, String? name})> items,
      bool isBakav2,
    })
  >
  _getSubscriptionItems(String subUrl) async {
    final cached = _subCache[subUrl];
    if (cached != null &&
        DateTime.now().millisecondsSinceEpoch - cached.at <= _subCacheTtlMs) {
      return cached;
    }
    Future<
      ({
        int at,
        List<({String url, String? version, String? name})> items,
        bool isBakav2,
      })
    >?
    inFlight = _subFetchInFlight[subUrl];
    if (inFlight == null) {
      inFlight = (() async {
        // 优先服务端解析（bakav2 拼包/格式判定信任服务端结果）
        final server = await _resolveSubscriptionServer(subUrl);
        if (server != null) {
          return (
            at: DateTime.now().millisecondsSinceEpoch,
            items: server.items,
            isBakav2: server.isBakav2,
          );
        }
        final content = await _fetchScript(subUrl);
        return (
          at: DateTime.now().millisecondsSinceEpoch,
          items: content == null
              ? <({String url, String? version, String? name})>[]
              : _parseSubscriptionItems(content, subUrl),
          // 本地解析：bakav2 端点订阅的所有包项都是 baka v2 格式（订阅本身即格式声明）
          isBakav2: RegExp(r'/bakav2(\?|$)').hasMatch(subUrl.trim()),
        );
      })();
      _subFetchInFlight[subUrl] = inFlight;
    }
    try {
      final entry = await inFlight;
      _subCache[subUrl] = entry;
      return entry;
    } finally {
      _subFetchInFlight.remove(subUrl);
    }
  }

  String _stripUrlQuery(String u) {
    try {
      final uri = Uri.parse(u);
      return '${uri.scheme}://${uri.authority}${uri.path}';
    } catch (_) {
      return u;
    }
  }

  bool _matchSubscriptionItem(
    ({String url, String? version, String? name}) item,
    String filePath,
    String pluginName,
  ) {
    if (item.url == filePath) return true;
    final itemStrip = _stripUrlQuery(item.url);
    final fileStrip = _stripUrlQuery(filePath);
    if (itemStrip.isNotEmpty &&
        fileStrip.isNotEmpty &&
        itemStrip == fileStrip) {
      return true;
    }
    final itemName = item.name;
    if (pluginName.isNotEmpty &&
        itemName != null &&
        itemName.trim() == pluginName.trim()) {
      return true;
    }
    return false;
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
  _findSubscriptionPlugin(String filePath, String pluginName) async {
    final subs = subscriptionsReader?.call() ?? const [];
    if (filePath.isEmpty || !filePath.startsWith('http')) return null;
    for (final sub in subs) {
      if (sub.url.isEmpty) continue;
      final entry = await _getSubscriptionItems(sub.url);
      for (final item in entry.items) {
        if (_matchSubscriptionItem(item, filePath, pluginName)) {
          return (
            url: item.url,
            version: item.version,
            name: item.name,
            subscriptionUrl: sub.url,
            // 服务端解析时信任 isBakav2；本地解析时 bakav2 端点订阅的
            // 所有包项都是 baka v2 格式（订阅本身即格式声明）
            subscriptionIsBakav2: entry.isBakav2,
          );
        }
      }
    }
    return null;
  }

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
    if (subPlugin != null && subPlugin.version != null) {
      // bakav2 订阅 ↔ 非 baka 已装插件：mf→baka 格式迁移。版本号在两套
      // 格式体系间不可比（服务端 v2 重置到 1.0.x，旧 mf 脚本可能更高），
      // 直接视为有更新，不看版本号（对齐桌面端护栏豁免）
      final formatMigrated =
          subPlugin.subscriptionIsBakav2 && source.format != PluginFormat.baka;
      if (!formatMigrated &&
          await compareVersionsWithCore(subPlugin.version!, source.version) <=
              0) {
        return PluginUpdateCheckResult(
          hasUpdate: false,
          currentVersion: source.version,
          newVersion: subPlugin.version!,
          updateUrl: subPlugin.url,
        );
      }
      final newScript = await _fetchScript(subPlugin.url);
      if (newScript != null &&
          newScript.isNotEmpty &&
          (!formatMigrated || engine.isBakaV2PluginScript(newScript))) {
        return PluginUpdateCheckResult(
          hasUpdate: true,
          currentVersion: source.version,
          newVersion: subPlugin.version!,
          newScript: newScript,
          updateUrl: subPlugin.url,
        );
      }
      // 迁移场景但拿到的不是 v2 脚本（URL 解析异常等）：落到通用路径做常规比较
    }

    String? updateUrl;

    if (source.format.usesMfSandbox) {
      final script = await engine.store.readScript(source.id);
      if (script != null) {
        updateUrl = _extractMusicFreeSrcUrl(script);
      }
      if (updateUrl == null && source.sourceUrl.startsWith('http')) {
        updateUrl = source.sourceUrl;
      }
    } else {
      if (source.sourceUrl.startsWith('http')) {
        updateUrl = source.sourceUrl;
      } else {
        final script = await engine.store.readScript(source.id);
        if (script != null) {
          final info = engine.parseLxScriptInfo(script);
          if (info['homepage'] != null && info['homepage']!.isNotEmpty) {
            updateUrl = info['homepage'];
          }
        }
      }
    }

    if (updateUrl == null || updateUrl.isEmpty) return null;

    final newScript = await _fetchScript(updateUrl);
    if (newScript == null || newScript.isEmpty) return null;

    if (source.format.usesMfSandbox && source.id.isNotEmpty) {
      final newHash = sha256.convert(utf8.encode(newScript)).toString();
      if (newHash == source.id) {
        return PluginUpdateCheckResult(
          hasUpdate: false,
          currentVersion: source.version,
          newVersion: source.version,
          updateUrl: updateUrl,
        );
      }
    }

    String newVersion = '';
    if (source.format.usesMfSandbox) {
      newVersion = _extractMusicFreeVersion(newScript) ?? '';
    } else {
      newVersion = engine.parseLxScriptInfo(newScript)['version'] ?? '';
    }
    if (newVersion.isEmpty) return null;

    // srcUrl 直链更新同样可能发生格式迁移：新脚本是 baka v2 而已装的不是
    final targetIsBakav2 = source.format.usesMfSandbox
        ? engine.isBakaV2PluginScript(newScript)
        : false;
    final formatMigrated = targetIsBakav2 && source.format != PluginFormat.baka;
    final hasUpdate =
        formatMigrated ||
        await compareVersionsWithCore(newVersion, source.version) > 0;
    return PluginUpdateCheckResult(
      hasUpdate: hasUpdate,
      currentVersion: source.version,
      newVersion: newVersion,
      newScript: hasUpdate ? newScript : null,
      updateUrl: updateUrl,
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
