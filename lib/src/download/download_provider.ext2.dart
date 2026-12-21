part of 'download_provider.dart';

extension DownloadManagerPart2 on DownloadManager {
  void _drain() {
    final settings = _ref.read(settingsProvider).valueOrNull;
    final limit = (settings?.downloadConcurrency ?? 3).clamp(1, 5);
    while (_active < limit && _pending.isNotEmpty) {
      final task = _pending.removeAt(0);
      _active++;
      _updateTask(task.songPath, status: DownloadStatus.downloading);
      _execute(task);
    }
  }

  Future<void> _execute(DownloadTask task) async {
    try {
      _updateTask(
        task.songPath,
        status: DownloadStatus.downloading,
        progressPercent: 15,
      );
      final settings = _ref.read(settingsProvider).valueOrNull;
      final (filePath, usedQuality) = task.songPath.startsWith('cloud://')
          ? await _performCloudDownload(task, settings)
          : await _performDownload(task, settings);
      final entry = DownloadHistoryEntry(
        songPath: task.songPath,
        filePath: filePath,
        fileName: fileNameFromPath(filePath),
        quality: usedQuality,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
        title: task.title,
        artist: task.artist,
        durationMs: task.durationMs,
      );
      await _recordHistory(entry);
      _updateTask(
        task.songPath,
        status: DownloadStatus.done,
        filePath: filePath,
        progressPercent: 100,
      );
    } catch (e) {
      _updateTask(
        task.songPath,
        status: DownloadStatus.failed,
        error: e is PluginEngineException
            ? e.message
            : tr('下载失败：{e}', {'e': e.toString()}),
      );
    } finally {
      _active--;
      _drain();
    }
  }

  Future<(String, String)> _performDownload(
    DownloadTask task,
    AppSettings? settings,
  ) async {
    final item = QueueItem(
      path: task.songPath,
      title: task.title,
      artist: task.artist,
      album: task.album,
      coverUrl: task.coverUrl,
      source: task.source,
      onlineSongJson: task.onlineSongJson,
      onlineInfoJson: task.onlineInfoJson,
    );
    final songJson = item.onlineSongJson ?? item.onlineInfoJson;
    if (songJson == null || songJson.isEmpty) {
      throw StateError(tr('在线歌曲信息缺失'));
    }
    final parsed = (jsonMap(jsonDecode(songJson)) ?? const <String, dynamic>{});

    var usedQuality = task.quality;
    String? url;
    Map<String, String>? urlHeaders;
    String? ekey;
    String? cek;
    // 劣质插件一轮全组超时就要 8~30s，顺着音质梯子串行拖几分钟，期间
    // 网络与插件引擎被占满，整机表现为「下载时格外卡顿」。这里加
    // 单候选 20s + 整曲 90s 硬上限，与播放链路 8s 超时同一套防御。
    final resolveDeadline = DateTime.now().add(const Duration(seconds: 90));
    for (final q in DownloadManager._qualityCandidates(
      task.quality,
      settings?.downloadQualityFallbackBehavior ?? 'lower',
    )) {
      if (DateTime.now().isAfter(resolveDeadline)) {
        AppLog.warn('download', '直链解析超预算（90s）提前终止: ${task.title}');
        break;
      }
      ResolvedMediaUrl? tried;
      try {
        tried =
            await (parsed.containsKey('pluginId')
                    ? _resolvePluginUrl(parsed, q)
                    : _resolveLxUrl(songJson, q))
                .timeout(const Duration(seconds: 20));
      } on TimeoutException {
        AppLog.warn('download', '直链解析单候选超时（20s）跳过 $q: ${task.title}');
        continue;
      } on PluginEngineException catch (e) {
        if (PluginEngine.isAuthFailureMessage(e.message)) rethrow;
        continue;
      }
      if (tried == null) continue;
      final u = tried.url;
      final reported = tried.quality ?? q;
      final effective = resolveActualQuality(reported, u);
      if (effective != reported) {
        continue;
      }
      url = u;
      urlHeaders = tried.headers;
      ekey = tried.ekey;
      cek = tried.cek;
      usedQuality = effective;
      break;
    }
    if (url == null) throw StateError(tr('直链解析失败'));

    final dlHeaders = await withBilibiliStreamCookie(
      url,
      normalizeMediaRequestHeaders(url, urlHeaders),
      dataDir: _ref.read(appDataDirProvider.future),
    );
    final headersJson = jsonEncode(dlHeaders ?? <String, String>{});

    _updateTask(task.songPath, progressPercent: 40);

    final dir = await _downloadDir();
    if (SafChannel.isSafTree(dir)) {
      _updateTask(task.songPath, progressPercent: 60);
      final safPath = await _safTreeDownload(
        treeUri: dir,
        url: url,
        nameUrl: url,
        item: item,
        parsed: parsed,
        settings: settings,
        headersJson: headersJson,
        title: item.title,
        artist: item.artist,
        album: item.album,
        quality: usedQuality,
        ekey: ekey,
        cek: cek,
      );
      if (safPath == null) throw StateError(tr('下载目录不可用，请重新选择'));
      _updateTask(task.songPath, progressPercent: 95);
      return (safPath, usedQuality);
    }
    final (destPath, resolveFallback) = await _resolveDestPath(
      dir: dir,
      title: item.title,
      artist: item.artist,
      album: item.album,
      url: url,
      quality: usedQuality,
      keepSourceFilename: settings?.keepSourceFilename ?? false,
      fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
      overwriteExisting: settings?.overwriteExisting ?? false,
      cek: cek,
    );

    // 直写目录不可用（不存在/无权限）：跳过直写，直接走 MediaStore 兼容写入
    if (resolveFallback) {
      final fallback = await _mediaStoreFallback(
        url: url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: parsed,
        settings: settings,
        headersJson: headersJson,
        ekey: ekey,
        cek: cek,
      );
      if (fallback == null) {
        AppLog.error('下载', 'MediaStore 回退也失败：目录 $dir 不可用');
        throw StateError(tr('下载目录不可用，请重新选择'));
      }
      AppLog.warn('下载', '已回退写入：$fallback（目标目录 ${p.basename(dir)}）');
      _updateTask(task.songPath, progressPercent: 95);
      return (fallback, usedQuality);
    }

    _updateTask(task.songPath, progressPercent: 60);

    var finalPath = destPath;
    try {
      await downloadOnlineSong(
        url: url,
        destPath: destPath,
        ekey: ekey,
        cek: cek,
        headersJson: headersJson,
      );
    } catch (e) {
      final msg = e.toString();
      final directWriteFailure =
          msg.contains('创建目标文件失败') ||
          msg.contains('写入文件失败') ||
          msg.contains('创建下载目录失败');
      if (!directWriteFailure) rethrow;
      AppLog.warn('下载', '直写 $destPath 失败，回退 MediaStore 兼容模式：$msg');
      final fallback = await _mediaStoreFallback(
        url: url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: parsed,
        settings: settings,
        headersJson: headersJson,
        ekey: ekey,
        cek: cek,
      );
      if (fallback == null) {
        AppLog.error('下载', 'MediaStore 回退也失败：$msg');
        rethrow;
      }
      AppLog.warn('下载', '已回退写入：$fallback（目标目录 ${p.basename(dir)}）');
      finalPath = fallback;
    }

    _updateTask(task.songPath, progressPercent: 85);

    // 收尾项（嵌入/独立歌词）由 _finalizeExtras 内部按开关统一判断
    if (finalPath == destPath) {
      await _finalizeExtras(item, destPath, parsed, settings);
    }

    _updateTask(task.songPath, progressPercent: 95);

    return (finalPath, usedQuality);
  }

