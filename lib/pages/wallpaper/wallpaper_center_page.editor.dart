part of 'wallpaper_center_page.dart';

class CustomWallpaperEditor extends ConsumerStatefulWidget {
  const CustomWallpaperEditor({
    super.key,
    this.initialImagePath,
    this.initialIsVideo = false,
    this.initialVideoPath,
    this.topInset = 0,
  });

  final String? initialImagePath;
  final bool initialIsVideo;

  /// 云端动态壁纸的视频文件（initialImagePath 为静帧封面），两者双保留以支持切换展示形态
  final String? initialVideoPath;
  final double topInset;

  @override
  ConsumerState<CustomWallpaperEditor> createState() =>
      _CustomWallpaperEditorState();
}

class WallpaperCustomApplyPage extends StatelessWidget {
  const WallpaperCustomApplyPage({
    super.key,
    required this.imagePath,
    this.mediaType = false,
    this.videoPath,
  });

  final String imagePath;
  final bool mediaType;
  final String? videoPath;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('自定义壁纸'))),
      body: CustomWallpaperEditor(
        initialImagePath: imagePath,
        initialIsVideo: mediaType,
        initialVideoPath: videoPath,
      ),
    );
  }
}

class _CustomWallpaperEditorState extends ConsumerState<CustomWallpaperEditor> {
  late CustomBackground _draft;
  bool _draftImageExists = false;
  bool _landscape = false;
  double? _gestureBaseScale;
  double? _gestureBaseTx;
  double? _gestureBaseTy;

