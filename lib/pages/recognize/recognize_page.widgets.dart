part of 'recognize_page.dart';

enum _Phase { idle, recording, recognizing, done }

// ==================== 麦克风主视图 ====================

class _MicView extends ConsumerWidget {
  const _MicView({
    required this.phase,
    required this.active,
    required this.pulse,
    required this.statusText,
    required this.error,
    required this.onTap,
    required this.onRestart,
  });

  final _Phase phase;
  final bool active;
  final Animation<double> pulse;
  final String statusText;
  final String? error;
  final VoidCallback onTap;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final primary = const Color(0xFFEC4141);
    final recognizing = phase == _Phase.recognizing;
    final failed = phase == _Phase.done && error != null && error!.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
      children: [
        // 分层发光：外圈柔光 + 中圈光环 + 实心圆盘带辉光。
        // 原来空闲态只是一个 alpha 0.10 的暗圆盘，看不出是"按钮"。
        SizedBox(
          height: 132,
          child: Center(
            child: SizedBox(
              width: 128,
              height: 128,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 122,
                    height: 122,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: primary.withValues(alpha: 0.05),
                    ),
                  ),
                  if (active && !recognizing)
                    ScaleTransition(
                      scale: Tween(begin: 0.94, end: 1.06).animate(pulse),
                      child: Container(
                        width: 98,
                        height: 98,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: primary.withValues(alpha: 0.18),
                        ),
                      ),
                    )
                  else
                    Container(
                      width: 98,
                      height: 98,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: primary.withValues(alpha: 0.10),
                      ),
                    ),
                  PressableScale(
                    pressScale: 0.92,
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: primary.withValues(
                              alpha: active ? 0.32 : 0.18,
                            ),
                            blurRadius: 22,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: Material(
                        color: themeTint(
                          ref,
                          'recognize.btn',
                          active && !recognizing
                              ? primary
                              : primary.withValues(alpha: 0.16),
                        ),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onTap,
                          child: SizedBox(
                            width: 76,
                            height: 76,
                            child: themeSlotIcon(
                              ref,
                              'recognize.mic',
                              fallback: recognizing
                                  ? Icons.mic_off
                                  : active
                                  ? Icons.mic
                                  : Icons.mic_none_rounded,
                              color: active && !recognizing
                                  ? Colors.white
                                  : primary,
                              size: 32,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        const SizedBox(height: 18),
        Text(
          statusText,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: active ? primary : scheme.onSurface,
          ),
        ),

        const SizedBox(height: 14),
        if (phase == _Phase.recording)
          const _Waveform(color: Color(0xFFEC4141))
        else
          Align(
            alignment: Alignment.center,
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outline.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

        const SizedBox(height: 16),
        if (failed && error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              error!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          )
        else if (failed)
          const SizedBox.shrink()
        else
          // 空闲/失败态：把原来两行 11px 淡字收进一张卡片，并补上"识别成功后会怎样"。
          // 这一页原来下半屏是纯黑，信息密度太低，看着就"简陋"。
          Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: BoxDecoration(
              color: themeTint(
                ref,
                'recognize.hint',
                scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                for (final (icon, text) in <(IconData, String)>[
                  if (active)
                    (Icons.stop_circle_outlined, tr('再次点击麦克风即停止识别'))
                  else
                    (Icons.volume_up_outlined, tr('请先让音乐外放，再点上面的麦克风')),
                  (Icons.library_music_outlined, tr('优先匹配本地曲库，本地没有的走在线音源解析')),
                  (Icons.play_circle_outline, tr('识别成功后可直接播放、收藏或加入歌单')),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 16, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

        if (failed && !active) ...[
          const SizedBox(height: 24),
          Center(child: _ReRecognizeButton(onTap: onRestart)),
        ],
      ],
    );
  }
}

class _Waveform extends StatefulWidget {
  const _Waveform({required this.color});

  final Color color;

  @override
  State<_Waveform> createState() => _WaveformState();
}

class _WaveformState extends State<_Waveform>
    with SingleTickerProviderStateMixin {
  AnimationController? _cC;
  AnimationController get _c => _cC ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat();

  @override
  void dispose() {
    _cC?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        return SizedBox(
          height: 28,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 7; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 4,
                    height:
                        8 +
                        20 *
                            (0.5 +
                                0.5 *
                                    math.sin(2 * math.pi * (_c.value + i / 7))),
                    decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// ==================== 匹配结果列表 ====================

class _MatchListView extends ConsumerWidget {
  const _MatchListView({
    required this.matches,
    required this.onPlay,
    required this.onFavorite,
    required this.isFavorite,
    required this.onAddToPlaylist,
    required this.onRestart,
    required this.onStart,
  });

  final List<RecognizeMatch> matches;
  final void Function(RecognizeMatch) onPlay;
  final void Function(RecognizeMatch) onFavorite;
  final bool Function(RecognizeMatch) isFavorite;
  final void Function(RecognizeMatch) onAddToPlaylist;
  final VoidCallback onRestart;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: appCardFill(context, ref),
          child: Text(
            tr('识别到 {n} 首匹配', {'n': matches.length}),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: matches.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              if (index == matches.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: _ReRecognizeButton(onTap: onRestart),
                );
              }
              final m = matches[index];
              return _MatchRow(
                match: m,
                fav: isFavorite(m),
                onPlay: () => onPlay(m),
                onFavorite: () => onFavorite(m),
                onAddToPlaylist: () => onAddToPlaylist(m),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MatchRow extends StatefulWidget {
  const _MatchRow({
    required this.match,
    required this.fav,
    required this.onPlay,
    required this.onFavorite,
    required this.onAddToPlaylist,
  });

  final RecognizeMatch match;
  final bool fav;
  final VoidCallback onPlay;
  final VoidCallback onFavorite;
  final VoidCallback onAddToPlaylist;

  @override
  State<_MatchRow> createState() => _MatchRowState();
}

class _MatchRowState extends State<_MatchRow> {
  BuildContext? _coverCtx;

  Future<void> _handlePlay() async {
    final ok = await launchFlyCover(
      context,
      coverContext: _coverCtx,
      coverSize: 52,
      networkUrl: widget.match.img,
      radius: 8,
    );
    if (ok) widget.onPlay();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = const Color(0xFFEC4141);
    final pct = (widget.match.confidence * 100).round();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Column(
              children: [
                Text(
                  '$pct%',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFEC4141),
                  ),
                ),
                Text(
                  tr('匹配度'),
                  style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Builder(
            builder: (c) {
              _coverCtx = c;
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: OnlineCover(url: widget.match.img, size: 52),
                ),
              );
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.match.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    widget.match.singer,
                    widget.match.albumName,
                  ].where((e) => e.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(Icons.play_circle_fill, size: 30, color: primary),
                  tooltip: tr('播放'),
                  onPressed: _handlePlay,
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(
                    widget.fav ? Icons.favorite : Icons.favorite_border,
                    size: 22,
                    color: widget.fav ? primary : scheme.onSurfaceVariant,
                  ),
                  tooltip: widget.fav ? tr('已收藏') : tr('收藏'),
                  onPressed: widget.onFavorite,
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  icon: Icon(
                    Icons.playlist_add,
                    size: 22,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: tr('添加到歌单'),
                  onPressed: widget.onAddToPlaylist,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReRecognizeButton extends StatelessWidget {
  const _ReRecognizeButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      pressScale: 0.92,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: const Color(0xFFEC4141).withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.refresh, size: 18, color: Color(0xFFEC4141)),
              const SizedBox(width: 6),
              Text(
                tr('重新识别'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFFEC4141),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
