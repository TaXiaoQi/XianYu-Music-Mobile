part of 'plugin_engine.dart';

extension PluginEnginePart2 on PluginEngine {
  Future<dynamic> lxRequest(
    PluginSource source,
    String action,
    Map<String, dynamic> data, {
    int timeoutMs = PluginEngine._requestTimeout,
  }) => runPluginLxRequest(
    source: source,
    action: action,
    data: data,
    timeoutMs: timeoutMs,
    circuit: pluginEngineCircuit,
    ensureLoaded: () => ensureLoaded(source),
    call: call,
    isSongLevelError: isSongLevelError,
  );

  /// mf 协议歌曲条目归一化：rawData 展开、platform/title/artist/id 补齐。
  /// mf 与 baka 两条 arm 共用的宿主设施（本方法不含任何 baka 分支）。
  /// 实现统一收敛在 [normalizePluginMusicItem]，此处保留方法名兼容既有调用。
  Map<String, dynamic> prepareMusicItem(
    PluginSource source,
    Map<String, dynamic> songInfo,
  ) => normalizePluginMusicItem(source.name, songInfo);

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
        final norm = PluginEngine._normalizeQualityKey(dq);
        if (norm != null) declaredKeys.add(norm);
      }
    }

    return resolvePluginMusicFreeMediaUrl(
      pluginName: source.id,
      call: call,
      buildMusicItem: () => prepareMusicItem(source, songInfo),
      declaredKeys: declaredKeys,
      preferred: preferred,
      fallback: fallback,
      qualityCandidates: PluginEngine._musicFreeQualityCandidates,
      nativeCandidates: PluginEngine._musicFreeNativeCandidates,
      extractPlayableUrl: PluginEngine.extractMfPlayableUrl,
      isUnsupportedQualityError: isUnsupportedQualityError,
      isAuthFailure: PluginEngine.isAuthFailureMessage,
      logDebug: (msg) => AppLog.debug(
        'plugin',
        '[getMusicFreeUrl] ${source.name} $msg',
      ),
    );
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
      'type': PluginEngine.lxQualityKeyFor(quality),
      'musicInfo': songInfo,
    });
    if (response == null) return null;

    String? url;
    String type = quality;
    Map<String, String>? headers;
    if (response is String) {
      url = response;
    } else if (response is Map) {
      final obj = jsonMap(response) ?? const <String, dynamic>{};
      url = jsonNullableString(obj['url'] ?? obj['link'] ?? obj['playUrl']);
      if (obj['type'] != null) type = obj['type'].toString();
      final h = obj['headers'];
      headers = jsonStringMap(h);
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
    return pluginLxCacheSongIdFallback(songInfo, quality);
  }

  // ==================== kg 分档 hash（对齐桌面端 lxUrlResolver.withKgQualityHash） ====================

  Future<Map<String, dynamic>> _kgQualityHashSongInfo(
    Map<String, dynamic> songInfo,
    String quality,
  ) async {
    // core 单点（plugins::resolve_plan）；native 不可用回退共享 fallback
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
    return pluginKgQualityHashSongInfoFallback(songInfo, quality);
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
}
