part of 'player_page.dart';

extension _PlayerPageStatePart1 on _PlayerPageState {
  /// 歌词界面常亮：歌词页显示且设置「歌词界面常亮」开启（默认开）时
  /// 保持亮屏，仅歌词页生效、封面/普通播放页不强制；ohos 无
  /// wakelock_plus 实现按 PlatformCaps 跳过，调用异常静默不影响播放
  void _applyLyricsKeepAwake() {
    if (!mounted || !PlatformCaps.supportsLyricsKeepAwake) return;
    final enabled =
        ref.read(predictiveCoverReturnProvider).lyricsActive.value &&
        (ref.read(settingsProvider).valueOrNull?.lyricsKeepScreenOn ?? true);
    if (_keepAwakeOn == enabled) return;
    _keepAwakeOn = enabled;
    // 显式按目标布尔值 enable/disable，避免 toggle 内部读-改-写与并发调用竞态
    final op = enabled ? WakelockPlus.enable() : WakelockPlus.disable();
    op.catchError((Object e) {
      AppLog.warn('player', '歌词界面常亮切换失败: $e');
      return;
    });
  }

  void _wakeChrome() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    final needRestore = !_chromeVisible;
    if (ref.read(isLandscapeProvider)) _armChromeHide();
    if (needRestore && mounted) setPageState(() => _chromeVisible = true);
  }

  void _armChromeHide() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = Timer(const Duration(milliseconds: 3500), () {
      _chromeHideTimer = null;
      if (!mounted || !ref.read(isLandscapeProvider)) return;
      if (_chromeVisible) setPageState(() => _chromeVisible = false);
    });
  }

  /// 横屏点击收起顶栏/底栏：点击内容区空白处（非 chrome 控件）立即收起。
  /// 呼出由外层 Listener onPointerDown 兜底；按下瞬间已隐藏的点击
  /// 属于"唤起"，不能再走收起分支
  void _onContentAreaTap() {
    final s = ref.read(settingsProvider).valueOrNull;
    if (!(s?.landscapeTapToHideChrome ?? true)) return;
    if (!ref.read(isLandscapeProvider)) return;
    if (!_chromeVisibleAtPointerDown) return;
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    setPageState(() => _chromeVisible = false);
  }

  Widget _buildAdvancedBody({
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
    final landscapeBody = _buildLandscapeAdvancedBody(
      notifier: notifier,
      current: current,
      scheme: scheme,
      fontSizeIdx: fontSizeIdx,
      showTranslation: showTranslation,
      showRomaji: showRomaji,
      offsetMs: offsetMs,
      hasRomaji: hasRomaji,
    );
    return LandscapeGate.sequential(
      portrait: PlayerShell(
        current: current,
        top: [
          Padding(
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
                  child: Text(
                    mvReady
                        ? (current?.title ?? tr('正在播放'))
                        : (showLyrics ? tr('歌词') : tr('正在播放')),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          if (!showLyrics && !mvReady) const SizedBox(height: 12),
          if (!showLyrics && !mvReady)
            GestureDetector(
              onTap: () {
                setPageState(() => showLyrics = true);
                ref.read(predictiveCoverReturnProvider).lyricsActive.value =
                    true;
              },
              child: Center(
                child: PressableScale(
                  child: Hero(
                    tag: 'player-cover',
                    flightShuttleBuilder:
                        (ctx, animation, direction, fromCtx, toCtx) {
                          return PlayerCoverShuttle(
                            animation: animation,
                            songPath: current?.path ?? '',
                            networkUrl: current?.coverUrl,
                            fromRadius: 23,
                            toRadius: 31,
                            borderColor: Colors.white.withValues(alpha: 0.18),
                            shadow: BoxShadow(
                              color: scheme.primary.withValues(alpha: 0.28),
                              blurRadius: 36,
                              spreadRadius: 2,
                            ),
                            gradient: [
                              scheme.primary,
                              scheme.primary.withValues(alpha: 0.72),
                            ],
                          );
                        },
                    child: FlyingCoverAnchor(
                      child: CoverReturnSource(
                        songPath: current?.path,
                        networkUrl: current?.coverUrl,
                        child: BigCover(
                          current: current,
                          size: MediaQuery.sizeOf(context).width * 0.64,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
        flexible: mvReady
            ? const SizedBox.shrink()
            : showLyrics
            ? ClipRect(
                child: RepaintBoundary(
                  child: LyricsView(
                    key: lyricsKey,
                    current: current,
                    visible: showLyrics,
                    onTap: () {
                      setPageState(() => showLyrics = false);
                      ref
                              .read(predictiveCoverReturnProvider)
                              .lyricsActive
                              .value =
                          false;
                    },
                    onRomajiAvailable: (has) {
                      if (lyricsViewHasRomaji != has) {
                        setPageState(() => lyricsViewHasRomaji = has);
                      }
                    },
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 8,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: LyricPreview(current: current),
                ),
              ),
        bottom: [
          if (showLyrics && !mvReady) const SizedBox(height: 8),
          RepaintBoundary(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: GlassControlCard(notifier: notifier, current: current),
            ),
          ),
        ],
        overlay: showLyrics && !mvReady
            ? Positioned(
                top: 4,
                right: 12,
                child: LyricSettingsRail(
                  fontSizeIdx: fontSizeIdx,
                  showTranslation: showTranslation,
                  showRomaji: showRomaji,
                  offsetMs: offsetMs,
                  hasTranslation: true,
                  hasRomaji: hasRomaji,
                  onFontSize: () => showFontSizeSheet(context, ref),
                  onToggleTranslation: () {
                    ref
                        .read(settingsProvider.notifier)
                        .setShowLyricsTranslation(!showTranslation);
                  },
                  onToggleRomaji: () {
                    ref
                        .read(settingsProvider.notifier)
                        .setShowLyricsRomaji(!showRomaji);
                  },
                  onOffset: () => showOffsetSheet(context, ref),
                ),
              )
            : null,
      ),
      landscape: landscapeBody,
    );
  }
}
