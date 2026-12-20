part of 'player_page.dart';

class _DragDismissSheet extends StatefulWidget {
  const _DragDismissSheet({required this.child});
  final Widget child;

  @override
  State<_DragDismissSheet> createState() => _DragDismissSheetState();
}

class _DragDismissSheetState extends State<_DragDismissSheet>
    with SingleTickerProviderStateMixin {
  static const _dismissDistance = 110.0;
  static const _dismissVelocity = 700.0;

  double _dragY = 0;
  AnimationController? _settle;

  @override
  void dispose() {
    _settle?.dispose();
    super.dispose();
  }

  void _settleBack() {
    _settle?.dispose();
    _settle = null;
    if (!mounted || _dragY <= 0) return;
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _settle = controller;
    final tween = Tween<double>(begin: _dragY, end: 0);
    controller.addListener(() {
      if (!mounted) return;
      setState(() => _dragY = tween.transform(controller.value));
    });
    controller.forward();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_settle != null) {
      _settle!.dispose();
      _settle = null;
    }
    final y = (_dragY + details.delta.dy).clamp(0.0, 4000.0);
    if (y != _dragY) setState(() => _dragY = y);
  }

  void _onDragEnd(DragEndDetails details) {
    if (_dragY > _dismissDistance ||
        details.velocity.pixelsPerSecond.dy > _dismissVelocity) {
      Navigator.of(context).pop();
      return;
    }
    _settleBack();
  }

  @override
  Widget build(BuildContext context) {
    // 顶部圆角随手势进度长出（前 24px 内 0→24），回弹同步收缩
    final radius = _dragY >= 24.0 ? 24.0 : _dragY;
    return GestureDetector(
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _settleBack,
      child: Transform.translate(
        offset: Offset(0, _dragY),
        child: ClipRRect(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
          clipBehavior: radius > 0 ? Clip.antiAlias : Clip.none,
          child: widget.child,
        ),
      ),
    );
  }
}

