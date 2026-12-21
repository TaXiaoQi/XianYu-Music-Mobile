part of 'download_provider.dart';

extension DownloadManagerPart1 on DownloadManager {
  Future<void> _runHistorySerialized(Future<void> Function() task) {
    final result = _historyQueue.then((_) => task());
    _historyQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _loadHistory() async {
    try {
      final dataDir = await _ref.read(appDataDirProvider.future);
      final json = await readDownloadHistory(dataDir: dataDir);
      final map = (jsonMap(jsonDecode(json)) ?? const <String, dynamic>{});
      final history =
          jsonMapIterable(
              map.values,
            ).map(DownloadHistoryEntry.fromJson).toList()
            ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
      _extState = _extState.copyWith(history: history, loading: false);
    } catch (_) {
      _extState = _extState.copyWith(loading: false);
    }
  }

  Future<String> _downloadDir() async {
    if (Platform.isIOS || PlatformCaps.isOhos) {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'Downloads'));
      await dir.create(recursive: true);
      return dir.path;
    }
    final settings = _ref.read(settingsProvider).valueOrNull;
    final custom = settings?.downloadPath ?? '';
    if (custom.isNotEmpty) return custom;
    try {
      final d = await getDownloadsDirectory();
      if (d != null) return d.path;
    } catch (e) {
      AppLog.debug('download', '获取系统下载目录失败: $e');
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'Downloads'));
    await dir.create(recursive: true);
    return dir.path;
  }

  /// Android 受分区存储限制必须显式选目录；iOS/鸿蒙固定写沙盒下载目录
  /// （见 _downloadDir 分支），桌面端用系统默认下载目录，均无需自定义。
  bool get hasCustomDownloadDir =>
      !Platform.isAndroid ||
      PlatformCaps.isOhos ||
      (_ref.read(settingsProvider).valueOrNull?.downloadPath ?? '').isNotEmpty;

  Future<String> downloadMvVideo({
    required QueueItem item,
    required MvSource source,
    required String qualityKey,
  }) async {
    final settings = _ref.read(settingsProvider).valueOrNull;
    final dir = await _downloadDir();
    final base = await buildDownloadBasename(
      title: item.title,
      artist: item.artist,
      album: item.album,
      fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
    );
    final fileName = '$base ($qualityKey).mp4';
    final headersJson = jsonEncode(source.headers);
    if (SafChannel.isSafTree(dir)) {
      final cache = await getTemporaryDirectory();
      final tmpPath = p.join(
        cache.path,
        'mv_saf_${DateTime.now().microsecondsSinceEpoch}.mp4',
      );
      Object? lastError;
      try {
        for (final candidate in [source.url, ...source.backupUrls]) {
          try {
            await downloadOnlineSong(
              url: candidate,
              destPath: tmpPath,
              headersJson: headersJson,
            );
            lastError = null;
            break;
          } catch (e) {
            lastError = e;
            AppLog.warn('下载', 'MV 直链下载失败，尝试备用链：$e');
          }
        }
        if (lastError != null) throw lastError;
        final docId = await SafChannel.copyFileToTree(
          treeUri: dir,
          fileName: fileName,
          mime: 'video/mp4',
          srcPath: tmpPath,
        );
        if (docId.isEmpty) throw StateError(tr('下载目录不可用，请重新选择'));
        return SafChannel.songPath(dir, docId);
      } finally {
        try {
          final tmp = File(tmpPath);
          if (await tmp.exists()) await tmp.delete();
        } catch (e) {
          AppLog.debug('download', '清理 MV 临时文件失败: $e');
        }
      }
    }
    final destPath = await resolveDownloadPath(
      directory: dir,
      fileName: fileName,
      overwriteExisting: settings?.overwriteExisting ?? false,
    );
    Object? lastError;
    for (final candidate in [source.url, ...source.backupUrls]) {
      try {
        await downloadOnlineSong(
          url: candidate,
          destPath: destPath,
          headersJson: headersJson,
        );
        return destPath;
      } catch (e) {
        lastError = e;
        AppLog.warn('下载', 'MV 直链下载失败，尝试备用链：$e');
      }
    }
    throw lastError ?? StateError(tr('MV 下载失败'));
  }

  Future<bool> requireDownloadDir(BuildContext context) async {
    if (Platform.isIOS || PlatformCaps.isOhos) return true;
    if (!hasCustomDownloadDir) {
      showXianYuToast(context, tr('请先前往设置下载目录'));
      return false;
    }
    if (Platform.isAndroid) {
      final custom =
          _ref.read(settingsProvider).valueOrNull?.downloadPath ?? '';
      if (SafChannel.isSafTree(custom) &&
          !await SafChannel.isTreeAvailable(custom)) {
        if (context.mounted) {
          showXianYuToast(context, tr('下载目录授权已失效，请重新选择'));
        }
        return false;
      }
    }
    return true;
  }

  Future<void> download(QueueItem item, {String? quality}) async {
    if (!item.isOnline) return;
    if (!hasCustomDownloadDir) return;
    if (_extState.tasks.any(
      (t) =>
          t.songPath == item.path &&
          (t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.downloading),
    )) {
      return;
    }

    final settings = _ref.read(settingsProvider).valueOrNull;
    final q =
        quality ?? settings?.downloadQuality ?? item.onlineQuality ?? '320k';

    final task = DownloadTask(
      songPath: item.path,
      title: item.title,
      artist: item.artist,
      album: item.album,
      quality: q,
      coverUrl: item.coverUrl,
      source: item.source,
      onlineSongJson: item.onlineSongJson,
      onlineInfoJson: item.onlineInfoJson,
      durationMs: item.durationMs,
      status: DownloadStatus.waiting,
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _extState = _extState.copyWith(
      tasks: [task, ..._extState.tasks.where((t) => t.songPath != item.path)],
    );
    _pending.add(task);
    _drain();
  }

  /// 网盘歌曲下载：直链（复用播放直链缓存）→ 复用 rust 流式下载与
  /// 下载历史/任务管线；网盘文件即原始音质，无音质候选。
  /// 直链/凭据错误抛 CloudException（文案面向用户），调用方负责展示。
  Future<void> downloadCloud(QueueItem item) async {
    if (!item.path.startsWith('cloud://')) return;
    if (!hasCustomDownloadDir) return;
    if (_extState.tasks.any(
      (t) =>
          t.songPath == item.path &&
          (t.status == DownloadStatus.waiting ||
              t.status == DownloadStatus.downloading),
    )) {
      return;
    }
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) {
      throw const CloudException('网盘歌曲信息缺失，请重新添加');
    }

    final task = DownloadTask(
      songPath: item.path,
      title: p.basenameWithoutExtension(ctx.file.name).trim(),
      artist: '',
      album: '',
      quality: 'source',
      source: item.source,
      cloudInfoJson: item.cloudInfoJson,
      durationMs: 0,
      status: DownloadStatus.waiting,
      startedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _extState = _extState.copyWith(
      tasks: [task, ..._extState.tasks.where((t) => t.songPath != item.path)],
    );
    _pending.add(task);
    _drain();
  }

  /// 网盘直链解析（下载用）：凭据/分享上下文对齐播放链路 _playCloud，
  /// 优先复用播放直链缓存，解析结果回写缓存。
  Future<CloudDirectLink> _resolveCloudLinkForDownload(QueueItem item) async {
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) {
      throw StateError(tr('网盘歌曲信息缺失，请重新添加'));
    }
    final provider = cloudProviderByIdRef(_ref, ctx.provider);
    if (provider == null) throw StateError(tr('该网盘暂未支持'));

    final cached = await _ref
        .read(directLinkCacheProvider)
        .get(item.path, provider.directLinkTtl);
    if (cached != null) return cached;

    var cred = ctx.accountId == '_' || ctx.accountId.isEmpty
        ? null
        : await _ref
              .read(cloudCredentialsStoreProvider)
              .credFor(provider.id, ctx.accountId);
    cred ??= await _ref
        .read(cloudCredentialsStoreProvider)
        .soleCredFor(provider.id);
    final fromShare = ctx.share != null && ctx.share!.directPlayable;
    if (cred == null && !fromShare) {
      throw StateError(tr('网盘账号未绑定或已失效'));
    }
    final link = fromShare
        ? await provider.getShareDirectLink(cred, ctx.share!, ctx.file)
        : await provider.getDirectLink(
            cred ?? const <String, String>{},
            ctx.file,
          );
    _ref.read(directLinkCacheProvider).put(item.path, link);
    return link;
  }

  /// 网盘歌曲实际下载：直链 + headers 复用 rust 流式下载与 MediaStore 回退；
  /// 无在线音源元数据，跳过歌词/封面/元数据收尾（网盘文件自带内嵌标签）。
  Future<(String, String)> _performCloudDownload(
    DownloadTask task,
    AppSettings? settings,
  ) async {
    final item = QueueItem(
      path: task.songPath,
      title: task.title,
      artist: task.artist,
      album: task.album,
      source: task.source,
      cloudInfoJson: task.cloudInfoJson,
    );
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) throw StateError(tr('网盘歌曲信息缺失，请重新添加'));
    final link = await _resolveCloudLinkForDownload(item);

    _updateTask(task.songPath, progressPercent: 40);

    final dir = await _downloadDir();
    // 伪 URL 仅用于 rust 侧扩展名推断（网盘文件名自带正确扩展名；
    // 直链 URL 文件名多为 hash，不可作文件名来源）。
    final extUrl =
        'https://cloud-download.local/${Uri.encodeComponent(ctx.file.name)}';
    final headersJson = jsonEncode(link.headers);
    if (SafChannel.isSafTree(dir)) {
      final safPath = await _safTreeDownload(
        treeUri: dir,
        url: link.url,
        nameUrl: extUrl,
        item: item,
        parsed: const {},
        settings: settings,
        headersJson: headersJson,
        title: task.title,
        artist: task.artist,
        album: task.album,
        quality: 'source',
        onlyIfMissing: true,
      );
      if (safPath == null) {
        AppLog.error('下载', 'SAF 自定义目录写入失败：目录授权不可用');
        throw StateError(tr('下载目录不可用，请重新选择'));
      }
      _updateTask(task.songPath, progressPercent: 95);
      return (safPath, 'source');
    }
    final (destPath, resolveFallback) = await _resolveDestPath(
      dir: dir,
      title: task.title,
      artist: task.artist,
      album: task.album,
      url: extUrl,
      quality: 'source',
      keepSourceFilename: false,
      fileNameStyle: settings?.downloadFileNameStyle ?? 'artist-title',
      overwriteExisting: settings?.overwriteExisting ?? false,
    );

    // 直写目录不可用（不存在/无权限）：跳过直写，直接走 MediaStore 兼容写入
    if (resolveFallback) {
      final fallback = await _mediaStoreFallback(
        url: link.url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: const {},
        settings: settings,
        headersJson: headersJson,
      );
      if (fallback == null) {
        AppLog.error('下载', 'MediaStore 回退也失败：目录 $dir 不可用');
        throw StateError(tr('下载目录不可用，请重新选择'));
      }
      AppLog.warn('下载', '已回退写入：$fallback（目标目录 ${p.basename(dir)}）');
      _updateTask(task.songPath, progressPercent: 95);
      return (fallback, 'source');
    }

    _updateTask(task.songPath, progressPercent: 60);

    var finalPath = destPath;
    try {
      await downloadOnlineSong(
        url: link.url,
        destPath: destPath,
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
        url: link.url,
        dir: dir,
        destPath: destPath,
        item: item,
        parsed: const {},
        settings: settings,
        headersJson: headersJson,
      );
      if (fallback == null) {
        AppLog.error('下载', 'MediaStore 回退也失败：$msg');
        rethrow;
      }
      AppLog.warn('下载', '已回退写入：$fallback（目标目录 ${p.basename(dir)}）');
      finalPath = fallback;
    }

    // 网盘文件可能自带内嵌标签：收尾按开关走，且仅缺标题时才补写，
    // 已有标签（含封面/歌词）的原文件保持原样
    if (finalPath == destPath) {
      _updateTask(task.songPath, progressPercent: 85);
      await _finalizeExtras(
        item,
        finalPath,
        const {},
        settings,
        onlyIfMissing: true,
      );
    }

    _updateTask(task.songPath, progressPercent: 95);

    return (finalPath, 'source');
  }

  Future<bool> isAlreadyDownloaded(String songPath) async {
    final matched =
        _extState.history
            .where((h) => h.songPath == songPath && h.filePath.isNotEmpty)
            .toList()
          ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final h in matched) {
      try {
        if (SafChannel.isSafPath(h.filePath)) {
          final split = SafChannel.splitSafPath(h.filePath);
          if (split != null && await SafChannel.isTreeAvailable(split.$1)) {
            return true;
          }
          continue;
        }
        if (await File(h.filePath).exists()) return true;
      } catch (e) {
        AppLog.debug('download', '检查下载文件失败: $e');
      }
    }
    return false;
  }

  /// 已下载且本地文件仍存在的最新文件路径；无则返回 null。
  /// 供播放链路做"本地优先"（对齐桌面端：有本地下载就不走在线解析），
  /// 未下载的歌零磁盘 IO（先内存匹配再验文件）。
  Future<String?> localFileFor(String songPath) async {
    if (songPath.isEmpty) return null;
    final matched =
        _extState.history
            .where((h) => h.songPath == songPath && h.filePath.isNotEmpty)
            .toList()
          ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final h in matched) {
      try {
        if (SafChannel.isSafPath(h.filePath)) {
          final split = SafChannel.splitSafPath(h.filePath);
          if (split != null && await SafChannel.isTreeAvailable(split.$1)) {
            return h.filePath;
          }
          continue;
        }
        final f = File(h.filePath);
        if (await f.exists() && await f.length() > 0) return h.filePath;
      } catch (e) {
        AppLog.debug('download', '检查下载文件失败: $e');
      }
    }
    return null;
  }

  /// 跨源模糊匹配兜底：同一首歌从不同源（kw/wy/tx...）加入歌单/收藏时
  /// 播链键不同，精确匹配 [localFileFor] 命不中其他源的本地文件。
  /// 规则（保守，宁缺勿错）：标题归一化后完全相等 + 歌手归一化相等或
  /// 互为包含（合作曲 "/"、"："）+ 双方都有时长时差值 ≤3s；
  /// 多条命中取最新且文件存在。未命中零磁盘 IO。
  Future<String?> localFileFuzzyFor({
    required String title,
    String? artist,
    int? durationMs = 0,
    String? excludeSongPath,
  }) async {
    final normTitle = DownloadManager._normForMatch(title);
    if (normTitle.isEmpty) return null;
    final normArtist = DownloadManager._normForMatch(artist ?? '');
    final candidates =
        _extState.history
            .where(
              (h) =>
                  h.filePath.isNotEmpty &&
                  h.songPath != excludeSongPath &&
                  DownloadManager._normForMatch(h.title ?? h.fileName) ==
                      normTitle,
            )
            .toList()
          ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    for (final h in candidates) {
      final hArtist = DownloadManager._normForMatch(h.artist ?? '');
      final artistOk =
          normArtist.isEmpty ||
          hArtist.isEmpty ||
          hArtist == normArtist ||
          hArtist.contains(normArtist) ||
          normArtist.contains(hArtist);
      if (!artistOk) continue;
      final hDur = h.durationMs;
      if (hDur > 0 && (durationMs ?? 0) > 0) {
        if ((hDur - durationMs!).abs() > 3000) continue;
      }
      try {
        final f = File(h.filePath);
        if (await f.exists() && await f.length() > 0) return h.filePath;
      } catch (e) {
        AppLog.debug('download', '检查下载文件失败: $e');
      }
    }
    return null;
  }
}
