import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/settings.dart';
import '../../src/theme/theme_icon.dart';
import '../../src/player/mv_provider.dart';
import '../../src/lyrics/floating_lyrics.dart';
import '../../src/player/player_provider.dart';
import '../../src/share/share_sheet.dart';
import '../../src/widgets/committed_slider.dart';
import '../../src/widgets/play_pause_icon.dart';
import '../../src/widgets/predictive_dialog_route.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import 'dart:async';
import 'player_page.dart';

Future<void> shareCurrent(
  BuildContext context,
  WidgetRef ref,
  QueueItem current,
) async {
  await showSongShareSheet(context, ref: ref, song: current);
}

void showQualitySheet(BuildContext context, WidgetRef ref) {
  final mv = ref.read(mvProvider);
  if (mv.requested) {
    showSheetDialog<void>(context, (_) => const MvQualitySheet());
    return;
  }
  final notifier = ref.read(playerProvider.notifier);
  showSheetDialog<void>(context, (_) => QualitySheet(notifier: notifier));
}

void showDownloadQualitySheet(
  BuildContext context,
  WidgetRef ref,
  QueueItem song,
) {
  final notifier = ref.read(playerProvider.notifier);
  final mv = ref.read(mvProvider);
  if (mv.requested && mv.ready && mv.source != null) {
    showSheetDialog<void>(context, (_) => MvDownloadSheet(song: song));
    return;
  }
  showSheetDialog<void>(
    context,
    (_) => DownloadQualitySheet(notifier: notifier, song: song),
  );
}

String qualityLabel(String? q) {
  if (q == null || q.isEmpty) return 'HQ';
  switch (q) {
    case 'mgg':
      return 'MGG';
    case '128k':
      return '128K';
    case '192k':
      return '192K';
    case '320k':
      return '320K';
    case 'flac':
      return 'FLAC';
    case 'flac24bit':
      return 'FLAC24';
    case 'hires':
      return 'Hi-Res';
    case 'vinyl':
      return tr('黑胶');
    case 'dolby':
      return tr('杜比');
    case 'dts':
      return 'DTS';
    case 'atmos':
      return 'Atmos';
    case 'atmos_plus':
      return 'Atmos+';
    case 'atmos_pro':
      return tr('全景声916');
    case 'master':
      return 'Master';
    case 'spatial':
      return tr('空间音频');
    default:
      return q.toUpperCase();
  }
}

String fmtKhz(int rate) {
  final k = rate % 1000 == 0
      ? '${rate ~/ 1000}'
      : (rate / 1000).toStringAsFixed(1);
  return '${k}kHz';
}

class ProgressBar extends ConsumerWidget {
  const ProgressBar({super.key, required this.notifier, this.showTime = true});
  final PlayerNotifier notifier;

  final bool showTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final mvCtrl = ref.watch(
      mvProvider.select(
        (s) => (s.audioTakenOver && s.ready) ? s.controller : null,
      ),
    );
    if (mvCtrl != null && mvCtrl.value.isInitialized) {
      return ListenableBuilder(
        listenable: mvCtrl,
        builder: (context, _) {
          final v = mvCtrl.value;
          return _bar(
            context,
            scheme,
            position: v.position.inMilliseconds / 1000.0,
            dur: v.duration.inMilliseconds / 1000.0,
            onCommit: (secs) =>
                ref.read(mvProvider.notifier).seekToMvSeconds(secs),
          );
        },
      );
    }
    final position = ref.watch(playerProvider.select((s) => s.position));
    final dur = ref.watch(playerProvider.select((s) => s.duration));
    return _bar(
      context,
      scheme,
      position: position,
      dur: dur,
      onCommit: (v) => seekAudioWithMv(ref, notifier, v),
    );
  }

  Widget _bar(
    BuildContext context,
    ColorScheme scheme, {
    required double position,
    required double dur,
    required void Function(double secs) onCommit,
  }) {
    return _SeekArea(
      position: position,
      dur: dur,
      onCommit: onCommit,
      showTime: showTime,
    );
  }
}

/// 进度条 + 拖动时间气泡（桌面端同款：拖动时缩略图上方显示「当前/总时长」）
class _SeekArea extends StatefulWidget {
  const _SeekArea({
    required this.position,
    required this.dur,
    required this.onCommit,
    required this.showTime,
  });

  final double position;
  final double dur;
  final void Function(double secs) onCommit;
  final bool showTime;

  @override
  State<_SeekArea> createState() => _SeekAreaState();
}

class _SeekAreaState extends State<_SeekArea> {
  double? _draft;

