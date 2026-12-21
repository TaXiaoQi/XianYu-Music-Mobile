part of 'download_provider.dart';

extension DownloadManagerPart3 on DownloadManager {
  Future<void> _finalizeExtras(
    QueueItem item,
    String filePath,
    Map<String, dynamic> parsed,
    AppSettings? settings, {
    bool onlyIfMissing = false,
  }) async {
    try {
      final embedMetadata = settings?.embedDownloadMetadata ?? true;
      final embedLyrics = settings?.embedDownloadLyrics ?? false;
      final embedCover = settings?.embedDownloadCover ?? true;
      final saveLyricsFile = settings?.downloadLyrics ?? true;

      if (!embedMetadata && !embedLyrics && !embedCover && !saveLyricsFile) {
        return;
      }

      final wordByWord =
          (settings?.downloadLyricsStyle ?? 'word-by-word') != 'line-by-line';
      String? lyricsText;
      if (onlyIfMissing) {
        // 网盘任务：无在线歌词来源，不抓取（盘名不是 lx 源，请求必败）
        lyricsText = '';
      } else if (saveLyricsFile || embedLyrics) {
        if (parsed.containsKey('pluginId')) {
          lyricsText = await _fetchPluginLyric(parsed, wordByWord: wordByWord);
          // 插件不支持 lyric action 时回退原生歌词抓取（与播放链路兜底同源）
          lyricsText ??= await _fetchNativeLyricsForDownload(
            item,
            wordByWord: wordByWord,
          );
        } else {
          final source = item.source ?? jsonString(parsed['source']);
          if (source.isNotEmpty) {
            lyricsText = await _fetchLxLyric(
              source,
              item.onlineInfoJson ?? '',
              wordByWord: wordByWord,
            );
          }
        }
        lyricsText ??= '';
      }

      final dot = filePath.lastIndexOf('.');
      final base = dot == -1 ? filePath : filePath.substring(0, dot);
      final lyricsFormat = settings?.downloadLyricsFormat ?? 'lrc';
      final convertedLyrics = DownloadManager._convertLyricsFormat(
        lyricsText ?? '',
        lyricsFormat,
      );
      // 封面仅在内存中用于嵌入，不单独写 .cover 文件。
      // 嵌入用高清升级 URL（与通知封面同一套规则），原 URL 留作回退。
      String? coverUrl;
      String? coverFallbackUrl;
      final originalCover = item.coverUrl;
      if (embedCover && originalCover != null && originalCover.isNotEmpty) {
        final hd = CoverMaterializer(
          _ref.read(coverProxyProvider),
        ).hdCoverUrl(originalCover);
        coverUrl = hd ?? originalCover;
        coverFallbackUrl = hd != null ? originalCover : null;
      }
      final request = jsonEncode({
        // 独立歌词文件仅在该开关开启时落盘，否则传 null（对齐桌面端口径）
        'lyricsText': (saveLyricsFile && convertedLyrics.isNotEmpty)
            ? convertedLyrics
            : null,
        'lyricsPath': saveLyricsFile ? '$base.$lyricsFormat' : null,
        'coverUrl': coverUrl,
        'coverFallbackUrl': coverFallbackUrl,
        'coverPath': null,
        'metadata': embedMetadata
            ? {
                'filePath': filePath,
                'title': item.title.isEmpty ? null : item.title,
                'artist': item.artist.isEmpty ? null : item.artist,
                'album': item.album.isEmpty ? null : item.album,
                if (embedLyrics && convertedLyrics.isNotEmpty)
                  'lyrics': convertedLyrics,
              }
            : null,
        'embedCover': embedCover,
        'onlyIfEmptyTitle': onlyIfMissing,
      });
      final resJson = await finalizeDownloadExtras(requestJson: request);
      // rust 返回的嵌入结果此前被整体丢弃：嵌入失败用户无感知、日志也无线索
      try {
        final res = (jsonMap(jsonDecode(resJson)) ?? const <String, dynamic>{});
        final metaErr = jsonNullableString(res['metadata_error']);
        final metaDone = res['metadata_embedded'] == true;
        if (metaErr != null && metaErr.isNotEmpty) {
          AppLog.warn('download', '元数据嵌入失败: $metaErr');
        } else if (onlyIfMissing) {
          // 网盘防覆盖模式：meta=false 即文件已有内嵌标题，属预期结果
          AppLog.info(
            'download',
            metaDone ? '网盘文件缺内嵌标题，已补写' : '网盘文件已有内嵌标签，保持原样',
          );
        } else if (embedMetadata) {
          AppLog.info(
            'download',
            '收尾完成 lyrics=${res['lyrics_saved']} meta=$metaDone',
          );
        }
      } catch (_) {
        // 结果解析失败不影响收尾本身
      }
    } catch (e) {
      AppLog.warn('download', '下载收尾（歌词/封面/元数据）失败: $e');
    }
  }

