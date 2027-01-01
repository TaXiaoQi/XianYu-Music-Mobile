part of 'wallpaper_center_page.dart';

extension _WallpaperPreviewPageStatePart1 on _WallpaperPreviewPageState {
  bool get _isVideo {
    final mt = (jsonString(widget.wallpaper['mediaType']));
    return mt == 'video';
  }

  /// 动态壁纸（含视频文件），展示形态由 mediaType 决定，可在编辑器内切换
  bool get _hasVideo => ((jsonString(widget.wallpaper['videoUrl']))).isNotEmpty;

  bool get _hasLocal => _localPath != null;

  Future<void> _initPreviewVideo() async {
    final lp = _localPath;
    if (Platform.operatingSystem == 'ohos') {
      return;
    }
    if (lp == null || !await File(lp).exists()) {
      return;
    }
    await _disposePreviewVideo();
    final controller = VideoPlayerController.file(File(lp))
      ..setLooping(true)
      ..setVolume(0);
    _previewVideo = controller;
    try {
      await controller.initialize();
    } catch (_) {
      if (identical(_previewVideo, controller)) _previewVideo = null;
      _previewVideoReady = false;
      if (mounted) setPageState(() {});
      await controller.dispose().catchError((Object e) {
        AppLog.debug('async', '忽略异步异常: $e');
      });
      return;
    }
    if (!mounted || !identical(_previewVideo, controller)) {
      await controller.dispose().catchError((Object e) {
        AppLog.debug('async', '忽略异步异常: $e');
      });
      return;
    }
    setPageState(() {
      _previewVideoReady = true;
    });
    await controller.setVolume(0);
    unawaited(
      guardFuture(
        controller.play(),
        tag: 'lib/pages/wallpaper/wallpaper_center_page.gallery.ext1.dart:49',
      ),
    );
  }

  Future<void> _disposePreviewVideo() async {
    final old = _previewVideo;
    _previewVideo = null;
    _previewVideoReady = false;
    await old?.dispose().catchError((Object e) {
      AppLog.debug('async', '忽略异步异常: $e');
    });
  }

  Future<void> _resolveInitialLocalPath() async {
    final lp = (jsonString(widget.wallpaper['localPath']));
    if (lp.isEmpty) return;
    try {
      if (!await File(lp).exists()) return;
    } catch (e) {
      AppLog.debug('wallpaper', '检查本地壁纸失败: $e');
      return;
    }
    if (!mounted) return;
    setPageState(() => _localPath = lp);
    if (_isVideo) await _initPreviewVideo();
  }

  /// 确保主文件在本地。preferVideo=true 时拉取视频文件（用于静帧模式补齐动态层）；
  /// silent=true 时不更新下载记录/预览（供编辑器补拉副文件使用）。
  Future<String> _ensureLocal({
    bool preferVideo = false,
    bool silent = false,
  }) async {
    if (!preferVideo && _hasLocal) return _localPath!;
    final isVideo = preferVideo || _isVideo;
    final url = isVideo
        ? ((jsonString(widget.wallpaper['videoUrl'])))
        : ((jsonString(widget.wallpaper['imageUrl'])));
    if (url.isEmpty) throw Exception(tr('壁纸地址无效'));
    final dir = await MediaAssets.wallpaperDir();
    final id = widget.wallpaper['id'];
    final sha = (jsonString(widget.wallpaper['videoSha256']));
    final ext = isVideo ? 'mp4' : 'jpg';
    final cacheKey = isVideo && sha.isNotEmpty ? sha.substring(0, 8) : '';
    final file = File(
      p.join(
        dir.path,
        'wallpaper_$id${cacheKey.isEmpty ? '' : '_$cacheKey'}_${_safeName(widget.wallpaper)}.$ext',
      ),
    );
    var cachedFileReady = false;
    try {
      final stat = await file.stat();
      cachedFileReady = stat.type == FileSystemEntityType.file && stat.size > 0;
    } catch (e) {
      AppLog.debug('wallpaper', '检查壁纸缓存文件失败: $e');
    }
    if (cachedFileReady && (isVideo ? cacheKey.isNotEmpty : true)) {
      if (!silent) {
        await _recordDownload(widget.wallpaper, file.path);
        downloadsRevision.value++;
        if (mounted) {
          setPageState(() => _localPath = file.path);
          if (_isVideo) await _initPreviewVideo();
        }
      }
      return file.path;
    }
    final res = await appGet(Uri.parse(url));
    if (res.statusCode != 200) {
      throw Exception(tr('下载失败（HTTP {status}）', {'status': res.statusCode}));
    }
    final bytes = await consolidateBytes(res);
    if (isVideo && sha.isNotEmpty) {
      final actual = sha256.convert(bytes).toString();
      if (actual != sha.toLowerCase()) {
        throw Exception(tr('壁纸文件校验失败，请稍后重试'));
      }
    }
    await file.writeAsBytes(bytes);
    if (!silent) {
      await _recordDownload(widget.wallpaper, file.path);
      await _evictWallpaperCache(dir, keepPath: file.path);
      downloadsRevision.value++;
      if (mounted) {
        setPageState(() => _localPath = file.path);
        if (_isVideo) await _initPreviewVideo();
      }
    }
    return file.path;
  }

