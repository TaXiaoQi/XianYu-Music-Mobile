import 'dart:async';
import 'dart:convert';

import '../core/application_logger.dart';
import '../player/media_url.dart';
import '../rust/api.dart' as frb;
import '../i18n/i18n.dart';
import 'plugin_models.dart';
import 'plugin_host_fallback.dart';
import 'plugin_store.dart';
import 'plugin_backup_import.dart' show lxSourceKeyForPlatform;

part 'plugin_engine_auth_ban.dart';
part 'plugin_engine_quality.dart';
part 'plugin_engine_exceptions.dart';

class PluginEngine {
  final String dataDir;
  final PluginStore store;

  Future<Map<String, String>> Function(String pluginId)? userVarsProvider;

  final Set<String> _ready = {};

  final Map<String, Future<Map<String, dynamic>?>> _ensureLock = {};

  final Map<String, Map<String, dynamic>> _metadata = {};

  final Map<String, String> _aliases = {};

  // LX 插件自报更新（updateAlert）广播流
  final StreamController<LxUpdateAlertPayload> _lxAlertController =
      StreamController<LxUpdateAlertPayload>.broadcast();

  /// LX 插件自报更新事件流（会话内按指纹去重由 UI 层负责）。
  Stream<LxUpdateAlertPayload> get lxUpdateAlertStream =>
      _lxAlertController.stream;

  void _emitLxUpdateAlerts(List<LxUpdateAlertPayload> alerts) {
    if (alerts.isEmpty || _lxAlertController.isClosed) return;
    for (final alert in alerts) {
      _lxAlertController.add(alert);
    }
  }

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

  /// 应用服务端规则（plugin_format_rules data）。
  void applyFormatRules(Map<String, dynamic> data) {
    final version = data['rulesVersion']?.toString();
    if (version == null || version.isEmpty) return;
    formatRulesVersion = version;
    final lx = <({String pattern, String? require})>[];
    for (final p in (data['lxPatterns'] as List? ?? const [])) {
      if (p is Map && (p['pattern'] ?? '').toString().isNotEmpty) {
        final require = (p['require'] ?? '').toString();
        lx.add((
          pattern: p['pattern'].toString(),
          require: require.isEmpty ? null : require,
        ));
      }
    }
    if (lx.isNotEmpty) _lxPatterns = List.unmodifiable(lx);
    final marker = (data['bakaV2Marker'] ?? '').toString();
    if (marker.isNotEmpty) {
      try {
        _bakaV2MarkerRe = RegExp(marker);
      } catch (_) {
        // 下发标记非法：保留内置默认
      }
    }
    final songPatterns = <String>[];
    for (final p in (data['songLevelErrorPatterns'] as List? ?? const [])) {
      if (p is Map && (p['pattern'] ?? '').toString().isNotEmpty) {
        songPatterns.add(p['pattern'].toString());
      }
    }
    if (songPatterns.isNotEmpty) {
      pluginSongLevelErrorPatterns = List.unmodifiable(songPatterns);
    }
    _formatRulesFetched = true;
  }

  /// 服务端规则拉取（幂等；失败静默回退内置）。
  Future<void> ensureFormatRules() async {
    if (_formatRulesFetched || formatRulesFetcher == null) return;
    try {
      final data = await formatRulesFetcher!();
      if (data != null) applyFormatRules(data);
    } catch (_) {
      // 拉取失败：保留内置判定
    }
  }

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

  PluginEngine(this.dataDir, this.store) {
    // 音质梯子/别名/legacy 映射从 Rust（Core music/quality）缓存一次，
    // 失败保留内置 fallback 常量。
    unawaited(ensurePluginQualityFromRust());
  }

  String _resolveId(String pluginId) => _aliases[pluginId] ?? pluginId;

  bool isReady(String pluginId) => _ready.contains(_resolveId(pluginId));

  Map<String, dynamic>? metadataOf(String pluginId) =>
      _metadata[_resolveId(pluginId)];

  void linkAlias(String aliasId, String targetId) {
    if (aliasId.isEmpty || targetId.isEmpty || aliasId == targetId) return;
    if (!_ready.contains(targetId)) return;
    _aliases[aliasId] = targetId;
  }

  // ==================== 脚本格式检测 / 头信息解析 ====================

