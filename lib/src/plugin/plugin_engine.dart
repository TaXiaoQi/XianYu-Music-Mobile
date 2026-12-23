import 'dart:async';
import 'dart:convert';

import '../core/application_logger.dart';
import '../core/media_url.dart';
import '../rust/api.dart' as frb;
import '../i18n/i18n.dart';
import '../core/json_safe.dart';
import 'package:xianyu_client_shared/plugin_engine_exceptions.dart';
import 'package:xianyu_client_shared/plugin_quality_rules.dart';

import 'plugin_models.dart';
import 'plugin_host_fallback.dart';
import 'plugin_store.dart';
import 'plugin_backup_import.dart' show lxSourceKeyForPlatform;

export 'package:xianyu_client_shared/plugin_engine_exceptions.dart';

part 'plugin_engine_auth_ban.dart';
part 'plugin_engine_quality.dart';
part 'plugin_engine_exceptions.dart';
part 'plugin_engine.ext1.dart';
part 'plugin_engine.ext2.dart';
part 'plugin_engine.ext3.dart';

class PluginEngine {
  final String dataDir;

  final PluginStore store;

  Future<Map<String, String>> Function(String pluginId)? userVarsProvider;

  final Set<String> _ready = {};

  final Map<String, Future<Map<String, dynamic>?>> _ensureLock = {};

  final Map<String, Map<String, dynamic>> _metadata = {};

  final Map<String, String> _aliases = {};

  // LX 插件自报更新（updateAlert）广播流；引擎随应用进程存活
  // ignore: close_sinks
  final StreamController<LxUpdateAlertPayload> _lxAlertController =
      StreamController<LxUpdateAlertPayload>.broadcast();

  static const Duration _lxUrlCacheTtl = Duration(minutes: 10);

  /// 用户在线音质的降级方向（'lower'/'higher'/'pause'）。由上层在启动时
  /// 注入，供「音源自报不支持某档位」时的档位挑选使用，避免插件引擎反向
  /// 依赖设置层。
  String lxFallbackBehavior = 'lower';

  // ==================== 服务端格式规则下发（plugin_format_rules） ====================
  // 优先用服务端规则判定 lx/baka_v2/歌曲级错误；未拉取或拉取失败回退内置实现。
  // rulesVersion 缓存：相同版本不重复拉取。
  String? formatRulesVersion;

  List<({String pattern, String? require})> _lxPatterns = const [];

  // baka v2 首行标记（服务端下发正则字符串，编译失败回退内置默认，
  // 对齐桌面端 pluginFormatRules.getBakaV2Marker/compileRulePattern）
  RegExp? _bakaV2MarkerRe;

  bool _formatRulesFetched = false;

  /// 规则拉取器由上层注入（plugin_provider 接 AccountApi.pluginFormatRules）。
  Future<Map<String, dynamic>?> Function()? formatRulesFetcher;

  final Map<
    String,
    ({
      String url,
      String type,
      Map<String, String>? headers,
      DateTime expiresAt,
    })
  >
  _lxUrlCache = {};

  final Map<String, Future<Map<String, dynamic>?>> _lxUrlInflight = {};

  static const int _requestTimeout = 30000;

  static const int _lyricTimeout = 8000;

  static const int _maxPluginSize = 2 * 1024 * 1024;

  String? normalizeQuality(dynamic raw) => PluginEngine.normalizeQualityKey(raw);

  List<String> get bakaQualityLadder => PluginEngine.qualityLadder;

  String pluginQualityString(String q) => PluginEngine.qualityKeyToPluginString(q);

  ResolvedMediaUrl? extractPlayableUrl(
    dynamic response, {
    String? requestedKey,
  }) => PluginEngine.extractMfPlayableUrl(response, requestedKey: requestedKey);

  bool isAuthFailure(String msg) => PluginEngine.isAuthFailureMessage(msg);

  String? bakaLegacyQuality(String q) => pluginBakaLegacyQuality(q);

