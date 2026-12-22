import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../core/json_safe.dart';
import '../core/settings.dart';
import '../plugin/baka_plugin_manager.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_provider.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import 'audio_head_cache.dart';
import 'audio_proxy_server.dart';
import '../core/media_url.dart';
import '../core/online_quality_probe.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

extension PlayerNotifierQuality on PlayerNotifier {
  Future<void> prewarmOnlineSizes(QueueItem item) async {
    // 真实体积探测关闭时零预热：起播仅解析当前档，弹层打开再按需补
    if (!(stateRef.read(settingsProvider).valueOrNull?.showRealQualitySizes ??
        false)) {
      return;
    }
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json == null || json.isEmpty) return;
    String key;
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      key = songProbeKey(songJson, item);
    } catch (_) {
      return;
    }
    if (!prewarmKeys.add(key)) return;
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        buildResolveCallback(songJson, item),
      );
      final declared = await _declaredQualities(songJson);
      final targets = declared.isNotEmpty
          ? kQualityLadder.reversed.where(declared.contains).toList()
          : kQualityLadder.reversed
                .where(
                  (q) => isLosslessQuality(q) || q == '320k' || q == '128k',
                )
                .toList();
      await Future.wait(
        targets.map(probe.probe).toList(),
      ).timeout(const Duration(seconds: 30));
      await qualitySizes();
    } catch (_) {
      prewarmKeys.remove(key);
    }
  }

  String shortResolveReason(String raw) {
    if (raw.contains('熔断')) return '音源熔断中，稍后自动重试';
    if (raw.contains('鉴权') || raw.contains('卡密') || raw.contains('不支持')) {
      return '音源鉴权失败';
    }
    if (raw.contains('人机验证')) return '音源触发人机验证，请稍后重试';
    if (raw.contains('超时') || raw.toLowerCase().contains('timeout')) {
      return '音源请求超时';
    }
    if (raw.contains('rate') || raw.contains('限') || raw.contains('429')) {
      return '音源请求被限流';
    }
    // 品质档位探明无结果：把内部档位名翻成用户可读的音质名，
    // 避免出现「Bad state: flac24bit: 无结果」这类原始报错
    if (raw.contains('无结果') || raw.contains('直链预检不可播')) {
      final q = raw.split(':').first.trim();
      if (q.isEmpty) {
        return tr('音源暂无可播放的音质，请尝试其他音质或更换音源');
      }
      return tr('音源暂无{q}音质可播放，请尝试其他音质或更换音源', {'q': _qualityDisplayName(q)});
    }
    final s = raw.trim();
    return s.length > 24 ? '${s.substring(0, 24)}…' : s;
  }

  String _qualityDisplayName(String q) {
    final names = {
      'mgg': tr('无密损音质'),
      '128k': '128K',
      '192k': '192K',
      '320k': '320K',
      'flac': tr('无损'),
      'flac24bit': tr('无损 24bit'),
      'hires': 'Hi-Res',
      'vinyl': tr('黑胶'),
      'dolby': tr('杜比全景声'),
      'dts': tr('DTS音质'),
      'atmos': tr('臻品全景声'),
      'atmos_plus': tr('臻品全空间声'),
      'atmos_pro': tr('臻品全景声 916'),
      'master': tr('臻品母带'),
    };
    return names[q] ?? q;
  }

  String songProbeKey(Map<String, dynamic> songJson, QueueItem item) {
    final pid = songJson['pluginId'];
    final src = songJson['source'];
    // 歌曲唯一键：优先平台歌曲 ID（songmid/id/hash）——songJson 顶层没有
    // ID（在 musicInfo 内），旧实现取不到就回退歌名，导致同名不同歌手的
    // 歌共用同一探针缓存（registry 按 key 存 SongQualityProbe），后点的
    // 歌全播放第一首的解析结果（用户实测）。ID 缺失时回退 musicInfo
    // 内容哈希（逐曲唯一），杜绝按歌名碰撞
    final info = songJson['musicInfo'];
    final mid =
        songJson['songmid'] ??
        songJson['id'] ??
        (info is Map<String, dynamic>
            ? (info['songmid'] ?? info['id'] ?? info['hash'])
            : null);
    final key =
        mid ??
        (info is Map<String, dynamic> && info.isNotEmpty
            ? 'mi:${sha256.convert(utf8.encode(jsonEncode(info))).toString().substring(0, 16)}'
            : item.title);
    if (pid != null) {
      return 'plugin:$pid:$key';
    }
    return 'lx:$src:$key';
  }

  Future<List<String>> _declaredQualities(Map<String, dynamic> songJson) async {
    final out = <String>{};
    final pid = songJson['pluginId'];
    if (pid is String && pid.isNotEmpty) {
      final musicInfo = songJson['musicInfo'];
      if (musicInfo is Map) {
        final types = musicInfo['_types'];
        if (types is Map) {
          for (final k in types.keys) {
            final norm = PluginEngine.normalizeQualityKey(k);
            if (norm != null) out.add(norm);
          }
        }
      }
      if (out.isEmpty) {
        try {
          final engine = stateRef.read(pluginEngineProvider).valueOrNull;
          final meta = engine?.metadataOf(pid);
          final raw = meta?['supportedQualities'];
          AppLog.debug(
            'quality',
            '[quality] declared pid=$pid meta=${meta == null ? 'null' : 'ok'} '
                'supportedQualities=$raw',
          );
          if (raw is List) {
            for (final dq in raw) {
              final norm = PluginEngine.normalizeQualityKey(dq);
              if (norm != null) out.add(norm);
            }
          }
        } catch (_) {
          // 读取失败按默认值处理
        }
      }
      if (out.isEmpty) {
        out.addAll(const {'128k', '320k', 'flac'});
      }
    } else {
      final types = songJson['_types'];
      if (types is Map) {
        for (final k in types.keys) {
          final norm = PluginEngine.normalizeQualityKey(k);
          if (norm != null) out.add(norm);
        }
      }
    }
    final result = kQualityLadder.where(out.contains).toList();
    AppLog.debug(
      'quality',
      '[quality] _declaredQualities pid=$pid result=$result',
    );
    return result;
  }

  Future<ResolvedMediaUrl?> Function(String) buildResolveCallback(
    Map<String, dynamic> songJson,
    QueueItem item,
  ) {
    final hasPlugin = songJson.containsKey('pluginId');
    return (String q) async {
      if (hasPlugin) {
        final u = await resolvePluginUrl(songJson, q, itemPath: item.path);
        if (u != null && PlayerNotifier.isPlayableUrl(u.url)) return u;
        final musicInfo =
            jsonMap(songJson['musicInfo']) ?? const <String, dynamic>{};
        final fallbackInfo = <String, dynamic>{
          if ((jsonNullableString(songJson['source']))?.isNotEmpty ?? false)
            'source': songJson['source'],
          ...musicInfo,
        };
        final lx = await _lxResolveQuality(jsonEncode(fallbackInfo), q);
        if (lx != null) return lx;
        return null;
      }
      return _lxResolveQuality(jsonEncode(songJson), q);
    };
  }

  Future<ResolvedMediaUrl?> _lxResolveQuality(
    String songInfoJson,
    String quality,
  ) async {
    try {
      final engine = await stateRef.read(pluginEngineProvider.future);
      final songInfo =
          jsonMap(jsonDecode(songInfoJson)) ?? const <String, dynamic>{};
      // qs 源走原生取流（带 CENC cek），不依赖 lx 源脚本
      if (songInfo['source'] == 'qs') {
        return await resolveQsUrl(quality, songInfo);
      }
      final resolved = await engine
          .resolveLxUrl(songInfo, quality)
          .timeout(const Duration(seconds: 8));
      final url = jsonNullableString(resolved?['url']);
      if (!PlayerNotifier.isPlayableUrl(url)) {
        AppLog.warn('lx', '[lxResolve] 插件 $quality 无结果/非法直链: $url');
        return null;
      }
      AppLog.info('lx', '[lxResolve] 插件 $quality 命中');
      return ResolvedMediaUrl(
        url: url!,
        headers: jsonStringMap(resolved?['headers']),
      );
    } catch (e) {
      AppLog.error('lx', '[lxResolve] 插件 $quality 异常: $e');
      return null;
    }
  }

  void refreshQualityMenuState(SongQualityProbe probe) {
    state = state.copyWith(
      availableQualities: probe.availableQualities,
      qualityMenuProbing: probe.probing,
    );
  }

  /// 起播落到低于目标音质时（冷启动解析超时等瞬时失败），待播放稳定后
  /// 后台重试目标档并保进度无缝升档。每首歌每次会话仅尝试一次：
  /// 升档自身触发的再降档不会重试（防循环）；等待期间用户切歌、手动
  /// 动档或暂停则放弃（避免覆盖用户选择、避免把暂停态拉起）。
  Future<void> maybeAutoUpgradeQuality(
    QueueItem item,
    String preferred,
    String fallback,
  ) async {
    if (fallback == 'pause') return;
    final wantRank = kQualityLadder.indexOf(preferred);
    if (wantRank < 0) return;
    final started = state.currentQuality;
    if (started == null || kQualityLadder.indexOf(started) >= wantRank) return;
    if (autoUpgradeTried.contains(item.path)) return;
    autoUpgradeTried.add(item.path);
    if (autoUpgradeTried.length > 32) {
      autoUpgradeTried.remove(autoUpgradeTried.first);
    }
    final overrideAtSchedule = sessionQualityOverride;
    await Future<void>.delayed(const Duration(seconds: 4));
    if (state.current?.path != item.path) return;
    if (sessionQualityOverride != overrideAtSchedule) return;
    if (state.currentQuality != started || !state.isPlaying) return;
    AppLog.info('quality', '[quality] 起播 $started 低于目标 $preferred，自动升档');
    final ok = await switchQuality(preferred);
    if (!ok) {
      AppLog.debug('quality', '[quality] 自动升档 $preferred 未成功');
    }
  }

  Future<bool> switchQuality(String quality) async {
    final item = state.current;
    if (item == null || !item.isOnline) return false;
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json == null || json.isEmpty) return false;
    if (quality == state.currentQuality) return true;
    final prevOverride = sessionQualityOverride;
    sessionQualityOverride = quality;
    // 目标档预热解析不出可用直链（预检不可播/全链路超时）时，_playAt
    // 只会回落到当前档并整曲重启——升档必败还重播一遍。直接中止，
    // 保持现状播放（反馈：一放这首歌就卡）。
    final prewarm = await _prewarmQuality(item, quality);
    if (prewarm == null || prewarm.url.isEmpty) {
      sessionQualityOverride = prevOverride;
      AppLog.info('quality', '[quality] 目标档 $quality 不可达，跳过重播');
      return false;
    }
    try {
      final resumePos = state.position;
      await playAt(
        state.queueIndex,
        startAtSecs: resumePos,
        continueStatsSession: true,
        skipOnFailure: false,
      );
      if (state.current?.path != item.path) return false;
      final picked = state.currentQuality;
      if (picked != null && picked.isNotEmpty) {
        final updated = (state.current ?? item).copyWithQuality(picked);
        state = state.copyWith(
          current: updated,
          queue: state.queue
              .map((e) => e.path == item.path ? updated : e)
              .toList(),
        );
        // 队列元数据的 onlineQuality 已变，同步落盘供重启恢复。
        unawaited(
          guardFuture(
            persistSession(),
            tag: 'lib/src/player/player_provider.quality.dart:315',
          ),
        );
      }
      return true;
    } catch (_) {
      sessionQualityOverride = prevOverride;
      return false;
    }
  }

  Future<QualityProbeResult?> _prewarmQuality(
    QueueItem item,
    String quality,
  ) async {
    final json = item.onlineSongJson;
    if (json == null || json.isEmpty) return null;
    QualityProbeResult? resolved;
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      final key = songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        buildResolveCallback(songJson, item),
      );
      resolved = await probe
          .probe(quality)
          .timeout(const Duration(seconds: 20), onTimeout: () => null);
    } catch (e) {
      AppLog.debug('player', '音质预热失败: $e');
    }
    final res = resolved;
    if (res == null || res.url.isEmpty || res.ekey != null || res.cek != null) {
      return res;
    }
    try {
      final clean = sanitizeMediaUrl(res.url);
      if (clean.isEmpty || !clean.startsWith('http')) return null;
      final h =
          await withBilibiliStreamCookie(
            clean,
            normalizeMediaRequestHeaders(clean, res.headers),
            dataDir: stateRef.read(appDataDirProvider.future),
          ) ??
          const <String, String>{};
      stateRef.read(audioHeadCacheProvider).registerHeaders(clean, h);
      await stateRef.read(audioProxyServerProvider).ensureStarted();
      unawaited(
        guardFuture(
          streamCacheBeginUrlDownload(url: clean, headers: jsonEncode(h)),
          tag: 'lib/src/player/player_provider.quality.dart:365',
        ),
      );
    } catch (e) {
      AppLog.debug('player', '流缓存预热失败: $e');
    }
    return res;
  }

  Future<List<String>> qualityOptions() =>
      _probeQualityOptions(forDownload: false);

  Future<List<String>> downloadQualityOptions() =>
      _probeQualityOptions(forDownload: true);

  Future<Map<String, QualitySizeInfo>> qualitySizes() async {
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    if (item == null || json == null || json.isEmpty) return const {};
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      final key = songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.peek(key);
      if (probe == null) return const {};

      final shown = state.availableQualities;
      if (shown.isNotEmpty) {
        final have = {for (final r in probe.resolved) r.requested ?? r.quality};
        final missing = shown.where((q) => !have.contains(q)).toList();
        if (missing.isNotEmpty) {
          await Future.wait(missing.map(probe.probe)).timeout(
            const Duration(seconds: 20),
            onTimeout: () => <QualityProbeResult?>[],
          );
        }
      }

      final entries = probe.resolved;
      if (entries.isEmpty) return const {};
      final metaSizes = _metadataQualitySizes(songJson);
      final out = <String, QualitySizeInfo>{};
      final keys = <String>[
        ...shown,
        for (final r in entries)
          if (r.requested != null && !shown.contains(r.requested!))
            r.requested!,
      ];
      // 真实体积探测关闭时跳过 Range 请求，仅元数据自报值兜底
      final realSizes =
          stateRef.read(settingsProvider).valueOrNull?.showRealQualitySizes ??
          false;
      for (final q in keys) {
        final entry = _entryForShown(entries, q);
        if (entry != null) {
          final cached = qualitySizeByUrl[entry.url];
          if (cached != null) {
            out[q] = QualitySizeInfo(url: entry.url, bytes: cached);
            continue;
          }
          if (!realSizes) {
            final meta = metaSizes[q];
            if (meta != null) {
              out[q] = QualitySizeInfo(url: entry.url, bytes: meta);
            }
            continue;
          }
          try {
            final raw = await probeUrlSize(url: entry.url);
            final info = jsonDecode(raw);
            final size = info is Map<String, dynamic> ? info['size'] : null;
            if (size is num && size > 0) {
              qualitySizeByUrl[entry.url] = size.toInt();
              out[q] = QualitySizeInfo(url: entry.url, bytes: size.toInt());
              continue;
            }
          } catch (e) {
            AppLog.debug('player', '音质体积探测失败: $e');
          }
        }
        final meta = metaSizes[q];
        if (meta != null) {
          out[q] = QualitySizeInfo(url: entry?.url ?? '', bytes: meta);
        }
      }
      return out;
    } catch (e) {
      AppLog.debug('quality', '[quality] 体积探测失败: $e');
      return const {};
    }
  }

  QualityProbeResult? _entryForShown(
    List<QualityProbeResult> entries,
    String q,
  ) {
    for (final r in entries) {
      if (r.requested == q) return r;
    }
    for (final r in entries) {
      if (r.quality == q) return r;
    }
    return null;
  }

  Map<String, int> _metadataQualitySizes(Map<String, dynamic> songJson) {
    final out = <String, int>{};
    void scan(Object? raw) {
      if (raw is! Map) return;
      final m = (jsonMap(raw) ?? const <String, dynamic>{});
      for (final entry in m.entries) {
        final norm = PluginEngine.normalizeQualityKey(entry.key);
        if (norm == null || out.containsKey(norm)) continue;
        final v = entry.value;
        final size = v is Map ? v['size'] : null;
        final bytes = PlayerNotifier.parseQualitySize(size);
        if (bytes != null) out[norm] = bytes;
      }
    }

    final musicInfo = songJson['musicInfo'];
    if (musicInfo is Map) {
      final info = (jsonMap(musicInfo) ?? const <String, dynamic>{});
      final rawData = info['rawData'];
      if (rawData is Map) {
        scan((jsonMap(rawData) ?? const <String, dynamic>{})['qualities']);
      }
      scan(info['qualities']);
      scan(info['_types']);
      scan(info['lx_types']);
    }
    scan(songJson['qualities']);
    scan(songJson['_types']);
    scan(songJson['lx_types']);
    return out;
  }

  Future<List<String>> _probeQualityOptions({required bool forDownload}) async {
    await Future<void>.delayed(Duration.zero);
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    AppLog.debug(
      'quality',
      '[quality] _probeQualityOptions item=${item?.title} '
          'onlineSongJson=${item?.onlineSongJson?.isNotEmpty ?? false} '
          'onlineInfoJson=${item?.onlineInfoJson?.isNotEmpty ?? false}',
    );
    if (json == null || json.isEmpty) return const [];
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      final key = songProbeKey(songJson, item!);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        buildResolveCallback(songJson, item),
      );
      activeProbeKey = key;
      state = state.copyWith(qualityMenuProbing: true);

      final declared = await _declaredQualities(songJson);
      if (declared.isNotEmpty) {
        final base = kQualityLadder.reversed.where(declared.contains).toList();
        AppLog.debug('quality', '[quality] declared non-empty base=$base');
        state = state.copyWith(
          availableQualities: base,
          qualityMenuProbing: true,
        );
        unawaited(
          guardFuture(
            _probeInBackground(probe, declared, base),
            tag: 'lib/src/player/player_provider.quality.dart:533',
          ),
        );
        return base;
      }

      final targets = kQualityLadder.reversed
          .where((q) => isLosslessQuality(q) || q == '320k' || q == '128k')
          .toList();
      AppLog.debug(
        'quality',
        '[quality] declared empty, probing targets=$targets',
      );
      await Future.wait(targets.map(probe.probe).toList());

      final opts = <String>{...probe.availableQualities};
      if (state.currentQuality != null) opts.add(state.currentQuality!);
      final ordered = kQualityLadder.reversed.where(opts.contains).toList();
      AppLog.info('quality', '[quality] probe done opts=$ordered');
      if (ordered.isEmpty) probe.markFailed();
      state = state.copyWith(
        availableQualities: ordered,
        qualityMenuProbing: false,
      );
      return ordered;
    } catch (e) {
      AppLog.error('quality', '[quality] _probeQualityOptions error: $e');
      state = state.copyWith(qualityMenuProbing: false);
      return state.availableQualities;
    }
  }

  Future<void> _probeInBackground(
    SongQualityProbe probe,
    List<String> targets,
    List<String> base,
  ) async {
    try {
      if (await _tryBakaTrustProbe(probe, targets, base)) {
        state = state.copyWith(
          availableQualities: probe.availableQualities,
          qualityMenuProbing: false,
        );
        return;
      }

      if (await _currentIsPluginSong()) {
        final groups = <String, List<String>>{};
        for (final q in targets) {
          groups
              .putIfAbsent(PluginEngine.qualityKeyToMfQuality(q), () => [])
              .add(q);
        }
        await Future.wait(
          groups.values.map((grp) async {
            final rep = grp.reduce(
              (a, b) =>
                  kQualityLadder.indexOf(a) > kQualityLadder.indexOf(b) ? a : b,
            );
            try {
              final res = await probe
                  .probe(rep)
                  .timeout(const Duration(seconds: 15));
              if (res != null && res.url.isNotEmpty) {
                probe.trustDeclared(grp);
              }
            } catch (e) {
              AppLog.debug('player', '音质探测失败: $e');
            }
          }),
        );
      } else {
        await Future.wait(
          targets.map(probe.probe).toList(),
        ).timeout(const Duration(seconds: 30));
      }

      final opts = <String>{...probe.availableQualities};
      if (state.currentQuality != null) opts.add(state.currentQuality!);
      if (opts.isEmpty) opts.addAll(base);
      final ordered = kQualityLadder.reversed.where(opts.contains).toList();
      if (ordered.isEmpty) probe.markFailed();
      state = state.copyWith(
        availableQualities: ordered,
        qualityMenuProbing: false,
      );
    } catch (_) {
      state = state.copyWith(qualityMenuProbing: false);
    }
  }

  Future<bool> _currentIsPluginSong() async {
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    if (item == null || json == null || json.isEmpty) return false;
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      final pid = jsonNullableString(songJson['pluginId']);
      return pid != null && pid.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tryBakaTrustProbe(
    SongQualityProbe probe,
    List<String> targets,
    List<String> base,
  ) async {
    if (targets.isEmpty || base.isEmpty) return false;
    final item = state.current;
    final json = item?.onlineSongJson ?? item?.onlineInfoJson;
    if (item == null || json == null || json.isEmpty) return false;
    final String? pluginId;
    try {
      final songJson = jsonMap(jsonDecode(json)) ?? const <String, dynamic>{};
      pluginId = jsonNullableString(songJson['pluginId']);
    } catch (_) {
      return false;
    }
    if (pluginId == null || pluginId.isEmpty) return false;
    final engine = stateRef.read(pluginEngineProvider).valueOrNull;
    if (engine == null || !bakaManager.isBakaPlugin(engine, pluginId)) {
      return false;
    }

    final top = targets.reduce(
      (a, b) => kQualityLadder.indexOf(a) > kQualityLadder.indexOf(b) ? a : b,
    );
    final res = await probe.probe(top).timeout(const Duration(seconds: 10));
    if (res == null || res.url.isEmpty) return false;
    if (res.quality != top) {
      AppLog.info(
        'quality',
        '[quality] Baka 最高档 $top 实际返回 ${res.quality}，回退逐档实测',
      );
      return false;
    }
    probe.trustDeclared(base);
    final ordered = probe.availableQualities;
    AppLog.info('quality', '[quality] Baka 信任模式命中，声明档全量可用 $ordered');
    return true;
  }
}