mixin _QualitySheetProbeState<W extends ConsumerStatefulWidget>
    on ConsumerState<W> {
  Future<List<String>>? _future;
  Map<String, QualitySizeInfo> _sizes = const {};

  Future<List<String>> loadQualityOptions();

  PlayerNotifier get sheetNotifier;

  @override
  void initState() {
    super.initState();
    _future = loadQualityOptions();
    _loadSizes();
  }

  Future<void> _loadSizes() async {
    await _future;
    for (var i = 0; i < 20; i++) {
      if (!mounted) return;
      final sizes = await sheetNotifier.qualitySizes();
      if (!mounted) return;
      if (sizes.isNotEmpty) setState(() => _sizes = sizes);
      final probing = ref.read(
        playerProvider.select((s) => s.qualityMenuProbing),
      );
      if (!probing && (sizes.isNotEmpty || i > 0)) return;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }

  List<String> dropFakeQualities(List<String> shown, Set<String> keep) {
    final sizes = _sizes;
    if (sizes.isEmpty) return shown;
    return shown
        .where((q) => sizes.containsKey(q) || keep.contains(q))
        .toList(growable: false);
  }
}

class _QualitySheet extends ConsumerStatefulWidget {
  const _QualitySheet({required this.notifier});

  final PlayerNotifier notifier;

  @override
  ConsumerState<_QualitySheet> createState() => _QualitySheetState();
}

class _QualitySheetState extends ConsumerState<_QualitySheet>
    with _QualitySheetProbeState<_QualitySheet> {
  @override
  PlayerNotifier get sheetNotifier => widget.notifier;

  @override
  Future<List<String>> loadQualityOptions() => widget.notifier.qualityOptions();

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text(
                tr('音质选择'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _AudioChainPanel(
              chain: _resolveAudioChain(
                ref,
                ref.watch(playerProvider.select((s) => s.current)),
              ),
            ),
            FutureBuilder<List<String>>(
              future: _future,
              builder: (ctx, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  );
                }
                final opts = snap.data ?? const <String>[];
                final fallbackOpts = ref.watch(
                  playerProvider.select((s) => s.availableQualities),
                );
                final cur = ref.watch(
                  playerProvider.select((s) => s.currentQuality),
                );
                final base = opts.isNotEmpty ? opts : fallbackOpts;
                final combined = <String>{...base};
                if (cur != null && cur.isNotEmpty) combined.add(cur);
                final shown = kQualityLadder.reversed
                    .where(combined.contains)
                    .toList();
                // 探测中或体积结果未就绪时不过滤
                final probing = ref.watch(
                  playerProvider.select((s) => s.qualityMenuProbing),
                );
                final sizes = _sizes;
                final visible = probing || sizes.isEmpty
                    ? shown
                    : dropFakeQualities(shown, {
                        if (cur != null && cur.isNotEmpty) cur,
                      });
                if (visible.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: Text(tr('暂无可切换音质'))),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final q in visible) ...[
                        ModernOptionTile<String>(
                          option: ModernChoiceOption(
                            label:
                                '${_qualityLabel(q)}${_qualitySizeSuffix(q, sizes)}',
                            value: q,
                          ),
                          isSelected: q == cur,
                          onTap: q == cur
                              ? () {}
                              : () async {
                                  // 挂着等结果
                                  final overlay = Overlay.of(
                                    ctx,
                                    rootOverlay: true,
                                  );
                                  Navigator.of(ctx).pop();
                                  final ok = await widget.notifier
                                      .switchQuality(q);
                                  showXianYuToastByOverlay(
                                    overlay,
                                    ok
                                        ? '已切换为${_qualityLabel(q)}'
                                        : tr('音质切换失败'),
                                  );
                                },
                        ),
                        const SizedBox(height: 6),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _MvQualitySheet extends ConsumerStatefulWidget {
  const _MvQualitySheet();

  @override
  ConsumerState<_MvQualitySheet> createState() => _MvQualitySheetState();
}

class _MvQualitySheetState extends ConsumerState<_MvQualitySheet> {
  @override
  Widget build(BuildContext context) {
    final mv = ref.watch(mvProvider);
    final source = mv.source;
    final qualities = source?.availableVideoQualities ?? const <MvQuality>[];
    final cur = (source?.videoQuality ?? '').toUpperCase();
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: landscape ? size.height * 0.85 : size.height * 0.7,
        maxWidth: landscape ? 560 : double.infinity,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text(
                tr('MV 画质'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (qualities.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Text(mv.loading ? tr('MV 加载中…') : tr('暂无可切换画质')),
                ),
              )
            else if (landscape)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final q in qualities)
                      _qualityPill(
                        context,
                        label: _mvQualityTileLabel(q),
                        selected: q.key.toUpperCase() == cur,
                        onTap: q.key.toUpperCase() == cur
                            ? null
                            : () => _switch(q),
                      ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final q in qualities) ...[
                      ModernOptionTile<String>(
                        option: ModernChoiceOption(
                          label: _mvQualityTileLabel(q),
                          value: q.key,
                        ),
                        isSelected: q.key.toUpperCase() == cur,
                        onTap: q.key.toUpperCase() == cur
                            ? () {}
                            : () => _switch(q),
                      ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _qualityPill(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.16)
          : scheme.surfaceContainerHighest,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 1.4 : 1,
        ),
      ),
      child: PressableScale(
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _switch(MvQuality q) async {
    final err = await ref.read(mvProvider.notifier).setQuality(q.key);
    if (!mounted) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    Navigator.of(context).pop();
    showXianYuToastByOverlay(
      overlay,
      err ?? tr('画质已切换为{quality}', {'quality': q.label}),
    );
  }
}

String _mvQualityTileLabel(MvQuality q) {
  final label = q.label.isNotEmpty ? q.label : q.key;
  if (q.size != null && q.size! > 0) return '$label · ${_compactSize(q.size!)}';
  if (q.bitrate != null && q.bitrate! > 0) {
    return '$label · ${(q.bitrate! / 1000).round()}K';
  }
  return label;
}
