import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/cloud/cloud_head_meta.dart';
import '../../src/player/player_provider.dart';
import '../../src/widgets/cover_image.dart';
import '../../src/widgets/press_scale.dart';

class AnimatedPlayerCover extends ConsumerStatefulWidget {
  const AnimatedPlayerCover({
    super.key,
    required this.current,
    required this.builder,
    this.role = 'cover',
  });

  final QueueItem? current;

  final Widget Function(BuildContext, QueueItem?) builder;

  final String role;

  @override
  ConsumerState<AnimatedPlayerCover> createState() =>
      _AnimatedPlayerCoverState();
}

class _SwitchCoverRecord {
  QueueItem? item;
  int index = -1;
  DateTime? at;
}

const Duration _switchCoverGrace = Duration(seconds: 5);
final Map<String, _SwitchCoverRecord> _switchCoverRecords = {};
_SwitchCoverRecord _switchCoverRecordOf(String role) =>
    _switchCoverRecords.putIfAbsent(role, () => _SwitchCoverRecord());

class _AnimatedPlayerCoverState extends ConsumerState<AnimatedPlayerCover>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrlC;

  AnimationController get _ctrl => _ctrlC ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  QueueItem? _base;

  String? _shownPath;

  int _lastIndex = -1;

  bool _animating = false;

  int _dir = 1;

  late final _SwitchCoverRecord _record = _switchCoverRecordOf(widget.role);

  @override
  void initState() {
    super.initState();
    _shownPath = widget.current?.path;
    _maybeStartFromPrevious();
  }

  @override
  void didUpdateWidget(AnimatedPlayerCover old) {
    super.didUpdateWidget(old);
    _onTrackChange(widget.current, old.current);
  }

  void _onTrackChange(QueueItem? next, QueueItem? prev) {
    if (next == null || next.path == _shownPath) return;
    final idx = ref.read(playerProvider).queueIndex;
    _dir = (_lastIndex < 0 || idx >= _lastIndex) ? 1 : -1;
    _lastIndex = idx;
    _shownPath = next.path;
    final base = (prev != null && prev.path != next.path) ? prev : _record.item;
    if (base == null || base.path == next.path) return;
    setState(() {
      _base = base;
      _animating = true;
    });
    _commitSwitch(next);
    _runForward();
  }

  void _maybeStartFromPrevious() {
    final cur = widget.current;
    if (cur == null) return;
    _lastIndex = ref.read(playerProvider).queueIndex;
    if (_record.item?.path == cur.path) {
      _commitSwitch(cur);
      return;
    }
    final prevItem = _record.item;
    final at = _record.at;
    final recent =
        at != null && DateTime.now().difference(at) < _switchCoverGrace;
    if (prevItem != null && recent && prevItem.path != cur.path) {
      _dir = _record.index < 0 || _lastIndex >= _record.index ? 1 : -1;
      _base = prevItem;
      _animating = true;
      _runForward();
    }
    _commitSwitch(cur);
  }

  void _runForward() {
    _ctrl
      ..stop()
      ..value = 0;
    _ctrl.forward().whenComplete(() {
      if (!mounted) return;
      setState(() {
        _animating = false;
        _base = null;
      });
    });
  }

  void _commitSwitch(QueueItem item) {
    _record
      ..item = item
      ..index = ref.read(playerProvider).queueIndex
      ..at = DateTime.now();
  }

  @override
  Widget build(BuildContext context) {
    final cur = widget.current;
    if (cur == null) {
      _ctrl.stop();
      _ctrl.value = 1;
      return widget.builder(context, null);
    }
    if (!_animating || _base == null) return widget.builder(context, cur);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.builder(context, _base),
        AnimatedBuilder(
          animation: _ctrl,
          child: widget.builder(context, cur),
          builder: (context, child) => ClipRect(
            child: FractionalTranslation(
              translation: Offset(
                _dir * (1 - Curves.easeOutCubic.transform(_ctrl.value)),
                0,
              ),
              child: child,
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _ctrlC?.dispose();
    super.dispose();
  }
}

class TraditionalCover extends ConsumerWidget {
  const TraditionalCover({
    super.key,
    required this.size,
    required this.current,
    required this.eq,
    required this.flash,
    required this.playing,
    this.onTap,
  });
  final double size;
  final QueueItem? current;
  final AnimationController eq;
  final bool flash;
  final bool playing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AnimatedPlayerCover(
      current: current,
      // ref 经闭包传入（封面动画 builder 逐帧调 _buildCover）
      builder: (context, cur) => _buildCover(context, cur, ref),
    );
  }

  Widget _buildCover(BuildContext context, QueueItem? cur, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final cover = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(23),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cur == null)
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(23),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      scheme.primary,
                      scheme.primary.withValues(alpha: 0.72),
                    ],
                  ),
                ),
                child: Icon(
                  Icons.music_note,
                  size: size * 0.3,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              )
            else
              CoverImage(
                songPath: cur.path,
                networkUrl: cur.coverUrl,
                // 云盘曲目：预探命中的内嵌封面优先（响应式，探测完成即刷新）
                thumbPath: cur.path.startsWith('cloud://')
                    ? (ref.watch(
                            cloudHeadMetaProvider.select(
                              (m) => m[cur.path]?.coverPath,
                            ),
                          ) ??
                          cur.coverPath)
                    : cur.coverPath,
                width: size,
                height: size,
                radius: 23,
                highQuality: true,
                cacheWidth: CoverImage.fullCoverDecodePx(),
                gradient: [
                  scheme.primary,
                  scheme.primary.withValues(alpha: 0.72),
                ],
              ),
            if (flash && playing)
              Positioned(left: 0, right: 0, bottom: 0, child: _EqStrip(eq: eq)),
          ],
        ),
      ),
    );

    if (onTap == null) return cover;
    return PressableScale(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: cover,
      ),
    );
  }
}

class _EqStrip extends StatelessWidget {
  const _EqStrip({required this.eq});
  final AnimationController eq;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.45)],
        ),
      ),
      child: AnimatedBuilder(
        animation: eq,
        builder: (context, _) {
          final t = eq.value;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 7; i++)
                Container(
                  width: 3,
                  height:
                      12 +
                      14 *
                          (0.5 + 0.5 * math.sin(t * 2 * math.pi * 2 + i * 0.8)),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
