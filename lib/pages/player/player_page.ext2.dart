part of 'player_page.dart';

extension _PlayerPageStatePart2 on _PlayerPageState {
  Widget _buildLandscapeAdvancedBody({
    required PlayerNotifier notifier,
    required QueueItem? current,
    required ColorScheme scheme,
    required int fontSizeIdx,
    required bool showTranslation,
    required bool showRomaji,
    required int offsetMs,
    required bool hasRomaji,
  }) {
    final mvReady = ref.watch(mvProvider.select((s) => s.ready));
    return _PlayerShell(
      current: current,
      isLandscape: true,
      top: [
        AutoHideChrome(
          visible: _chromeVisible,
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                PressableScale(
                  pressScale: 0.88,
                  child: IconButton(
                    icon: const Icon(Icons.keyboard_arrow_down, size: 28),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        current?.title ?? tr('正在播放'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      if (current?.artist != null)
                        Text(
                          current!.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.6),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 44),
              ],
            ),
          ),
        ),
      ],
      flexible: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _onContentAreaTap,
        child: mvReady
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 12, 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 20),
                        child: LayoutBuilder(
                          builder: (context, cons) {
                            final side = cons.maxWidth;
                            final coverSize = side * 0.9 < cons.maxHeight * 0.8
                                ? side * 0.9
                                : cons.maxHeight * 0.8;
                            return Center(
                              child: GestureDetector(
                                onTap: () {
                                  _setState(() => _showLyrics = !_showLyrics);
                                  ref
                                          .read(predictiveCoverReturnProvider)
                                          .lyricsActive
                                          .value =
                                      _showLyrics;
                                },
                                child: PressableScale(
                                  child: Hero(
                                    tag: 'player-cover',
                                    flightShuttleBuilder:
                                        (
                                          ctx,
                                          animation,
                                          direction,
                                          fromCtx,
                                          toCtx,
                                        ) => PlayerCoverShuttle(
                                          animation: animation,
                                          songPath: current?.path ?? '',
                                          networkUrl: current?.coverUrl,
                                          fromRadius: 23,
                                          toRadius: 31,
                                          borderColor: Colors.white.withValues(
                                            alpha: 0.18,
                                          ),
                                          shadow: BoxShadow(
                                            color: scheme.primary.withValues(
                                              alpha: 0.28,
                                            ),
                                            blurRadius: 36,
                                            spreadRadius: 2,
                                          ),
                                          gradient: [
                                            scheme.primary,
                                            scheme.primary.withValues(
                                              alpha: 0.72,
                                            ),
                                          ],
                                        ),
                                    child: FlyingCoverAnchor(
                                      child: CoverReturnSource(
                                        songPath: current?.path,
                                        networkUrl: current?.coverUrl,
                                        child: _BigCover(
                                          current: current,
                                          size: coverSize,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 22),
                        child: ClipRect(
                          child: RepaintBoundary(
                            child: _LyricsView(
                              key: _lyricsKey,
                              current: current,
                              visible: _showLyrics,
                              onTap: () {
                                _setState(() => _showLyrics = !_showLyrics);
                                ref
                                        .read(predictiveCoverReturnProvider)
                                        .lyricsActive
                                        .value =
                                    _showLyrics;
                              },
                              onRomajiAvailable: (has) {
                                if (_lyricsViewHasRomaji != has) {
                                  _setState(() => _lyricsViewHasRomaji = has);
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
      bottom: [
        RepaintBoundary(
          child: AutoHideChrome(
            visible: _chromeVisible,
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: _GlassControlCard(
                notifier: notifier,
                current: current,
                landscape: true,
                // advanced 模式横屏无更多弹层，沿用歌词调节（仅图标随行尾按钮换新）
                onMore: () =>
                    _TraditionalPlayerLayoutState._showLyricAdjustMenu(
                      context,
                      ref,
                      hasRomaji: hasRomaji,
                    ),
              ),
            ),
          ),
        ),
      ],
      overlay: null,
    );
  }
}