  Future<ResolvedMediaUrl?> _resolveLxUrl(
    String songJson,
    String quality,
  ) async {
    final info = (jsonMap(jsonDecode(songJson)) ?? const <String, dynamic>{});
    // qs 源走原生取流（带 CENC cek），不依赖 lx 源脚本
    if (info['source'] == 'qs') {
      return resolveQsUrl(quality, info);
    }
    final engine = await _ref.read(pluginEngineProvider.future);
    final resolved = await engine.resolveLxUrl(info, quality);
    final url = resolved?['url'] as String?;
    return (url == null || url.isEmpty) ? null : ResolvedMediaUrl(url: url);
  }

  Future<ResolvedMediaUrl?> _resolvePluginUrl(
    Map<String, dynamic> songJson,
    String quality,
  ) async {
    final pluginId = jsonNullableString(songJson['pluginId']);
    final sourceKey = jsonString(songJson['source']);
    final musicInfo = songJson['musicInfo'] as Map<String, dynamic>? ?? {};
    final format = jsonString(songJson['format'], 'lx');
    if (pluginId == null || pluginId.isEmpty) throw StateError(tr('插件信息缺失'));

    final engine = await _ref.read(pluginEngineProvider.future);
    final sources = await engine.store.loadSources();
    final source = sources.where((s) => s.id == pluginId).toList();
    if (source.isEmpty) {
      // 入库插件快照失效（插件被禁用/删除/指纹变化）不再直接抛「插件未
      // 启用」终止整曲下载——播放链路 resolveLxUrl 本就按平台键在全部
      // 启用 lx 插件间轮转，下载回退同款：任一插件解析出直链即用。
      // 此前 10 首批量下载只成 1 首，即快照失效歌全在此处抛错跳过
      AppLog.warn('download', '入库插件快照失效 pluginId=$pluginId，回退全插件解析');
      final mapped = lxSourceKeyForPlatform(sourceKey);
      final base = <String, dynamic>{...musicInfo};
      final cands = <String>{
        if (mapped.isNotEmpty) mapped,
        lxSourceKeyForPlatform(musicInfo['source']?.toString() ?? ''),
        lxSourceKeyForPlatform(musicInfo['platform']?.toString() ?? ''),
      }.toList()..remove('');
      if (cands.isEmpty) cands.add(sourceKey);
      for (final cand in cands) {
        base['source'] = cand;
        try {
          final resolved = await engine
              .resolveLxUrl(base, quality)
              .timeout(const Duration(seconds: 20));
          final url = resolved?['url'] as String?;
          if (url == null || url.isEmpty) continue;
          final type = resolved?['type'];
          final reported = type is String && type.isNotEmpty
              ? PluginEngine.normalizeQualityKey(type)
              : null;
          return ResolvedMediaUrl(
            url: url,
            quality: reported,
            headers: resolved?['headers'] as Map<String, String>?,
          );
        } on TimeoutException {
          continue;
        } on PluginEngineException catch (e) {
          if (PluginEngine.isAuthFailureMessage(e.message)) rethrow;
          continue;
        } catch (_) {
          continue;
        }
      }
      return null;
    }

    if (usesMfSandboxValue(format)) {
      return pluginGetMediaUrl(
        engine,
        source.first,
        musicInfo,
        preferred: quality,
      );
    }

    // 存量导入歌单的 songJson 缺顶层 source：LX 聚合源取链依赖平台键。
    // 曲目 platform/source 归一化优先，仍无则按插件声明平台逐个兜底
    var platformCandidates = <String>[];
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
      if (platformCandidates.isEmpty) {
        platformCandidates = source.first.sources.toList();
      }
    }

