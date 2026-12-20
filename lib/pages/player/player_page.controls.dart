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

Future<void> _shareCurrent(
  BuildContext context,
  WidgetRef ref,
  QueueItem current,
) async {
  await showSongShareSheet(context, ref: ref, song: current);
}

void _showQualitySheet(BuildContext context, WidgetRef ref) {
  final mv = ref.read(mvProvider);
  if (mv.requested) {
    showSheetDialog<void>(context, (_) => const _MvQualitySheet());
    return;
  }
  final notifier = ref.read(playerProvider.notifier);
  showSheetDialog<void>(context, (_) => _QualitySheet(notifier: notifier));
}

void _showDownloadQualitySheet(
  BuildContext context,
  WidgetRef ref,
  QueueItem song,
) {
  final notifier = ref.read(playerProvider.notifier);
  final mv = ref.read(mvProvider);
  if (mv.requested && mv.ready && mv.source != null) {
    showSheetDialog<void>(context, (_) => _MvDownloadSheet(song: song));
    return;
  }
  showSheetDialog<void>(
    context,
    (_) => _DownloadQualitySheet(notifier: notifier, song: song),
  );
}

String _qualityLabel(String? q) {
  if (q == null || q.isEmpty) return 'HQ';
  switch (q) {
    case 'mgg':
      return 'MGG';
    case '128k':
      return '128K';
    case '192k':
      return '192K';
    case '320k':
      return '320K';
    case 'flac':
      return 'FLAC';
    case 'flac24bit':
      return 'FLAC24';
    case 'hires':
      return 'Hi-Res';
    case 'vinyl':
      return tr('黑胶');
    case 'dolby':
      return tr('杜比');
    case 'dts':
      return 'DTS';
    case 'atmos':
      return 'Atmos';
    case 'atmos_plus':
      return 'Atmos+';
    case 'atmos_pro':
      return tr('全景声916');
    case 'master':
      return 'Master';
    case 'spatial':
      return tr('空间音频');
    default:
      return q.toUpperCase();
  }
}

String _fmtKhz(int rate) {
  final k = rate % 1000 == 0
      ? '${rate ~/ 1000}'
      : (rate / 1000).toStringAsFixed(1);
  return '${k}kHz';
}

class _ProgressBar extends ConsumerWidget {
  const _ProgressBar({required this.notifier, this.showTime = true});
  final PlayerNotifier notifier;

  final bool showTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final mvCtrl = ref.watch(
      mvProvider.select(
        (s) => (s.audioTakenOver && s.ready) ? s.controller : null,
      ),
    );
    if (mvCtrl != null && mvCtrl.value.isInitialized) {
      return ListenableBuilder(
        listenable: mvCtrl,
        builder: (context, _) {
          final v = mvCtrl.value;
          return _bar(
            context,
            scheme,
            position: v.position.inMilliseconds / 1000.0,
            dur: v.duration.inMilliseconds / 1000.0,
            onCommit: (secs) =>
                ref.read(mvProvider.notifier).seekToMvSeconds(secs),
          );
        },
      );
    }
    final position = ref.watch(playerProvider.select((s) => s.position));
    final dur = ref.watch(playerProvider.select((s) => s.duration));
    return _bar(
      context,
      scheme,
      position: position,
      dur: dur,
      onCommit: (v) => _seekAudioWithMv(ref, notifier, v),
    );
  }

  Widget _bar(
    BuildContext context,
    ColorScheme scheme, {
    required double position,
    required double dur,
    required void Function(double secs) onCommit,
  }) {
    return _SeekArea(
      position: position,
      dur: dur,
      onCommit: onCommit,
      showTime: showTime,
    );
  }
}

/// 进度条 + 拖动时间气泡（桌面端同款：拖动时缩略图上方显示「当前/总时长」）
class _SeekArea extends StatefulWidget {
  const _SeekArea({
    required this.position,
    required this.dur,
    required this.onCommit,
    required this.showTime,
  });

  final double position;
  final double dur;
  final void Function(double secs) onCommit;
  final bool showTime;

  @override
  State<_SeekArea> createState() => _SeekAreaState();
}

class _SeekAreaState extends State<_SeekArea> {
  double? _draft;

