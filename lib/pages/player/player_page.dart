import '../../src/core/json_safe.dart';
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
import '../../src/lyrics/lyric_parser.dart';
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
part 'player_page.controls.cover.preview.dart';
part 'player_page.controls.cover.backgrounds.dart';
part 'player_page.controls.widgets.dart';
part 'player_page.sheets.quality.dart';
part 'player_page.ext1.dart';
part 'player_page.ext2.dart';

part 'player_page.lyrics.view.static1.dart';

typedef _LyricLineItem = LyricLine;
typedef _LyricWordItem = LyricWord;

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  void _setState(VoidCallback fn) => setState(fn);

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
    ref
        .read(predictiveCoverReturnProvider)
        .lyricsActive
        .addListener(_lyricsKeepAwakeListener!);
    _applyLyricsKeepAwake();
  }

  @override
  void dispose() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    final listener = _lyricsKeepAwakeListener;
    if (listener != null) {
      ref
          .read(predictiveCoverReturnProvider)
          .lyricsActive
          .removeListener(listener);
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
}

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

List<_LyricLineItem> _lyricLinesToViewItems(List<LyricLine> lines) => lines;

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

class _PlayModePainter extends CustomPainter {
  _PlayModePainter({required this.mode, required this.color});

  final int mode;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final s = size.width / 24;
    final path = Path();
    if (mode == 0 || mode == 1) {
      path
        ..moveTo(4 * s, 4 * s)
        ..lineTo(4 * s, 9 * s)
        ..lineTo(4.582 * s, 9 * s)
        ..moveTo(19.938 * s, 11 * s)
        ..arcToPoint(
          Offset(4.582 * s, 9 * s),
          radius: Radius.circular(8.001 * s),
          largeArc: false,
          clockwise: false,
        )
        ..moveTo(4.582 * s, 9 * s)
        ..lineTo(9 * s, 9 * s)
        ..moveTo(20 * s, 20 * s)
        ..lineTo(20 * s, 15 * s)
        ..lineTo(19.419 * s, 15 * s)
        ..arcToPoint(
          Offset(4.062 * s, 13 * s),
          radius: Radius.circular(8.003 * s),
          largeArc: false,
          clockwise: true,
        )
        ..moveTo(19.419 * s, 15 * s)
        ..lineTo(15 * s, 15 * s);
    } else {
      path
        ..moveTo(16 * s, 3 * s)
        ..lineTo(21 * s, 3 * s)
        ..lineTo(21 * s, 8 * s)
        ..moveTo(4 * s, 20 * s)
        ..lineTo(21 * s, 3 * s)
        ..moveTo(21 * s, 16 * s)
        ..lineTo(21 * s, 21 * s)
        ..lineTo(16 * s, 21 * s)
        ..moveTo(15 * s, 15 * s)
        ..lineTo(21 * s, 21 * s)
        ..moveTo(4 * s, 4 * s)
        ..lineTo(9 * s, 9 * s);
    }
    canvas.drawPath(path, paint);

    if (mode == 1) {
      final tp = TextPainter(
        text: TextSpan(
          text: '1',
          style: TextStyle(
            fontSize: 10 * s,
            fontWeight: FontWeight.bold,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2),
      );
      tp.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _PlayModePainter oldDelegate) =>
      oldDelegate.mode != mode || oldDelegate.color != color;
}

class _DislikeStrokePainter extends CustomPainter {
  final Color color;
  const _DislikeStrokePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.14, size.height * 0.14),
      Offset(size.width * 0.86, size.height * 0.86),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _DislikeStrokePainter old) => old.color != color;
}

class _KeepAliveWrap extends StatefulWidget {
  const _KeepAliveWrap({required this.child});

  final Widget child;

  @override
  State<_KeepAliveWrap> createState() => _KeepAliveWrapState();
}

class _KeepAliveWrapState extends State<_KeepAliveWrap>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _LyricsView extends ConsumerStatefulWidget {
  const _LyricsView({
    super.key,
    required this.current,
    required this.visible,
    required this.onTap,
    required this.onRomajiAvailable,
  });

  final QueueItem? current;
  final bool visible;
  final VoidCallback onTap;
  final ValueChanged<bool> onRomajiAvailable;

  @override
  ConsumerState<_LyricsView> createState() => _LyricsViewState();
}

class _BlurredLineSnapshot {
  _BlurredLineSnapshot({
    required this.image,
    required this.width,
    required this.height,
  });

  final ui.Image image;
  final double width;
  final double height;

  void dispose() => disposeImageSafe(image);
}

class _BlurCaptureTask {
  _BlurCaptureTask({
    required this.index,
    required this.key,
    required this.sigma,
  });

  final int index;
  final String key;
  final double sigma;
}

class _MeasuredLine extends StatefulWidget {
  const _MeasuredLine({
    required this.index,
    required this.onMeasured,
    required this.child,
  });

  final int index;
  final void Function(int index, double viewportDy, double height) onMeasured;
  final Widget child;

  @override
  State<_MeasuredLine> createState() => _MeasuredLineState();
}

class _MeasuredLineState extends State<_MeasuredLine> {
  Size? _lastReportedSize;
  int? _lastReportedIndex;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || box.hasSize == false) return;
      // 行高与行号都未变化时跳过上报：拖动/滚动帧的逐行 rebuild 不再
      // 堆积测量回调（_lineLayouts 存的是绝对位置 = viewportDy + offset，
      // 纯滚动下不重测也保持正确；宽高/换行变化时 size 必变，会被重新上报）
      if (widget.index == _lastReportedIndex && box.size == _lastReportedSize) {
        return;
      }
      final viewport = RenderAbstractViewport.of(box);
      final dy = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      widget.onMeasured(widget.index, dy, box.size.height);
      _lastReportedSize = box.size;
      _lastReportedIndex = widget.index;
    });
    return widget.child;
  }
}

class _DraggingPlayButton extends StatelessWidget {
  const _DraggingPlayButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      pressScale: 0.88,
      child: Material(
        color: const Color(0xFFEC4141),
        shape: const CircleBorder(),
        elevation: 3,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: const SizedBox(
            width: 32,
            height: 32,
            child: Icon(Icons.play_arrow, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