  List<String> bakaQualityCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) => pluginBakaQualityCandidatesFallback(
    preferred,
    fallback,
    declaredKeys,
    ladder: qualityLadder,
  );

  PluginEngine(this.dataDir, this.store) {
    // 音质梯子/别名/legacy 映射从 Rust（Core music/quality）缓存一次，
    // 失败保留内置 fallback 常量。
    unawaited(
      guardFuture(
        ensurePluginQualityFromRust(),
        tag: 'lib/src/plugin/plugin_engine.dart:118',
      ),
    );
  }

  // ==================== 鉴权失效熔断 ====================
  // 实现见 plugin_engine_auth_ban.dart（顶层），薄别名维持原调用面；Map 与顶层共享同一对象。
  static final Map<String, DateTime> _authBannedUntil = pluginAuthBannedUntil;

  static final Map<String, int> _authFailStreak = pluginAuthFailStreak;

  static bool isAuthFailureMessage(String msg) =>
      _pluginIsAuthFailureMessage(msg);

  static bool _isAuthError(String msg) => isAuthFailureMessage(msg);

  static bool isAuthBanned(String pluginId) => _pluginIsAuthBanned(pluginId);

  static String _banWaitLabel(DateTime until) => _pluginBanWaitLabel(until);

  static void _markAuthFailure(String pluginId, String msg) =>
      _pluginMarkAuthFailure(pluginId, msg);

  // ==================== LX 请求协议 ====================

  static String lxQualityKeyFor(String q) => q == 'mgg' ? '128k' : q;

  // ==================== MusicFree 播放直链 ====================

  // 音质档位映射：实现见 plugin_engine_quality.dart（顶层），薄别名维持原调用面。
  // 数据源为 Rust（Core music/quality）缓存，失败回退内置常量，故不再是 const。
  static List<String> get qualityLadder => pluginQualityLadder;

  static String? _normalizeQualityKey(dynamic raw) =>
      _pluginNormalizeQualityKey(raw);

  static String? normalizeQualityKey(dynamic raw) =>
      _pluginNormalizeQualityKey(raw);

  static String qualityKeyToPluginString(String q) =>
      _pluginQualityKeyToPluginString(q);

  static String qualityKeyToMfQuality(String q) =>
      _pluginQualityKeyToMfQuality(q);

  static List<String> _musicFreeQualityCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) => _pluginMusicFreeQualityCandidates(preferred, fallback, declaredKeys);

  static Future<List<String>> _musicFreeNativeCandidates(
    String preferred,
    String fallback,
    Set<String> declaredKeys,
  ) => _pluginMusicFreeNativeCandidates(preferred, fallback, declaredKeys);

  static ResolvedMediaUrl? extractMfPlayableUrl(
    dynamic response, {
    String? requestedKey,
  }) {
    if (response == null) return null;
    bool notQqTrial(String url) => !isQqTrialMediaUrl(url);
    final requestedNorm = requestedKey == null
        ? null
        : _normalizeQualityKey(requestedKey);
    if (response is String) {
      return response.isNotEmpty &&
              response.length <= 2048 &&
              RegExp(r'^https?:').hasMatch(response) &&
              notQqTrial(response)
          ? ResolvedMediaUrl(url: response, quality: requestedNorm)
          : null;
    }
    if (response is Map) {
      final obj = jsonMap(response) ?? const <String, dynamic>{};
      final url = jsonNullableString(
        obj['url'] ?? obj['link'] ?? obj['playUrl'],
      );
      if (url != null &&
          url.isNotEmpty &&
          url.length <= 2048 &&
          RegExp(r'^https?:').hasMatch(url) &&
          notQqTrial(url)) {
        String? reported;
        final qField = obj['quality'] ?? obj['type'] ?? obj['actualQuality'];
        if (qField is String && qField.isNotEmpty) {
          reported = _normalizeQualityKey(qField);
        }
        final h = obj['headers'];
        final ekey = jsonNullableString(obj['ekey']);
        final cek = jsonNullableString(obj['cek']);
        return ResolvedMediaUrl(
          url: url,
          headers: jsonStringMap(h),
          quality: reported ?? requestedNorm,
          ekey: (ekey != null && ekey.isNotEmpty) ? ekey : null,
          cek: (cek != null && cek.isNotEmpty) ? cek : null,
        );
      }
    }
    return null;
  }
}
