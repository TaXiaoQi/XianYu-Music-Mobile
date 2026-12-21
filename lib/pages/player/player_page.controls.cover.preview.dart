part of 'player_page.dart';

class _MessageCircleIcon extends StatelessWidget {
  const _MessageCircleIcon({this.size = 24, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _MessageCirclePainter(
        color: color ?? Colors.white.withValues(alpha: 0.85),
      ),
    );
  }
}

class _MessageCirclePainter extends CustomPainter {
  _MessageCirclePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final s = size.width / 24;
    final path = Path()
      ..moveTo(7.9 * s, 20 * s)
      ..arcToPoint(
        Offset(4 * s, 16.1 * s),
        radius: Radius.circular(9 * s),
        largeArc: true,
        clockwise: false,
      )
      ..lineTo(2 * s, 22 * s)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _MessageCirclePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SegmentSwitcher extends StatelessWidget {
  const _SegmentSwitcher({
    required this.items,
    required this.index,
    required this.onChanged,
  });
  final List<String> items;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++)
            PressableScale(
              child: GestureDetector(
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: i == index
                        ? Colors.white.withValues(alpha: 0.22)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    items[i],
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: i == index
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: Colors.white.withValues(
                        alpha: i == index ? 1 : 0.65,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LyricPreview extends ConsumerStatefulWidget {
  const _LyricPreview({required this.current, this.align = 'left'});
  final QueueItem? current;

  final String align;

  @override
  ConsumerState<_LyricPreview> createState() => _LyricPreviewState();
}

class _LyricPreviewState extends ConsumerState<_LyricPreview>
    with TickerProviderStateMixin {
  static const double _kLineH = 23.0;

  List<_LyricLineItem> _lines = const [];
  // 请求代际：切换歌曲时旧 _load 可能仍在飞行，晚到者不能覆盖新歌的歌词
  int _loadGen = 0;

  final ValueNotifier<double> _progress = ValueNotifier<double>(0);
  double _anchorPos = 0;
  final Stopwatch _anchorWatch = Stopwatch();
  Ticker? _ticker;

  @override
  void initState() {
    super.initState();
    _anchorPos = ref.read(playerProvider).position;
    _progress.value = _anchorPos;
    _ticker = createTicker(_onPreviewTick);
    _syncPreviewTicker();
    _load();
  }

  void _onPreviewTick(Duration _) {
    final next = _anchorPos + _anchorWatch.elapsedMilliseconds / 1000.0;
    if ((next - _progress.value).abs() < 0.002) return;
    _progress.value = next;
  }

  void _onPreviewPositionChanged(double next) {
    _anchorPos = next;
    _anchorWatch.reset();
    _progress.value = next;
    _syncPreviewTicker();
  }

  void _syncPreviewTicker() {
    final isPlaying = ref.read(playerProvider).isPlaying;
    if (isPlaying && !(_ticker?.isActive ?? false)) {
      _anchorWatch
        ..reset()
        ..start();
      _ticker!.start();
    } else if (!isPlaying && (_ticker?.isActive ?? false)) {
      _ticker!.stop();
      _anchorWatch.stop();
      _progress.value = _anchorPos;
    }
  }

  @override
  void didUpdateWidget(_LyricPreview old) {
    super.didUpdateWidget(old);
    if (old.current?.path != widget.current?.path) {
      _lines = const [];
      _anchorPos = ref.read(playerProvider).position;
      _progress.value = _anchorPos;
      _syncPreviewTicker();
      _load();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _progress.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final item = widget.current;
    final path = item?.path ?? '';
    if (path.isEmpty) return;
    final token = ++_loadGen;
    final cached = _lyricsCache[path];
    if (cached != null && cached.isNotEmpty) {
      if (mounted && token == _loadGen) {
        setState(() => _lines = cached);
      }
      return;
    }
    try {
      // cloud:// 曲目 isOnline 恒为 false（仅插件/直链源为 true），
      // 必须显式加入，否则网盘曲目永远走本地 DB 分支拿不到内嵌歌词
      if (item!.isOnline || item.path.startsWith('cloud://')) {
        final lines = _lyricLinesToViewItems(
          await ref.read(lyricsRepositoryProvider).fetchLyrics(item),
        );
        if (lines.isNotEmpty) _cacheLyrics(path, lines);
        if (!mounted || token != _loadGen) return;
        setState(() => _lines = lines);
        // 云盘曲目：内嵌歌词可能晚到（慢 CDN 首探 2 分钟级），插件搜索
        // 结果先显示；预探完成命中内嵌时再覆盖刷新（桌面同款行为）。
        if (item.path.startsWith('cloud://')) {
          unawaited(
            guardFuture(
              () async {
                final meta = await ref
                    .read(cloudHeadMetaProvider.notifier)
                    .waitFor(item.path, timeout: const Duration(minutes: 3));
                final raw = meta?.lyricsRaw;
                if (!mounted || raw == null || raw.trim().isEmpty) return;
                final emb = await compute(
                  parseLyricLinesJson,
                  await parseLyrics(rawLyrics: raw),
                );
                if (!mounted || emb.isEmpty || path != widget.current?.path) {
                  return;
                }
                _cacheLyrics(path, emb);
                setState(() => _lines = emb);
              }(),
              tag:
                  'lib/pages/player/player_page.controls.cover.preview.dart:216',
            ),
          );
        }
      } else {
        final dbPath = await ref.read(dbPathProvider.future);
        var jsonStr = await getSongLyricsPayload(
          dbPath: dbPath,
          path: item.path,
        );
        // 本地导入曲目（SAF content URI）DB 查不到内嵌歌词，回落导入期
        // 提取的原文
        if ((jsonStr.isEmpty || jsonStr == 'null') &&
            (item.localLyricsRaw?.trim().isNotEmpty ?? false)) {
          jsonStr = await parseLyrics(rawLyrics: item.localLyricsRaw!);
        }
        final parsed = (jsonStr.isNotEmpty && jsonStr != 'null')
            ? await compute(parseLyricLinesJson, jsonStr)
            : const <_LyricLineItem>[];
        final lines = await compute(normalizeLyricLineBoundaries, parsed);
        if (lines.isNotEmpty) _cacheLyrics(path, lines);
        if (!mounted || token != _loadGen) return;
        setState(() => _lines = lines);
      }
    } catch (_) {
      if (mounted && token == _loadGen) setState(() => _lines = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      playerProvider.select((s) => s.position),
      (_, next) => _onPreviewPositionChanged(next),
    );
    ref.listen(
      playerProvider.select((s) => s.isPlaying),
      (_, _) => _syncPreviewTicker(),
    );
    if (_lines.isEmpty) return const SizedBox.shrink();
    final posMs = (ref.watch(playerProvider.select((s) => s.position)) * 1000);
    var active = 0;
    for (var i = 0; i < _lines.length; i++) {
      if (_lines[i].timeMs <= posMs) {
        active = i;
      } else {
        break;
      }
    }
    return ClipRect(
      child: SizedBox(
        width: double.infinity,
        height: 3 * _kLineH,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: null, end: active.toDouble()),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, cur, _) {
            final activeLine = cur.round().clamp(0, _lines.length - 1);
            final rows = <Widget>[];
            for (var i = (cur - 2).floor(); i <= (cur + 2).ceil(); i++) {
              if (i < 0 || i >= _lines.length) continue;
              final y = (i - cur) * _kLineH + _kLineH;
              if (y > 3 * _kLineH || y + _kLineH < 0) continue;
              final isActive = i == activeLine;
              final line = _lines[i];
              final align = switch (widget.align) {
                'center' => Alignment.center,
                'right' => Alignment.centerRight,
                _ => Alignment.centerLeft,
              };
              Widget lineChild;
              if (isActive && line.words.isNotEmpty) {
                lineChild = RepaintBoundary(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _progress,
                    builder: (context, posSec, _) {
                      return Align(
                        alignment: align,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final w in line.words)
                                _buildKaraokeWord(
                                  w,
                                  posSec,
                                  14,
                                  null,
                                  Colors.white,
                                  Colors.white,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                );
              } else {
                lineChild = Text(
                  line.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: switch (widget.align) {
                    'center' => TextAlign.center,
                    'right' => TextAlign.right,
                    _ => TextAlign.left,
                  },
                  style: TextStyle(
                    color: isActive
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.5),
                    fontSize: isActive ? 14 : 12.5,
                    height: 1.2,
                  ),
                );
              }
              rows.add(Positioned(top: y, left: 0, right: 0, child: lineChild));
            }
            return ClipRect(
              clipBehavior: Clip.hardEdge,
              child: Stack(children: rows),
            );
          },
        ),
      ),
    );
  }
}

class _Marquee extends StatefulWidget {
  const _Marquee({required this.text, required this.style});
  final String text;
  final TextStyle style;

  @override
  State<_Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<_Marquee>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _textWidth = 0;
  static const _gap = 60.0;
  static const _speed = 42.0;
  // 滚完一轮停留：停稳再开下一轮，避免无限连滚观感奇怪
  static const _pause = Duration(milliseconds: 1200);
  bool _pausing = false;
  Timer? _pauseTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this)
      ..addListener(() {
        setState(() {});
        if (_controller.status == AnimationStatus.completed && !_pausing) {
          _pausing = true;
          _pauseTimer?.cancel();
          _pauseTimer = Timer(_pause, () {
            if (!mounted) return;
            _pausing = false;
            _controller.forward(from: 0);
          });
        }
      });
    _measure();
  }

  @override
  void didUpdateWidget(covariant _Marquee old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || old.style != widget.style) {
      _pauseTimer?.cancel();
      _pausing = false;
      _controller.value = 0;
      _measure();
    }
  }

  void _measure() {
    final tp = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    _textWidth = tp.width;
    tp.dispose();
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, cons) {
        final maxWidth = cons.maxWidth;
        if (_textWidth <= maxWidth) {
          _controller.stop();
          return Align(
            alignment: Alignment.centerLeft,
            child: Text(
              widget.text,
              maxLines: 1,
              softWrap: false,
              style: widget.style,
            ),
          );
        }
        final total = _textWidth + _gap;
        final seconds = total / _speed;
        if ((_controller.duration?.inMilliseconds ?? 0) !=
            (seconds * 1000).round()) {
          _controller.duration = Duration(
            milliseconds: (seconds * 1000).round(),
          );
        }
        if (!_pausing && !_controller.isAnimating) {
          _controller.forward(from: _controller.value >= 1 ? 0 : null);
        }
        final dx = -_controller.value * total;
        final lineHeight = widget.style.fontSize != null
            ? (widget.style.fontSize! * 1.2).ceilToDouble()
            : 20.0;
        return ClipRect(
          child: SizedBox(
            height: lineHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: dx,
                  top: 0,
                  child: Text(
                    widget.text,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                ),
                Positioned(
                  left: dx + _textWidth + _gap,
                  top: 0,
                  child: Text(
                    widget.text,
                    maxLines: 1,
                    softWrap: false,
                    style: widget.style,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