  /// 解析下载目标路径；目录不可写/不存在（如未授予「所有文件访问」）时，
  /// 改在应用缓存目录（恒可写）解析文件名并返回回退标记，
  /// 由调用方改走 MediaStore 兼容写入（与直写失败同一条回退链）。
  Future<(String, bool)> _resolveDestPath({
    required String dir,
    required String title,
    required String artist,
    required String album,
    required String url,
    required String quality,
    required bool keepSourceFilename,
    required String fileNameStyle,
    required bool overwriteExisting,
    String? cek,
  }) async {
    try {
      final destPath = await resolveDownloadFullPath(
        directory: dir,
        title: title,
        artist: artist,
        album: album,
        url: url,
        quality: quality,
        keepSourceFilename: keepSourceFilename,
        fileNameStyle: fileNameStyle,
        overwriteExisting: overwriteExisting,
        cek: cek,
      );
      return (destPath, false);
    } catch (e) {
      final msg = e.toString();
      if (!msg.contains('创建下载目录失败')) rethrow;
      AppLog.warn('下载', '解析直写路径失败，回退 MediaStore 兼容模式：$msg');
      final cache = await getTemporaryDirectory();
      final destPath = await resolveDownloadFullPath(
        directory: cache.path,
        title: title,
        artist: artist,
        album: album,
        url: url,
        quality: quality,
        keepSourceFilename: keepSourceFilename,
        fileNameStyle: fileNameStyle,
        overwriteExisting: overwriteExisting,
        cek: cek,
      );
      return (destPath, true);
    }
  }

