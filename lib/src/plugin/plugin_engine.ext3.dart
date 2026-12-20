part of 'plugin_engine.dart';

extension PluginEnginePart3 on PluginEngine {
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
      final ids = jsonList(jsonDecode(planJson))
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
      final url = jsonNullableString(result?['url']);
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
        type: jsonString(result['type'], effectiveQuality),
        headers: jsonStringMap(result['headers']),
        expiresAt: DateTime.now().add(PluginEngine._lxUrlCacheTtl),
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
    }, timeoutMs: PluginEngine._lyricTimeout);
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
      ], timeoutMs: PluginEngine._lyricTimeout);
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
    final obj = jsonMap(response) ?? const <String, dynamic>{};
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
