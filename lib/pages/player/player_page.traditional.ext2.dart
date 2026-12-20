part of 'player_page.dart';

extension _TraditionalPlayerLayoutStatePart2 on _TraditionalPlayerLayoutState {
  Widget _buildCoverSection(
    BuildContext context, {
    bool showLyricPreview = true,
    bool immersive = false,
    double immersiveTopGap = 0,
  }) {
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    if (immersive) {
      // 沉浸封面：真封面已由背景层承担，这里只留标题、歌手与歌词预览
      return Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(height: immersiveTopGap),
          _buildCaption(context, inset: 22),
          const SizedBox(height: 26),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Align(
                alignment: switch (_coverLyricAlign) {
                  'center' => Alignment.center,
                  'right' => Alignment.centerRight,
                  _ => Alignment.centerLeft,
                },
                child: _LyricPreview(
                  current: widget.current,
                  align: _coverLyricAlign,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, cons) {
        final coverTierScale = switch (_coverSizeTier) {
          'medium' => 0.85,
          'small' => 0.70,
          _ => 1.0,
        };
        final coverSize =
            math.min(
              cons.maxWidth * (showLyricPreview ? 0.85 : 0.92),
              cons.maxHeight * (showLyricPreview ? 0.6 : 0.88),
            ) *
            coverTierScale;
        final hInset = (cons.maxWidth - coverSize) / 2;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            showLyricPreview
                ? const SizedBox(height: 14)
                : const Expanded(child: SizedBox.shrink()),
            Center(
              child: Hero(
                tag: 'player-cover',
                flightShuttleBuilder:
                    (ctx, animation, direction, fromCtx, toCtx) {
                      final scheme = Theme.of(context).colorScheme;
                      return PlayerCoverShuttle(
                        animation: animation,
                        songPath: widget.current?.path ?? '',
                        networkUrl: widget.current?.coverUrl,
                        fromRadius: 23,
                        toRadius: 23,
                        borderColor: Colors.white.withValues(alpha: 0.14),
                        shadow: BoxShadow(
                          color: Colors.black.withValues(alpha: 0.35),
                          blurRadius: 28,
                          offset: const Offset(0, 10),
                        ),
                        gradient: [
                          scheme.primary,
                          scheme.primary.withValues(alpha: 0.72),
                        ],
                      );
                    },
                child: FlyingCoverAnchor(
                  child: CoverReturnSource(
                    songPath: widget.current?.path,
                    networkUrl: widget.current?.coverUrl,
                    child: _TraditionalCover(
                      size: coverSize,
                      current: widget.current,
                      eq: _eq,
                      flash: _flashOn,
                      playing: isPlaying,
                      onTap: () => _switchPage(1),
                    ),
                  ),
                ),
              ),
            ),
            if (showLyricPreview) ...[
              const SizedBox(height: 30),
              _buildCaption(context, inset: hInset),
            ],
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: hInset),
                child: Align(
                  alignment: switch (_coverLyricAlign) {
                    'center' => Alignment.center,
                    'right' => Alignment.centerRight,
                    _ => Alignment.centerLeft,
                  },
                  child: showLyricPreview
                      ? _LyricPreview(
                          current: widget.current,
                          align: _coverLyricAlign,
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCaption(BuildContext context, {required double inset}) {
    final c = widget.current;
    final chain = _resolveAudioChain(ref, c);
    final isFav =
        c != null &&
        ref.watch(favoritesProvider.select((s) => s.contains(c.path)));
    final fromDaily = c?.fromDailyRecommend ?? false;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: (20 * 1.2).ceilToDouble(),
                  child: _Marquee(
                    text: c?.title ?? '',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ),
                if (c != null && c.artist.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    c.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 14,
                      height: 1.2,
                    ),
                  ),
                ],
                if (chain.known ||
                    ref.watch(
                      spatialAudioProvider.select((s) => s.active),
                    )) ...[
                  const SizedBox(height: 7),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (chain.known)
                          _AudioFormatBadge(chain: chain, dense: true),
                        const _SpatialAudioBadge(),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (fromDaily)
            PressableScale(
              pressScale: 0.88,
              child: InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => _reportDailyDislike(context, c),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: CustomPaint(
                      painter: _DislikeStrokePainter(
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                      child: Icon(
                        Icons.favorite_border,
                        size: 26,
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (fromDaily) const SizedBox(width: 8),
          PressableScale(
            pressScale: 0.88,
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: () {
                if (c != null) {
                  ref.read(favoritesProvider.notifier).toggle(c);
                }
              },
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: _StateSwapIcon(
                  stateKey: isFav,
                  child: themeSlotIcon(
                    ref,
                    'action.favorite',
                    fallback: isFav ? Icons.favorite : Icons.favorite_border,
                    size: 28,
                    color: isFav
                        ? const Color(0xFFEC4141)
                        : Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _reportDailyDislike(BuildContext context, QueueItem? c) async {
    if (c == null) return;
    final ciyuanxiId = ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isEmpty) {
      showXianYuToast(context, tr('请先登录后使用每日推荐'));
      return;
    }
    try {
      await ref.read(authProvider.notifier).requestAction(
        'report_daily_dislike',
        {'ciyuanxi_id': ciyuanxiId, 'song_name': c.title, 'singer': c.artist},
      );
    } catch (e) {
      AppLog.warn('ui', '上报不喜欢的歌曲失败: $e');
    }
    if (!context.mounted) return;
    showXianYuToast(context, tr('已减少此类推荐'));
    await ref.read(playerProvider.notifier).next();
  }

  Widget _buildActionsRow(BuildContext context) {
    final sfx = ref.watch(soundEffectProvider).settings;
    final bypass = sfx.bypass;
    final current = widget.current;
    final dl = ref.watch(downloadProvider);
    final isLocal = current != null && !current.isOnline;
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
    final dlActive =
        current != null &&
        dl.tasks.any(
          (t) =>
              t.songPath == current.path &&
              (t.status == DownloadStatus.waiting ||
                  t.status == DownloadStatus.downloading),
        );
    final dlDone =
        current != null &&
        (isLocal || dl.history.any((h) => h.songPath == current.path));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: _actionItem(
                context,
                icon: Icons.graphic_eq,
                tooltip: tr('音效'),
                active: !bypass && _hasPlayerEffects(sfx),
                enabled: !mvRequested,
                iconWidget: _StateSwapIcon(
                  stateKey: !bypass && _hasPlayerEffects(sfx),
                  child: Icon(
                    Icons.graphic_eq,
                    color: mvRequested
                        ? Colors.white.withValues(alpha: 0.32)
                        : (!bypass && _hasPlayerEffects(sfx)
                              ? Theme.of(context).colorScheme.primary
                              : Colors.white.withValues(alpha: 0.85)),
                  ),
                ),
                onTap: () => playerNavigatorKey.currentState?.push(
                  coverPageRoute<void>(
                    context,
                    (_) => const EffectsPage(),
                    settings: const RouteSettings(name: '/effects'),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: _qualityActionItem(
                context,
                quality: mvQualityShown ? mvQuality : currentQuality,
                onTap: () {
                  final c = current;
                  if (c == null) return;
                  if (c.isOnline) {
                    _showQualitySheet(context, ref);
                  } else {
                    showXianYuToast(context, tr('本地音乐以原音质播放'));
                  }
                },
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: _downloadActionItem(
                context,
                isLocal: isLocal,
                dlActive: dlActive,
                dlDone: dlDone,
                onTap: () {
                  if (current == null) return;
                  if (dlActive) {
                    showXianYuToast(context, tr('正在下载中…'));
                    return;
                  }
                  if (dlDone) {
                    showXianYuToast(
                      context,
                      isLocal ? tr('本地音乐已在设备') : tr('已下载，可到下载页查看'),
                    );
                    return;
                  }
                  _showDownloadQualitySheet(context, ref, current);
                },
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: _actionItem(
                context,
                icon: Icons.chat_bubble_outline,
                iconWidget: themeSlotWidget(
                  ref,
                  'player.comment',
                  size: 24,
                  fallback: _MessageCircleIcon(
                    size: 24,
                    color: current != null && current.isOnline
                        ? Colors.white.withValues(alpha: 0.85)
                        : Colors.white.withValues(alpha: 0.32),
                  ),
                ),
                tooltip: tr('评论'),
                enabled: current != null && current.isOnline,
                onTap: () {
                  final c = current;
                  if (c == null) return;
                  showSheetDialog<void>(
                    context,
                    (_) => CommentSheet(songJson: c.onlineSongJson!),
                  );
                },
              ),
            ),
          ),
          Expanded(
            child: Center(child: _lyricsActionItem(context, lyricsEnabled)),
          ),
        ],
      ),
    );
  }
}