  @override
  void initState() {
    super.initState();
    final ip = widget.initialImagePath;
    if (ip != null && ip.isNotEmpty && File(ip).existsSync()) {
      final vp = widget.initialVideoPath;
      final hasMotion = vp != null && vp.isNotEmpty && File(vp).existsSync();
      _draft = CustomBackground(
        imagePath: ip,
        motionVideoPath: hasMotion ? vp : '',
        mediaType: widget.initialIsVideo
            ? WallpaperMediaType.video
            : WallpaperMediaType.image,
        enabled: true,
        blur: 0,
        maskAlpha: 18,
      );
      _draftImageExists = true;
      // 传入的可能是任意外部路径（深链/分享/其他页面临时文件）：先入库
      // 再落盘设置，避免原文件被清掉后壁纸失效
      unawaited(_adoptInitialAssets());
    } else {
      _draft =
          ref.read(settingsProvider).valueOrNull?.customBackground ??
          CustomBackground.none;
      unawaited(_checkDraftImageExists());
    }
  }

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
      setState(() => _draftImageExists = exists);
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
    setState(() {
      _draft = _draft.copyWith(imagePath: adopted, motionVideoPath: video);
      _draftImageExists = true;
    });
  }

  Future<void> _pickImage() async {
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
          setState(() {
            _draft = _draft.copyWith(
              imagePath: still,
              motionVideoPath: extracted,
              mediaType: WallpaperMediaType.video,
            );
            _draftImageExists = true;
          });
        } else {
          await _cleanupOldBackgroundFiles(dir, keep: extracted);
          setState(() {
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
        setState(() {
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

  Future<void> _pickVideo() async {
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
      setState(() {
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

  Future<void> _apply() async {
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
      setState(() {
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

    setState(() {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final hasImage = _draftImageExists && _draft.imagePath.isNotEmpty;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16 + widget.topInset, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildPreviewCard(context, hasImage, isDark),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: PressableScale(
                    pressScale: 0.92,
                    child: OutlinedButton.icon(
                      onPressed: _pickImage,
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: Text(
                        hasImage && _draft.mediaType == WallpaperMediaType.image
                            ? tr('更换图片')
                            : tr('选择图片'),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PressableScale(
                    pressScale: 0.92,
                    child: OutlinedButton.icon(
                      onPressed: _pickVideo,
                      icon: const Icon(Icons.video_library_outlined, size: 18),
                      label: Text(
                        hasImage && _draft.mediaType == WallpaperMediaType.video
                            ? tr('更换视频')
                            : tr('选择视频'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (hasImage) ...[
              const SizedBox(height: 12),
              _ParamSlider(
                icon: Icons.blur_on,
                label: tr('模糊'),
                value: _draft.blur,
                min: 0,
                max: 40,
                divisions: 40,
                onChanged: (v) =>
                    setState(() => _draft = _draft.copyWith(blur: v)),
              ),
              _ParamSlider(
                icon: Icons.opacity,
                label: tr('不透明度'),
                value: _draft.opacity,
                min: 10,
                max: 100,
                divisions: 90,
                onChanged: (v) =>
                    setState(() => _draft = _draft.copyWith(opacity: v)),
              ),
              _ParamSlider(
                icon: Icons.dark_mode_outlined,
                label: tr('遮罩'),
                value: _draft.maskAlpha,
                min: 0,
                max: 60,
                divisions: 60,
                suffix: tr('压暗'),
                onChanged: (v) =>
                    setState(() => _draft = _draft.copyWith(maskAlpha: v)),
              ),
              const SizedBox(height: 4),
              if (_draft.motionVideoPath.isNotEmpty) ...[
                SegmentedButton<WallpaperMediaType>(
                  segments: [
                    ButtonSegment(
                      value: WallpaperMediaType.video,
                      label: Text(tr('展示视频')),
                    ),
                    ButtonSegment(
                      value: WallpaperMediaType.image,
                      label: Text(tr('展示图片')),
                    ),
                  ],
                  selected: {_draft.mediaType},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) => setState(
                    () => _draft = _draft.copyWith(mediaType: selection.first),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(tr('竖屏'))),
                  ButtonSegment(value: true, label: Text(tr('横屏'))),
                ],
                selected: {_landscape},
                showSelectedIcon: false,
                onSelectionChanged: (selection) =>
                    setState(() => _landscape = selection.first),
              ),
              _ParamSlider(
                icon: Icons.zoom_out_map,
                label: tr('缩放'),
                value: _landscape ? _draft.landscapeScale : _draft.scale,
                min: 80,
                max: 240,
                divisions: 160,
                onChanged: (v) => setState(
                  () => _draft = _landscape
                      ? _draft.copyWith(landscapeScale: v)
                      : _draft.copyWith(scale: v),
                ),
              ),
              _ParamSlider(
                icon: Icons.swap_horiz,
                label: tr('水平位移'),
                value: _landscape
                    ? _draft.landscapeTranslateX
                    : _draft.translateX,
                min: -100,
                max: 100,
                divisions: 200,
                onChanged: (v) => setState(
                  () => _draft = _landscape
                      ? _draft.copyWith(landscapeTranslateX: v)
                      : _draft.copyWith(translateX: v),
                ),
              ),
              _ParamSlider(
                icon: Icons.swap_vert,
                label: tr('垂直位移'),
                value: _landscape
                    ? _draft.landscapeTranslateY
                    : _draft.translateY,
                min: -100,
                max: 100,
                divisions: 200,
                onChanged: (v) => setState(
                  () => _draft = _landscape
                      ? _draft.copyWith(landscapeTranslateY: v)
                      : _draft.copyWith(translateY: v),
                ),
              ),
              _ParamSlider(
                icon: Icons.invert_colors,
                label: tr('组件底色'),
                value: _draft.widgetAlpha,
                min: 0,
                max: 90,
                divisions: 90,
                suffix: '%',
                onChanged: (v) =>
                    setState(() => _draft = _draft.copyWith(widgetAlpha: v)),
              ),
              const SizedBox(height: 4),
              SegmentedButton<WallpaperTextColor>(
                segments: [
                  ButtonSegment(
                    value: WallpaperTextColor.follow,
                    label: Text(tr('默认')),
                  ),
                  ButtonSegment(
                    value: WallpaperTextColor.light,
                    label: Text(tr('亮色字体')),
                  ),
                  ButtonSegment(
                    value: WallpaperTextColor.dark,
                    label: Text(tr('暗色字体')),
                  ),
                ],
                selected: {_draft.textMode},
                showSelectedIcon: false,
                onSelectionChanged: (selection) => setState(
                  () => _draft = _draft.copyWith(textMode: selection.first),
                ),
              ),
              const SizedBox(height: 20),
              PressableScale(
                pressScale: 0.92,
                child: FilledButton.icon(
                  onPressed: _apply,
                  icon: const Icon(Icons.check, size: 18),
                  label: Text(tr('保存并使用')),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (_draft.active) ...[
                const SizedBox(height: 8),
                Center(
                  child: PressableScale(
                    pressScale: 0.92,
                    child: TextButton(
                      onPressed: _restore,
                      child: Text(tr('恢复默认')),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewCard(BuildContext context, bool hasImage, bool isDark) {
    final scheme = Theme.of(context).colorScheme;
    final win = MediaQuery.sizeOf(context);
    final long = win.width > win.height ? win.width : win.height;
    final short = long > 0
        ? (win.width > win.height ? win.height : win.width)
        : 0.0;
    final portraitRatio = short > 0 ? short / long : 9 / 19.5;
    final landscapeRatio = 1 / portraitRatio;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        double bw;
        double bh;
        if (_landscape) {
          bh = maxW / landscapeRatio;
          if (bh > 240) bh = 240;
          bw = bh * landscapeRatio;
          if (bw > maxW) {
            bw = maxW;
            bh = bw / landscapeRatio;
          }
        } else {
          bh = 240;
          bw = bh * portraitRatio;
          if (bw > maxW) {
            bw = maxW;
            bh = bw / portraitRatio;
          }
        }
        Widget content;
        if (!hasImage) {
          content = ColoredBox(
            color: isDark ? const Color(0xFF262626) : const Color(0xFFE8E8E8),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.image_outlined,
                    size: 44,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _draft.mediaType == WallpaperMediaType.video
                        ? tr('未选择视频')
                        : tr('未选择图片'),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        } else {
          final textColor = switch (_draft.textMode) {
            WallpaperTextColor.light => Colors.white,
            WallpaperTextColor.dark => const Color(0xFF111111),
            WallpaperTextColor.follow => scheme.onSurface,
          };
          final shadow = Shadow(
            color: textColor.computeLuminance() > 0.5
                ? Colors.black.withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: 0.5),
            blurRadius: 6,
          );
          final modeLabel = switch (_draft.textMode) {
            WallpaperTextColor.light => tr('亮色字体'),
            WallpaperTextColor.dark => tr('暗色字体'),
            WallpaperTextColor.follow => tr('默认'),
          };
          content = Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              CustomBackgroundLayer(
                background: _draft.copyWith(enabled: true),
                forceOrientation: _landscape
                    ? Orientation.landscape
                    : Orientation.portrait,
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            tr('字体预览'),
                            style: TextStyle(
                              fontSize: 9,
                              letterSpacing: 2,
                              color: textColor.withValues(alpha: 0.6),
                              shadows: [shadow],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '夜航星',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: textColor,
                              shadows: [shadow],
                            ),
                          ),
                          Text(
                            tr('浅色和深色字体会直接预览在这里'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: textColor.withValues(alpha: 0.72),
                              shadows: [shadow],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      modeLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: textColor.withValues(alpha: 0.85),
                        shadows: [shadow],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        }
        return Center(
          child: Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _onPreviewScaleStart,
                  onScaleUpdate: (d) => _onPreviewScaleUpdate(d, bw, bh),
                  child: SizedBox(width: bw, height: bh, child: content),
                ),
              ),
              Positioned.fill(
                child: CustomPaint(
                  painter: _DashedRectPainter(
                    color: hasImage
                        ? Colors.white.withValues(alpha: 0.45)
                        : scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DashedRectPainter extends CustomPainter {
  _DashedRectPainter({required this.color});

  final Color color;
  static const double radius = 14;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.75),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = color;
    const dashLen = 5.0;
    const gapLen = 4.0;
    for (final metric in path.computeMetrics()) {
      double dist = 0;
      while (dist < metric.length) {
        final end = (dist + dashLen).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(dist, end), paint);
        dist = end + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRectPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _ParamSlider extends StatelessWidget {
  const _ParamSlider({
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.suffix,
  });

  final IconData icon;
  final String label;
  final int value;
  final int min;
  final int max;
  final int divisions;
  final String? suffix;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontSize: 14)),
              const Spacer(),
              Text(
                '$value${suffix ?? ''}',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          Slider(
            value: value.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: divisions,
            onChanged: (v) => onChanged(v.round()),
          ),
        ],
      ),
    );
  }
}
