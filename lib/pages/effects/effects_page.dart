import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/effects/sound_effect_provider.dart';
import '../../src/core/app_colors.dart';
import '../../src/core/settings.dart';
import '../../src/player/player_provider.dart';
import '../../src/player/spatial_audio.dart';
import '../../src/widgets/app_toast.dart';
import '../../src/widgets/glass_appbar.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';

part 'effects_page.eq.dart';
part 'effects_page.sections.dart';
part 'effects_page.advanced.dart';

class EffectsPage extends ConsumerWidget {
  const EffectsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(soundEffectProvider).settings;
    final notifier = ref.read(soundEffectProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final locked = ref.watch(playerProvider.select((s) => s.usbExclusive));
    final dspActive = ref.watch(playerProvider.select((s) => s.dspActive));
    final dspEnabled = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.dspEngineEnabled ?? true),
    );
    // 厂商空间音频（系统 Spatializer）：与 Rust DSP 音效叠加处理，音效页提示
    final spatialActive = ref.watch(
      spatialAudioProvider.select((s) => s.active),
    );
    final hasCurrent = ref.watch(
      playerProvider.select((s) => s.current != null),
    );

    final mediaSize = MediaQuery.sizeOf(context);
    final mediaPadding = MediaQuery.paddingOf(context);
    final isLandscape = mediaSize.width >= mediaSize.height * 1.05;
    final cutLeft = isLandscape ? mediaPadding.left : 0.0;
    final cutRight = isLandscape ? mediaPadding.right : 0.0;

    return Scaffold(
      // 播放 Navigator 内嵌的覆盖页：壁纸开启时底色由 RoutePageBackdrop
      // 的壁纸承担（保持透明）；无壁纸时必须自身铺实底，否则播放页
      // 内容会从透明脚手架透出（穿模）
      backgroundColor: ref.watch(wallpaperActiveProvider)
          ? appScaffoldBackground(context, ref)
          : appSurfaceBg(context),
      resizeToAvoidBottomInset: false,
      body: RepaintBoundary(
        child: Stack(
          children: [
            IgnorePointer(
              ignoring: locked,
              child: Opacity(
                opacity: locked ? 0.5 : 1.0,
                child: ListView(
                  padding: EdgeInsets.only(
                    top: GlassTopBar.height(context),
                    left: 16 + cutLeft,
                    right: 16 + cutRight,
                    bottom: 150,
                  ),
                  children: [
                    if (locked)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.lock_outline,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('Bit-perfect / DSD 直出中，音效已锁定'),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (!locked && dspActive)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.graphic_eq,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('音效引擎处理中（Rust DSP 管线）'),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            // 总开关：点击横幅或开关即可旁通整个 DSP 管线
                            //（响度/EQ/音效/变速变调/混响全部停用，走系统播放器）
                            SizedBox(
                              height: 28,
                              child: Switch(
                                value: true,
                                onChanged: (v) => ref
                                    .read(settingsProvider.notifier)
                                    .setDspEngineEnabled(v),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (!locked && spatialActive)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.surround_sound_rounded,
                              size: 16,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('厂商空间音频开启中，与本引擎音效叠加处理（耳机输出建议二选一）'),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.orange.shade700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (!locked && !dspActive && !dspEnabled && hasCurrent)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => ref
                            .read(settingsProvider.notifier)
                            .setDspEngineEnabled(true),
                        child: Container(
                          width: double.infinity,
                          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.outline.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: scheme.outline.withValues(alpha: 0.30),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.power_settings_new,
                                size: 16,
                                color: scheme.outline,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tr('音效引擎已关闭，点击开启（下一首或当前曲目立即接管）'),
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (!locked && !dspActive && dspEnabled && hasCurrent)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.outline.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: scheme.outline.withValues(alpha: 0.30),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 16,
                              color: scheme.outline,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('当前播放未经过音效引擎，音效不生效'),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: scheme.outline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    _sectionHeader(context, tr('均衡器')),
                    _EqSection(settings: settings, notifier: notifier),
                    _sectionHeader(context, tr('变速变调')),
                    _PitchRateSection(settings: settings, notifier: notifier),
                    _sectionHeader(context, tr('混响')),
                    _ReverbSection(settings: settings, notifier: notifier),
                    _sectionHeader(context, tr('空间音效')),
                    _SpatialSection(settings: settings, notifier: notifier),
                    _sectionHeader(context, tr('高级音效')),
                    _AdvancedSection(settings: settings, notifier: notifier),
                    const SizedBox(height: 24),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        tr('音效由 Rust DSP 引擎实时处理；变速变调即时生效，其余效果在播放时同步到引擎。'),
                        style: TextStyle(fontSize: 12, color: scheme.outline),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: GlassTopBar(
                title: Text(tr('音效')),
                // 该页原先 leading 传 null，没有任何返回入口。能从上层推入时给返回按钮，
                // 顶层时仍留空，避免出现点了没反应的按钮。
                leading: cutLeft > 0
                    ? SizedBox(width: cutLeft)
                    : (Navigator.canPop(context)
                          ? BackButton(
                              onPressed: () => Navigator.maybePop(context),
                            )
                          : null),
                titleSpacing: 16,
                actions: [
                  TextButton.icon(
                    onPressed: locked ? null : () => notifier.resetAll(),
                    icon: const Icon(Icons.restart_alt, size: 18),
                    label: Text(tr('重置')),
                  ),
                  if (cutRight > 0) SizedBox(width: cutRight),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _SliderTile extends StatefulWidget {
  const _SliderTile({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.display,
    this.displayBuilder,
  });

  final String label;
  final double value;
  final double min;
  final double max;

  final String? display;

  final String Function(double)? displayBuilder;
  final ValueChanged<double> onChanged;

  @override
  State<_SliderTile> createState() => _SliderTileState();
}

class _SliderTileState extends State<_SliderTile> {
  double? _draft;

  @override
  Widget build(BuildContext context) {
    final v = (_draft ?? widget.value).clamp(widget.min, widget.max);
    final text =
        widget.displayBuilder?.call(v) ??
        widget.display ??
        v.round().toString();
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            widget.label,
            style: const TextStyle(fontSize: 13),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(
          child: Slider(
            value: v,
            min: widget.min,
            max: widget.max,
            onChanged: (x) => setState(() => _draft = x),
            onChangeEnd: (x) {
              widget.onChanged(x);
              setState(() => _draft = null);
            },
          ),
        ),
        SizedBox(
          width: 56,
          child: Text(
            text,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _EqBand extends StatefulWidget {
  const _EqBand({
    required this.value,
    required this.freqLabel,
    required this.onCommit,
  });

  final double value;
  final String freqLabel;
  final ValueChanged<double> onCommit;

  @override
  State<_EqBand> createState() => _EqBandState();
}

class _EqBandState extends State<_EqBand> {
  double? _draft;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = (_draft ?? widget.value).clamp(-12.0, 12.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          Text(
            '${v >= 0 ? '+' : ''}${v.round()}',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
          Expanded(
            child: RotatedBox(
              quarterTurns: 3,
              child: Slider(
                value: v,
                min: -12,
                max: 12,
                onChanged: (x) => setState(() => _draft = x),
                onChangeEnd: (x) {
                  widget.onCommit(x);
                  setState(() => _draft = null);
                },
              ),
            ),
          ),
          Text(
            widget.freqLabel,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
