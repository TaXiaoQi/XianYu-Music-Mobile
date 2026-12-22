part of 'wallpaper_center_page.editor.dart';

extension _CustomWallpaperEditorStatePart1 on _CustomWallpaperEditorState {
  Future<void> _checkDraftImageExists() async {
    final path = _draft.imagePath;
    if (path.isEmpty) {
      _draftImageExists = false;
      return;
    }
    var exists = false;
    try {
      exists = await File(path).exists();
    } catch (e) {
      AppLog.debug('wallpaper', '检查壁纸草稿文件失败: $e');
    }
    if (!mounted || _draft.imagePath != path) return;
    if (exists != _draftImageExists) {
      setPageState(() => _draftImageExists = exists);
    }
  }

  /// 初始媒体若不在资产库内则复制一份，并把草稿指向副本
  Future<void> _adoptInitialAssets() async {
    final ip = _draft.imagePath;
    if (ip.isEmpty || MediaAssets.isManaged(ip)) return;
    final adopted = await MediaAssets.adoptWallpaper(ip, stem: 'external');
    if (!mounted || adopted == null || adopted == ip) return;
    final vp = _draft.motionVideoPath;
    var video = vp;
    if (vp.isNotEmpty && !MediaAssets.isManaged(vp)) {
      final adoptedVideo = await MediaAssets.adoptWallpaper(
        vp,
        stem: 'external_video',
      );
      if (!mounted) return;
      if (adoptedVideo != null) video = adoptedVideo;
    }
    setPageState(() {
      _draft = _draft.copyWith(imagePath: adopted, motionVideoPath: video);
      _draftImageExists = true;
    });
  }

