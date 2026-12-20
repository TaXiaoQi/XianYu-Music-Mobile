import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show compute, kDebugMode;
import 'package:flutter/material.dart';
import '../../src/widgets/ui_image_safe_dispose.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../effects/effects_page.dart';
import '../../src/navigation/routes.dart'
    show playerNavigatorKey, coverPageRoute;
import 'comment_sheet.dart';
import '../../src/cloud/cloud_head_meta.dart';
import '../../src/core/application_logger.dart';
import '../../src/core/db_path.dart';
import '../../src/core/platform_caps.dart';
import '../../src/core/settings.dart';
import '../../src/core/system_ui.dart';
import '../../src/theme/theme_icon.dart';
import '../../src/player/mv_source.dart';
import '../../src/player/mv_provider.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../src/download/download_provider.dart';
import '../../src/effects/sound_effect_provider.dart';
import '../../src/auth/auth_provider.dart';
import '../../src/favorites/favorites_provider.dart';
import '../../src/lyrics/floating_lyrics.dart';
import '../../src/library/library_provider.dart';
import '../../src/lyrics/lyric_font.dart';
import '../../src/lyrics/lyric_model.dart';
import '../../src/lyrics/lyrics_repository.dart';
import '../../src/player/online_quality_probe.dart';
import '../../src/player/player_provider.dart';
import '../../src/player/spatial_audio.dart';
import '../../src/player/audio_device_service.dart';
import '../../src/player/sleep_timer.dart';
import '../../src/player/sleep_timer_sheet.dart';
import '../../src/rust/api.dart';
import '../../src/responsive/landscape.dart';
import '../../src/navigation/shell.dart' show isLandscapeProvider;
import '../../src/share/share_service.dart';
import '../../src/share/share_sheet.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/add_to_playlist_sheet.dart';
import '../../src/widgets/xianyu_glass.dart';
import '../../src/widgets/blur_budget.dart';
import '../../src/widgets/committed_slider.dart';
import '../../src/widgets/cover_hero.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/auto_hide_chrome.dart';
import '../../src/widgets/play_pause_icon.dart';
import '../../src/widgets/cover_image.dart';
import '../../src/theme/page_wallpaper.dart' show themedPageWallpaperProvider;
import '../../src/widgets/glass_settings.dart';
import '../../src/widgets/modern_dialog.dart';
import '../../src/widgets/predictive_cover_return.dart';
import '../../src/widgets/predictive_dialog_route.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/widgets/source_tag.dart';
import '../../src/i18n/i18n.dart';
import 'player_flowing_background.dart';
import 'dart:async';

part 'player_page.lyrics.adjust.dart';
part 'player_page.lyrics.view.dart';
part 'player_page.lyrics.rail.dart';
part 'player_page.sheets.dart';
part 'player_page.controls.dart';
part 'player_page.controls.cover.dart';
part 'player_page.controls.landscape.dart';
part 'player_page.traditional.dart';
part 'player_page.lyrics.view.ext1.dart';
part 'player_page.lyrics.view.ext2.dart';
part 'player_page.traditional.ext1.dart';
part 'player_page.traditional.ext2.dart';
part 'player_page.traditional.ext3.dart';
part 'player_page.controls.audio.dart';
part 'player_page.controls.lyrics.dart';

final Map<String, List<_LyricLineItem>> _lyricsCache = {};
const int _lyricsCacheMax = 24;

const Duration _mvSwitchDuration = Duration(milliseconds: 260);
const Curve _mvSwitchCurve = Curves.easeOutCubic;

void _cacheLyrics(String path, List<_LyricLineItem> lines) {
  if (path.isEmpty || lines.isEmpty) return;
  _lyricsCache[path] = lines;
  if (_lyricsCache.length > _lyricsCacheMax) {
    _lyricsCache.remove(_lyricsCache.keys.first);
  }
}

List<_LyricLineItem> _lyricLinesToViewItems(List<LyricLine> lines) {
  return [
    for (final l in lines)
      _LyricLineItem(
        timeMs: l.timeMs,
        endTimeMs: l.endTimeMs,
        text: l.text,
        translation: l.translation,
        romaji: l.romaji,
        words: [
          for (final w in l.words)
            _LyricWordItem(text: w.text, start: w.start, end: w.end),
        ],
      ),
  ];
}

