part of 'player_page.dart';

extension _TraditionalPlayerLayoutStatePart1 on _TraditionalPlayerLayoutState {
  Future<void> _loadCoverAppearancePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _setState(() {
        _coverLyricAlign =
            prefs.getString('player_cover_lyric_align') ?? 'left';
        _coverSizeTier = prefs.getString('player_cover_size') ?? 'large';
      });
    } catch (e) {
      AppLog.warn('ui', '读取封面偏好设置失败: $e');
    }
  }

  Future<void> _setCoverLyricAlign(String v) async {
    if (_coverLyricAlign == v) return;
    _setState(() => _coverLyricAlign = v);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('player_cover_lyric_align', v);
    } catch (e) {
      AppLog.warn('ui', '保存封面歌词对齐设置失败: $e');
    }
  }

  Future<void> _setCoverSizeTier(String v) async {
    if (_coverSizeTier == v) return;
    _setState(() => _coverSizeTier = v);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('player_cover_size', v);
    } catch (e) {
      AppLog.warn('ui', '保存封面尺寸设置失败: $e');
    }
  }

  void _switchPage(int i) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        i,
        duration: _mvSwitchDuration,
        curve: _mvSwitchCurve,
      );
    }
    if (_showLyrics != (i == 1)) _setState(() => _showLyrics = i == 1);
    ref.read(predictiveCoverReturnProvider).lyricsActive.value = i == 1;
    _notifyHideMv(
      ref.read(mvProvider).ready &&
          _showLyrics &&
          !ref.read(isLandscapeProvider),
    );
  }

  void _notifyHideMv(bool hide) {
    if (_reportedHideMv == hide) return;
    _reportedHideMv = hide;
    widget.onHideMvChanged?.call(hide);
  }

  void _syncEq(bool isPlaying) {
    final run = _flashOn && isPlaying;
    if (run && !_eq.isAnimating) {
      _eq.repeat();
    } else if (!run && _eq.isAnimating) {
      _eq.stop();
      _eq.reset();
    }
  }

  Widget _buildLyricsPage(QueueItem? current) {
    return ClipRect(
      child: RepaintBoundary(
        child: _LyricsView(
          key: _lyricsKey,
          current: current,
          visible: _showLyrics,
          onTap: () {},
          onRomajiAvailable: (has) {
            if (_lyricsViewHasRomaji != has) {
              _setState(() => _lyricsViewHasRomaji = has);
            }
          },
        ),
      ),
    );
  }

  Widget _buildTraditionalPortrait(BuildContext context, QueueItem? current) {
    final mvReady = ref.watch(mvProvider.select((s) => s.ready));
    final immersive =
        !mvReady &&
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.immersiveCover),
            ) ??
            false);
    final mediaSize = MediaQuery.sizeOf(context);
    final mediaPaddingTop = MediaQuery.paddingOf(context).top;
    // 封面占屏幕上部约六成；标题落在渐变过渡带内，与截图观感一致
    final coverHeight = mediaSize.height * 0.62;
    final captionGap = math.max(
      16.0,
      mediaSize.height * 0.55 - mediaPaddingTop - 60,
    );
    final shell = _PlayerShell(
      current: current,
      top: [_buildTopBar(context)],
      flexible: mvReady
          ? AnimatedSlide(
              offset: _showLyrics ? Offset.zero : const Offset(0.08, 0),
              duration: _mvSwitchDuration,
              curve: _mvSwitchCurve,
              child: AnimatedOpacity(
                opacity: _showLyrics ? 1 : 0,
                duration: _mvSwitchDuration,
                curve: _mvSwitchCurve,
                child: IgnorePointer(
                  ignoring: !_showLyrics,
                  child: _buildLyricsPage(current),
                ),
              ),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    // 封面⇄歌词横移换页信号（同 PageSwitchTabView）：玻璃
                    // shader 降级、流光背景冻结按换页口径静默。点按切换的
                    // animateToPage 与手势拖拽都会派发 ScrollStart/End，
                    // depth!=0 的内层滚动不置位
                    if (notification.depth != 0) return false;
                    if (notification is ScrollStartNotification) {
                      setTabSwitching(true);
                    } else if (notification is ScrollEndNotification) {
                      setTabSwitching(false);
                    }
                    return false;
                  },
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: 2,
                    allowImplicitScrolling: true,
                    onPageChanged: (i) {
                      if (_showLyrics != (i == 1)) {
                        _setState(() => _showLyrics = i == 1);
                      }
                      ref
                              .read(predictiveCoverReturnProvider)
                              .lyricsActive
                              .value =
                          i == 1;
                    },
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return _KeepAliveWrap(
                          child: _buildCoverSection(
                            context,
                            immersive: immersive,
                            immersiveTopGap: captionGap,
                          ),
                        );
                      }
                      return _KeepAliveWrap(child: _buildLyricsPage(current));
                    },
                  ),
                ),
              ],
            ),
      bottom: [
        _buildActionsRow(context),
        const SizedBox(height: 4),
        RepaintBoundary(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: _ProgressBar(notifier: widget.notifier),
          ),
        ),
        _Controls(notifier: widget.notifier),
        const SizedBox(height: 32),
      ],
      overlay: null,
    );
    if (!immersive) return shell;
    // 封面层铺到状态栏下方并盖住顶栏区域；下方内容仍由 shell 正常排布。
    // 歌词模式：清晰封面层淡出+上滑退场，让位页面级模糊取色底，
    // 切回封面模式反向淡入
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: _showLyrics,
            child: AnimatedSlide(
              offset: _showLyrics ? const Offset(0, -0.35) : Offset.zero,
              duration: const Duration(milliseconds: 380),
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: _showLyrics ? 0 : 1,
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOut,
                // 图层边界：切页淡出/淡入期间整块内容（ShaderMask+大图）
                // 缓存为独立合成层，位移与透明度由合成器插值，
                // 不再逐帧重栅格化 saveLayer——沉浸模式滑歌词页的主要掉帧源
                child: RepaintBoundary(
                  child: _ImmersiveCoverBackdrop(
                    current: current,
                    height: coverHeight,
                  ),
                ),
              ),
            ),
          ),
        ),
        shell,
      ],
    );
  }

  Widget _buildTraditionalLandscape(BuildContext context, QueueItem? current) {
    final mvReady = ref.watch(mvProvider.select((s) => s.ready));
    return _PlayerShell(
      current: current,
      isLandscape: true,
      top: [
        AutoHideChrome(
          visible: widget.chromeVisible,
          alignment: Alignment.topCenter,
          child: _buildTopBar(context, landscape: true),
        ),
      ],
      flexible: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.onContentAreaTap,
        child: mvReady
            ? const SizedBox.shrink()
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 24),
                      child: _buildCoverSection(
                        context,
                        showLyricPreview: false,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12, right: 56),
                      child: ClipRect(
                        child: RepaintBoundary(
                          child: _LyricsView(
                            key: _lyricsKey,
                            current: current,
                            visible: true,
                            onTap: widget.onContentAreaTap ?? () {},
                            onRomajiAvailable: (hasRomaji) {
                              if (_lyricsViewHasRomaji != hasRomaji) {
                                _setState(
                                  () => _lyricsViewHasRomaji = hasRomaji,
                                );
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
      bottom: [
        AutoHideChrome(
          visible: widget.chromeVisible,
          alignment: Alignment.bottomCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RepaintBoundary(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  child: _ProgressBar(
                    notifier: widget.notifier,
                    showTime: false,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              _LandscapeControlsRow(
                notifier: widget.notifier,
                current: current,
                onMore: () => _showCoverMoreSheet(
                  context,
                  ref
                          .read(settingsProvider)
                          .valueOrNull
                          ?.floatingLyricsEnabled ??
                      false,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ],
      overlay: null,
    );
  }

  Widget _buildTopBar(BuildContext context, {bool landscape = false}) {
    return Padding(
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
            child: Center(
              child: landscape
                  ? Text(
                      widget.current?.title ?? tr('正在播放'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.94),
                      ),
                    )
                  : widget.mvReady
                  ? Text(
                      widget.current?.title ?? tr('正在播放'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    )
                  : _SegmentSwitcher(
                      items: [tr('封面'), tr('歌词')],
                      index: _showLyrics ? 1 : 0,
                      onChanged: _switchPage,
                    ),
            ),
          ),
          PressableScale(
            pressScale: 0.88,
            child: IconButton(
              icon: themeSlotIcon(
                ref,
                'action.share',
                fallback: Icons.ios_share,
                size: 20,
                color: Colors.white,
              ),
              tooltip: tr('分享歌曲'),
              onPressed: () {
                final c = widget.current;
                if (c != null) _shareCurrent(context, ref, c);
              },
            ),
          ),
        ],
      ),
    );
  }
}
