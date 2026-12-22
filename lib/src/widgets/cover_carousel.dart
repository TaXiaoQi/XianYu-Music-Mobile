import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analytics/listen_stats.dart';
import '../ui/squircle.dart';
import '../theme/theme_tint.dart';
import '../player/player_provider.dart';
import '../ui/cover_image.dart';
import '../ui/press_scale.dart';
import '../i18n/i18n.dart';
import '../navigation/routes_player_host.dart';

class CoverCarousel extends ConsumerStatefulWidget {
  const CoverCarousel({super.key});

  @override
  ConsumerState<CoverCarousel> createState() => _CoverCarouselState();
}

class _CoverCarouselState extends ConsumerState<CoverCarousel>
    with SingleTickerProviderStateMixin {
  final PageController _controller = PageController();
  Timer? _timer;
  int _index = 0;
  late final AnimationController _eq;

  @override
  void initState() {
    super.initState();
    _eq = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    final p = ref.read(playerProvider);
    if (p.current != null && p.isPlaying) _eq.repeat();
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    _eq.dispose();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      final next = (_index + 1) % 2;
      _controller.animateToPage(
        next,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final sel = ref.watch(
      playerProvider.select((s) => (current: s.current, playing: s.isPlaying)),
    );

    ref.listen(playerProvider, (prev, next) {
      final shouldRun = next.current != null && next.isPlaying;
      if (shouldRun && !_eq.isAnimating) {
        _eq.repeat();
      } else if (!shouldRun && _eq.isAnimating) {
        _eq.stop();
      }
    });

    return Column(
      children: [
        SizedBox(
          height: 240,
          child: NotificationListener<ScrollMetricsNotification>(
            // 轮播自动翻页不上报全局滚动信号：markScrollActivity 会清空
            // 全部液态玻璃的预烘焙图，造成每 5 秒一轮无谓的重采样
            onNotification: (_) => true,
            child: PageView(
              controller: _controller,
              onPageChanged: (i) {
                setState(() => _index = i);
                _startTimer();
              },
              children: [
                _NowPlayingCard(
                  item: sel.current,
                  isPlaying: sel.playing,
                  eq: _eq,
                  onTap: () => openPlayer(),
                ),
                const _StatsCard(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        _Dots(count: 2, index: _index),
      ],
    );
  }
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.item,
    required this.isPlaying,
    required this.eq,
    required this.onTap,
  });

  final QueueItem? item;
  final bool isPlaying;
  final AnimationController eq;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final item = this.item;
    if (item == null) {
      return const _EmptyCarousel();
    }

    final card = GestureDetector(
      onTap: onTap,
      child: ClipSquircle(
        radius: 28,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            fit: StackFit.expand,
            children: [
              CoverImage(
                songPath: item.path,
                networkUrl: item.coverUrl,
                // 必须传有限宽高：infinity 落入 CoverImage 的 Align 松约束
                // 分支，16:9 视频帧封面会按高适配、左右各留一条边；
                // 有限尺寸走紧约束 + BoxFit.cover 才能整卡铺满
                width: box.maxWidth,
                height: box.maxHeight,
                radius: 0,
                icon: Icons.album,
                highQuality: true,
                cacheWidth: CoverImage.fullCoverDecodePx(),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: 20,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _PlayingBadge(eq: eq, isPlaying: isPlaying),
                    const SizedBox(height: 10),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        shadows: [Shadow(color: Colors.black45, blurRadius: 8)],
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.artist.isEmpty ? item.album : item.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PressableScale(child: card);
  }
}

class _StatsCard extends ConsumerWidget {
  const _StatsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(listenStatsProvider);
    final scheme = Theme.of(context).colorScheme;

    return Container(
      decoration: ShapeDecoration(
        shape: SquircleBorder(
          radius: 28,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            themeTint(ref, 'home.stat', const Color(0xFF1E2638)),
            scheme.surfaceContainerHigh,
          ],
        ),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.insights, size: 18, color: scheme.primary),
              ),
              const SizedBox(width: 8),
              Text(
                tr('听歌数据统计'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
          const Spacer(),
          statsAsync.when(
            loading: () => const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
            error: (_, _) => Text(
              tr('暂无统计数据'),
              style: const TextStyle(color: Colors.white54),
            ),
            data: (stats) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('累计听歌总时长'),
                  style: const TextStyle(fontSize: 12, color: Colors.white54),
                ),
                const SizedBox(height: 4),
                Text(
                  stats.totalDurationText,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _SubStatItem(
                        icon: Icons.today,
                        label: tr('今天听歌时长'),
                        value: stats.todayDurationText,
                      ),
                    ),
                    Expanded(
                      child: _SubStatItem(
                        icon: Icons.queue_music,
                        label: tr('今天已听'),
                        value: tr('{n} 首', {'n': stats.todayPlayCount}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }
}

class _SubStatItem extends StatelessWidget {
  const _SubStatItem({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 10, color: Colors.white54),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EmptyCarousel extends StatelessWidget {
  const _EmptyCarousel();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 240,
      decoration: ShapeDecoration(
        shape: SquircleBorder(
          radius: 28,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.surfaceContainerHigh, scheme.surfaceContainer],
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.music_note, size: 44, color: scheme.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(tr('暂无播放'), style: TextStyle(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _PlayingBadge extends StatelessWidget {
  const _PlayingBadge({required this.eq, required this.isPlaying});

  final AnimationController eq;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 16,
            height: 10,
            child: RepaintBoundary(
              // 播放期首页唯一的常驻逐帧动画：painter 直接监听控制器重绘，
              // 不重建组件；RepaintBoundary 把每帧重绘限制在 16×10 徽标内，
              // 否则整张轮播卡每帧重绘（约 0.78MP/帧@3x），低端机光栅线程
              // 被吃满会拖累 mini 条碟面旋转（首页左下角旋转一卡一卡）
              child: CustomPaint(
                painter: _EqPainter(
                  eq: eq,
                  playing: isPlaying,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            tr('播放中'),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _EqPainter extends CustomPainter {
  _EqPainter({required this.eq, required this.playing, required this.color})
    : super(repaint: eq);

  final Animation<double> eq;
  final bool playing;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    const barW = 2.5;
    const gap = 2.0;
    final total = barW * 3 + gap * 2;
    var x = (size.width - total) / 2;
    final t = eq.value;
    for (final phase in const [0.0, 0.25, 0.5]) {
      final h = playing
          ? 4.0 +
                5.0 *
                    (0.5 +
                        0.5 * math.sin(t * 2 * math.pi + phase * 2 * math.pi))
          : 4.0;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, size.height - h, barW, h),
          const Radius.circular(2),
        ),
        paint,
      );
      x += barW + gap;
    }
  }

  @override
  bool shouldRepaint(_EqPainter oldDelegate) =>
      oldDelegate.playing != playing || oldDelegate.color != color;
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == index ? 18 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == index
                  ? Theme.of(context).colorScheme.primary
                  : Colors.white38,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
      ],
    );
  }
}
