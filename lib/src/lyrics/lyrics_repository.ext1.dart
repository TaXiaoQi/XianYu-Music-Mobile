part of 'lyrics_repository.dart';

extension LyricsRepositoryPart1 on LyricsRepository {
  Future<List<LyricLine>> fetchLyrics(QueueItem item) async {
    final cached = _lyricsCache[item.path];
    if (cached != null && cached.$2.isNotEmpty) {
      if (cached.$1 == I18n.mode) return cached.$2;
      _lyricsCache.remove(item.path);
    }
    try {
      final jsonStr = await fetchPayloadJson(item);
      if (jsonStr.isEmpty || jsonStr == 'null') return const [];
      final parsed = await compute(parseLyricLinesJson, jsonStr);
      final lines = await compute(normalizeLyricLineBoundaries, parsed);
      final localized = localizeLyricLines(lines);
      if (localized.isNotEmpty) _cacheLyrics(item.path, localized);
      return localized;
    } catch (e) {
      AppLog.warn('lyric', '歌词载荷处理异常: $e');
      return const [];
    }
  }

  Future<String> fetchPayloadJson(QueueItem item) async {
    final cached = _payloadCache[item.path];
    if (cached != null) return cached;
    final payload = await _fetchLyricsJson(item);
    if (payload.isNotEmpty && payload != 'null') {
      _payloadCache[item.path] = payload;
      if (_payloadCache.length > _lyricsCacheMax) {
        _payloadCache.remove(_payloadCache.keys.first);
      }
    }
    return payload;
  }