  bool isLxPluginScript(String script) {
    final trimmed = script.trim();

    final hasMusicFreeExport =
        RegExp(r'\bmodule\.exports\s*[.=]').hasMatch(trimmed) ||
        RegExp(r'\bexports\s*\.\s*default\s*=').hasMatch(trimmed);
    final hasMusicFreePlatform = RegExp(
      r"""\bplatform\s*[=:]\s*['"]""",
    ).hasMatch(trimmed);
    final hasMusicFreeSearch = RegExp(
      r"""\bsearch\s*[=:]\s*function|\.search\s*=\s*(async\s+)?\(""",
    ).hasMatch(trimmed);

    if (hasMusicFreeExport || (hasMusicFreePlatform && hasMusicFreeSearch)) {
      return false;
    }
    // 服务端下发规则优先（plugin_format_rules.lxPatterns，rulesVersion 缓存）
    if (_lxPatterns.isNotEmpty) {
      for (final r in _lxPatterns) {
        if (!RegExp(r.pattern).hasMatch(trimmed)) continue;
        if (r.require != null && !RegExp(r.require!).hasMatch(trimmed)) {
          continue;
        }
        return true;
      }
      return false;
    }
    if (RegExp(r'\blx\s*\.\s*(on|send)\s*\(').hasMatch(trimmed)) return true;
    if (RegExp(r'EVENT_NAMES\s*\.\s*request').hasMatch(trimmed)) return true;
    if (RegExp(r"""globalThis\s*\[\s*['"]lx['"]\s*]""").hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'globalThis\s*\.\s*lx\b').hasMatch(trimmed)) return true;
    if (RegExp(r'globalThis').hasMatch(trimmed) &&
        RegExp(r'\bEVENT_NAMES\b').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'SERVER_SCRIPT_CONFIG').hasMatch(trimmed)) return true;
    if (RegExp(
      r'\\u0053\\u0043\\u0052\\u0049\\u0050\\u0054\\u005f\\u004d\\u0044\\u0035',
    ).hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'\\u006c\\u0078').hasMatch(trimmed) &&
        RegExp(
          r'\\u0067\\u006c\\u006f\\u0062\\u0061\\u006c\\u0054\\u0068\\u0069\\u0073',
        ).hasMatch(trimmed)) {
      return true;
    }
    // 新一代 VM 加壳混淆插件（如 ikun 等加密音源）：脚本体被 VM 字节码
    // 完全隐藏，但头部保留明文模板常量 SCRIPT_MD5 / MUSIC_QUALITY
    if (RegExp(r'SCRIPT_MD5|MUSIC_QUALITY\s*=').hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  bool isAnimePluginScript(String script) =>
      RegExp(r"""["']animemusic\/1["']""").hasMatch(script);

  /// Baka V2 插件：脚本首行命中 baka v2 标记。标记按正则匹配（默认
  /// `^//\s*@baka-provider\s+2`，服务端下发 bakaV2Marker 正则字符串时以其
  /// 为准，非法回退默认）——桌面端 pluginFormatRules.isBakaV2PluginScript
  /// 同语义。此前按首行字面量全等判定：脚本首行多一个空格、或服务端下发
  /// 的正则字符串被拿来全等比较，都会把 baka v2 误判成 musicfree（#QQ音乐[T]
  /// 显示成 MF）。
  bool isBakaV2PluginScript(String script) {
    final markerRe = _bakaV2MarkerRe ?? RegExp(r'^//\s*@baka-provider\s+2');
    final body = script.trim();
    final nl = body.indexOf('\n');
    final first = (nl < 0 ? body : body.substring(0, nl)).trim();
    return markerRe.hasMatch(first);
  }

  Map<String, String> parseLxScriptInfo(String script) {
    final match = RegExp(r'^/\*[\S|\s]+?\*/').firstMatch(script);
    final result = <String, String>{};
    if (match == null) return result;
    final header = match.group(0)!;
    final rxp = RegExp(r'^\s?\*\s?@(\w+)\s(.+)$');
    for (final line in header.split(RegExp(r'\r?\n'))) {
      final m = rxp.firstMatch(line);
      if (m == null) continue;
      result[m.group(1)!] = m.group(2)!.trim();
    }
    return result;
  }

  // ==================== 加载 ====================

  Future<Map<String, dynamic>?> loadLx(
    String pluginId,
    String script, {
    Map<String, String>? scriptInfo,
  }) async {
    final bytes = utf8.encode(script);
    if (bytes.length > _maxPluginSize) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }
    if (script.trim().isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }

    final result = EngineLoadResult.fromJsonString(
      await frb.pluginEngineLoadLx(
        dataDir: dataDir,
        pluginId: pluginId,
        script: script,
        scriptInfoJson: jsonEncode(scriptInfo ?? {}),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      _ready.remove(pluginId);
      throw PluginEngineException(result.error ?? tr('LX 插件初始化失败'));
    }
    _ready.add(pluginId);
    _metadata[pluginId] = result.metadata ?? {};
    return result.metadata;
  }

  Future<Map<String, dynamic>?> loadMusicFree(
    String pluginId,
    String script, {
    Map<String, String>? userVars,
  }) async {
    final bytes = utf8.encode(script);
    if (bytes.length > _maxPluginSize) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }
    if (script.trim().isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }

    final result = EngineLoadResult.fromJsonString(
      await frb.pluginEngineLoadMusicfree(
        dataDir: dataDir,
        pluginId: pluginId,
        script: script,
        userVarsJson: jsonEncode(userVars ?? {}),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      _ready.remove(pluginId);
      throw PluginEngineException(result.error ?? tr('插件加载失败'));
    }
    _ready.add(pluginId);
    _metadata[pluginId] = result.metadata ?? {};
    return result.metadata;
  }

  Future<dynamic> call(
    String pluginId,
    String method,
    List<dynamic> args, {
    int timeoutMs = _requestTimeout,
    Map<String, String>? userVars,
  }) async {
    final sandboxId = _resolveId(pluginId);
    if (!_ready.contains(sandboxId)) {
      throw PluginEngineException(
        tr('插件实例不存在: {pluginId}', {'pluginId': pluginId}),
      );
    }
    if (method == 'request' && isAuthBanned(sandboxId)) {
      final until = _authBannedUntil[sandboxId];
      throw PluginEngineException(
        tr('音源鉴权失效已临时熔断（{wait}后自动重试）: {pluginId}', {
          'wait': until == null ? '稍后' : _banWaitLabel(until),
          'pluginId': sandboxId,
        }),
      );
    }
    final result = EngineCallResult.fromJsonString(
      await frb.pluginEngineCall(
        dataDir: dataDir,
        pluginId: sandboxId,
        method: method,
        argsJson: jsonEncode(_toCloneableArgs(args)),
        userVarsJson: userVars == null ? null : jsonEncode(userVars),
        timeoutMs: BigInt.from(timeoutMs),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      final err = result.error ?? tr('方法调用失败');
      if (method == 'request' && _isAuthError(err)) {
        _markAuthFailure(sandboxId, err);
      }
      throw PluginEngineException(err);
    }
    if (method == 'request') _authFailStreak[sandboxId] = 0;
    return result.data;
  }

  Future<Map<String, dynamic>?> ensureLoaded(PluginSource source) async {
    if (!source.enabled) return null;
    final id = _resolveId(source.id);
    if (_ready.contains(id)) return _metadata[id];

    final existing = _ensureLock[source.id];
    if (existing != null) return existing;

    final future = _doEnsureLoaded(source);
    _ensureLock[source.id] = future;
    try {
      return await future;
    } finally {
      _ensureLock.remove(source.id);
    }
  }

  Future<Map<String, dynamic>?> _doEnsureLoaded(PluginSource source) async {
    try {
      final script = await store.readScript(source.id);
      if (script == null || script.isEmpty) {
        AppLog.warn('plugin', '${source.name}(${source.id}) 脚本为空或不存在');
        return null;
      }
      final isLx = source.format == PluginFormat.lx;
      final info = isLx
          ? await loadLx(
              source.id,
              script,
              scriptInfo: parseLxScriptInfo(script),
            )
          : await loadMusicFree(
              source.id,
              script,
              userVars: await userVarsProvider?.call(source.id),
            );
      if (info != null) {
        AppLog.info(
          'plugin',
          '${source.name}(${source.id}) 加载成功 (${source.format.value})',
        );
      }
      if (info != null && info['id'] != null && info['id'] != source.id) {
        final newId = info['id'].toString();
        if (_ready.contains(newId)) {
          linkAlias(source.id, newId);
        }
      }
      return info;
    } catch (e) {
      AppLog.error('plugin', '${source.name}(${source.id}) 加载失败: $e');
      return null;
    }
  }

  // ==================== 可播放能力 ====================

  Future<bool> canPlayMusic(PluginSource source) async {
    if (!source.enabled) return false;
    try {
      final meta = await ensureLoaded(source);
      if (meta == null) return false;
      if (source.format.usesMfSandbox) {
        final methods = meta['_availableMethods'];
        return methods is List && methods.contains('getMediaSource');
      }
      final sources = meta['sources'];
      if (sources is! Map) return false;
      for (final v in sources.values) {
        if (v is! Map) continue;
        if (v['type'] is String && v['type'] != 'music') continue;
        final actions = v['actions'];
        if (actions is List && actions.contains('musicUrl')) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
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

  Future<dynamic> lxRequest(
    PluginSource source,
    String action,
    Map<String, dynamic> data, {
    int timeoutMs = _requestTimeout,
  }) async {
    if (!source.enabled) return null;
    final info = await ensureLoaded(source);
    if (info == null) {
      AppLog.warn('plugin', '[lxRequest] ${source.name}/$action 跳过：插件未加载或未启用');
      return null;
    }
    final platformKey = (data['source'] ?? '').toString();
    final qualityKey = (data['type'] ?? '').toString();
    // 确定性失败负缓存短路（仅 musicUrl：歌词/封面与音质阶梯无关，能力缺失
    // 不代表歌词也被拒）：封 IP/实例缺失（插件级）与平台/档位能力缺失
    // （组合级）在冷却窗口内重试注定同样失败，直接返回 null 让编排层
    // 换下一个兜底插件，不再逐档位逐插件空转
    if (action == 'musicUrl' &&
        (_pluginIsDeterministicBanned(source.id) ||
            _pluginIsCapabilityBanned(source.id, platformKey, qualityKey))) {
      AppLog.debug(
        'plugin',
        '[lxRequest] ${source.name}/$action 短路：失败冷却中 ($platformKey/$qualityKey)',
      );
      return null;
    }

    try {
      final response = await call(source.id, 'request', [
        {
          'source': data['source'],
          'action': action,
          'info': {
            'type': data['type'],
            'quality': data['type'],
            'musicInfo': data['musicInfo'],
          },
        },
      ], timeoutMs: timeoutMs);
      // 请求成功说明插件实例存活且链路可用：解除插件级确定性失败冷却
      _pluginClearDeterministicBan(source.id);
      AppLog.debug(
        'plugin',
        '[lxRequest] ${source.name}/$action source=${data['source']} type=${data['type']} 完成',
      );
      return response;
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      AppLog.warn('plugin', '[lxRequest] ${source.name}/$action 失败: $msg');
      // 失败记账（仅 musicUrl）：命中确定性/能力型特征才生效，60s 冷却内同请求短路
      if (action == 'musicUrl') {
        _pluginMarkDeterministicFailure(source.id, msg);
        _pluginMarkCapabilityFailure(source.id, platformKey, qualityKey, msg);
      }
      if (action == 'lyric' &&
          RegExp(
            r'action\s+not\s+support|not\s+support',
            caseSensitive: false,
          ).hasMatch(msg)) {
        return null;
      }
      if (action == 'musicUrl' && isSongLevelError(msg)) {
        throw LxSongLevelError(msg);
      }
      return null;
    }
  }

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

  /// mf 协议歌曲条目归一化：rawData 展开、platform/title/artist/id 补齐。
  /// mf 与 baka 两条 arm 共用的宿主设施（本方法不含任何 baka 分支）。
  Map<String, dynamic> prepareMusicItem(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) {
    final raw = songInfo['rawData'];
    final musicItem = raw is Map<String, dynamic>
        ? Map<String, dynamic>.from(raw)
        : Map<String, dynamic>.from(songInfo);
    if (musicItem['platform'] == null) {
      musicItem['platform'] = source.name;
    }
    if (!musicItem.containsKey('title') && songInfo.containsKey('name')) {
      musicItem['title'] = songInfo['name'];
    }
    if (!musicItem.containsKey('artist') && songInfo.containsKey('singer')) {
      musicItem['artist'] = songInfo['singer'];
    }
    if (!musicItem.containsKey('id') &&
        (((musicItem['id'] as dynamic)?.toString() ?? '').isEmpty) &&
        songInfo.containsKey('songmid')) {
      musicItem['id'] = songInfo['songmid'];
    }
    if (!musicItem.containsKey('songmid') && songInfo.containsKey('songmid')) {
      musicItem['songmid'] = songInfo['songmid'];
    }
    return musicItem;
  }

  Future<ResolvedMediaUrl?> getMusicFreeUrl(
    PluginSource source,
    Map<String, dynamic> songInfo, {
    String preferred = '320k',
    String fallback = 'lower',
  }) async {
    final loaded = await ensureLoaded(source);
    // 禁用/脚本缺失/加载失败时静默返回 null：若继续向下调 call 只会得到
    // 误导性的「插件实例不存在」，这里快速失败并给出真实原因
    if (loaded == null) {
      throw PluginEngineException(
        tr('插件未启用或加载失败: {name}', {'name': source.name}),
      );
    }
    final meta = metadataOf(source.id);
    final declaredRaw = meta?['supportedQualities'];
    final declaredKeys = <String>{};
    if (declaredRaw is List) {
      for (final dq in declaredRaw) {
        final norm = _normalizeQualityKey(dq);
        if (norm != null) declaredKeys.add(norm);
      }
    }

    final musicItem = prepareMusicItem(source, songInfo);

    final tryQs = _musicFreeQualityCandidates(
      preferred,
      fallback,
      declaredKeys,
    );
    var unsupportedQuality = false;
    for (final q in tryQs) {
      try {
        final response = await _callGetMediaSourceWithRetry(
          source.id,
          musicItem,
          q,
        );
        final url = extractMfPlayableUrl(response, requestedKey: q);
        if (url != null) return url;
      } catch (e) {
        final msg = e is PluginEngineException ? e.message : e.toString();
        if (isUnsupportedQualityError(msg)) unsupportedQuality = true;
        if (isAuthFailureMessage(msg)) rethrow;
      }
    }

    if (unsupportedQuality) {
      final tried = tryQs.toSet();
      for (final q in await _musicFreeNativeCandidates(
        preferred,
        fallback,
        declaredKeys,
      )) {
        if (tried.contains(q)) continue;
        try {
          final response = await _callGetMediaSourceWithRetry(
            source.id,
            musicItem,
            q,
          );
          final url = extractMfPlayableUrl(response, requestedKey: q);
          if (url != null) return url;
        } catch (e) {
          AppLog.debug(
            'plugin',
            '[getMusicFreeUrl] ${source.name} 备选音质 $q 失败: $e',
          );
        }
      }
    }
    return null;
  }

  Future<dynamic> _callGetMediaSourceWithRetry(
    String pluginId,
    Map<String, dynamic> musicItem,
    String q,
  ) async {
    try {
      return await call(pluginId, 'getMediaSource', [musicItem, q]);
    } catch (e) {
      final msg = e is PluginEngineException ? e.message : e.toString();
      if (isUnsupportedQualityError(msg)) rethrow;
      // 鉴权失效不重试，直接抛出
      if (isAuthFailureMessage(msg)) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      return call(pluginId, 'getMediaSource', [musicItem, q]);
    }
  }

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
      final obj = response.cast<String, dynamic>();
      final url = (obj['url'] ?? obj['link'] ?? obj['playUrl']) as String?;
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
        final ekey = obj['ekey'] as String?;
        final cek = obj['cek'] as String?;
        return ResolvedMediaUrl(
          url: url,
          headers: h is Map ? h.cast<String, String>() : null,
          quality: reported ?? requestedNorm,
          ekey: (ekey != null && ekey.isNotEmpty) ? ekey : null,
          cek: (cek != null && cek.isNotEmpty) ? cek : null,
        );
      }
    }
    return null;
  }

  Future<Map<String, dynamic>?> getMusicUrl(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    final mapped = lxSourceKeyForPlatform(sourceKey);
    final effectiveKey = mapped.isNotEmpty ? mapped : sourceKey;
    final response = await lxRequest(source, 'musicUrl', {
      'source': effectiveKey,
      'type': lxQualityKeyFor(quality),
      'musicInfo': songInfo,
    });
    if (response == null) return null;

    String? url;
    String type = quality;
    Map<String, String>? headers;
    if (response is String) {
      url = response;
    } else if (response is Map) {
      final obj = response.cast<String, dynamic>();
      url = (obj['url'] ?? obj['link'] ?? obj['playUrl']) as String?;
      if (obj['type'] != null) type = obj['type'].toString();
      final h = obj['headers'];
      if (h is Map) headers = h.cast<String, String>();
    }
    if (url == null ||
        url.isEmpty ||
        url.length > 2048 ||
        !RegExp(r'^https?:').hasMatch(url)) {
      AppLog.error(
        'plugin',
        '[musicUrl] ${source.name}/$sourceKey $quality 返回非法直链',
      );
      throw PluginEngineException('Invalid musicUrl response');
    }
    AppLog.info(
      'plugin',
      '[musicUrl] ${source.name}/$sourceKey $quality -> ${type == quality ? type : '$type(declared $quality)'}',
    );
    return {'type': type, 'url': url, 'headers': ?headers};
  }

  // ==================== LX 直链解析编排 ====================

  Future<String> _lxCacheSongId(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    // core 单点（plugins::resolve_plan，三端同口径）；native 不可用时回退
    // Dart 内置实现（测试环境）
    try {
      return await frb.pluginLxCacheSongId(
        songInfoJson: jsonEncode(songInfo),
        quality: quality,
      );
    } catch (e) {
      AppLog.debug('app', 'plugin_engine 忽略异常: $e');
    }
    final songmid = songInfo['songmid']?.toString() ?? '';
    switch (songInfo['source']?.toString() ?? '') {
      case 'kg':
        final types = songInfo['_types'];
        if (types is Map) {
          final entry = types[lxQualityKeyFor(quality)];
          final hash = entry is Map ? entry['hash'] : null;
          if (hash is String && hash.isNotEmpty) return hash;
        }
        final hash = songInfo['hash'];
        return hash is String && hash.isNotEmpty ? hash : songmid;
      case 'mg':
        final cid = songInfo['copyrightId'];
        return cid is String && cid.isNotEmpty ? cid : songmid;
      default:
        return songmid;
    }
  }

  // ==================== kg 分档 hash（对齐桌面端 lxUrlResolver.withKgQualityHash） ====================

  String _kgHashField(Map<String, dynamic> songInfo, String field) {
    final v = songInfo[field];
    return v is String ? v.trim() : '';
  }

  Future<Map<String, dynamic>> _kgQualityHashSongInfo(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    // core 单点（plugins::resolve_plan）；native 不可用回退 Dart 内置
    try {
      final out = await frb.pluginKgQualityHashSongInfo(
        songInfoJson: jsonEncode(songInfo),
        quality: quality,
      );
      final decoded = jsonDecode(out);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (e) {
      AppLog.debug('app', 'plugin_engine 忽略异常: $e');
    }
    return _kgQualityHashSongInfoDart(songInfo, quality);
  }

  /// Dart 内置兜底实现（core native 不可用时使用）
  Map<String, dynamic> _kgQualityHashSongInfoDart(
    Map<String, dynamic> songInfo,
    String quality,
  ) {
    String selected = '';
    final types = songInfo['_types'];
    if (types is Map) {
      final entry = types[lxQualityKeyFor(quality)];
      if (entry is Map) {
        final hash = entry['hash'];
        if (hash is String && hash.trim().isNotEmpty) selected = hash.trim();
      }
    }
    if (selected.isEmpty) {
      switch (quality) {
        case '320k':
          selected = _kgHashField(songInfo, '320hash');
          break;
        case 'flac':
          selected = _kgHashField(songInfo, 'sqhash');
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'SQFileHash');
          break;
        case 'flac24bit':
        case 'hires':
        case 'master':
        case 'vinyl':
        case 'dolby':
        case 'dts':
        case 'atmos':
        case 'atmos_plus':
        case 'atmos_pro':
          selected = _kgHashField(songInfo, 'ResFileHash');
          if (selected.isEmpty) {
            selected = _kgHashField(songInfo, 'origin_hash');
          }
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'sqhash');
          if (selected.isEmpty) selected = _kgHashField(songInfo, 'SQFileHash');
          break;
        default:
          // 128k/192k/mgg 走默认 hash，无需改写
          return songInfo;
      }
    }
    if (selected.isEmpty) return songInfo;

    final adapted = Map<String, dynamic>.of(songInfo);
    adapted['hash'] = selected;
    switch (quality) {
      case '128k':
      case '192k':
      case 'mgg':
        adapted['sqhash'] = null;
        adapted['ResFileHash'] = null;
        break;
      case '320k':
        adapted['320hash'] = selected;
        adapted['sqhash'] = null;
        adapted['ResFileHash'] = null;
        break;
      case 'flac':
        adapted['sqhash'] = selected;
        break;
      default:
        adapted['ResFileHash'] = selected;
        adapted['sqhash'] = selected;
    }
    return adapted;
  }

  Future<Map<String, dynamic>?> resolveLxUrl(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    final source = songInfo['source']?.toString() ?? '';
    // kg 源按请求档位改写 hash（扩展档走 ResFileHash 等，不再共用默认 hash）
    final effectiveSongInfo = source == 'kg'
        ? await _kgQualityHashSongInfo(songInfo, quality)
        : songInfo;
    final songId = await _lxCacheSongId(effectiveSongInfo, quality);
    if (source.isEmpty || songId.isEmpty) return null;
    final cacheKey = '$source/$songId/$quality';

    final cached = _lxUrlCache[cacheKey];
    if (cached != null) {
      if (cached.expiresAt.isAfter(DateTime.now())) {
        return {
          'type': cached.type,
          'url': cached.url,
          'headers': cached.headers,
        };
      }
      _lxUrlCache.remove(cacheKey);
    }

    final inflight = _lxUrlInflight[cacheKey];
    if (inflight != null) return inflight;

    final task = _resolveLxUrlInner(
      effectiveSongInfo,
      source,
      quality,
      cacheKey,
    );
    _lxUrlInflight[cacheKey] = task;
    try {
      return await task;
    } finally {
      if (identical(_lxUrlInflight[cacheKey], task)) {
        _lxUrlInflight.remove(cacheKey);
      }
    }
  }

  Future<Map<String, dynamic>?> _resolveLxUrlInner(
    Map<String, dynamic> songInfo,
    String source,
    String quality,
    String cacheKey,
  ) async {
    final sources = await store.loadSources();
    final lxPlugins = sources
        .where((p) => p.enabled && p.format == PluginFormat.lx)
        .toList();
    if (lxPlugins.isEmpty) return null;
    // 声明支持该音源的插件优先（候选计划 core 单点 plugins::resolve_plan，
    // 与 Watch/桌面同口径）；lx 协议 musicUrl 的 source 必须是插件声明
    // 支持的平台（musicfree 歌曲跨格式兜底会带来「汽水音乐」这类平台名），
    // 没有任何插件声明支持时逐插件请求只会收获「未开放平台」错误——
    // 直接放弃，不做注定失败的网络空转
    List<PluginSource> candidates;
    try {
      final planJson = await frb.pluginPlanMusicUrlResolve(
        pluginsJson: jsonEncode(
          lxPlugins
              .map(
                (p) => {
                  'id': p.id,
                  'name': p.name,
                  'format': p.format.name,
                  'enabled': p.enabled,
                  'sources': p.sources,
                },
              )
              .toList(),
        ),
        source: source,
      );
      final ids = (jsonDecode(planJson) as List)
          .map((e) => e is Map ? e['pluginId']?.toString() ?? '' : '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      candidates = ids
          .map((id) => lxPlugins.where((p) => p.id == id).firstOrNull)
          .whereType<PluginSource>()
          .toList();
    } catch (_) {
      candidates = const [];
    }
    if (candidates.isEmpty) {
      // native 不可用 / 计划为空：回退 Dart 内置过滤（语义与 core 一致）
      candidates = lxPlugins.where((p) => p.sources.contains(source)).toList();
    }
    if (candidates.isEmpty) return null;
    for (final plugin in candidates) {
      // 插件自报「不支持该档位」时改用它声明支持的档位重试一次：
      // 否则固定档位会被逐插件连续拒绝，白白等满每轮网络往返
      var effectiveQuality = quality;
      Map<String, dynamic>? result;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          result = await getMusicUrl(
            plugin,
            source,
            songInfo,
            effectiveQuality,
          );
        } on PluginEngineException catch (e) {
          if (attempt == 0 && isUnsupportedQualityError(e.message)) {
            final supported = await parseSupportedQualities(e.message);
            final pick = await pickSupportedQuality(
              quality,
              lxFallbackBehavior,
              supported,
            );
            if (pick != null && pick != effectiveQuality) {
              AppLog.info(
                'plugin',
                '[musicUrl] ${plugin.name} 不支持 $effectiveQuality，改用其声明档位 $pick',
              );
              effectiveQuality = pick;
              continue;
            }
          }
          rethrow;
        } catch (e) {
          if (attempt == 0 && isUnsupportedQualityError(e.toString())) {
            final supported = await parseSupportedQualities(e.toString());
            final pick = await pickSupportedQuality(
              quality,
              lxFallbackBehavior,
              supported,
            );
            if (pick != null && pick != effectiveQuality) {
              AppLog.info(
                'plugin',
                '[musicUrl] ${plugin.name} 不支持 $effectiveQuality，改用其声明档位 $pick',
              );
              effectiveQuality = pick;
              continue;
            }
          }
          rethrow;
        }
        break;
      }
      final url = result?['url'] as String?;
      if (result == null || url == null || url.isEmpty) continue;
      if (_lxUrlCache.length >= 500) {
        final now = DateTime.now();
        _lxUrlCache.removeWhere((_, e) => e.expiresAt.isBefore(now));
        while (_lxUrlCache.length >= 500) {
          _lxUrlCache.remove(_lxUrlCache.keys.first);
        }
      }
      _lxUrlCache[cacheKey] = (
        url: url,
        type: (result['type'] as String?) ?? effectiveQuality,
        headers: result['headers'] as Map<String, String>?,
        expiresAt: DateTime.now().add(_lxUrlCacheTtl),
      );
      return result;
    }
    return null;
  }

  Future<Map<String, dynamic>?> getLyric(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
  ) async {
    if (source.format.usesMfSandbox) {
      return getMusicFreeLyric(source, songInfo);
    }
    final response = await lxRequest(source, 'lyric', {
      'source': sourceKey,
      'musicInfo': songInfo,
    }, timeoutMs: _lyricTimeout);
    return _normalizeLyricResponse(response);
  }

  Future<Map<String, dynamic>?> getMusicFreeLyric(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) async {
    await ensureLoaded(source);
    if (songInfo.isEmpty) return null;
    final raw = songInfo['rawData'];
    final musicItem = raw is Map<String, dynamic>
        ? Map<String, dynamic>.from(raw)
        : Map<String, dynamic>.from(songInfo);
    if (musicItem['platform'] == null) {
      musicItem['platform'] = source.name;
    }
    if (!musicItem.containsKey('title') && songInfo.containsKey('name')) {
      musicItem['title'] = songInfo['name'];
    }
    if (!musicItem.containsKey('artist') && songInfo.containsKey('singer')) {
      musicItem['artist'] = songInfo['singer'];
    }
    if (!musicItem.containsKey('id') &&
        ((musicItem['id'] as dynamic)?.toString() ?? '').isEmpty &&
        songInfo.containsKey('songmid')) {
      musicItem['id'] = songInfo['songmid'];
    }
    try {
      final response = await call(source.id, 'getLyric', [
        musicItem,
      ], timeoutMs: _lyricTimeout);
      return _normalizeLyricResponse(response);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _normalizeLyricResponse(dynamic response) {
    if (response == null) return null;
    if (response is String) {
      final text = response.trim();
      return text.isEmpty
          ? null
          : {
              'lyric': text,
              'tlyric': null,
              'rlyric': null,
              'lxlyric': null,
              'yrc': null,
              'qrc': null,
              'eslrc': null,
            };
    }
    if (response is! Map) return null;
    final obj = response.cast<String, dynamic>();
    final lyric = _pickString([obj['lyric'], obj['rawLrc'], obj['lrc']]);
    final tlyric = _pickString([
      obj['tlyric'],
      obj['translation'],
      obj['translateLyric'],
    ]);
    final rlyric = _pickString([obj['rlyric'], obj['romanization']]);
    final lxlyric = _pickString([obj['lxlyric']]);
    final yrc = _pickString([obj['yrc']]);
    final qrc = _pickString([obj['qrc']]);
    final eslrc = _pickString([
      obj['eslrc'],
      obj['enhancedLrc'],
      obj['enh_lrc'],
    ]);
    if (lyric.isEmpty &&
        lxlyric.isEmpty &&
        yrc.isEmpty &&
        qrc.isEmpty &&
        eslrc.isEmpty) {
      return null;
    }
    return {
      'lyric': lyric,
      'tlyric': tlyric.isEmpty ? null : tlyric,
      'rlyric': rlyric.isEmpty ? null : rlyric,
      'lxlyric': lxlyric.isEmpty ? null : lxlyric,
      'yrc': yrc.isEmpty ? null : yrc,
      'qrc': qrc.isEmpty ? null : qrc,
      'eslrc': eslrc.isEmpty ? null : eslrc,
    };
  }

  Future<String?> getPic(
    PluginSource source,
    String sourceKey,
    Map<String, dynamic> songInfo,
  ) async {
    final response = await lxRequest(source, 'pic', {
      'source': sourceKey,
      'musicInfo': songInfo,
    });
    if (response is! String ||
        response.isEmpty ||
        response.length > 2048 ||
        !RegExp(r'^https?:').hasMatch(response)) {
      return null;
    }
    return response;
  }

  // ==================== 搜索 ====================

  Future<List<PluginSearchResult>> searchInPlugin(
    PluginSource source,
    String sourceKey,
    String keyword, {
    // LX 宿主按 30/页翻页拼取，90 ≈ 3 页：单请求大 pagesize 会被上游截断
    int limit = 90,
  }) async {
    return lxHostSearchFallback(source, sourceKey, keyword, limit: limit);
  }

  // ==================== 生命周期 ====================

  Future<void> destroy(String pluginId) async {
    final id = _resolveId(pluginId);
    _ready.remove(id);
    _metadata.remove(id);
    _aliases.removeWhere((k, v) => k == pluginId || v == id);
    try {
      await frb.pluginEngineDestroy(dataDir: dataDir, pluginId: id);
    } catch (e) {
      AppLog.warn('plugin', '销毁插件实例失败($id): $e');
    }
  }

  Future<void> destroyAll() async {
    _ready.clear();
    _metadata.clear();
    _aliases.clear();
    try {
      await frb.pluginEngineDestroyAll(dataDir: dataDir);
    } catch (e) {
      AppLog.warn('plugin', '批量销毁插件实例失败: $e');
    }
  }

  // ==================== 工具 ====================

  void _emitLogs(List<EngineLog> logs) {
    for (final entry in logs) {
      switch (entry.level) {
        case 'error':
          AppLog.error('plugin', '[plugin:js] ${entry.message}');
        case 'warn':
          AppLog.warn('plugin', '[plugin:js] ${entry.message}');
        default:
          AppLog.debug('plugin', '[plugin:js] ${entry.message}');
      }
    }
  }

  List<dynamic> _toCloneableArgs(List<dynamic> args) {
    return args.map((arg) {
      if (arg == null) return arg;
      if (arg is String || arg is num || arg is bool) return arg;
      try {
        return jsonDecode(jsonEncode(arg));
      } catch (_) {
        return null;
      }
    }).toList();
  }

  String _pickString(List<dynamic> values) {
    for (final v in values) {
      if (v is String && v.isNotEmpty) return v;
    }
    return '';
  }
}
