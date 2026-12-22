import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../plugin/plugin_backup_import.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_dispatch.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../core/media_url.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

extension PlayerNotifierSourceSwitchPart2 on PlayerNotifier {
  Future<bool> switchViaSiblingPlatform(QueueItem item) async {
    ResolvedMediaUrl? hit;
    Map<String, dynamic>? healedJson;
    try {
      final json = item.onlineSongJson;
      if (json == null || json.isEmpty) return false;
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      final pluginId = jsonNullableString(songJson['pluginId']);
      final format = jsonString(songJson['format'], 'lx');
      final sourceKey = jsonString(songJson['source']);
      final musicInfo =
          jsonMap(songJson['musicInfo']) ?? const <String, dynamic>{};
      if (pluginId == null || pluginId.isEmpty) return false;
      if (state.current?.path != item.path) return false;

      final engine = await stateRef.read(pluginEngineProvider.future);
      final preferred =
          stateRef.read(settingsProvider).valueOrNull?.onlineDefaultQuality ??
          '320k';

      var labelOverride = _songPlatformLabel(format, sourceKey, musicInfo);
      if (labelOverride.trim().isEmpty) {
        labelOverride = await platformLabelFromPluginMeta(engine, pluginId);
        if (labelOverride.isNotEmpty) {
          AppLog.info('autoswitch', 'musicInfo 无平台标签，回退插件元数据: $labelOverride');
        }
      }
      final override = labelOverride.trim().isEmpty ? null : labelOverride;

      hit = await _resolveViaSiblingPlugin(
        failedId: pluginId,
        format: format,
        sourceKey: sourceKey,
        musicInfo: musicInfo,
        quality: preferred,
        itemPath: item.path,
        engine: engine,
        platformLabelOverride: override,
      );

      if (hit == null) {
        final sources = await engine.store.loadSources();
        final healed = await _crossFormatHeal(
          pluginId,
          format,
          sourceKey,
          musicInfo,
          sources,
          engine,
          platformLabelOverride: override,
        );
        if (healed != null) {
          final (plugin, newJson) = healed;
          final newFormat = jsonNullableString(newJson['format']) ?? format;
          final newSourceKey =
              jsonNullableString(newJson['source']) ?? sourceKey;
          final newMusicInfo = jsonMap(newJson['musicInfo']) ?? musicInfo;
          if (usesMfSandboxValue(newFormat)) {
            hit = await pluginGetMediaUrl(
              engine,
              plugin,
              newMusicInfo,
              preferred: preferred,
              fallback: 'pause',
            );
          } else {
            final r = await engine.getMusicUrl(
              plugin,
              newSourceKey,
              newMusicInfo,
              preferred,
            );
            final url = jsonNullableString(r?['url']);
            hit = (r != null && PlayerNotifier.isPlayableUrl(url))
                ? ResolvedMediaUrl(
                    url: url!,
                    headers: jsonStringMap(r['headers']),
                    quality: preferred,
                  )
                : null;
          }
          if (hit != null) healedJson = newJson;
        }
      }
      if (hit == null) return false;
      // 兄弟插件/跨格式治愈解析耗时数秒，用户可能已切歌
      if (state.current?.path != item.path) return false;

      if (healedJson != null) {
        _applyCrossFormatHealToState(
          itemPath: item.path,
          pluginId: jsonNullableString(healedJson['pluginId']) ?? pluginId,
          newOnlineSongJson: jsonEncode(healedJson),
          newSource: jsonNullableString(healedJson['source']) ?? sourceKey,
          newOnlineInfoJson: jsonEncode(healedJson['musicInfo'] ?? musicInfo),
        );
      }

      state = state.copyWith(
        isPlaying: false,
        resolving: false,
        position: 0,
        error: null,
      );
      skipDepth = 0;
      try {
        await startOnlineUrl(
          hit.url,
          headers: hit.headers,
          item: item,
          ekey: hit.ekey,
          cek: hit.cek,
        );
      } catch (_) {
        // 换源直链播放失败：标记提供者，下一轮换源跳过它避免死循环
        _markPluginUrlFailed(lastSiblingHitPluginId);
        return false;
      }
      state = state.copyWith(resolving: false, error: null);
      statsReporter.resetCounters();
      statsReporter.recordRecentPlay(item);
      statsReporter.recordHistory(item);
      statsReporter.reportBehavior(item, 'play', 0);
      statsReporter.noteTrackStart();
      syncToSystemMediaSession();
      showPlaybackToast(tr('播放失败，已自动切换音源重播'));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<ResolvedMediaUrl?> resolvePluginUrl(
    Map<String, dynamic> songJson,
    String quality, {
    String itemPath = '',
  }) async {
    try {
      final pluginId = jsonNullableString(songJson['pluginId']);
      var sourceKey = jsonString(songJson['source']);
      var musicInfo =
          jsonMap(songJson['musicInfo']) ?? const <String, dynamic>{};
      var format = jsonString(songJson['format'], 'lx');
      if (pluginId == null || pluginId.isEmpty) return null;

      final engine = await stateRef.read(pluginEngineProvider.future);
      final sources = await engine.store.loadSources();
      final staleUrl = musicInfo['url'];
      if (staleUrl is String && staleUrl.startsWith('http')) {
        musicInfo.remove('url');
      }
      var source = sources.where((s) => s.id == pluginId).toList();
      if (source.isEmpty) {
        // 插件更新换 sha256 id 后行内仍是旧 pluginId：沿别名表换算
        // 再匹配，免走启发式修复（行缺 source 键时启发式必然失败）
        final aliases = await engine.store.loadAliases();
        var cur = pluginId;
        for (var i = 0; i < 8 && aliases[cur] != null; i++) {
          cur = aliases[cur]!;
          source = sources.where((s) => s.id == cur).toList();
          if (source.isNotEmpty) break;
        }
      }
      var labelOverride = _songPlatformLabel(format, sourceKey, musicInfo);
      if (labelOverride.trim().isEmpty) {
        labelOverride = await platformLabelFromPluginMeta(engine, pluginId);
      }
      final override = labelOverride.trim().isEmpty ? null : labelOverride;
      if (source.isEmpty) {
        final healed = _findHealedPlugin(
          sources,
          format,
          sourceKey,
          musicInfo,
          platformLabelOverride: override,
        );
        if (healed == null) {
          final healedCross = await _crossFormatHeal(
            pluginId,
            format,
            sourceKey,
            musicInfo,
            sources,
            engine,
            platformLabelOverride: override,
          );
          if (healedCross == null) {
            AppLog.warn(
              'player',
              '[resolvePluginUrl] 插件不在列表且无法修复 pluginId=$pluginId format=$format source=$sourceKey',
            );
            return null;
          }
          source = [healedCross.$1];
          final newFormat =
              jsonNullableString(healedCross.$2['format']) ?? format;
          final newSource =
              jsonNullableString(healedCross.$2['source']) ?? sourceKey;
          final newMusicInfo =
              jsonMap(healedCross.$2['musicInfo']) ?? musicInfo;
          format = newFormat;
          sourceKey = newSource;
          musicInfo = newMusicInfo;
          final newOnlineSongJson = jsonEncode(healedCross.$2);
          final newOnlineInfoJson = jsonEncode(newMusicInfo);
          _applyCrossFormatHealToState(
            itemPath: itemPath,
            pluginId: healedCross.$1.id,
            newOnlineSongJson: newOnlineSongJson,
            newSource: newSource,
            newOnlineInfoJson: newOnlineInfoJson,
          );
        } else {
          source = [healed];
        }
      }

      // 存量导入歌单的 songJson 缺顶层 source：LX 聚合源取链依赖平台键，
      // 缺了插件必报「无支持的音乐平台」。曲目 platform/source 归一化优先，
      // 仍无则按插件声明平台逐个兜底（错误平台在插件侧秒拒，无网络消耗）
      var platformCandidates = <String>[];
      if (!usesMfSandboxValue(format)) {
        final mapped = lxSourceKeyForPlatform(sourceKey);
        if (mapped.isNotEmpty) {
          platformCandidates = [mapped];
        } else {
          platformCandidates = {
            for (final v in [
              musicInfo['source']?.toString() ?? '',
              musicInfo['platform']?.toString() ?? '',
            ])
              lxSourceKeyForPlatform(v),
          }.toList()..remove('');
          if (platformCandidates.isEmpty && source.isNotEmpty) {
            platformCandidates = source.first.sources.toList();
          }
        }
        if (platformCandidates.isNotEmpty) sourceKey = platformCandidates.first;
      }

      ResolvedMediaUrl? resolved;
      if (usesMfSandboxValue(format)) {
        resolved = await pluginGetMediaUrl(
          engine,
          source.first,
          musicInfo,
          preferred: quality,
          fallback: 'pause',
        ).timeout(const Duration(seconds: 8));
      } else {
        final candidates = platformCandidates.isEmpty
            ? <String>[sourceKey]
            : platformCandidates;
        for (final cand in candidates) {
          final Map<String, dynamic>? result;
          try {
            result = await engine
                .getMusicUrl(source.first, cand, musicInfo, quality)
                .timeout(const Duration(seconds: 8));
          } catch (e) {
            AppLog.debug(
              'player',
              '[resolvePluginUrl] 平台 $cand q=$quality 取链失败: $e',
            );
            continue;
          }
          final url = jsonNullableString(result?['url']);
          if (result != null && PlayerNotifier.isPlayableUrl(url)) {
            final h = result['headers'];
            final reportedRaw = result['type'];
            final reportedQuality = reportedRaw is String
                ? PluginEngine.normalizeQualityKey(reportedRaw)
                : null;
            resolved = ResolvedMediaUrl(
              url: url!,
              headers: jsonStringMap(h),
              quality: reportedQuality ?? quality,
            );
            break;
          }
        }
      }
      if (resolved != null) return resolved;
      return null;
    } catch (e) {
      // 静默吞掉会让「插件被禁用/加载失败/插件被删」在日志里完全不可见，
      // 只剩上层重搜换源兜底在空转——至少留一条指向真实原因的记录
      AppLog.warn(
        'player',
        '[resolvePluginUrl] ${songJson['pluginId']} q=$quality 解析失败: $e',
      );
      return null;
    }
  }

  String _songPlatformLabel(
    String format,
    String sourceKey,
    Map<String, dynamic> musicInfo,
  ) {
    if (format == 'lx') return sourceKey;
    final v = musicInfo['platform'] ?? musicInfo['source'] ?? sourceKey;
    return v?.toString() ?? '';
  }

  Future<String> platformLabelFromPluginMeta(
    PluginEngine engine,
    String pluginId,
  ) async {
    try {
      final sources = await engine.store.loadSources();
      final src = sources.where((s) => s.id == pluginId).toList();
      if (src.isEmpty) return '';
      final meta = await engine.ensureLoaded(src.first);
      for (final k in const ['platform', 'pluginName', 'name']) {
        final v = meta?[k]?.toString() ?? '';
        if (v.trim().isNotEmpty) return v.trim();
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  /// 近期「URL 播放失败」的插件标记与兄弟换源排除逻辑。
  /// 存储字段（_urlFailedPlugins/_lastSiblingHitPluginId）在主类中声明。

  void _markPluginUrlFailed(String pluginId) {
    if (pluginId.isEmpty) return;
    urlFailedPlugins[pluginId] = DateTime.now();
  }

  bool _isPluginUrlFailed(String pluginId) {
    final t = urlFailedPlugins[pluginId];
    if (t == null) return false;
    if (DateTime.now().isBefore(t.add(const Duration(minutes: 10)))) {
      return true;
    }
    urlFailedPlugins.remove(pluginId);
    return false;
  }

  Future<ResolvedMediaUrl?> _resolveViaSiblingPlugin({
    required String failedId,
    required String format,
    required String sourceKey,
    required Map<String, dynamic> musicInfo,
    required String quality,
    required String itemPath,
    required PluginEngine engine,
    String? platformLabelOverride,
  }) async {
    try {
      final pluginFormat = PluginFormat.fromValue(format);
      var platformLabel = _songPlatformLabel(format, sourceKey, musicInfo);
      if (platformLabel.trim().isEmpty &&
          platformLabelOverride != null &&
          platformLabelOverride.trim().isNotEmpty) {
        platformLabel = platformLabelOverride;
      }
      final sources = await engine.store.loadSources();
      final candidates = listEnabledPluginsForPlatform(
        platformLabel: platformLabel,
        installedPlugins: sources,
        format: pluginFormat,
        excludeId: failedId,
      ).take(3).toList();
      final fresh = candidates.where((p) => !_isPluginUrlFailed(p.id)).toList();
      final usable = fresh.isNotEmpty ? fresh : candidates;
      AppLog.info(
        'autoswitch',
        '兄弟插件换源 label=$platformLabel failedId=$failedId candidates=${candidates.length} 可用=${usable.length}',
      );
      for (final plugin in usable) {
        final ResolvedMediaUrl? hit;
        if (plugin.format.usesMfSandbox) {
          hit = await pluginGetMediaUrl(
            engine,
            plugin,
            musicInfo,
            preferred: quality,
            fallback: 'pause',
          ).timeout(const Duration(seconds: 8));
        } else {
          final lxKey = lxSourceKeyForPlatform(platformLabel);
          final lxSupported =
              plugin.sources.isEmpty || plugin.sources.contains(lxKey);
          if (lxKey.isEmpty || !lxSupported) {
            continue;
          }
          final result = await engine
              .getMusicUrl(plugin, lxKey, musicInfo, quality)
              .timeout(const Duration(seconds: 8));
          final url = jsonNullableString(result?['url']);
          hit = (result != null && PlayerNotifier.isPlayableUrl(url))
              ? ResolvedMediaUrl(
                  url: url!,
                  headers: jsonStringMap(result['headers']),
                  quality: quality,
                )
              : null;
        }
        if (hit == null) {
          continue;
        }
        lastSiblingHitPluginId = plugin.id;
        return hit;
      }
      lastSiblingHitPluginId = '';
      return null;
    } catch (e) {
      return null;
    }
  }

  PluginSource? _findHealedPlugin(
    List<PluginSource> sources,
    String format,
    String sourceKey,
    Map<String, dynamic> musicInfo, {
    String? platformLabelOverride,
  }) {
    final pluginFormat = PluginFormat.fromValue(format);
    var platform = _songPlatformLabel(format, sourceKey, musicInfo);
    if (platform.trim().isEmpty &&
        platformLabelOverride != null &&
        platformLabelOverride.trim().isNotEmpty) {
      platform = platformLabelOverride;
    }
    if (platform.trim().isEmpty) return null;
    return findPluginForPlatform(
      platformLabel: platform,
      installedPlugins: sources,
      format: pluginFormat,
    );
  }

  Future<(PluginSource, Map<String, dynamic>)?> _crossFormatHeal(
    String pluginId,
    String format,
    String sourceKey,
    Map<String, dynamic> musicInfo,
    List<PluginSource> sources,
    PluginEngine engine, {
    String? platformLabelOverride,
  }) async {
    final pluginFormat = PluginFormat.fromValue(format);
    var platformLabel = _songPlatformLabel(format, sourceKey, musicInfo);
    if (platformLabel.trim().isEmpty &&
        platformLabelOverride != null &&
        platformLabelOverride.trim().isNotEmpty) {
      platformLabel = platformLabelOverride;
    }
    if (platformLabel.trim().isEmpty) return null;

    final title = (musicInfo['name'] ?? musicInfo['title'] ?? '')
        .toString()
        .trim();
    final artist = (musicInfo['singer'] ?? musicInfo['artist'] ?? '')
        .toString()
        .trim();
    if (title.isEmpty) return null;

    final cacheKey = '$pluginId|$title|$artist';
    final cached = crossFormatHealCache[cacheKey];
    if (cached != null) {
      final cachedSource = sources
          .where((s) => s.id == cached['pluginId'])
          .toList();
      if (cachedSource.isNotEmpty) return (cachedSource.first, cached);
      crossFormatHealCache.remove(cacheKey);
    }

    final cross = findPluginForPlatform(
      platformLabel: platformLabel,
      installedPlugins: sources,
      format: pluginFormat,
      allowCrossFormat: true,
    );
    if (cross == null) return null;
    if (cross.format == pluginFormat) return null;

    final keyword = artist.isEmpty ? title : '$title $artist';
    try {
      final PluginSearchResult? match;
      if (cross.format.usesMfSandbox) {
        final catalog = PluginCatalogService(engine, sources);
        final results = await catalog.searchMusic(cross, keyword, limit: 10);
        match = _pickBestSearchMatch(results, title, artist);
      } else {
        final lxKey = _lxSourceKeyForPlatform(platformLabel, cross);
        final results = await engine.searchInPlugin(
          cross,
          lxKey,
          keyword,
          limit: 10,
        );
        match = _pickBestSearchMatch(results, title, artist);
      }
      if (match == null) return null;

      final newSongJson = cross.format.usesMfSandbox
          ? {
              'pluginId': cross.id,
              'format': cross.format.value,
              'musicInfo': match.toJson(),
            }
          : {
              'pluginId': cross.id,
              'format': 'lx',
              'source': match.source,
              'musicInfo': match.toJson(),
            };
      crossFormatHealCache[cacheKey] = newSongJson;
      if (crossFormatHealCache.length > 64) {
        crossFormatHealCache.remove(crossFormatHealCache.keys.first);
      }
      return (cross, newSongJson);
    } catch (e) {
      return null;
    }
  }
}

extension PlayerNotifierSourceSwitchPart3 on PlayerNotifier {
  void _applyCrossFormatHealToState({
    required String itemPath,
    required String pluginId,
    required String newOnlineSongJson,
    required String newSource,
    required String newOnlineInfoJson,
  }) {
    final cur = state.current;
    if (cur != null && cur.path == itemPath) {
      final curOnline = cur.onlineSongJson;
      if (curOnline != null && curOnline.contains('"pluginId":"$pluginId"')) {
        return;
      }
    }
    final updated = cur?.path == itemPath
        ? cur!.copyWithOnlineSource(
            onlineSongJson: newOnlineSongJson,
            source: newSource,
            onlineInfoJson: newOnlineInfoJson,
          )
        : cur;
    final queue = state.queue.map((q) {
      if (q.path != itemPath) return q;
      return q.copyWithOnlineSource(
        onlineSongJson: newOnlineSongJson,
        source: newSource,
        onlineInfoJson: newOnlineInfoJson,
      );
    }).toList();
    state = state.copyWith(current: updated, queue: queue);
  }

  PluginSearchResult? _pickBestSearchMatch(
    List<PluginSearchResult> results,
    String title,
    String artist,
  ) {
    if (results.isEmpty) return null;
    for (final r in results) {
      if (PlayerNotifier.matchOnlineTitle(title, r.name)) return r;
    }
    return results.first;
  }

  String _lxSourceKeyForPlatform(String platformLabel, PluginSource plugin) {
    final lxKey = lxSourceKeyForPlatform(platformLabel);
    for (final s in plugin.sources) {
      if (s == lxKey) return s;
    }
    return lxKey.isNotEmpty
        ? lxKey
        : (plugin.sources.isNotEmpty ? plugin.sources.first : 'default');
  }
}