  Future<String?> _mediaStoreFallback({
    required String url,
    required String dir,
    required String destPath,
    required QueueItem item,
    required Map<String, dynamic> parsed,
    AppSettings? settings,
    required String headersJson,
    String? ekey,
    String? cek,
  }) async {
    if (!Platform.isAndroid) return null;
    if (!await MediaStoreWriter.available) return null;
    try {
      final cache = await getTemporaryDirectory();
      final ext = p.extension(destPath);
      final tempPath = p.join(
        cache.path,
        'dl_fallback_${DateTime.now().microsecondsSinceEpoch}$ext',
      );
      await downloadOnlineSong(
        url: url,
        destPath: tempPath,
        ekey: ekey,
        cek: cek,
        headersJson: headersJson,
      );

      final saveLyricsFile = settings?.downloadLyrics ?? true;
      // 收尾项由 _finalizeExtras 内部按开关统一判断；
      // 网盘任务仅缺标题才补写（防覆盖原文件标签）
      await _finalizeExtras(
        item,
        tempPath,
        parsed,
        settings,
        onlyIfMissing: item.path.startsWith('cloud://'),
      );

      final relativePath = DownloadManager._mediaRelativePath(dir);
      final finalPath = await MediaStoreWriter.writeFromPath(
        relativePath: relativePath,
        displayName: p.basename(destPath),
        mime: DownloadManager._mimeFromExtension(ext),
        srcPath: tempPath,
      );
      if (finalPath == null) return null;

      final baseNoExt = tempPath.substring(0, tempPath.length - ext.length);
      final fmt = settings?.downloadLyricsFormat ?? 'lrc';
      final tempLyrics = File('$baseNoExt.$fmt');
      if (saveLyricsFile && await tempLyrics.exists()) {
        await MediaStoreWriter.writeFromPath(
          relativePath: 'Download/弦予',
          displayName: '${p.basenameWithoutExtension(destPath)}.$fmt',
          mime: 'application/octet-stream',
          srcPath: tempLyrics.path,
        );
      }
      for (final f in [File(tempPath), tempLyrics, File('$baseNoExt.cover')]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (e) {
          AppLog.debug('download', '清理临时文件失败: $e');
        }
      }
      return finalPath;
    } catch (_) {
      return null;
    }
  }

  /// SAF 目录树落盘：先写应用缓存并完成标签/歌词收尾，再经 native 流式
  /// 复制进用户授权的目录树。全程 MediaStore/SAF，不依赖所有文件访问权限。
  Future<String?> _safTreeDownload({
    required String treeUri,
    required String url,
    required String nameUrl,
    required QueueItem item,
    required Map<String, dynamic> parsed,
    required AppSettings? settings,
    required String headersJson,
    required String title,
    required String artist,
    required String album,
    required String quality,
    String? ekey,
    String? cek,
    bool onlyIfMissing = false,
  }) async {
    if (!Platform.isAndroid || !SafChannel.isSafTree(treeUri)) return null;
    String? tempPath;
    String? tempLyricsPath;
    try {
      final cache = await getTemporaryDirectory();
      final staging = await resolveDownloadFullPath(
        directory: cache.path,
        title: title,
        artist: artist,
        album: album,
        url: nameUrl,
        quality: quality,
        keepSourceFilename: settings?.keepSourceFilename ?? false,
        fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
        overwriteExisting: false,
        cek: cek,
      );
      final displayName = p.basename(staging);
      final ext = p.extension(displayName);
      tempPath = p.join(
        cache.path,
        'saf_${DateTime.now().microsecondsSinceEpoch}$ext',
      );
      await downloadOnlineSong(
        url: url,
        destPath: tempPath,
        ekey: ekey,
        cek: cek,
        headersJson: headersJson,
      );
      await _finalizeExtras(
        item,
        tempPath,
        parsed,
        settings,
        onlyIfMissing: onlyIfMissing,
      );
      final docId = await SafChannel.copyFileToTree(
        treeUri: treeUri,
        fileName: displayName,
        mime: DownloadManager._mimeFromExtension(ext),
        srcPath: tempPath,
      );
      if (docId.isEmpty) return null;

      final fmt = settings?.downloadLyricsFormat ?? 'lrc';
      final tempBase = tempPath.substring(
        0,
        tempPath.length - p.extension(tempPath).length,
      );
      tempLyricsPath = '$tempBase.$fmt';
      final lyricsFile = File(tempLyricsPath);
      if ((settings?.downloadLyrics ?? true) && await lyricsFile.exists()) {
        final displayBase = displayName.substring(
          0,
          displayName.length - ext.length,
        );
        await SafChannel.copyFileToTree(
          treeUri: treeUri,
          fileName: '$displayBase.$fmt',
          mime: fmt == 'txt' ? 'text/plain' : 'application/octet-stream',
          srcPath: tempLyricsPath,
        );
      }
      return SafChannel.songPath(treeUri, docId);
    } catch (e) {
      AppLog.warn('下载', 'SAF 自定义目录写入失败: $e');
      return null;
    } finally {
      for (final path in [tempPath, tempLyricsPath]) {
        if (path == null) continue;
        try {
          final f = File(path);
          if (await f.exists()) await f.delete();
        } catch (e) {
          AppLog.debug('download', '清理 SAF 临时文件失败: $e');
        }
      }
    }
  }
}
