import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/settings.dart';
import '../../src/widgets/press_scale.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import 'player_page.lyrics.rail.dart';

// ==================== RwaS 换行拽动 ====================

double pullEase(double p) {
  p = p.clamp(0.0, 1.0);
  return 1.0 - (1.0 - p) * (1.0 - p);
}

void showFontSizeSheet(BuildContext context, WidgetRef ref) {
  showSheetDialog<void>(context, (sheetCtx) {
    final notifier = ref.read(settingsProvider.notifier);
    var current = ref.read(settingsProvider).valueOrNull?.lyricFontSize ?? 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('歌词字号'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          StatefulBuilder(
            builder: (ctx, setSheetState) {
              return Row(
                children: [
                  ...List.generate(4, (i) {
                    final labels = [tr('小'), tr('标准'), tr('大'), tr('特大')];
                    return Expanded(
                      child: PressableScale(
                        child: InkWell(
                          onTap: () {
                            setSheetState(() => current = i);
                            notifier.setLyricFontSize(i);
                          },
                          child: Container(
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: current == i
                                  ? const Color(
                                      0xFFEC4141,
                                    ).withValues(alpha: 0.14)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              labels[i],
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: current == i
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: current == i
                                    ? const Color(0xFFEC4141)
                                    : Theme.of(
                                        ctx,
                                      ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(
                Icons.font_download_outlined,
                size: 18,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(width: 8),
              Text(
                tr('自定义歌词字体'),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              FontImportAction(sheetCtx: sheetCtx),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr('支持 .ttf / .otf 字体文件，导入后立即应用到歌词'),
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  });
}

void showOffsetSheet(BuildContext context, WidgetRef ref) {
  showSheetDialog<void>(context, (sheetCtx) {
    final notifier = ref.read(settingsProvider.notifier);
    var value = ref.read(settingsProvider).valueOrNull?.lyricOffsetMs ?? 0;
    void apply(int v, StateSetter setSheetState) {
      setSheetState(() => value = v);
      notifier.setLyricOffsetMs(v);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                tr('歌词偏移'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              PressableScale(
                child: TextButton(
                  onPressed: () {
                    notifier.setLyricOffsetMs(0);
                    Navigator.of(sheetCtx).pop();
                  },
                  child: Text(tr('重置')),
                ),
              ),
            ],
          ),
          StatefulBuilder(
            builder: (ctx, setSheetState) {
              final scheme = Theme.of(ctx).colorScheme;
              return Column(
                children: [
                  Text(
                    value > 0
                        ? tr('提前 {v}ms', {'v': value})
                        : value < 0
                        ? tr('延后 {v}ms', {'v': -value})
                        : tr('无偏移'),
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Slider(
                    value: value.toDouble(),
                    min: -500,
                    max: 500,
                    divisions: 100,
                    label: '${value}ms',
                    onChanged: (v) => apply(v.round(), setSheetState),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      offsetStepChip(
                        ctx,
                        '-100',
                        scheme,
                        () => apply(
                          (value - 100).clamp(-500, 500),
                          setSheetState,
                        ),
                      ),
                      offsetStepChip(
                        ctx,
                        '-10',
                        scheme,
                        () =>
                            apply((value - 10).clamp(-500, 500), setSheetState),
                      ),
                      offsetStepChip(
                        ctx,
                        '-1',
                        scheme,
                        () =>
                            apply((value - 1).clamp(-500, 500), setSheetState),
                      ),
                      offsetStepChip(
                        ctx,
                        '+1',
                        scheme,
                        () =>
                            apply((value + 1).clamp(-500, 500), setSheetState),
                      ),
                      offsetStepChip(
                        ctx,
                        '+10',
                        scheme,
                        () =>
                            apply((value + 10).clamp(-500, 500), setSheetState),
                      ),
                      offsetStepChip(
                        ctx,
                        '+100',
                        scheme,
                        () => apply(
                          (value + 100).clamp(-500, 500),
                          setSheetState,
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  });
}

Widget offsetStepChip(
  BuildContext ctx,
  String label,
  ColorScheme scheme,
  VoidCallback onTap,
) {
  return PressableScale(
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: scheme.onSurface,
          ),
        ),
      ),
    ),
  );
}
