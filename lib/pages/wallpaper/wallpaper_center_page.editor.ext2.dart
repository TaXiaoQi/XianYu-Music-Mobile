part of 'wallpaper_center_page.editor.dart';

extension _CustomWallpaperEditorStatePart2 on _CustomWallpaperEditorState {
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
