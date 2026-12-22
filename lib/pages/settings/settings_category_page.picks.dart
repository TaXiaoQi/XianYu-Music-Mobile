import '../../src/widgets/modern_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/core/settings.dart';
import '../../src/widgets/sheet_dialog.dart';
import '../../src/i18n/i18n.dart';
import 'settings_category_page.dart';

extension SettingsCategoryPagePicks on SettingsCategoryPageState {
  // ============ 各类选择器 ============

  Future<void> pickNavBarPosition(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.navBarPosition ?? NavBarPosition.bottom;
    final choice = await showModernChoiceSheet<NavBarPosition>(
      context: context,
      title: tr('导航栏位置'),
      options: [
        ModernChoiceOption(
          label: tr('顶部导航'),
          value: NavBarPosition.top,
          iconWidget: _NavBarPosIcon(
            NavBarPosition.top,
            selected: cur == NavBarPosition.top,
          ),
        ),
        ModernChoiceOption(
          label: tr('侧边悬浮'),
          value: NavBarPosition.side,
          iconWidget: _NavBarPosIcon(
            NavBarPosition.side,
            selected: cur == NavBarPosition.side,
          ),
        ),
        ModernChoiceOption(
          label: tr('底部导航'),
          value: NavBarPosition.bottom,
          iconWidget: _NavBarPosIcon(
            NavBarPosition.bottom,
            selected: cur == NavBarPosition.bottom,
          ),
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setNavBarPosition(choice);
    }
  }

  Future<void> pickPageTransitionStyle(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.pageTransitionStyle ?? PageTransitionStyle.cover;
    final choice = await showModernChoiceSheet<PageTransitionStyle>(
      context: context,
      title: tr('竖屏切换动画'),
      options: [
        ModernChoiceOption(
          label: tr('覆盖'),
          value: PageTransitionStyle.cover,
          icon: Icons.layers_outlined,
        ),
        ModernChoiceOption(
          label: tr('平滑'),
          value: PageTransitionStyle.smooth,
          icon: Icons.sort_outlined,
        ),
        ModernChoiceOption(
          label: tr('缩放'),
          value: PageTransitionStyle.zoom,
          icon: Icons.open_in_full_outlined,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setPageTransitionStyle(choice);
    }
  }

  Future<void> pickSideBarExpandDirection(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.sideBarExpandDirection ?? SideBarExpandDirection.down;
    final choice = await showModernChoiceSheet<SideBarExpandDirection>(
      context: context,
      title: tr('侧边栏展开方向'),
      options: [
        ModernChoiceOption(
          label: tr('向下展开'),
          value: SideBarExpandDirection.down,
          icon: Icons.arrow_downward,
        ),
        ModernChoiceOption(
          label: tr('向上展开'),
          value: SideBarExpandDirection.up,
          icon: Icons.arrow_upward,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref
          .read(settingsProvider.notifier)
          .setSideBarExpandDirection(choice);
    }
  }

  Future<void> pickLanguage(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.language ?? AppLanguage.system;
    final choice = await showModernChoiceSheet<AppLanguage>(
      context: context,
      title: tr('语言设置'),
      options: [
        ModernChoiceOption(label: tr('跟随系统'), value: AppLanguage.system),
        ModernChoiceOption(label: tr('简体中文'), value: AppLanguage.zhCN),
        ModernChoiceOption(label: tr('繁體中文'), value: AppLanguage.zhTW),
        const ModernChoiceOption(label: 'English', value: AppLanguage.en),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (context.mounted) {
        await ref.read(settingsProvider.notifier).setLanguage(choice);
      }
    }
  }

  Future<void> pickHaptic(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.hapticStrength ?? 1;
    final choice = await showModernChoiceSheet<int>(
      context: context,
      title: tr('触觉反馈强度'),
      options: [
        ModernChoiceOption(label: tr('轻'), value: 0),
        ModernChoiceOption(label: tr('正常'), value: 1),
        ModernChoiceOption(label: tr('重'), value: 2),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setHapticStrength(choice);
    }
  }

  Future<void> pickUpdateCheckMode(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.updateCheckMode ?? 'startup';
    final choice = await showModernChoiceSheet<String>(
      context: context,
      title: tr('检测更新模式'),
      options: [
        ModernChoiceOption(label: tr('启动检测'), value: 'startup'),
        ModernChoiceOption(label: tr('从不检测'), value: 'never'),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setUpdateCheckMode(choice);
    }
  }

  Future<void> pickListSize(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.listSize ?? ListSize.medium;
    final choice = await showModernChoiceSheet<ListSize>(
      context: context,
      title: tr('列表项尺寸'),
      options: [
        ModernChoiceOption(
          label: tr('跟随系统'),
          value: ListSize.followSystem,
          subtitle: tr('随系统字体缩放实时变化'),
        ),
        ModernChoiceOption(
          label: tr('最小'),
          value: ListSize.compact,
          subtitle: tr('紧凑布局，一行多看'),
        ),
        ModernChoiceOption(
          label: tr('标准'),
          value: ListSize.medium,
          subtitle: tr('应用默认高度，不随系统变化'),
        ),
        ModernChoiceOption(
          label: tr('最大'),
          value: ListSize.large,
          subtitle: tr('大图标大字号'),
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setListSize(choice);
    }
  }

  Future<void> pickLandscapeBarSize(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.landscapeBarSize ?? 1;
    final choice = await showModernChoiceSheet<int>(
      context: context,
      title: tr('横屏播放条大小'),
      options: [
        ModernChoiceOption(label: tr('小'), value: 0, subtitle: tr('紧凑低调，少占画面')),
        ModernChoiceOption(label: tr('标准'), value: 1, subtitle: tr('默认高度')),
        ModernChoiceOption(label: tr('大'), value: 2, subtitle: tr('更易点按，封面更大')),
        ModernChoiceOption(
          label: tr('更大'),
          value: 3,
          subtitle: tr('车机/平板远距离观看'),
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setLandscapeBarSize(choice);
    }
  }

  Future<void> pickFontSize(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.fontSize ?? AppFontSize.system;
    final choice = await showModernChoiceSheet<AppFontSize>(
      context: context,
      title: tr('字体大小'),
      options: [
        ModernChoiceOption(
          label: tr('跟随系统'),
          subtitle: tr('字号随系统字体缩放实时变化'),
          value: AppFontSize.system,
        ),
        ModernChoiceOption(
          label: tr('小'),
          subtitle: tr('紧凑排版，同屏更多文字'),
          value: AppFontSize.small,
        ),
        ModernChoiceOption(
          label: tr('标准'),
          subtitle: tr('应用设定的默认字号'),
          value: AppFontSize.standard,
        ),
        ModernChoiceOption(
          label: tr('大'),
          subtitle: tr('放大 10%，更易阅读'),
          value: AppFontSize.large,
        ),
        ModernChoiceOption(
          label: tr('更大'),
          subtitle: tr('放大 25%，清晰醒目'),
          value: AppFontSize.larger,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setFontSize(choice);
    }
  }

  Future<void> pickUiScale(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s, {
    bool landscape = false,
  }) async {
    // 统一开关关闭时传 landscape: true 编辑横屏独立档，否则编辑统一档
    final cur = landscape
        ? (s?.uiScaleIndexLandscape ?? 1)
        : (s?.uiScaleIndex ?? 1);
    final choice = await showModernChoiceSheet<int>(
      context: context,
      title: landscape ? tr('横屏样式大小') : tr('样式大小'),
      options: [
        ModernChoiceOption(
          label: tr('跟随系统'),
          subtitle: tr('随系统字体缩放实时变化'),
          value: -1,
        ),
        ModernChoiceOption(
          label: tr('小'),
          subtitle: tr('与标准档一致，为后续细分预留'),
          value: 0,
        ),
        ModernChoiceOption(
          label: tr('标准'),
          subtitle: tr('应用设定的默认大小'),
          value: 1,
        ),
        ModernChoiceOption(
          label: tr('大'),
          subtitle: tr('整体放大 15%，更易点按'),
          value: 2,
        ),
        ModernChoiceOption(
          label: tr('特大'),
          subtitle: tr('整体放大 30%，清晰醒目'),
          value: 3,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      final n = ref.read(settingsProvider.notifier);
      if (landscape) {
        await n.setUiScaleIndexLandscape(choice);
      } else {
        await n.setUiScaleIndex(choice);
      }
    }
  }

  Future<void> pickPlayerStyle(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.playerStyle ?? PlayerStyle.traditional;
    final choice = await showModernChoiceSheet<PlayerStyle>(
      context: context,
      title: tr('正在播放页样式'),
      options: [
        ModernChoiceOption(
          label: tr('传统模式'),
          value: PlayerStyle.traditional,
          subtitle: tr('经典平铺高斯模糊样式'),
        ),
        ModernChoiceOption(
          label: tr('高级模式'),
          value: PlayerStyle.advanced,
          subtitle: tr('含唱片光芒、沉浸流光背景与动感频谱'),
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setPlayerStyle(choice);
    }
  }

  Future<void> pickFrostedGlassLevel(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.frostedGlassLevel ?? FrostedGlassLevel.medium;
    final choice = await showModernChoiceSheet<FrostedGlassLevel>(
      context: context,
      title: tr('毛玻璃效果'),
      options: [
        ModernChoiceOption(
          label: tr('轻度'),
          subtitle: tr('轻微磨砂，最通透'),
          value: FrostedGlassLevel.light,
          icon: Icons.blur_off_outlined,
        ),
        ModernChoiceOption(
          label: tr('中等'),
          subtitle: tr('收敛模糊，兼顾辨识度'),
          value: FrostedGlassLevel.medium,
          icon: Icons.blur_circular_outlined,
        ),
        ModernChoiceOption(
          label: tr('最强'),
          subtitle: tr('磨砂感最深，背景最模糊'),
          value: FrostedGlassLevel.strongest,
          icon: Icons.blur_on_outlined,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setFrostedGlassLevel(choice);
    }
  }

  Future<void> pickLiquidGlassQuality(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.liquidGlassQuality ?? LiquidGlassQuality.medium;
    final choice = await showModernChoiceSheet<LiquidGlassQuality>(
      context: context,
      title: tr('液态玻璃效果'),
      options: [
        ModernChoiceOption(
          label: tr('低 · 透亮'),
          subtitle: tr('轻透微磨，折射最明显'),
          value: LiquidGlassQuality.low,
          icon: Icons.battery_saver_outlined,
        ),
        ModernChoiceOption(
          label: tr('中 · 均衡'),
          subtitle: tr('轻模糊，默认观感'),
          value: LiquidGlassQuality.medium,
          icon: Icons.tune_outlined,
        ),
        ModernChoiceOption(
          label: tr('高 · 磨砂'),
          subtitle: tr('磨砂最重档，糊度上限'),
          value: LiquidGlassQuality.high,
          icon: Icons.blur_on,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setLiquidGlassQuality(choice);
    }
  }

  Future<void> pickThemeMode(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.themeMode ?? ThemeModePreference.system;
    final choice = await showModernChoiceSheet<ThemeModePreference>(
      context: context,
      title: tr('外观模式'),
      options: [
        ModernChoiceOption(
          label: tr('跟随系统'),
          value: ThemeModePreference.system,
          icon: Icons.brightness_auto,
        ),
        ModernChoiceOption(
          label: tr('浅色模式'),
          value: ThemeModePreference.light,
          icon: Icons.light_mode,
        ),
        ModernChoiceOption(
          label: tr('深色模式'),
          value: ThemeModePreference.dark,
          icon: Icons.dark_mode,
        ),
      ],
      currentValue: cur,
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setThemeMode(choice);
    }
  }

  Future<void> pickAccentColor(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    final cur = s?.accentColor ?? 0xFFEC4141;
    final choice = await showSheetDialog<int>(
      context,
      (ctx) => AccentColorSheet(current: cur),
    );
    if (choice != null) {
      await ref.read(settingsProvider.notifier).setAccentColor(choice);
    }
  }

  Future<void> pickMvQuality(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    const options = ['480p', '720p', '1080p', 'uhd'];
    final cur = s?.onlineDefaultMvQuality ?? '720p';
    final pick = await showModernChoiceSheet<String>(
      context: context,
      title: tr('MV 默认画质'),
      options: [
        for (final q in options)
          ModernChoiceOption(
            label: mvQualityKeyLabel(q),
            subtitle: mvQualityDescLabel(q),
            value: q,
          ),
      ],
      currentValue: cur,
    );
    if (pick != null) {
      await ref.read(settingsProvider.notifier).setOnlineDefaultMvQuality(pick);
    }
  }

  Future<void> pickDownloadMvQuality(
    BuildContext context,
    WidgetRef ref,
    AppSettings? s,
  ) async {
    const options = ['480p', '720p', '1080p', 'uhd'];
    final cur = s?.downloadMvQuality ?? '720p';
    final pick = await showModernChoiceSheet<String>(
      context: context,
      title: tr('MV 下载画质'),
      options: [
        for (final q in options)
          ModernChoiceOption(
            label: mvQualityKeyLabel(q),
            subtitle: mvQualityDescLabel(q),
            value: q,
          ),
      ],
      currentValue: cur,
    );
    if (pick != null) {
      await ref.read(settingsProvider.notifier).setDownloadMvQuality(pick);
    }
  }
}

/// 导航栏位置示意图标：手机轮廓 + 导航形态（顶条 / 底条 / 左侧悬浮钮）。
class _NavBarPosIcon extends StatelessWidget {
  const _NavBarPosIcon(this.position, {required this.selected});

  final NavBarPosition position;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return SizedBox(
      width: 22,
      height: 22,
      child: CustomPaint(painter: _NavBarPosPainter(position, color)),
    );
  }
}

class _NavBarPosPainter extends CustomPainter {
  const _NavBarPosPainter(this.position, this.color);

  final NavBarPosition position;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color.withValues(alpha: 0.55);
    final fill = Paint()..color = color;

    // 手机轮廓（居中，圆角矩形）。
    final phone = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width * 0.18, 1, size.width * 0.64, size.height - 2),
      const Radius.circular(3.2),
    );
    canvas.drawRRect(phone, stroke);

    // 导航形态：顶部条 / 底部条 / 左侧悬浮圆钮（悬空留边）。
    switch (position) {
      case NavBarPosition.top:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(size.width * 0.31, 3.6, size.width * 0.38, 2.4),
            const Radius.circular(1.2),
          ),
          fill,
        );
      case NavBarPosition.bottom:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              size.width * 0.31,
              size.height - 6,
              size.width * 0.38,
              2.4,
            ),
            const Radius.circular(1.2),
          ),
          fill,
        );
      case NavBarPosition.side:
        canvas.drawCircle(
          Offset(size.width * 0.335, size.height * 0.5),
          1.9,
          fill,
        );
    }
  }

  @override
  bool shouldRepaint(_NavBarPosPainter oldDelegate) =>
      oldDelegate.position != position || oldDelegate.color != color;
}