  Future<String> _fetchLyricsJson(QueueItem item) async {
    if (item.isOnline) {
      final pluginRes = await _fetchPluginLyric(item);
      if (pluginRes != null) {
        final mainText = pickPluginMainText(pluginRes);
        final tlyric = (jsonNullableString(pluginRes['tlyric']))?.trim() ?? '';
        final encrypted = pluginLyricLooksEncrypted(mainText);
        AppLog.debug(
          'lyric',
          '插件歌词: keys=${pluginRes.keys.toList()} mainLen=${mainText.length} encrypted=$encrypted tLen=${tlyric.length}',
        );
        if (encrypted) {
          final decrypted = await decryptEncryptedLyric(mainText);
          if (decrypted != null && decrypted.trim().isNotEmpty) {
            AppLog.debug('lyric', '插件歌词: 密文解密成功 len=${decrypted.length}');
            var combined = decrypted;
            if (tlyric.isNotEmpty && pluginLyricLooksEncrypted(tlyric)) {
              final dt = await decryptEncryptedLyric(tlyric);
              if (dt != null && dt.trim().isNotEmpty) {
                combined = composePluginLyricsRaw(
                  combined,
                  alignTranslationToMainLyric(combined, dt),
                );
              }
            }
            final payload = await parseLyrics(rawLyrics: combined);
            return payload;
          }
          AppLog.warn('lyric', '插件歌词: 密文解密失败，无可用歌词');
          return '';
        }
        if (mainText.trim().isNotEmpty && !encrypted) {
          if (tlyric.isNotEmpty && !mainText.contains('tlyric')) {
            return parseLyrics(
              rawLyrics: composePluginLyricsRaw(
                mainText,
                alignTranslationToMainLyric(mainText, tlyric),
              ),
            );
          }
          if (tlyric.isEmpty) {
            final native = await fetchNativeLyricResult(item);
            final nTrans = native?['tlyric']?.trim() ?? '';
            if (nTrans.isNotEmpty && !mainText.contains('tlyric')) {
              return parseLyrics(
                rawLyrics: composePluginLyricsRaw(
                  mainText,
                  alignTranslationToMainLyric(mainText, nTrans),
                ),
              );
            }
          }
          return parseLyrics(rawLyrics: mainText);
        }
      } else {
        AppLog.debug('lyric', '插件歌词: 无结果');
      }
      final native = await fetchNativeLyricResult(item);
      if (native != null) {
        final lx = (native['lxlyric'] ?? '').trim();
        if (lx.isNotEmpty) return parseLyrics(rawLyrics: lx);
        final main = (native['lyric'] ?? '').trim();
        final t = (native['tlyric'] ?? '').trim();
        if (main.isNotEmpty) {
          return parseLyrics(
            rawLyrics: t.isNotEmpty && !main.contains('tlyric')
                ? composePluginLyricsRaw(
                    main,
                    alignTranslationToMainLyric(main, t),
                  )
                : main,
          );
        }
        AppLog.warn('lyric', '原生歌词兜底: 结果主文本为空 keys=${native.keys.toList()}');
      } else {
        AppLog.warn('lyric', '原生歌词兜底: 无结果');
      }
      return '';
    }
    if (item.path.startsWith('cloud://')) {
      // 内嵌歌词优先（网盘曲目头部元数据预探结果，索引命中零开销；
      // 播放期兜底在途时短暂等待）。无内嵌再按文件名反解走插件搜索
      // （同 DLNA 被投链路）。
      try {
        final notifier = _ref.read(cloudHeadMetaProvider.notifier);
        final meta =
            notifier.entryFor(item.path) ?? await notifier.waitFor(item.path);
        final embedded = meta?.lyricsRaw;
        if (embedded != null && embedded.trim().isNotEmpty) {
          AppLog.info('lyric', '网盘曲目内嵌歌词命中: len=${embedded.length}');
          return await parseLyrics(rawLyrics: embedded);
        }
      } catch (e) {
        AppLog.debug('lyric', '网盘内嵌歌词读取失败: $e');
      }
      // 同目录同名 .lrc 伴生歌词：用户自配的歌词文件，准确性高于文件名
      // 反解的在线搜索，插件兜底前先探一次。
      final lrc = await _fetchCloudCompanionLrc(item);
      if (lrc != null) {
        AppLog.info('lyric', '网盘伴生 .lrc 命中: len=${lrc.length}');
        return await parseLyrics(rawLyrics: lrc);
      }
      var probe = item;
      if (probe.artist.trim().isEmpty) {
        final parts = parseCloudFileName(probe.title);
        probe = QueueItem(
          path: probe.path,
          title: parts.title,
          artist: parts.artist ?? '',
          album: '',
        );
      }
      final online = await _searchCastLyricSource(probe);
      if (online != null) {
        final payload = await _fetchLyricsJson(online);
        if (payload.isNotEmpty && payload != 'null') return payload;
      }
      AppLog.debug('lyric', '网盘曲目无插件歌词: ${item.title}');
      return '';
    }
    if (item.path.startsWith('http://') || item.path.startsWith('https://')) {
      // DLNA 直传歌词（桌面端随投屏下发）优先，失败回退插件搜索
      final directUrl = item.lyricUrl;
      if (directUrl != null && directUrl.isNotEmpty) {
        try {
          final text = await _fetchLyricText(directUrl);
          if (text.trim().isNotEmpty) {
            AppLog.info('lyric', 'DLNA 直传歌词命中: len=${text.length}');
            return await parseLyrics(rawLyrics: text);
          }
        } catch (e) {
          AppLog.warn('lyric', 'DLNA 直传歌词拉取失败: $e');
        }
      }
      final online = await _searchCastLyricSource(item);
      if (online != null) {
        final payload = await _fetchLyricsJson(online);
        if (payload.isNotEmpty && payload != 'null') return payload;
      }
      AppLog.debug('lyric', 'DLNA 被投曲目无插件歌词: ${item.title}');
      return '';
    }
    final dbPath = await _ref.read(dbPathProvider.future);
    final payload = await getSongLyricsPayload(dbPath: dbPath, path: item.path);
    if (payload.isNotEmpty && payload != 'null') return payload;
    // 本地导入曲目（SAF content URI）按路径读不到内嵌歌词，回落导入期
    // 提取的原文
    final localRaw = item.localLyricsRaw?.trim() ?? '';
    if (localRaw.isEmpty) return payload;
    return parseLyrics(rawLyrics: localRaw);
  }