  String _fmt(double s) {
    final m = s ~/ 60;
    final sec = (s % 60).floor();
    return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasDuration = widget.dur > 0;
    final v = hasDuration
        ? (_draft ?? widget.position).clamp(0.0, widget.dur)
        : 0.0;
    final ratio = hasDuration ? (v / widget.dur).clamp(0.0, 1.0) : 0.0;
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            // 与下方 SliderTheme 的 overlay/thumb 半径对应：轨道两端各缩进 14
            final thumbX = 14 + ratio * (w - 28);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor: scheme.onSurface.withValues(
                      alpha: 0.12,
                    ),
                    thumbColor: scheme.primary,
                    overlayColor: scheme.primary.withValues(alpha: 0.16),
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: CommittedSlider(
                    value: v,
                    min: 0,
                    max: hasDuration ? widget.dur : 1.0,
                    enabled: hasDuration,
                    onChangeLive: hasDuration
                        ? (x) => setState(() => _draft = x)
                        : null,
                    onCommit: hasDuration
                        ? (x) {
                            setState(() => _draft = null);
                            widget.onCommit(x);
                          }
                        : null,
                  ),
                ),
                if (_draft != null && hasDuration)
                  Positioned(
                    left: (thumbX - 45).clamp(0.0, math.max(0.0, w - 90)),
                    bottom: 34,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '${_fmt(v)}/${_fmt(widget.dur)}',
                        style: const TextStyle(
                          fontSize: 11,
                          height: 1.0,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (widget.showTime)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _fmt(v),
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  hasDuration ? _fmt(widget.dur) : '--:--',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class Controls extends ConsumerWidget {
  const Controls({super.key, required this.notifier});
  final PlayerNotifier notifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final playMode = ref.watch(playerProvider.select((s) => s.playMode));
    final resolving = ref.watch(playerProvider.select((s) => s.resolving));
    final isPlaying = ref.watch(playerProvider.select((s) => s.isPlaying));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: themeSlotWidget(
                    ref,
                    'player.mode',
                    size: 28,
                    fallback: PlayModeIcon(
                      mode: playMode,
                      color: scheme.onSurfaceVariant,
                      size: 28,
                    ),
                  ),
                  onPressed: notifier.cyclePlayMode,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: const Icon(Icons.skip_previous),
                  onPressed: notifier.previous,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.4),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: resolving
                    ? const Padding(
                        padding: EdgeInsets.all(18),
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : PressableScale(
                        pressScale: 0.92,
                        child: IconButton(
                          icon: PlayPauseMorphIcon(
                            playing: isPlaying,
                            size: 34,
                            color: Colors.white,
                          ),
                          iconSize: 34,
                          onPressed: notifier.toggle,
                        ),
                      ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: const Icon(Icons.skip_next),
                  onPressed: notifier.next,
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  iconSize: 28,
                  icon: themeSlotIcon(
                    ref,
                    'player.queue',
                    fallback: Icons.queue_music,
                    size: 28,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => _showQueueSheet(context, ref),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showQueueSheet(BuildContext context, WidgetRef ref) {
    showSheetDialog<void>(
      context,
      (_) => QueueSheet(player: ref.read(playerProvider)),
    );
  }
}

String qualityAbbr(String? q) {
  switch (q) {
    case null:
    case '':
      return 'HQ';
    case 'mgg':
      return 'LQ';
    case '128k':
      return '128';
    case '192k':
      return '192';
    case '320k':
      return 'HQ';
    case 'flac':
      return 'SQ';
    case 'flac24bit':
      return 'HR';
    case 'hires':
      return 'HRA';
    case 'vinyl':
      return 'VL';
    case 'dolby':
      return 'DA';
    case 'dts':
      return 'DT';
    case 'atmos':
      return 'AT';
    case 'atmos_plus':
      return 'AT+';
    case 'atmos_pro':
      return 'AT9';
    case 'master':
      return 'MS';
    default:
      return q.toUpperCase();
  }
}

/// 状态切换图标的统一形变动效，与播放顺序图标同款：
/// 旧态反向旋转收缩淡出，新态四分之一圈回弹摆入。
/// [stateKey] 变化即触发切换动画，[child] 为当前态图标。
class StateSwapIcon extends StatelessWidget {
  const StateSwapIcon({super.key, required this.stateKey, required this.child});

  final Object stateKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => RotationTransition(
        turns: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
      ),
      child: KeyedSubtree(key: ValueKey(stateKey), child: child),
    );
  }
}

class PlayModeIcon extends StatelessWidget {
  const PlayModeIcon({
    super.key,
    required this.mode,
    required this.color,
    this.size = 24,
  });

  final int mode;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    // 模式切换：旧图标反向旋转收缩淡出，新图标四分之一圈旋转回弹淡入
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => RotationTransition(
        turns: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
        child: FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: animation, child: child),
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(mode),
        child: CustomPaint(
          size: Size.square(size),
          painter: PlayModePainter(mode: mode, color: color),
        ),
      ),
    );
  }
}

Future<void> toggleFloatingLyrics(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  final n = ref.read(settingsProvider.notifier);
  if (enabled) {
    await n.setFloatingLyricsEnabled(false);
    return;
  }
  final granted = await FloatingLyricsController.isPermissionGranted();
  if (!granted) {
    if (!context.mounted) return;
    final go = await showPredictiveDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr('桌面歌词需要悬浮窗权限')),
        content: Text(tr('开启后歌词窗可显示在其他应用上层。需要前往系统设置授予「显示在其他应用上层」权限。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('去授权')),
          ),
        ],
      ),
    );
    if (go == true) {
      // 不立即切换开关：跳系统设置，回前台后由控制器复检权限，
      // 授权成功才开启；被拦截则保持关闭
      await ref
          .read(floatingLyricsControllerProvider)
          .requestEnableViaSettings();
    }
    return;
  }
  await n.setFloatingLyricsEnabled(true);
}