bool _hasPlayerEffects(SoundEffectSettings sfx) {
  return sfx.bassBoostEnabled ||
      sfx.trebleEnabled ||
      sfx.distortionEnabled ||
      sfx.delayEnabled ||
      sfx.flangerEnabled ||
      sfx.phaserEnabled ||
      sfx.compressorEnabled ||
      sfx.noiseGateEnabled ||
      sfx.limiterEnabled ||
      sfx.exciterEnabled ||
      sfx.subBassEnabled ||
      sfx.loFiEnabled ||
      sfx.stereoWidenEnabled ||
      sfx.vibratoEnabled ||
      sfx.tremoloEnabled ||
      sfx.vocalRemoval ||
      sfx.reverbKind != 'none' ||
      sfx.spatialMode != 'none' ||
      sfx.audioBoost != 0 ||
      sfx.eqGains.any((g) => g != 0);
}

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  bool _showLyrics = false;

  bool _hideMvVideo = false;

  final GlobalKey _lyricsKey = GlobalKey();

  bool _lyricsViewHasRomaji = false;

  String? _sharePreloadPath;

  bool _chromeVisible = true;
  Timer? _chromeHideTimer;

  /// 本次按下的瞬间 chrome 是否可见：区分"点击唤起"与"点击收起"——
  /// down 阶段 _wakeChrome 先把 chrome 唤起，若收起判断只看当前状态，
  /// 同一次点击的 up 阶段会立刻把它再藏回去（唤起失效）
  bool _chromeVisibleAtPointerDown = true;

  /// 歌词界面常亮当前生效态（去重，避免重复切 wakelock）
  bool? _keepAwakeOn;

  VoidCallback? _lyricsKeepAwakeListener;

  @override
  void initState() {
    super.initState();
    // 歌词页激活状态单点：竖屏 PageView 与横屏传统布局都写
    // lyricsActive，监听它即可覆盖进入/离开歌词页的全部路径
    _lyricsKeepAwakeListener = _applyLyricsKeepAwake;
    PredictiveCoverReturn.instance.lyricsActive.addListener(
      _lyricsKeepAwakeListener!,
    );
    _applyLyricsKeepAwake();
  }

  @override
  void dispose() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    final listener = _lyricsKeepAwakeListener;
    if (listener != null) {
      PredictiveCoverReturn.instance.lyricsActive.removeListener(listener);
    }
    _lyricsKeepAwakeListener = null;
    // 离开播放页强制熄屏恢复，避免常亮泄漏到其它页面
    if (_keepAwakeOn == true) {
      _keepAwakeOn = false;
      WakelockPlus.disable().catchError((Object e) {
        AppLog.warn('player', '歌词界面常亮关闭失败: $e');
        return;
      });
    }
    super.dispose();
  }

  /// 歌词界面常亮：歌词页显示且设置「歌词界面常亮」开启（默认开）时
  /// 保持亮屏，仅歌词页生效、封面/普通播放页不强制；ohos 无
  /// wakelock_plus 实现按 PlatformCaps 跳过，调用异常静默不影响播放
  void _applyLyricsKeepAwake() {
    if (!mounted || !PlatformCaps.supportsLyricsKeepAwake) return;
    final enabled =
        PredictiveCoverReturn.instance.lyricsActive.value &&
        (ref.read(settingsProvider).valueOrNull?.lyricsKeepScreenOn ?? true);
    if (_keepAwakeOn == enabled) return;
    _keepAwakeOn = enabled;
    WakelockPlus.toggle(enable: enabled).catchError((Object e) {
      AppLog.warn('player', '歌词界面常亮切换失败: $e');
      return;
    });
  }

  void _wakeChrome() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    final needRestore = !_chromeVisible;
    if (ref.read(isLandscapeProvider)) _armChromeHide();
    if (needRestore && mounted) setState(() => _chromeVisible = true);
  }

  void _armChromeHide() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = Timer(const Duration(milliseconds: 3500), () {
      _chromeHideTimer = null;
      if (!mounted || !ref.read(isLandscapeProvider)) return;
      if (_chromeVisible) setState(() => _chromeVisible = false);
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
    setState(() => _chromeVisible = false);
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(playerProvider.select((s) => s.current));
    final notifier = ref.read(playerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final mv = ref.watch(mvProvider);

    ref.listen(playerProvider.select((s) => s.current), (prev, next) {
      if (prev != null && next == null && mounted) {
        if (ModalRoute.of(context)?.isCurrent == true) {
          final nav = Navigator.of(context);
          if (nav.canPop()) nav.pop();
        }
      }
    });

    if (current != null && _sharePreloadPath != current.path) {
      _sharePreloadPath = current.path;
      final toPreload = current;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(shareServiceProvider).preload(toPreload);
      });
    }

    final bgScheme = scheme.copyWith(
      brightness: Brightness.dark,
      onSurface: Colors.white,
      onSurfaceVariant: Colors.white.withValues(alpha: 0.72),
    );

    final settings = ref.watch(settingsProvider).valueOrNull;
    // 「歌词界面常亮」开关变化即时生效（歌词页正显示时切换亮/熄）
    ref.listen(
      settingsProvider.select((s) => s.valueOrNull?.lyricsKeepScreenOn ?? true),
      (_, _) => _applyLyricsKeepAwake(),
    );
    final fontSizeIdx = settings?.lyricFontSize ?? 1;
    final showTranslation = settings?.showLyricsTranslation ?? true;
    final showRomaji = settings?.showLyricsRomaji ?? false;
    final offsetMs = settings?.lyricOffsetMs ?? 0;
    final hasRomaji = _lyricsViewHasRomaji;
    final playerStyle = settings?.playerStyle ?? PlayerStyle.traditional;

    final hideMvVideo = _hideMvVideo && playerStyle == PlayerStyle.traditional;
    // 播放页实际底色：浅色主题下的表面色明显偏灰，流光层需要据此调整浓淡
    final playerBaseColor = Color.lerp(scheme.surface, Colors.black, 0.6)!;
    final showFlowingBackground =
        playerStyle == PlayerStyle.advanced &&
        (settings?.playerFlowingBackground ?? true) &&
        !(mv.ready && !hideMvVideo);

    final autoHideChrome = settings?.landscapeAutoHideChrome ?? true;
    final landscapeNow = ref.watch(isLandscapeProvider);
    if (!landscapeNow || !autoHideChrome) {
      _chromeHideTimer?.cancel();
      _chromeHideTimer = null;
      if (!_chromeVisible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_chromeVisible) setState(() => _chromeVisible = true);
        });
      }
    } else if (_chromeVisible && _chromeHideTimer == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _armChromeHide();
      });
    }

    return Theme(
      data: Theme.of(context).copyWith(
        brightness: Brightness.dark,
        colorScheme: bgScheme,
        iconTheme: Theme.of(context).iconTheme.copyWith(color: Colors.white),
      ),
      // 下滑退出：整页（背景+前景）作为一张卡片跟手平移、顶部随手势
      // 长出圆角，露出下层主页——与 pop 转场整页滑下的观感一致
      child: _DragDismissSheet(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: ColoredBox(color: playerBaseColor)),
            Positioned.fill(child: _BlurredCoverBackground(current: current)),
            if (showFlowingBackground)
              Positioned.fill(
                child: IgnorePointer(
                  // 暂停时冻结流光（18s 周期环境动效停帧不可感知起点），
                  // 恢复播放沿原相位续跑；播放页常驻 GPU 负载归零
                  child: TickerMode(
                    enabled: ref.watch(
                      playerProvider.select((s) => s.isPlaying),
                    ),
                    child: PlayerFlowingBackground(
                      primary: scheme.primary,
                      secondary: scheme.secondary,
                      tertiary: scheme.tertiary,
                      baseColor: playerBaseColor,
                    ),
                  ),
                ),
              ),
            if (mv.ready && mv.controller != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedSlide(
                    offset: hideMvVideo ? const Offset(-0.08, 0) : Offset.zero,
                    duration: _mvSwitchDuration,
                    curve: _mvSwitchCurve,
                    child: AnimatedOpacity(
                      opacity: hideMvVideo ? 0 : 1,
                      duration: _mvSwitchDuration,
                      curve: _mvSwitchCurve,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          LayoutBuilder(
                            builder: (context, cons) {
                              final ar = mv.controller!.value.aspectRatio;
                              final w = cons.maxWidth;
                              final h = cons.maxHeight;
                              final vw = w >= h * ar ? h * ar : w;
                              final vh = w >= h * ar ? h : w / ar;
                              return Align(
                                child: SizedBox(
                                  width: vw,
                                  height: vh,
                                  child: VideoPlayer(mv.controller!),
                                ),
                              );
                            },
                          ),
                          Container(color: const Color(0x66000000)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) {
                _chromeVisibleAtPointerDown = _chromeVisible;
                _wakeChrome();
              },
              child: playerStyle == PlayerStyle.traditional
                  ? _TraditionalPlayerLayout(
                      notifier: notifier,
                      current: current,
                      chromeVisible: _chromeVisible,
                      mvEnabled: mv.requested,
                      mvLoading: mv.loading,
                      mvReady: mv.ready,
                      mvPhase: mv.phase,
                      mvBufferedSec: mv.bufferedSec,
                      mvSupported: mvSupports(current),
                      onHideMvChanged: (hide) {
                        if (_hideMvVideo != hide) {
                          setState(() => _hideMvVideo = hide);
                        }
                      },
                      onToggleMv: current != null
                          ? () async {
                              final overlay = Overlay.of(
                                context,
                                rootOverlay: true,
                              );
                              final err = await ref
                                  .read(mvProvider.notifier)
                                  .toggle(current);
                              if (err != null && mounted) {
                                showXianYuToastByOverlay(overlay, tr(err));
                              }
                            }
                          : null,
                      onContentAreaTap: _onContentAreaTap,
                    )
                  : _buildAdvancedBody(
                      notifier: notifier,
                      current: current,
                      scheme: scheme,
                      fontSizeIdx: fontSizeIdx,
                      showTranslation: showTranslation,
                      showRomaji: showRomaji,
                      offsetMs: offsetMs,
                      hasRomaji: hasRomaji,
                    ),
            ),
          ],
        ),
      ),
    );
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
      portrait: _PlayerShell(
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
                        : (_showLyrics ? tr('歌词') : tr('正在播放')),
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
          if (!_showLyrics && !mvReady) const SizedBox(height: 12),
          if (!_showLyrics && !mvReady)
            GestureDetector(
              onTap: () {
                setState(() => _showLyrics = true);
                PredictiveCoverReturn.instance.lyricsActive.value = true;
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
                        child: _BigCover(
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
            : _showLyrics
            ? ClipRect(
                child: RepaintBoundary(
                  child: _LyricsView(
                    key: _lyricsKey,
                    current: current,
                    visible: _showLyrics,
                    onTap: () {
                      setState(() => _showLyrics = false);
                      PredictiveCoverReturn.instance.lyricsActive.value = false;
                    },
                    onRomajiAvailable: (has) {
                      if (_lyricsViewHasRomaji != has) {
                        setState(() => _lyricsViewHasRomaji = has);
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
                  child: _LyricPreview(current: current),
                ),
              ),
        bottom: [
          if (_showLyrics && !mvReady) const SizedBox(height: 8),
          RepaintBoundary(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: _GlassControlCard(notifier: notifier, current: current),
            ),
          ),
        ],
        overlay: _showLyrics && !mvReady
            ? Positioned(
                top: 4,
                right: 12,
                child: _LyricSettingsRail(
                  fontSizeIdx: fontSizeIdx,
                  showTranslation: showTranslation,
                  showRomaji: showRomaji,
                  offsetMs: offsetMs,
                  hasTranslation: true,
                  hasRomaji: hasRomaji,
                  onFontSize: () =>
                      _LyricsViewState._showFontSizeSheet(context, ref),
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
                  onOffset: () =>
                      _LyricsViewState._showOffsetSheet(context, ref),
                ),
              )
            : null,
      ),
      landscape: landscapeBody,
    );
  }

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
                                  setState(() => _showLyrics = !_showLyrics);
                                  PredictiveCoverReturn
                                          .instance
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
                                setState(() => _showLyrics = !_showLyrics);
                                PredictiveCoverReturn
                                        .instance
                                        .lyricsActive
                                        .value =
                                    _showLyrics;
                              },
                              onRomajiAvailable: (has) {
                                if (_lyricsViewHasRomaji != has) {
                                  setState(() => _lyricsViewHasRomaji = has);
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
