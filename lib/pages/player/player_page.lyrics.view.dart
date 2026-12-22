import 'dart:math' as math;
import 'dart:ui';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show compute, kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/db_path.dart';
import '../../src/core/settings.dart';
import '../../src/lyrics/lyrics_repository.dart';
import '../../src/lyrics/lyric_parser.dart';
import '../../src/player/player_provider.dart';
import '../../src/rust/api.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/i18n/i18n.dart';
import 'dart:async';
import 'player_page.dart';

part 'player_page.lyrics.view.ext1.dart';
part 'player_page.lyrics.view.ext2.dart';

class LyricsViewState extends ConsumerState<LyricsView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  void setPageState(VoidCallback fn) => setState(fn);

  List<LyricLineItem> lyricLines = [];

  bool _loading = false;

  String? _loadedPath;

  // 请求代际：换歌时旧 _fetchLyrics 可能还在飞行，晚到者不能覆盖新歌歌词
  int _fetchGen = 0;

  final ScrollController _scrollCtrl = ScrollController();

  bool _userInteracted = false;

  Timer? _recenterTimer;

  int _lastActiveIndex = -1;

  double _fontScale = 1.0;

  // ---- RwaS 换行拽动 ----
  bool _pullActive = false;

  int _pullAnchor = -1;

  double _pullDistance = 0;

  int _pullDelayMs = 50;

  final Stopwatch _pullWatch = Stopwatch();

  final Map<int, double> _pullOffsets = {};

  final ValueNotifier<int> _pullRevision = ValueNotifier<int>(0);

  int? _draggingIndex;

  Timer? _draggingIndexTimer;

  final Map<int, (double, double)> _lineLayouts = {};

  int _fontSizeIdx = 1;

  bool _showTranslation = true;

  bool _showRomaji = false;

  /// 播放页歌词自定义颜色（设置项 lyricsPlayedColor/lyricsUnplayedColor，
  /// 0 = 默认白系）；0 值由 build 内归一为白
  Color _lyricsPlayedColor = Colors.white;

  Color _lyricsUnplayedColor = Colors.white;

  /// 非当前行模糊总开关（歌词调节弹窗「歌词模糊」，默认开）
  bool _blurEnabled = true;

  int _offsetMs = 0;

  TextAlign _align = TextAlign.center;

  bool _hasRomaji = false;

  late final Ticker ticker;

  final Stopwatch anchorWatch = Stopwatch();

  double anchorPos = 0;

  double _displayPos = 0;

  final ValueNotifier<double> playbackProgress = ValueNotifier<double>(0);

  int _renderActiveIndex = -1;

  bool _pendingCenterJump = true;

  Timer? _pendingCenterFallback;

  double? _lastViewportHeight;

  double? _lastViewportWidth;

  Timer? _viewportChangeDebounce;

  // ==================== 模糊行静态烘焙缓存 ====================

  int _blurSteadyAtMs = 0;

  Timer? _blurSteadyTimer;

  final Map<String, BlurredLineSnapshot> _blurSnapshots = {};

  int _prevActiveIndex = -1;

  static const int _blurSnapshotCap = 20;

  final Set<String> _blurCapturing = {};

  final Map<int, GlobalKey> _blurBoundaryKeys = {};

  final List<BlurCaptureTask> _blurCaptureQueue = [];

  bool _blurCapturePumping = false;

  @override
  void initState() {
    super.initState();
    final p = ref.read(playerProvider).position;
    anchorPos = p;
    _displayPos = p;
    playbackProgress.value = p;
    ticker = createTicker(_onTick);
    _syncTicker();
    _fetchLyrics();
  }

  @override
  void didUpdateWidget(LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pathChanged = oldWidget.current?.path != widget.current?.path;
    final onlineJsonChanged =
        oldWidget.current?.onlineSongJson != widget.current?.onlineSongJson;
    if (pathChanged || onlineJsonChanged) {
      final p = ref.read(playerProvider).position;
      anchorPos = p;
      _displayPos = p;
      playbackProgress.value = p;
      _lastActiveIndex = -1;
      _renderActiveIndex = -1;
      _pendingCenterJump = true;
      _pendingCenterFallback?.cancel();
      _clearBlurSnapshots();
      _enterBlurTransition();
      _draggingIndexTimer?.cancel();
      _draggingIndex = null;
      _lineLayouts.clear();
      _syncTicker();
      _fetchLyrics();
    } else if (!oldWidget.visible && widget.visible) {
      _pendingCenterJump = true;
      _pendingCenterFallback?.cancel();
      _syncTicker();
    }
  }

  @override
  void dispose() {
    ticker.dispose();
    playbackProgress.dispose();
    _pullRevision.dispose();
    _recenterTimer?.cancel();
    _draggingIndexTimer?.cancel();
    _pendingCenterFallback?.cancel();
    _viewportChangeDebounce?.cancel();
    _clearBlurSnapshots();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      playerProvider.select((s) => s.position),
      (_, next) => _onPositionChanged(next),
    );
    ref.listen(
      playerProvider.select((s) => s.isPlaying),
      (prev, next) => _syncTicker(),
    );
    final settings = ref.watch(settingsProvider).valueOrNull;
    final newFontSizeIdx = settings?.lyricFontSize ?? 1;
    final newShowTranslation = settings?.showLyricsTranslation ?? true;
    final newShowRomaji = settings?.showLyricsRomaji ?? false;
    _offsetMs = settings?.lyricOffsetMs ?? 0;
    final newAlign = switch (settings?.lyricAlignment) {
      'left' => TextAlign.left,
      'right' => TextAlign.right,
      _ => TextAlign.center,
    };
    if (newFontSizeIdx != _fontSizeIdx ||
        newShowTranslation != _showTranslation ||
        newShowRomaji != _showRomaji ||
        newAlign != _align) {
      _lineLayouts.clear();
      _clearBlurSnapshots();
      _pendingCenterJump = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tryPendingCenterJump();
      });
    }
    _fontSizeIdx = newFontSizeIdx;
    _showTranslation = newShowTranslation;
    _showRomaji = newShowRomaji;
    _blurEnabled = settings?.lyricBlur ?? true;
    _align = newAlign;
    final playedSetting = settings?.lyricsPlayedColor ?? 0;
    final unplayedSetting = settings?.lyricsUnplayedColor ?? 0;
    _lyricsPlayedColor = playedSetting == 0
        ? Colors.white
        : Color(playedSetting);
    _lyricsUnplayedColor = unplayedSetting == 0
        ? Colors.white
        : Color(unplayedSetting);
    final lyricFontFamily = (settings?.lyricFontName ?? '').isNotEmpty
        ? settings!.lyricFontName
        : null;

    final mqSize = MediaQuery.sizeOf(context);
    final isLandscape = mqSize.width >= mqSize.height * 1.05;
    _fontScale = isLandscape ? 1.18 : 1.0;

    final mainFont = [24.0, 28.0, 32.0, 36.0][_fontSizeIdx] * _fontScale;
    final transFont = (mainFont * 0.62).clamp(15.0, 25.0);
    final romajiFont = transFont;

    final activeIndex = _activeIndexFor(_displayPos);
    _renderActiveIndex = activeIndex;

    Widget content;
    if (_loading) {
      content = const Center(
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
      );
    } else if (lyricLines.isEmpty) {
      content = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 40,
              color: Colors.white.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 10),
            Text(
              tr('暂无歌词'),
              style: TextStyle(
                fontSize: 15,
                color: Colors.white.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      );
    } else {
      final typicalH =
          mainFont * 1.35 +
          (_showRomaji ? romajiFont * 1.2 + 5 : 0) +
          (_showTranslation ? transFont * 1.35 + 6 : 0);
      content = LayoutBuilder(
        builder: (context, constraints) {
          final viewport = constraints.maxHeight;
          if (_lastViewportHeight != null &&
              (_lastViewportHeight! - viewport).abs() > 1) {
            final widthChanged =
                _lastViewportWidth != null &&
                (_lastViewportWidth! - constraints.maxWidth).abs() > 1;
            _viewportChangeDebounce?.cancel();
            _viewportChangeDebounce = Timer(
              const Duration(milliseconds: 350),
              () {
                if (!mounted) return;
                if (widthChanged) _lineLayouts.clear();
                _pendingCenterJump = true;
                _pendingCenterFallback?.cancel();
                _tryPendingCenterJump();
              },
            );
          }
          _lastViewportHeight = viewport;
          _lastViewportWidth = constraints.maxWidth;
          final blank = viewport / 2 - typicalH / 2;
          final topPad = blank < 20 ? 20.0 : blank;
          final bottomPad = blank < 40 ? 40.0 : blank;
          return NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is UserScrollNotification) {
                _onUserScrollStart();
                _scheduleAutoRecenter();
              } else if (notification is ScrollUpdateNotification) {
                if (_userInteracted) _updateDraggingIndex();
              }
              return false;
            },
            child: ListView.builder(
              controller: _scrollCtrl,
              padding: EdgeInsets.fromLTRB(28, topPad, 28, bottomPad),
              scrollCacheExtent: const ScrollCacheExtent.pixels(200),
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: true,
              itemCount: lyricLines.length,
              itemBuilder: (context, idx) {
                final line = lyricLines[idx];
                final isActive = idx == activeIndex;
                final isDragging = idx == _draggingIndex;
                final dist = (idx - activeIndex).abs();
                final inactiveAlpha = dist == 1
                    ? 0.42
                    : dist == 2
                    ? 0.28
                    : 0.16;
                final passed = idx < activeIndex;
                final blurSigma =
                    (_blurEnabled && !_userInteracted && !isActive)
                    ? math.min(1.0 + dist + (passed ? 1.0 : 0.0), 8.0)
                    : 0.0;

                Widget lineChild = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_showRomaji &&
                        line.romaji != null &&
                        line.romaji!.isNotEmpty) ...[
                      Text(
                        line.romaji!,
                        textAlign: _align,
                        style: TextStyle(
                          fontSize: romajiFont,
                          fontWeight: FontWeight.w500,
                          color: Colors.white.withValues(alpha: 0.34),
                          height: 1.2,
                          fontFamily: lyricFontFamily,
                        ),
                      ),
                      const SizedBox(height: 5),
                    ],
                    if (isActive && line.words.isNotEmpty)
                      RepaintBoundary(
                        child: ValueListenableBuilder<double>(
                          valueListenable: playbackProgress,
                          builder: (context, pos, _) {
                            return Wrap(
                              alignment: switch (_align) {
                                TextAlign.left => WrapAlignment.start,
                                TextAlign.right => WrapAlignment.end,
                                _ => WrapAlignment.center,
                              },
                              children: [
                                for (final w in line.words)
                                  buildKaraokeWord(
                                    w,
                                    pos - _offsetMs / 1000.0,
                                    mainFont,
                                    lyricFontFamily,
                                    _lyricsPlayedColor,
                                    _lyricsUnplayedColor,
                                  ),
                              ],
                            );
                          },
                        ),
                      )
                    else
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        style: TextStyle(
                          fontSize: mainFont,
                          fontWeight: FontWeight.w700,
                          color: isDragging
                              ? _lyricsPlayedColor
                              : (isActive
                                    ? _lyricsPlayedColor
                                    : _lyricsUnplayedColor.withValues(
                                        alpha: inactiveAlpha,
                                      )),
                          height: 1.35,
                          fontFamily: lyricFontFamily,
                        ),
                        child: Text(line.text, textAlign: _align),
                      ),
                    if (_showTranslation &&
                        line.translation != null &&
                        line.translation!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        line.translation!,
                        textAlign: _align,
                        style: TextStyle(
                          fontSize: transFont,
                          fontWeight: FontWeight.w500,
                          color: isDragging
                              ? Colors.white.withValues(alpha: 0.8)
                              : Colors.white.withValues(
                                  alpha: isActive ? 0.58 : 0.34,
                                ),
                          height: 1.35,
                          fontFamily: lyricFontFamily,
                        ),
                      ),
                    ],
                  ],
                );

                lineChild = AnimatedScale(
                  scale: isActive ? 1.0 : 0.92,
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  child: lineChild,
                );

                if (dist >= 1) {
                  final steady = _blurSteady;
                  final widthBucket = constraints.maxWidth.isFinite
                      ? constraints.maxWidth.round()
                      : 0;
                  final snapKey = _blurSnapshotKey(
                    idx,
                    blurSigma,
                    mainFont,
                    widthBucket,
                  );
                  final snap = steady
                      ? (_blurSnapshots[snapKey] ??
                            _findFallbackSnapshot(
                              idx,
                              blurSigma,
                              mainFont,
                              widthBucket,
                            ))
                      : null;
                  if (snap != null) {
                    lineChild = RawImage(
                      image: snap.image,
                      width: snap.width,
                      height: snap.height,
                      fit: BoxFit.fill,
                    );
                  } else {
                    if (steady) {
                      lineChild = RepaintBoundary(
                        key: _blurBoundaryKeys.putIfAbsent(idx, GlobalKey.new),
                        child: lineChild,
                      );
                      _scheduleBlurCapture(idx, snapKey, blurSigma);
                    }
                    if (idx == _prevActiveIndex) {
                      lineChild = TweenAnimationBuilder<double>(
                        tween: Tween(end: blurSigma.toDouble()),
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        builder: (context, sigma, child) => sigma <= 0.1
                            ? child!
                            : ImageFiltered(
                                imageFilter: ImageFilter.blur(
                                  sigmaX: sigma,
                                  sigmaY: sigma,
                                ),
                                child: child,
                              ),
                        child: lineChild,
                      );
                    } else {
                      // 过渡窗口（换行后 700ms _blurSteady=false）复用上一
                      // 稳态烘焙帧：非活跃行内容在过渡期不变，烘焙帧与实
                      // 时 ImageFiltered 逐像素一致，但省掉 ~13 行并发
                      // saveLayer+blur 的换行瞬间峰值。无可用快照回退实时
                      final snap =
                          _blurSnapshots[snapKey] ??
                          _findFallbackSnapshot(
                            idx,
                            blurSigma,
                            mainFont,
                            widthBucket,
                          );
                      lineChild = snap != null
                          ? RawImage(
                              image: snap.image,
                              width: snap.width,
                              height: snap.height,
                              fit: BoxFit.fill,
                            )
                          : blurSigma <= 0.1
                          ? lineChild
                          : ImageFiltered(
                              imageFilter: ImageFilter.blur(
                                sigmaX: blurSigma,
                                sigmaY: blurSigma,
                              ),
                              child: lineChild,
                            );
                    }
                  }
                }

                lineChild = ListenableBuilder(
                  listenable: _pullRevision,
                  child: lineChild,
                  builder: (context, child) {
                    final signed = (idx - activeIndex).clamp(-4, 4);
                    final dy = signed * -2.0 + (_pullOffsets[idx] ?? 0.0);
                    if (dy == 0) return child!;
                    return Transform.translate(
                      offset: Offset(0, dy),
                      child: child,
                    );
                  },
                );

                return MeasuredLine(
                  index: idx,
                  onMeasured: _onLineMeasured,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: PressableScale(child: lineChild),
                  ),
                );
              },
            ),
          );
        },
      );
      if (_pendingCenterJump) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _tryPendingCenterJump();
        });
      }
    }

    return GestureDetector(
      onTap: widget.onTap,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        alignment: Alignment.center,
        children: [
          content,

          if (_draggingIndex != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _draggingTimeLabel(),
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.87),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      height: 1,
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DraggingPlayButton(onPressed: _seekToDraggingLine),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 卡拉OK样式集缓存：活跃行每帧逐词构建，基础 TextStyle/明暗两态/点亮态
///（含发光阴影）按 (字号, 字体, 播放色, 未播放色) 复用，消除每帧
/// N 次 TextStyle.copyWith 分配。颜色随主题/歌词颜色设置变化时键变化
/// 自然重建；条目上限保护极端组合膨胀。
final _karaokeStyleCache = <(double, String?, Color, Color), List<TextStyle>>{};
TextStyle _karaokeBaseStyle(double fontSize, String? fontFamily) => TextStyle(
  fontSize: fontSize,
  fontWeight: FontWeight.w700,
  height: 1.35,
  fontFamily: fontFamily,
);
List<TextStyle> _karaokeStyleSetFor(
  double fontSize,
  String? fontFamily,
  Color playedColor,
  Color unplayedColor,
) {
  final key = (fontSize, fontFamily, playedColor, unplayedColor);
  final cached = _karaokeStyleCache[key];
  if (cached != null) return cached;
  if (_karaokeStyleCache.length > 32) _karaokeStyleCache.clear();
  final base = _karaokeBaseStyle(fontSize, fontFamily);
  final set = [
    base.copyWith(color: unplayedColor.withValues(alpha: 0.28)), // 0: 未播放暗态
    base.copyWith(color: playedColor), // 1: 已播放纯色
    base.copyWith(
      color: playedColor,
      shadows: [
        Shadow(color: playedColor.withValues(alpha: 0.35), blurRadius: 10),
      ],
    ), // 2: 已播放点亮态（含辉光）
  ];
  _karaokeStyleCache[key] = set;
  return set;
}

Widget buildKaraokeWord(
  LyricWordItem word,
  double position,
  double fontSize,
  String? fontFamily,
  Color playedColor,
  Color unplayedColor,
) {
  final duration = math.max(0.001, word.end - word.start);
  final rawProgress = ((position - word.start) / duration).clamp(0.0, 1.0);
  // 进度量化到 1/64：ShaderMask=saveLayer，量化后渐变边界仅在跨步时
  // 重绘（词时长 0.3-1s → 步进 5-15ms，肉眼无阶梯），消除每帧无效重绘
  final progress = (rawProgress * 64).roundToDouble() / 64.0;

  final highlightColor = playedColor;
  final styles = _karaokeStyleSetFor(
    fontSize,
    fontFamily,
    playedColor,
    unplayedColor,
  );
  final dimColor = styles[0].color!;

  if (progress <= 0) {
    return Text(word.text, style: styles[0]);
  }

  if (progress >= 1.0) {
    return Text(word.text, style: styles[2]);
  }

  final featherEnd = (progress + 0.1).clamp(0.0, 1.0);
  final pop = math.sin(progress * math.pi);
  return Transform.translate(
    offset: Offset(0, -2.5 * pop),
    child: Transform.scale(
      scale: 1.0 + 0.05 * pop,
      child: ShaderMask(
        shaderCallback: (bounds) {
          return LinearGradient(
            colors: [highlightColor, dimColor],
            stops: [progress, featherEnd],
          ).createShader(bounds);
        },
        child: Text(word.text, style: styles[1]),
      ),
    ),
  );
}