  /// 确保视频壁纸的静帧封面在本地，供编辑器内切换「展示图片」；失败不阻塞
  Future<String?> _ensurePosterLocal() async {
    try {
      final dir = await MediaAssets.wallpaperDir();
      final id = widget.wallpaper['id'];
      final posterFile = File(p.join(dir.path, 'wallpaper_${id}_poster.jpg'));
      try {
        final stat = await posterFile.stat();
        if (stat.type == FileSystemEntityType.file && stat.size > 0) {
          return posterFile.path;
        }
      } catch (e) {
        AppLog.debug('wallpaper', '检查壁纸封面缓存失败: $e');
      }
      var url = (jsonString(widget.wallpaper['videoPoster']));
      if (url.isEmpty) url = (jsonString(widget.wallpaper['imageUrl']));
      if (url.isEmpty) return null;
      final res = await appGet(Uri.parse(url));
      if (res.statusCode != 200) return null;
      final bytes = await consolidateBytes(res);
      if (bytes.isEmpty) return null;
      await posterFile.writeAsBytes(bytes);
      return posterFile.path;
    } catch (e) {
      AppLog.debug('wallpaper', '下载壁纸封面失败: $e');
      return null;
    }
  }

  String _safeName(Map<String, dynamic> w) {
    final t = (jsonString(w['title'], 'wallpaper'));
    return t.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  }

  /// 受保护的壁纸路径：正被引用的（全局背景 / 主题包页面壁纸）、下载记录
  /// 里登记的、以及刚写入的文件，一律不能当「缓存」淘汰。
  ///
  /// `XianYuWallpapers/` 语义上已是市场壁纸的资产库，不是可随手清空的缓存：
  /// 删掉受保护文件 = 用户「我的下载」里点开就报「本地文件已不存在」，
  /// 正在用的背景还会触发 PathNotFoundException。
  Set<String> _appliedWallpaperPaths() {
    final out = <String>{};
    final cb = ref.read(settingsProvider).valueOrNull?.customBackground;
    if (cb != null) {
      if (cb.imagePath.isNotEmpty) out.add(cb.imagePath);
      if (cb.motionVideoPath.isNotEmpty) out.add(cb.motionVideoPath);
    }
    final active = ref.read(themeLibraryProvider).active;
    final pages = active?.wallpapers;
    if (pages != null) {
      for (final PageWallpaper wp in pages.values) {
        if (wp.ref.isNotEmpty) out.add(wp.ref);
      }
    }
    return out;
  }

  /// 下载记录里登记的本地文件同样视为已入库资产
  Future<Set<String>> _protectedWallpaperPaths({String? keepPath}) async {
    final keep = _appliedWallpaperPaths();
    if (keepPath != null && keepPath.isNotEmpty) keep.add(keepPath);
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('xianyu_downloaded_wallpapers_v1');
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final lp = item['localPath'];
            if (lp is String && lp.isNotEmpty) keep.add(lp);
          }
        }
      }
    } catch (e) {
      AppLog.debug('wallpaper', '读取下载记录失败: $e');
    }
    return keep;
  }

  Future<void> _evictWallpaperCache(Directory dir, {String? keepPath}) async {
    try {
      final files = <File>[];
      await for (final e in dir.list(followLinks: false)) {
        if (e is File) files.add(e);
      }
      final entries = <({File file, DateTime modified, int size})>[];
      for (final f in files) {
        FileStat? stat;
        try {
          stat = await f.stat();
        } catch (e) {
          AppLog.debug('wallpaper', '读取壁纸文件信息失败: $e');
        }
        entries.add((
          file: f,
          modified: stat?.modified ?? DateTime.fromMillisecondsSinceEpoch(0),
          size: await _WallpaperPreviewPageState._fileSize(f),
        ));
      }
      var total = entries.fold<int>(0, (s, e) => s + e.size);
      if (total <= _WallpaperPreviewPageState._cacheLimitBytes) return;
      final keep = await _protectedWallpaperPaths(keepPath: keepPath);
      final active = _localPath;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (entry.file.path == active) continue;
        if (keep.contains(entry.file.path)) continue;
        try {
          await entry.file.delete();
        } catch (e) {
          AppLog.debug('wallpaper', '清理壁纸缓存文件失败: $e');
        }
        total -= entry.size;
        if (total <= _WallpaperPreviewPageState._cacheLimitBytes) break;
      }
    } catch (e) {
      AppLog.debug('wallpaper', '清理壁纸缓存失败: $e');
    }
  }

  Future<void> _saveOnly() async {
    if (_busy) return;
    setPageState(() {
      _busy = true;
      _result = null;
    });
    try {
      final path = await _ensureLocal();
      if (!mounted) return;
      setPageState(() {
        _busy = false;
        _result = tr('已保存：{path}', {'path': path});
      });
    } catch (e) {
      if (!mounted) return;
      setPageState(() {
        _busy = false;
        _result = tr('保存失败：{e}', {'e': e});
      });
    }
  }

  Future<void> _saveAndApply() async {
    if (_busy) return;
    setPageState(() {
      _busy = true;
      _result = null;
    });
    try {
      final path = await _ensureLocal();
      if (!mounted) return;
      setPageState(() => _busy = false);
      await _openCustomEditor(path);
    } catch (e) {
      if (!mounted) return;
      setPageState(() {
        _busy = false;
        _result = tr('保存失败：{e}', {'e': e});
      });
    }
  }

  Future<void> apply() async {
    if (_busy) return;
    final target = _localPath;
    if (target == null || !await File(target).exists()) {
      if (mounted) showXianYuToast(context, tr('请先保存壁纸'));
      return;
    }
    await _openCustomEditor(target);
  }
}
