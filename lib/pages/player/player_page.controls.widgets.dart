part of 'player_page.dart';

class _GlassControlCard extends ConsumerWidget {
  const _GlassControlCard({
    required this.notifier,
    required this.current,
    this.landscape = false,
    this.onMore,
  });
  final PlayerNotifier notifier;
  final QueueItem? current;
  final bool landscape;

  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    final playerLiquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.playerLiquidGlass),
            ) ??
            true) &&
        !lowPerf;
    final frosted = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.frostedGlass ?? false),
    );
    final budget = watchBlurBudget(ref, BlurSurfaceType.drawerOrSheet);
    final error = ref.watch(playerProvider.select((s) => s.error));

    final content = Padding(
      padding: landscape
          ? const EdgeInsets.fromLTRB(8, 10, 8, 12)
          : const EdgeInsets.fromLTRB(20, 10, 20, 14),
      child: current == null
          ? Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text(tr('暂无播放'))),
            )
          : landscape
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RepaintBoundary(
                  child: _ProgressBar(notifier: notifier, showTime: false),
                ),
                const SizedBox(height: 4),
                _LandscapeControlsRow(
                  notifier: notifier,
                  current: current,
                  onMore: onMore,
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TitleRow(current: current!),
                if (error != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.error_outline, size: 15, color: scheme.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          error,
                          style: TextStyle(fontSize: 12, color: scheme.error),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                RepaintBoundary(child: _ProgressBar(notifier: notifier)),
                const SizedBox(height: 2),
                _Controls(notifier: notifier),
              ],
            ),
    );

    if (lowPerf || (!frosted && !playerLiquid)) {
      return Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.5),
          ),
        ),
        child: content,
      );
    }

    if (playerLiquid) {
      final quality = liquidGlassQualitySetting(ref);
      return XianyuGlass(
        radius: 26,
        refract: xianyuRefractOf(quality),
        chroma: xianyuChromaOf(quality),
        blurSigma: surfaceBlurSigma(
          base: 4,
          budget: budget,
          type: BlurSurfaceType.drawerOrSheet,
        ),
        backgroundColor: xianyuSurfaceTint(context, ref, quality),
        specular: xianyuSpecularOf(quality),
        edgeAmount: xianyuEdgeOf(quality),
        saturation: xianyuSaturationOf(quality),
        child: content,
      );
    }

    final glassColor = wallpaperGlassActive(ref)
        ? wallpaperGlassFill(context, ref)
        : (isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.white.withValues(alpha: 0.6));

    final sigma = wallpaperGlassActive(ref)
        ? navSurfaceBlurSigma(ref)
        : surfaceBlurSigma(
            base: 15,
            budget: budget,
            type: BlurSurfaceType.drawerOrSheet,
          );
    // 静态帧：转场/动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: cheapBackdropBlur(sigma),
          child: Container(
            decoration: BoxDecoration(
              color: surfaceFillWithBudget(glassColor, budget),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.5),
              ),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _TitleRow extends ConsumerWidget {
  const _TitleRow({required this.current});
  final QueueItem current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final chain = _resolveAudioChain(ref, current);
    final isFav = ref.watch(favoritesProvider).contains(current.path);
    final currentQuality = ref.watch(
      playerProvider.select((s) => s.currentQuality),
    );
    final lyricsEnabled = ref.watch(
      settingsProvider.select(
        (s) => s.valueOrNull?.floatingLyricsEnabled ?? false,
      ),
    );
    final mvRequested = ref.watch(mvProvider.select((s) => s.requested));
    final mvQuality = ref.watch(
      mvProvider.select((s) => s.source?.videoQuality),
    );
    final mvQualityShown =
        mvRequested && mvQuality != null && mvQuality.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      current.title.isEmpty ? tr('未知曲目') : current.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      current.artist.isEmpty ? tr('未知歌手') : current.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (current.isOnline)
                PressableScale(
                  pressScale: 0.88,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _showQualitySheet(context, ref),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Text(
                        mvQualityShown
                            ? mvQuality
                            : _qualityLabel(currentQuality),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color:
                              (mvQualityShown ||
                                  (currentQuality != null &&
                                      isLosslessQuality(currentQuality)))
                              ? scheme.primary
                              : const Color(0xFFEC4141).withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                  ),
                ),
              if (chain.known) ...[
                const SizedBox(width: 6),
                _AudioFormatBadge(chain: chain, dense: true),
              ],
              const _SpatialAudioBadge(),
              const SizedBox(width: 4),
              PressableScale(
                pressScale: 0.88,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: mvRequested
                      ? null
                      : () =>
                            _toggleFloatingLyrics(context, ref, lyricsEnabled),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: _StateSwapIcon(
                      stateKey: lyricsEnabled,
                      child: Container(
                        width: 24,
                        height: 24,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: !mvRequested && lyricsEnabled
                              ? scheme.primary.withValues(alpha: 0.14)
                              : Colors.transparent,
                        ),
                        child: Text(
                          tr('词'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: mvRequested
                                ? Colors.white.withValues(alpha: 0.32)
                                : lyricsEnabled
                                ? scheme.primary
                                : Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: _StateSwapIcon(
                    stateKey: isFav,
                    child: themeSlotIcon(
                      ref,
                      'action.favorite',
                      fallback: isFav ? Icons.favorite : Icons.favorite_border,
                      size: 22,
                      color: isFav
                          ? const Color(0xFFEC4141)
                          : Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                  tooltip: tr('收藏'),
                  onPressed: () =>
                      ref.read(favoritesProvider.notifier).toggle(current),
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 36,
                  ),
                  padding: EdgeInsets.zero,
                  icon: themeSlotIcon(
                    ref,
                    'action.share',
                    fallback: Icons.ios_share,
                    size: 22,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                  tooltip: tr('分享歌曲'),
                  onPressed: () => _shareCurrent(context, ref, current),
                ),
              ),
              if (current.isOnline)
                PressableScale(
                  pressScale: 0.88,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    icon: themeSlotIcon(
                      ref,
                      'action.download',
                      fallback: Icons.download_outlined,
                      size: 22,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                    tooltip: tr('下载歌曲'),
                    onPressed: () =>
                        _showDownloadQualitySheet(context, ref, current),
                  ),
                ),
              if (current.isOnline)
                PressableScale(
                  pressScale: 0.88,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 36,
                    ),
                    padding: EdgeInsets.zero,
                    icon: themeSlotIcon(
                      ref,
                      'player.comment',
                      fallback: Icons.mode_comment_outlined,
                      size: 22,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                    tooltip: tr('评论'),
                    onPressed: () => showSheetDialog<void>(
                      context,
                      (_) => CommentSheet(songJson: current.onlineSongJson),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