  /// 拉取 DLNA 直传歌词原文（桌面端 httpd 伺服的纯文本）。
  /// 允许局域网私网（桌面端 httpd），但逐跳拒绝回环/链路本地/组播，
  /// 防止 DMR 控制点在 metadata 中塞入本机地址做 SSRF。
  Future<String> _fetchLyricText(String url) async {
    final res = await appGet(
      Uri.parse(url),
      hopValidator: validateLanMediaHop,
    ).timeout(NetworkPolicy.probeResponseTimeout);
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>().catchError((Object e) {
        AppLog.debug('async', '忽略异步异常: $e');
      });
      return '';
    }
    final bytes = BytesBuilder(copy: false);
    var total = 0;
    const maxBytes = 1024 * 1024;
    await for (final chunk in res.timeout(NetworkPolicy.probeResponseTimeout)) {
      total += chunk.length;
      if (total > maxBytes) break;
      bytes.add(chunk);
    }
    if (total > maxBytes) return '';
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  /// 网盘同目录同名 .lrc 伴生歌词：按播放上下文取 provider/凭据，列同目录
  /// 找 `<音频主名>.lrc`（忽略大小写；目录大时分页翻找，最多 3 页），命中
  /// 后取直链拉文本。分享免转存直链无目录归属，跳过。任何一步失败静默
  /// 返回 null，交由后续插件搜索兜底。
  Future<String?> _fetchCloudCompanionLrc(QueueItem item) async {
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null || ctx.share != null) return null;
    final parentId = ctx.file.parentId;
    if (parentId == null || parentId.isEmpty) return null;
    final audioName = ctx.file.name;
    final dot = audioName.lastIndexOf('.');
    final base = dot > 0 ? audioName.substring(0, dot) : audioName;
    if (base.trim().isEmpty) return null;
    final wanted = '$base.lrc';
    try {
      final provider = cloudProviderByIdRef(_ref, ctx.provider);
      if (provider == null) return null;
      var cred = ctx.accountId == '_' || ctx.accountId.isEmpty
          ? null
          : await _ref
                .read(cloudCredentialsStoreProvider)
                .credFor(provider.id, ctx.accountId);
      cred ??= await _ref
          .read(cloudCredentialsStoreProvider)
          .soleCredFor(provider.id);
      if (cred == null) return null;

      CloudFile? lrcFile;
      String? cursor;
      for (var page = 0; page < 3 && lrcFile == null; page++) {
        final listed = await provider.listDir(cred, parentId, cursor: cursor);
        for (final f in listed.files) {
          if (!f.isDir && f.name.toLowerCase() == wanted.toLowerCase()) {
            lrcFile = f;
            break;
          }
        }
        cursor = listed.nextCursor;
        if (cursor == null || cursor.isEmpty) break;
      }
      if (lrcFile == null) return null;

      final link = await provider.getDirectLink(cred, lrcFile);
      final res = await appGet(
        Uri.parse(link.url),
        headers: link.headers.isNotEmpty ? link.headers : null,
      ).timeout(const Duration(seconds: 10));
      if (res.statusCode != HttpStatus.ok) return null;
      final text = await res.transform(utf8.decoder).join();
      return text.trim().isEmpty ? null : text;
    } catch (e) {
      AppLog.debug('lyric', '网盘伴生 .lrc 探测失败: $e');
      return null;
    }
  }

  Future<QueueItem?> _searchCastLyricSource(QueueItem item) async {
    final name = item.title.trim();
    if (name.isEmpty || name.contains('DLNA')) {
      AppLog.debug('lyric', 'DLNA 歌词搜索跳过: title="$name"');
      return null;
    }
    final artist = item.artist.trim();
    final keyword = artist.isEmpty ? name : '$name $artist';
    try {
      final manager = _ref.read(pluginManagerProvider);
      final engine = await _ref.read(pluginEngineProvider.future);
      final service = PluginSearchService(engine, manager.sources);
      final all = await service.searchAll(keyword, limit: 10);
      final hit = all.where((e) => e.$2.isNotEmpty).length;
      AppLog.info(
        'lyric',
        'DLNA 歌词搜索完成: 命中源=$hit/${all.length} keyword=$keyword',
      );
      for (final (ps, items) in all) {
        if (items.isNotEmpty) {
          final qi = service.toQueueItem(ps, items.first);
          AppLog.info('lyric', 'DLNA 歌词搜索命中: ${qi.title} - ${qi.artist}');
          return qi;
        }
      }
    } catch (e) {
      AppLog.warn('lyric', 'DLNA 歌词搜索失败: $e');
    }
    return null;
  }

  Future<String?> decryptEncryptedLyric(String hex) async {
    try {
      final out = await decryptPluginLyric(
        encryptedHex: hex.replaceAll(RegExp(r'\s'), ''),
      );
      final s = out.trim();
      return s.isEmpty ? null : s;
    } catch (e) {
      AppLog.warn('lyric', '插件歌词: qrc 解密异常 $e');
      return null;
    }
  }
}
