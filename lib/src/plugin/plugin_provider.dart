import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_http.dart' show createValidatedHttpClient;
import '../core/db_path.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/rust_init.dart';
import '../core/settings.dart';
import '../auth/account_api.dart';
import '../rust/api.dart' as frb;
import 'baka_plugin_manager.dart';
import '../core/plugin_sync_state.dart';
import '../core/sync_trigger.dart';
import 'plugin_engine.dart';
import 'plugin_models.dart';
import 'plugin_store.dart';
import 'plugin_subscriptions.dart';
import 'plugin_updates.dart' show compareVersionsWithCore;
import 'plugin_user_vars.dart';
import '../i18n/i18n.dart';
import '../core/network_policy.dart';
export 'plugin_engine.dart'
    show PluginEnginePart1, PluginEnginePart2, PluginEnginePart3;

part 'plugin_provider.ext1.dart';
part 'plugin_provider.ext2.dart';

const _bilibiliCookieKeys = {
  'SESSDATA',
  'buvid3',
  'buvid4',
  'bili_jct',
  'DedeUserID',
  'DedeUserID__ckMd5',
  'b_nut',
  '_uuid',
  'PVID',
  'sid',
};

/// 用户取消在线导入（弹窗返回键/取消键）：在网络步骤之间抛出，
/// 静默终止安装流程；安装弹窗已随取消关闭，调用方不再弹错误提示
class PluginInstallCancelled implements Exception {
  const PluginInstallCancelled();

  @override
  String toString() => 'PluginInstallCancelled';
}

/// 有上限、可取消的响应体读取：超时/超限时主动取消底层订阅，避免
/// `Future.timeout` 后底层连接继续下载造成内存/连接占用。
Future<String> _readResponseTextLimited(
  HttpClientResponse resp, {
  required int maxBytes,
  required Duration timeout,
  required String what,
}) {
  final completer = Completer<String>();
  final builder = BytesBuilder(copy: false);
  var total = 0;
  var finished = false;
  late StreamSubscription<List<int>> sub;
  Timer? timer;

  void cleanup() {
    timer?.cancel();
    timer = null;
  }

  void fail(Object error) {
    if (finished) return;
    finished = true;
    cleanup();
    unawaited(
      guardFuture(
        sub.cancel().catchError((Object e) {
          AppLog.debug('async', '忽略异步异常: $e');
        }),
        tag: 'lib/src/plugin/plugin_provider.dart:81',
      ),
    );
    if (!completer.isCompleted) completer.completeError(error);
  }

  void done() {
    if (finished) return;
    finished = true;
    cleanup();
    if (!completer.isCompleted) {
      completer.complete(
        utf8.decode(builder.takeBytes(), allowMalformed: true),
      );
    }
  }

  timer = Timer(timeout, () => fail(TimeoutException('$what超时')));
  sub = resp.listen(
    (chunk) {
      total += chunk.length;
      if (total > maxBytes) {
        fail(StateError('$what超过大小上限($maxBytes bytes)'));
        return;
      }
      builder.add(chunk);
    },
    onError: (Object error, StackTrace stack) => fail(error),
    onDone: done,
    cancelOnError: true,
  );
  return completer.future;
}

Future<String?> fetchPluginScriptWithRetry(
  String url, {
  Duration connectionTimeout = NetworkPolicy.pluginConnectionTimeout,
  Duration responseTimeout = NetworkPolicy.pluginResponseTimeout,
  // 响应体下载超时：connectionTimeout/responseTimeout 只覆盖到响应头，
  // body 中途断流时 join() 会永久挂起（导入小黑条卡死的根因），必须有界
  Duration bodyTimeout = NetworkPolicy.pluginBodyTimeout,
  String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  int attempts = 3,
  bool Function()? cancelled,
}) async {
  Object? lastErr;
  for (var i = 1; i <= attempts; i++) {
    if (cancelled?.call() ?? false) return null;
    final client = createValidatedHttpClient(
      connectionTimeout: connectionTimeout,
    );
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', userAgent);
      req.headers.set('Accept', '*/*');
      // 浏览器风格请求头：实测同一 URL 用浏览器能下载、在本客户端固定 403，
      // 且换网络（WiFi/移动数据）无改善，故不是网络路径问题。部分站点前置了
      // 机器人防护，只凭 UA + Accept 会被判为非浏览器请求直接拒绝。
      final parsed = Uri.parse(url);
      req.headers.set('Accept-Language', 'zh-CN,zh;q=0.9,en;q=0.8');
      req.headers.set('Referer', '${parsed.scheme}://${parsed.host}/');
      req.headers.set('Connection', 'keep-alive');
      final resp = await req.close().timeout(responseTimeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        // 记下状态码之外的响应体开头：403 既可能是 CDN 机器人拦截，也可能是
        // key/鉴权被拒，两者修法不同，只看状态码分不出来（不重试，4xx 重试无意义）。
        var snippet = '';
        try {
          snippet = (await _readResponseTextLimited(
            resp,
            maxBytes: NetworkPolicy.pluginErrorBodyMaxBytes,
            timeout: responseTimeout,
            what: '插件错误响应',
          )).trim();
          if (snippet.length > 200) snippet = snippet.substring(0, 200);
        } catch (e) {
          AppLog.debug('plugin', '读取错误响应体失败: $e');
        }
        AppLog.warn(
          'plugin',
          'fetch script http ${resp.statusCode} $url body=${snippet.isEmpty ? '(empty)' : snippet}',
        );
        return null;
      }
      return await _readResponseTextLimited(
        resp,
        maxBytes: NetworkPolicy.pluginScriptMaxBytes,
        timeout: bodyTimeout,
        what: '插件脚本',
      );
    } catch (e) {
      lastErr = e;
    } finally {
      client.close(force: true);
    }
    if (i < attempts) {
      // 重试间隔中响应取消，避免取消后仍空转完整重试链
      if (cancelled?.call() ?? false) return null;
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
  }
  AppLog.error(
    'plugin',
    'fetch script failed after $attempts attempts: $url\n$lastErr',
  );
  return null;
}

