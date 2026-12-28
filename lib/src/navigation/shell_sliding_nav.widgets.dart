import 'package:flutter/material.dart';
export 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show PaintOnlyHoleClip, DropletHoleClipper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/theme_icon.dart';
import '../ui/press_scale.dart';
import 'routes.dart';

class NavTab extends ConsumerWidget {
  const NavTab({
    super.key,
    required this.item,
    required this.selection,
    required this.onTap,
    this.iconScale = 1.0,
    this.suppressSplash = false,
    this.anchorKey,
    this.solidGray = false,
  });

  final BottomNavItem item;

  /// 选中强度 0..1（Xianyu resolveBottomBarItemCoverage 同构）：
  /// 1 = 主题色、0 = 未选中灰。液态模式传实时 coverage =
  /// 1 - |页签位 - 水滴位|——选中色跟随水滴移动（拖动/飞行中水滴压到
  /// 谁谁亮）；非液态传 0/1 静态值行为同旧 selected 布尔
  final double selection;

  /// 液态模式全实心灰：透镜 accent 重着色的 alpha 取自图标像素自身
  /// （uIconAccent * ic.a），半透明灰会把 accent 冲淡成粉色——见 build
  final bool solidGray;

  final VoidCallback onTap;
  final double iconScale;

  final bool suppressSplash;

  /// 内容组锚点：供水滴几何实测（见 _anchorKeys）
  final GlobalKey? anchorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;
    // solidGray（液态模式）：全实心灰——透镜 accent 重着色强度取自纹理
    // 像素 alpha（uIconAccent * ic.a），半透明灰（0.6）会把 accent 冲淡
    // 成粉色（40% 白玻璃面透底，用户截图）；实心后 ic.a≈笔画覆盖率，
    // accent 显色纯正。基础行观感=实心灰（Xianyu secondaryText 同档）
    final base = solidGray
        ? scheme.onSurfaceVariant
        : scheme.onSurfaceVariant.withValues(alpha: 0.6);
    final color = Color.lerp(base, primary, selection.clamp(0.0, 1.0)) ?? base;
    final tab = Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 4),
      // 锚点包整组（图标+文字竖排）：水滴视觉居中于组中心而非图标
      // 中心——锚图标会把文字压在圆的下缘，观感整体偏上
      child: KeyedSubtree(
        key: anchorKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: iconScale,
              child: themeSlotIcon(
                ref,
                item.themeSlot,
                fallback: item.icon,
                size: 22,
                color: color,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              navTitle(context, item),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
    if (suppressSplash) {
      return PressableScale(
        pressScale: 0.92,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: tab,
        ),
      );
    }
    return PressableScale(
      pressScale: 0.92,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: tab,
      ),
    );
  }
}