  Future<void> pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null) {
      AppLog.warn('wallpaper', 'pickImage cancelled');
      return;
    }
    AppLog.warn('wallpaper', 'pickImage picked path=${picked.path}');
    try {
      final dir = await MediaAssets.customBackgroundDir();
      final ts = DateTime.now().millisecondsSinceEpoch;
      // 动态照片：内嵌视频抽出到资产库，静帧也入库，可在编辑器切换形态
      final videoTarget = p.join(dir.path, 'wallpaper_$ts.mp4');
      final extracted = await extractMotionPhotoVideo(
        File(picked.path),
        videoTarget,
      );
      AppLog.warn('wallpaper', 'pickImage motionExtract=$extracted');
      if (extracted != null) {
        final still = await MediaAssets.adoptWallpaper(
          picked.path,
          stem: 'wallpaper_still',
        );
        if (!mounted) return;
        if (still != null) {
          await _cleanupOldBackgroundFiles(
            dir,
            keep: extracted,
            alsoKeep: still,
          );
          setPageState(() {
            _draft = _draft.copyWith(
              imagePath: still,
              motionVideoPath: extracted,
              mediaType: WallpaperMediaType.video,
            );
            _draftImageExists = true;
          });
        } else {
          await _cleanupOldBackgroundFiles(dir, keep: extracted);
          setPageState(() {
            _draft = _draft.copyWith(
              imagePath: extracted,
              motionVideoPath: '',
              mediaType: WallpaperMediaType.video,
            );
            _draftImageExists = true;
          });
        }
        return;
      }
      // 入库：GIF 原样保留动画，未知格式转 JPEG，原文件删了也不影响
      final ready = await MediaAssets.adoptWallpaper(
        picked.path,
        stem: 'wallpaper',
      );
      AppLog.warn('wallpaper', 'pickImage ready=$ready');
      if (ready != null) {
        await _cleanupOldBackgroundFiles(dir, keep: ready);
        if (!mounted) return;
        setPageState(() {
          _draft = _draft.copyWith(
            imagePath: ready,
            motionVideoPath: '',
            mediaType: WallpaperMediaType.image,
          );
          _draftImageExists = true;
        });
        return;
      }
      if (!mounted) return;
      showXianYuToast(context, tr('当前图片格式不受支持，请在相册中另存为 JPEG'));
    } catch (e) {
      AppLog.warn('wallpaper', 'pickImage failed: $e');
      if (mounted) showXianYuToast(context, tr('请先选择图片'));
    }
  }

  Future<void> pickVideo() async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    try {
      final dir = await MediaAssets.customBackgroundDir();
      var target = await MediaAssets.adoptWallpaper(
        picked.path,
        stem: 'wallpaper',
      );
      if (target == null) {
        // 部分机型 picker 只给不可直读的缓存路径：先落到目录再入库
        final ts = DateTime.now().millisecondsSinceEpoch;
        var ext = p.extension(picked.path).toLowerCase();
        if (ext.isEmpty || ext.length > 5) ext = '.mp4';
        final fallback = p.join(dir.path, 'wallpaper_$ts$ext');
        await picked.saveTo(fallback);
        target = fallback;
      }
      await _cleanupOldBackgroundFiles(dir, keep: target);
      if (!mounted) return;
      setPageState(() {
        _draft = _draft.copyWith(
          imagePath: target!,
          motionVideoPath: '',
          mediaType: WallpaperMediaType.video,
        );
        _draftImageExists = true;
      });
    } catch (e) {
      if (mounted) showXianYuToast(context, tr('请先选择视频'));
    }
  }

  Future<void> _cleanupOldBackgroundFiles(
    Directory dir, {
    required String keep,
    String? alsoKeep,
  }) async {
    try {
      final applied = ref.read(settingsProvider).valueOrNull?.customBackground;
      final appliedPath = applied?.imagePath ?? '';
      final appliedMotion = applied?.motionVideoPath ?? '';
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        final path = e.path;
        if (path == keep ||
            path == appliedPath ||
            path == appliedMotion ||
            path == alsoKeep) {
          continue;
        }
        final name = p.basename(path);
        if (name.startsWith('wallpaper_') ||
            name.startsWith('asset_') ||
            name.startsWith('external')) {
          await e.delete();
        }
      }
    } catch (e) {
      AppLog.debug('wallpaper', '清理旧壁纸文件失败: $e');
    }
  }

  Future<void> apply() async {
    if (_draft.imagePath.isEmpty) {
      showXianYuToast(context, tr('请先选择图片或视频'));
      return;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    await ref
        .read(settingsProvider.notifier)
        .setCustomBackground(_draft.copyWith(enabled: true));
    showXianYuToastByOverlay(overlay, tr('已应用自定义壁纸'));
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _restore() async {
    final overlay = Overlay.of(context, rootOverlay: true);
    await ref
        .read(settingsProvider.notifier)
        .setCustomBackground(CustomBackground.none);
    if (mounted) {
      setPageState(() {
        _draft = CustomBackground.none;
        _draftImageExists = false;
      });
    }
    showXianYuToastByOverlay(overlay, tr('已恢复默认背景'));
  }

  void _onPreviewScaleStart(ScaleStartDetails d) {
    if (_draft.imagePath.isEmpty) return;
    _gestureBaseScale = (_landscape ? _draft.landscapeScale : _draft.scale)
        .toDouble();
    _gestureBaseTx =
        (_landscape ? _draft.landscapeTranslateX : _draft.translateX)
            .toDouble();
    _gestureBaseTy =
        (_landscape ? _draft.landscapeTranslateY : _draft.translateY)
            .toDouble();
  }

  void _onPreviewScaleUpdate(ScaleUpdateDetails d, double bw, double bh) {
    final baseScale = _gestureBaseScale;
    final baseTx = _gestureBaseTx;
    final baseTy = _gestureBaseTy;
    if (baseScale == null || baseTx == null || baseTy == null) return;
    if (bw <= 0 || bh <= 0) return;

    double scale = (_landscape ? _draft.landscapeScale : _draft.scale)
        .toDouble();
    if (d.pointerCount >= 2) {
      scale = (baseScale * d.scale).clamp(80.0, 240.0);
    }

    final sEff = (scale / 100).clamp(1.0, 10.0).toDouble();
    final maxTx = ((sEff - 1) / 2 * 100).clamp(0.0, 100.0).toDouble();
    final maxTy = maxTx;
    final tx = (baseTx + d.focalPointDelta.dx / bw * 100)
        .clamp(-maxTx, maxTx)
        .toDouble();
    final ty = (baseTy + d.focalPointDelta.dy / bh * 100)
        .clamp(-maxTy, maxTy)
        .toDouble();

    setPageState(() {
      if (_landscape) {
        _draft = _draft.copyWith(
          landscapeScale: scale.round(),
          landscapeTranslateX: tx.round(),
          landscapeTranslateY: ty.round(),
        );
      } else {
        _draft = _draft.copyWith(
          scale: scale.round(),
          translateX: tx.round(),
          translateY: ty.round(),
        );
      }
    });
  }
}
