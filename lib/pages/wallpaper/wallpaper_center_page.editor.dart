import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import '../../src/core/application_logger.dart';
import '../../src/core/media_assets.dart';
import '../../src/core/motion_photo.dart';
import '../../src/core/settings.dart';
import '../../src/widgets/custom_background.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/i18n/i18n.dart';
import '../../src/widgets/press_scale.dart';

part 'wallpaper_center_page.editor.ext1.dart';
part 'wallpaper_center_page.editor.ext2.dart';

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
  void setPageState(VoidCallback fn) => setState(fn);

  late CustomBackground _draft;

  bool _draftImageExists = false;

  bool _landscape = false;

  double? _gestureBaseScale;

  double? _gestureBaseTx;

  double? _gestureBaseTy;

  @override
  void initState() {
    super.initState();
    _draft =
        ref.read(settingsProvider).valueOrNull?.customBackground ??
        CustomBackground.none;
    final ip = widget.initialImagePath;
    if (ip != null && ip.isNotEmpty) {
      unawaited(
        guardFuture(
          _initInitialDraft(ip),
          tag: 'lib/pages/wallpaper/wallpaper_center_page.editor.dart:89',
        ),
      );
    } else {
      unawaited(
        guardFuture(
          _checkDraftImageExists(),
          tag: 'lib/pages/wallpaper/wallpaper_center_page.editor.dart:96',
        ),
      );
    }
  }

  Future<void> _initInitialDraft(String ip) async {
    final ipExists = await File(ip).exists();
    final vp = widget.initialVideoPath;
    final hasMotion = vp != null && vp.isNotEmpty && await File(vp).exists();
    if (!mounted) return;
    if (!ipExists) {
      unawaited(
        guardFuture(
          _checkDraftImageExists(),
          tag: 'lib/pages/wallpaper/wallpaper_center_page.editor.dart:111',
        ),
      );
      return;
    }
    setState(() {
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
    });
    unawaited(
      guardFuture(
        _adoptInitialAssets(),
        tag: 'lib/pages/wallpaper/wallpaper_center_page.editor.dart:132',
      ),
    );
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
                      onPressed: pickImage,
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
                      onPressed: pickVideo,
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
                  onPressed: apply,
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
      const Radius.circular(radius),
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
