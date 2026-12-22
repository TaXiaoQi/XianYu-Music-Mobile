import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/settings.dart';
import '../theme/theme_icon.dart';
import '../widgets/glass_settings.dart';
import '../widgets/blur_budget.dart';
import '../widgets/press_scale.dart';
import '../widgets/xianyu_glass.dart';
import 'routes.dart';

class _ThreeBarsIcon extends StatelessWidget {
  const _ThreeBarsIcon({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 18,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 3.5),
          Container(
            width: 3,
            height: 18,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 3.5),
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

class SideNavRail extends ConsumerStatefulWidget {
  const SideNavRail({
    super.key,
    required this.index,
    required this.hidden,
    required this.expanded,
    required this.onToggleExpand,
    required this.onSelect,
  });

  final int index;
  final bool hidden;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final ValueChanged<int> onSelect;

  @override
  ConsumerState<SideNavRail> createState() => _SideNavRailState();
}

class _SideNavRailState extends ConsumerState<SideNavRail>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animCtrl;
  late final Animation<double> _curvedAnim;

  double? _top;
  double? _left;

  double _dragDistance = 0;

  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: widget.expanded ? 1.0 : 0.0,
    );
    _curvedAnim = CurvedAnimation(
      parent: _animCtrl,
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  void didUpdateWidget(SideNavRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      if (widget.expanded) {
        _animCtrl.forward();
      } else {
        _animCtrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  void _onPanStart(DragStartDetails details) {
    _dragDistance = 0;
    _isDragging = true;
    setGlobalDragging(true);
  }

  void _onPanUpdate(
    DragUpdateDetails details,
    Size screenSize,
    EdgeInsets padding,
  ) {
    _dragDistance += details.delta.distance;
    final floatingSearchBar =
        ref.read(settingsProvider).valueOrNull?.floatingSearchBar ?? false;
    // 悬浮顶栏实际底缘：行高 44，Positioned top = padding.top + 8
    final topBarBottom = floatingSearchBar
        ? (padding.top + 52.0)
        : (padding.top + 122.0);
    final currentTop = _top ?? (topBarBottom + 8.0);
    final currentLeft = _left ?? 12.0;

    final panelW = widget.expanded ? 68.0 : 52.0;

    // 允许贴上悬浮顶栏下缘（仅留 2px 缝），不再抬高限制
    final minTop = topBarBottom + 2.0;
    final maxTop = screenSize.height - padding.bottom - 52.0 - 12.0;
    final minLeft = 8.0;
    final maxLeft = screenSize.width - panelW - 8.0;

    final nextTop = currentTop + details.delta.dy;
    final nextLeft = currentLeft + details.delta.dx;

    setState(() {
      _top = nextTop.clamp(minTop, maxTop > minTop ? maxTop : minTop);
      _left = nextLeft.clamp(minLeft, maxLeft > minLeft ? maxLeft : minLeft);
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_isDragging) {
      setState(() {
        _isDragging = false;
      });
    }
    setGlobalDragging(false);
    if (_dragDistance < 6) {
      widget.onToggleExpand();
    }
  }

  void _onPanCancel() {
    if (_isDragging) {
      setState(() {
        _isDragging = false;
      });
    }
    setGlobalDragging(false);
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);

    final floatingSearchBar = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar ?? false),
    );
    final topBarBottom = floatingSearchBar
        ? (padding.top + 52.0)
        : (padding.top + 122.0);
    final safeMinTop = topBarBottom + 2.0;
    final currentTop = (_top ?? (topBarBottom + 8.0)).clamp(
      safeMinTop,
      double.infinity,
    );
    final left = _left ?? 12.0;

    final scheme = Theme.of(context).colorScheme;

    final preferredDir =
        ref.watch(
          settingsProvider.select((s) => s.valueOrNull?.sideBarExpandDirection),
        ) ??
        SideBarExpandDirection.down;
    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    final liquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.liquidGlass),
            ) ??
            true) &&
        !lowPerf;
    // 与悬浮顶栏胶囊同预算口径（header），液态/降级两分支观感完全同款
    final budget = watchBlurBudget(ref, BlurSurfaceType.header);

    const double approxExpandedH = 330.0;

    final bool canFitDown =
        (currentTop + approxExpandedH) <=
        (screenSize.height - padding.bottom - 8.0);
    final bool canFitUp =
        (currentTop + 52.0 - approxExpandedH) >= (topBarBottom + 12.0);

    SideBarExpandDirection effectiveDir = preferredDir;
    if (preferredDir == SideBarExpandDirection.down) {
      if (!canFitDown && (canFitUp || (currentTop > (screenSize.height / 2)))) {
        effectiveDir = SideBarExpandDirection.up;
      }
    } else {
      if (!canFitUp &&
          (canFitDown || (currentTop <= (screenSize.height / 2)))) {
        effectiveDir = SideBarExpandDirection.down;
      }
    }

    final isUp = effectiveDir == SideBarExpandDirection.up;

    return AnimatedBuilder(
      animation: _curvedAnim,
      builder: (context, child) {
        final progress = _curvedAnim.value;
        final panelWidth = lerpDouble(52.0, 68.0, progress)!;

        final logoButton = GestureDetector(
          // 快速点按走 onTap：pan 识别器在无位移点按时不认领，
          // 竞技场会被下层内容的 tap 手势抢走（onPanEnd 到不了）
          onTap: widget.onToggleExpand,
          onPanStart: _onPanStart,
          onPanUpdate: (d) => _onPanUpdate(d, screenSize, padding),
          onPanEnd: _onPanEnd,
          onPanCancel: _onPanCancel,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: panelWidth,
            height: 52,
            child: Center(
              child: Transform.rotate(
                angle: progress * (3.141592653589793 / 2),
                child: _ThreeBarsIcon(
                  color: Color.lerp(
                    scheme.onSurface.withValues(alpha: 0.85),
                    scheme.primary,
                    progress,
                  )!,
                ),
              ),
            ),
          ),
        );

        final items = navItemsFor(
          ref.watch(
            settingsProvider.select(
              (s) => s.valueOrNull?.navShowPlugins ?? false,
            ),
          ),
          ref.watch(
            settingsProvider.select(
              (s) => s.valueOrNull?.navOrderPortrait ?? kDefaultNavOrder,
            ),
          ),
        );
        final navItems = [
          for (var i = 0; i < items.length; i++)
            _SideNavTab(
              item: items[i],
              selected: items[i].branchIndex == widget.index,
              onTap: () => widget.onSelect(items[i].branchIndex),
            ),
        ];

        final navContent = Opacity(
          opacity: progress.clamp(0.0, 1.0),
          child: IgnorePointer(
            ignoring: progress < 0.2,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isUp)
                  Divider(
                    height: 1,
                    indent: 10,
                    endIndent: 10,
                    thickness: 0.5,
                    color: scheme.onSurface.withValues(alpha: 0.1 * progress),
                  ),
                const SizedBox(height: 4),
                ...navItems,
                if (isUp) ...[
                  const SizedBox(height: 4),
                  Divider(
                    height: 1,
                    indent: 10,
                    endIndent: 10,
                    thickness: 0.5,
                    color: scheme.onSurface.withValues(alpha: 0.1 * progress),
                  ),
                ],
              ],
            ),
          ),
        );

        final panelBody = SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: isUp
                ? [
                    if (progress > 0.01)
                      Align(
                        heightFactor: progress,
                        alignment: Alignment.bottomCenter,
                        child: navContent,
                      ),
                    logoButton,
                  ]
                : [
                    logoButton,
                    if (progress > 0.01)
                      Align(
                        heightFactor: progress,
                        alignment: Alignment.topCenter,
                        child: navContent,
                      ),
                  ],
          ),
        );

        Widget panelWidget;
        if (liquid) {
          final quality = liquidGlassQualitySetting(ref);
          final glass = XianyuGlass(
            radius: 24,
            // 来源胶囊同款修法：Impeller 缓存背板快照，逐帧重抓才能折射跟手
            alwaysLive: true,
            freshBackdrop: true,
            refract: xianyuRefractOf(quality),
            chroma: xianyuChromaOf(quality),
            blurSigma: surfaceBlurSigma(
              base: xianyuBackdropBlurOf(quality),
              budget: budget,
              type: BlurSurfaceType.header,
              crispAtRest: true,
            ),
            // 顶栏胶囊同款：纯 xianyuSurfaceTint，不叠主题槽
            backgroundColor: xianyuSurfaceTint(context, ref, quality),
            specular: xianyuSpecularOf(quality),
            edgeAmount: xianyuEdgeOf(quality),
            saturation: xianyuSaturationOf(quality),
            child: SizedBox(width: panelWidth, child: panelBody),
          );
          // 顶栏胶囊/底栏/mini 条同款外层 rim 壳（描边+高光），缺了观感发白发散
          panelWidget = liquidGlassShell(context, child: glass, radius: 24);
        } else {
          // 与悬浮顶栏胶囊同一条降级链（pseudoLiquidSurface）：毛玻璃关→
          // 实底（浅色白 0xF0FFFFFF/深色 0xE62A2A2E，与底栏同色）、壁纸/
          // 毛玻璃档位全跟随，不再独立取材
          panelWidget = pseudoLiquidSurface(
            context: context,
            ref: ref,
            radius: 24,
            child: SizedBox(width: panelWidth, child: panelBody),
            surfaceType: BlurSurfaceType.header,
            budget: budget,
            frostedScale: frostedBlurScale(ref),
          );
        }

        return Positioned(
          left: left,
          top: isUp ? null : currentTop,
          bottom: isUp ? (screenSize.height - currentTop - 52.0) : null,
          child: IgnorePointer(
            ignoring: widget.hidden,
            child: AnimatedOpacity(
              opacity: widget.hidden ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 180),
              child: panelWidget,
            ),
          ),
        );
      },
    );
  }
}

class _SideNavTab extends ConsumerWidget {
  const _SideNavTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final BottomNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;
    final color = selected
        ? primary
        : scheme.onSurfaceVariant.withValues(alpha: 0.6);

    return PressableScale(
      pressScale: 0.92,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected
                  ? primary.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                themeSlotIcon(
                  ref,
                  item.themeSlot,
                  fallback: item.icon,
                  size: 22,
                  color: color,
                ),
                const SizedBox(height: 4),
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
        ),
      ),
    );
  }
}
