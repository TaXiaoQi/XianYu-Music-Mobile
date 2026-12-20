part of 'plugin_engine.dart';

extension PluginEnginePart1 on PluginEngine {
  /// LX 插件自报更新事件流（会话内按指纹去重由 UI 层负责）。
  Stream<LxUpdateAlertPayload> get lxUpdateAlertStream =>
      _lxAlertController.stream;

  void _emitLxUpdateAlerts(List<LxUpdateAlertPayload> alerts) {
    if (alerts.isEmpty || _lxAlertController.isClosed) return;
    for (final alert in alerts) {
      _lxAlertController.add(alert);
    }
  }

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
    if (bytes.length > PluginEngine._maxPluginSize) {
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
    if (bytes.length > PluginEngine._maxPluginSize) {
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
    int timeoutMs = PluginEngine._requestTimeout,
    Map<String, String>? userVars,
  }) async {
    final sandboxId = _resolveId(pluginId);
    if (!_ready.contains(sandboxId)) {
      throw PluginEngineException(
        tr('插件实例不存在: {pluginId}', {'pluginId': pluginId}),
      );
    }
    if (method == 'request' && PluginEngine.isAuthBanned(sandboxId)) {
      final until = PluginEngine._authBannedUntil[sandboxId];
      throw PluginEngineException(
        tr('音源鉴权失效已临时熔断（{wait}后自动重试）: {pluginId}', {
          'wait': until == null ? '稍后' : PluginEngine._banWaitLabel(until),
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
      if (method == 'request' && PluginEngine._isAuthError(err)) {
        PluginEngine._markAuthFailure(sandboxId, err);
      }
      throw PluginEngineException(err);
    }
    if (method == 'request') PluginEngine._authFailStreak[sandboxId] = 0;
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
}