final pluginEngineProvider = FutureProvider<PluginEngine>((ref) async {
  await ref.watch(rustInitProvider.future);
  final dataDir = await ref.watch(appDataDirProvider.future);
  final store = PluginStore(dataDir);
  final engine = PluginEngine(dataDir, store);
  engine.userVarsProvider = (pluginId) =>
      ref.read(pluginUserVarValuesProvider.notifier).valuesOf(pluginId);
  // 音源自报「不支持某档位」时挑选可用档位要用到用户的降级方向；
  // 设置变化时同步，避免插件引擎反向依赖设置层
  void syncFallback() {
    engine.lxFallbackBehavior =
        ref.read(settingsProvider).valueOrNull?.onlineQualityFallbackBehavior ??
        'lower';
  }

  syncFallback();
  ref.listen(
    settingsProvider.select(
      (s) => s.valueOrNull?.onlineQualityFallbackBehavior,
    ),
    (_, _) => syncFallback(),
  );
  // 服务端格式规则下发（plugin_format_rules）：rulesVersion 缓存，失败回退内置
  engine.formatRulesFetcher = () async {
    try {
      return await ref.read(accountApiProvider).pluginFormatRules();
    } catch (_) {
      return null;
    }
  };
  unawaited(
    guardFuture(
      engine.ensureFormatRules(),
      tag: 'lib/src/plugin/plugin_provider.dart:226',
    ),
  );
  try {
    await frbPluginEngineInit(dataDir);
  } catch (e) {
    AppLog.warn('plugin', '插件引擎初始化失败: $e');
  }
  return engine;
});

class PluginListState {
  final List<PluginSource> sources;
  final bool loading;
  final String? error;

  /// 插件 id 别名表（旧 id → 现行 id）：插件更新会换 sha256 id，收藏/
  /// 播放队列里存的旧 pluginId 沿该表换算后再匹配（见 updateScript）
  final Map<String, String> idAliases;

  const PluginListState({
    this.sources = const [],
    this.loading = false,
    this.error,
    this.idAliases = const {},
  });

  PluginListState copyWith({
    List<PluginSource>? sources,
    bool? loading,
    String? error,
    Map<String, String>? idAliases,
  }) {
    return PluginListState(
      sources: sources ?? this.sources,
      loading: loading ?? this.loading,
      error: error,
      idAliases: idAliases ?? this.idAliases,
    );
  }
}

class PluginInstallResult {
  final List<String> names;
  final int failCount;
  final List<String> errors;

  const PluginInstallResult({
    this.names = const [],
    this.failCount = 0,
    this.errors = const [],
  });

  bool get success => names.isNotEmpty;
}

/// 零宽/方向控制/BOM/软连字符等不可见字符：BakaMusic 等插件为规避审查，
/// 会在 name/platform 字段里塞这类混淆串。Dart 的 trim() 不去除它们，
/// 导致「trim 非空但渲染不可见」的插件名（插件页标题空白、又不触发未知插件兜底）
final RegExp _invisibleChars = RegExp(
  '[\u200b-\u200f\u202a-\u202e\u2060\u2066-\u2069\ufeff\u00ad\u3164]',
);

/// 去除不可见字符后的文本：用于展示与「是否为空」判定
String stripInvisibleChars(String s) => s.replaceAll(_invisibleChars, '');

String? _firstNonEmptyText(Iterable<Object?> values) {
  for (final v in values) {
    if (v == null) continue;
    final s = stripInvisibleChars(v.toString()).trim();
    if (s.isNotEmpty) return s;
  }
  return null;
}

String pluginDisplayName(PluginSource source) {
  final s = stripInvisibleChars(source.name).trim();
  return s.isNotEmpty ? s : tr('未知插件');
}

class PluginManager extends StateNotifier<PluginListState> {
  PluginListState get _extState => state;
  set _extState(PluginListState value) => state = value;

  PluginManager(this._ref) : super(const PluginListState());

  final Ref _ref;

  PluginEngine? _engine;
}

final pluginManagerProvider =
    StateNotifierProvider<PluginManager, PluginListState>((ref) {
      final manager = PluginManager(ref);
      Future.microtask(() => manager.refresh());
      return manager;
    });

Future<void> frbPluginEngineInit(String dataDir) async {
  await frb.pluginEngineInit(dataDir: dataDir);
}