    for (final cand in platformCandidates) {
      final result = await engine.getMusicUrl(
        source.first,
        cand,
        musicInfo,
        quality,
      );
      final url = result?['url'] as String? ?? '';
      if (url.isEmpty || !RegExp(r'^https?://').hasMatch(url)) continue;
      final type = result?['type'];
      final reported = type is String && type.isNotEmpty
          ? PluginEngine.normalizeQualityKey(type)
          : null;
      return ResolvedMediaUrl(url: url, quality: reported);
    }
    return null;
  }

  Future<String?> _fetchLxLyric(
    String source,
    String songInfoJson, {
    required bool wordByWord,
  }) async {
    if (songInfoJson.isEmpty) return null;
    // lx_lyric 链路固定原生实现；服务端签名配置可关闭该链路
    if (fallbackMethodDisabled(kFallbackModuleLxLyric, 'fetchLyric')) {
      return null;
    }
    final raw = await fetchLyricFromSource(
      source: source,
      songInfoJson: songInfoJson,
    );
    if (raw.isEmpty || raw == 'null') return null;
    final obj = jsonDecode(raw) as Map<String, dynamic>;
    final text = wordByWord
        ? (obj['lxlyric'] ?? obj['yrc'] ?? obj['qrc'] ?? obj['lyric'])
                  as String? ??
              ''
        : (jsonString(obj['lyric']));
    return text.isEmpty ? null : text;
  }

  Future<String?> _fetchPluginLyric(
    Map<String, dynamic> songJson, {
    required bool wordByWord,
  }) async {
    final pluginId = jsonNullableString(songJson['pluginId']);
    final sourceKey = jsonString(songJson['source']);
    final musicInfo = songJson['musicInfo'] as Map<String, dynamic>? ?? {};
    if (pluginId == null || pluginId.isEmpty) return null;

    final engine = await _ref.read(pluginEngineProvider.future);
    final sources = await engine.store.loadSources();
    final source = sources.where((s) => s.id == pluginId).toList();
    if (source.isEmpty) return null;

    final lyric = await engine.getLyric(source.first, sourceKey, musicInfo);
    if (lyric == null) return null;
    final text = wordByWord
        ? (lyric['lxlyric'] ??
                      lyric['yrc'] ??
                      lyric['qrc'] ??
                      lyric['eslrc'] ??
                      lyric['lyric'] ??
                      lyric['rawLrc'])
                  as String? ??
              ''
        : ((lyric['lyric'] ?? lyric['rawLrc']) as String?) ?? '';
    if (text.isEmpty || pluginLyricLooksEncrypted(text)) return null;
    return text;
  }

  /// 插件歌词为空时的原生歌词兜底（与播放链路 fetchNativeLyricResult 同源），
  /// 返回 null 表示无可用歌词。
  Future<String?> _fetchNativeLyricsForDownload(
    QueueItem item, {
    required bool wordByWord,
  }) async {
    try {
      final repo = _ref.read(lyricsRepositoryProvider);
      final native = await repo.fetchNativeLyricResult(item);
      if (native == null) return null;
      final text = wordByWord
          ? (native['lxlyric'] ??
                    native['yrc'] ??
                    native['qrc'] ??
                    native['eslrc'] ??
                    native['lyric'] ??
                    native['rawLrc']) ??
                ''
          : (native['lyric'] ?? native['rawLrc']) ?? '';
      if (text.isEmpty) return null;
      if (!pluginLyricLooksEncrypted(text)) return text;
      final decrypted = await repo.decryptEncryptedLyric(text);
      return (decrypted != null && decrypted.trim().isNotEmpty)
          ? decrypted
          : null;
    } catch (e) {
      AppLog.warn('download', '原生歌词兜底失败: $e');
      return null;
    }
  }

  Future<void> _recordHistory(DownloadHistoryEntry entry) {
    return _runHistorySerialized(() async {
      final dataDir = await _ref.read(appDataDirProvider.future);
      final map = <String, dynamic>{};
      for (final e in _extState.history) {
        if (e.songPath != entry.songPath) map[e.songPath] = e.toJson();
      }
      map[entry.songPath] = entry.toJson();
      await writeDownloadHistory(dataDir: dataDir, content: jsonEncode(map));
      _extState = _extState.copyWith(
        history: [
          entry,
          ..._extState.history.where((e) => e.songPath != entry.songPath),
        ],
      );
    });
  }

  void _updateTask(
    String songPath, {
    DownloadStatus? status,
    String? error,
    String? filePath,
    int? progressPercent,
  }) {
    _extState = _extState.copyWith(
      tasks: _extState.tasks.map((t) {
        if (t.songPath != songPath) return t;
        return t.copyWith(
          status: status ?? t.status,
          error: error,
          filePath: filePath,
          progressPercent: progressPercent ?? t.progressPercent,
        );
      }).toList(),
    );
    _syncNotificationProgress();
  }

  void _syncNotificationProgress() {
    final activeTasks = _extState.tasks
        .where(
          (t) =>
              t.status == DownloadStatus.downloading ||
              t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.done ||
              t.status == DownloadStatus.failed,
        )
        .toList();

    if (activeTasks.isEmpty) {
      DownloadNotificationService.dismiss();
      return;
    }

    final totalCount = activeTasks.length;
    final doneCount = activeTasks
        .where((t) => t.status == DownloadStatus.done)
        .length;

    DownloadTask currentTask;
    final downloadingList = activeTasks
        .where((t) => t.status == DownloadStatus.downloading)
        .toList();
    if (downloadingList.isNotEmpty) {
      currentTask = downloadingList.first;
    } else {
      currentTask = activeTasks.first;
    }

    final isAllDone = doneCount == totalCount && totalCount > 0;

    DownloadNotificationService.update(
      currentTitle: currentTask.title,
      currentArtist: currentTask.artist,
      doneCount: doneCount,
      totalCount: totalCount,
      progressPercent: isAllDone
          ? 100
          : (currentTask.status == DownloadStatus.done
                ? 100
                : currentTask.progressPercent),
      isFinished: isAllDone,
      isFailed: currentTask.status == DownloadStatus.failed,
    );
  }

  Future<void> removeHistory(String songPath) {
    return _runHistorySerialized(() async {
      final dataDir = await _ref.read(appDataDirProvider.future);
      final map = <String, dynamic>{};
      for (final e in _extState.history) {
        if (e.songPath != songPath) map[e.songPath] = e.toJson();
      }
      await writeDownloadHistory(dataDir: dataDir, content: jsonEncode(map));
      _extState = _extState.copyWith(
        history: _extState.history
            .where((e) => e.songPath != songPath)
            .toList(),
      );
    });
  }
}
