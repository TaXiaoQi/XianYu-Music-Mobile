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
    for (final p in jsonList(data['lxPatterns'])) {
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
        RegExp(marker);
        _bakaV2MarkerSource = marker;
      } catch (_) {
        // 下发标记非法：保留内置默认
      }
    }
    final songPatterns = <String>[];
    for (final p in jsonList(data['songLevelErrorPatterns'])) {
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

  bool isLxPluginScript(String script) =>
      pluginScriptIsLx(script, lxPatterns: _lxPatterns);

  bool isAnimePluginScript(String script) => pluginScriptIsAnime(script);

  /// Baka V2 插件：脚本首行命中 baka v2 标记（服务端下发 bakaV2Marker
  /// 正则优先，非法回退内置默认），规则实现见共享包 plugin_engine_core。
  bool isBakaV2PluginScript(String script) => pluginScriptIsBakaV2(
    script,
    marker: _bakaV2MarkerSource,
  );

  Map<String, String> parseLxScriptInfo(String script) =>
      pluginParseLxScriptInfo(script);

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