  String _fmt(double s) {
    final m = s ~/ 60;
    final sec = (s % 60).floor();
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasDuration = widget.dur > 0;
    final v = hasDuration
        ? (_draft ?? widget.position).clamp(0.0, widget.dur)
        : 0.0;
    final ratio = hasDuration ? (v / widget.dur).clamp(0.0, 1.0) : 0.0;
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            // 与下方 SliderTheme 的 overlay/thumb 半径对应：轨道两端各缩进 14
            final thumbX = 14 + ratio * (w - 28);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor: scheme.onSurface.withValues(
                      alpha: 0.12,
                    ),
                    thumbColor: scheme.primary,
                    overlayColor: scheme.primary.withValues(alpha: 0.16),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: CommittedSlider(
                    value: v,
                    min: 0,
                    max: hasDuration ? widget.dur : 1.0,
                    enabled: hasDuration,
                    onChangeLive: hasDuration
                        ? (x) => setState(() => _draft = x)
                        : null,
                    onCommit: hasDuration
                        ? (x) {
                            setState(() => _draft = null);
                            widget.onCommit(x);
                          }
                        : null,
                  ),
                ),
                if (_draft != null && hasDuration)
                  Positioned(
                    left: (thumbX - 45).clamp(0.0, math.max(0.0, w - 90)),
                    bottom: 34,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '${_fmt(v)}/${_fmt(widget.dur)}',
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.0,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (widget.showTime)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _fmt(v),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  hasDuration ? _fmt(widget.dur) : '--:--',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.notifier});
  final PlayerNotifier notifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final playMode = ref.watch(playerProvider.select((s) => s.playMode));
    final resolving = ref.watch(playerProvider.select((s) => s.resolving));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: themeSlotWidget(
                    ref,
                    'player.mode',
                    size: 28,
                    fallback: _PlayModeIcon(
                      mode: playMode,
                      color: scheme.onSurfaceVariant,
                      size: 28,
                    ),
                  ),
                  onPressed: notifier.cyclePlayMode,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: const Icon(Icons.skip_previous),
                  onPressed: notifier.previous,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.4),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: resolving
                    ? const Padding(
                        padding: EdgeInsets.all(18),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : PressableScale(
                        pressScale: 0.92,
                        child: IconButton(
                          icon: PlayPauseMorphIcon(
                            playing: isPlaying,
                            size: 34,
                            color: Colors.white,
                          ),
                          iconSize: 34,
                          onPressed: notifier.toggle,
                        ),
                      ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: const Icon(Icons.skip_next),
                  onPressed: notifier.next,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: themeSlotIcon(
                    ref,
                    'player.queue',
                    fallback: Icons.queue_music,
                    size: 28,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => _showQueueSheet(context, ref),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showQueueSheet(BuildContext context, WidgetRef ref) {
    showSheetDialog<void>(
      context,
      (_) => _QueueSheet(player: ref.read(playerProvider)),
    );
  }
}

String _qualityAbbr(String? q) {
  switch (q) {
    case null:
    case '':
      return 'HQ';
    case 'mgg':
      return 'LQ';
    case '128k':
      return '128';
    case '192k':
      return '192';
    case '320k':
      return 'HQ';
    case 'flac':
      return 'SQ';
    case 'flac24bit':
      return 'HR';
    case 'hires':
      return 'HRA';
    case 'vinyl':
      return 'VL';
    case 'dolby':
      return 'DA';
    case 'dts':
      return 'DT';
    case 'atmos':
      return 'AT';
    case 'atmos_plus':
      return 'AT+';
    case 'atmos_pro':
      return 'AT9';
    case 'master':
      return 'MS';
    default:
      return q.toUpperCase();
  }
}

/// 状态切换图标的统一形变动效，与播放顺序图标同款：
/// 旧态反向旋转收缩淡出，新态四分之一圈回弹摆入。
/// [stateKey] 变化即触发切换动画，[child] 为当前态图标。
class _StateSwapIcon extends StatelessWidget {
  const _StateSwapIcon({required this.stateKey, required this.child});

  final Object stateKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => RotationTransition(
        turns: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
      ),
      child: KeyedSubtree(key: ValueKey(stateKey), child: child),
    );
  }
}

class _PlayModeIcon extends StatelessWidget {
  const _PlayModeIcon({
    required this.mode,
    required this.color,
    this.size = 24,
  });

  final int mode;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    // 模式切换：旧图标反向旋转收缩淡出，新图标四分之一圈旋转回弹淡入
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => RotationTransition(
        turns: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(mode),
        child: CustomPaint(
          size: Size.square(size),
          painter: _PlayModePainter(mode: mode, color: color),
        ),
      ),
    );
  }
}

Future<void> _toggleFloatingLyrics(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  final n = ref.read(settingsProvider.notifier);
  if (enabled) {
    await n.setFloatingLyricsEnabled(false);
    return;
  }
  final granted = await FloatingLyricsController.isPermissionGranted();
  if (!granted) {
    if (!context.mounted) return;
    final go = await showPredictiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr('桌面歌词需要悬浮窗权限')),
        content: Text(tr('开启后歌词窗可显示在其他应用上层。需要前往系统设置授予「显示在其他应用上层」权限。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('去授权')),
          ),
        ],
      ),
    );
    if (go == true) {
      // 不立即切换开关：跳系统设置，回前台后由控制器复检权限，
      // 授权成功才开启；被拦截则保持关闭
      await ref
          .read(floatingLyricsControllerProvider)
          .requestEnableViaSettings();
    }
    return;
  }
  await n.setFloatingLyricsEnabled(true);
}
