part of 'floating_search_bar.dart';

class FloatingSearchBar extends ConsumerWidget {
  const FloatingSearchBar({
    super.key,
    required this.onTap,
    this.onRecognize,
    this.chromeFrame = false,
  });

  final VoidCallback onTap;

  final VoidCallback? onRecognize;

  // 仅 shell 常驻悬浮顶栏内的搜索条开启 chrome 缓存帧
  final bool chromeFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final hasPlugin = ref.watch(
      pluginManagerProvider.select((s) => s.sources.any((p) => p.enabled)),
    );

    final content = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 44,
          padding: const EdgeInsets.fromLTRB(18, 0, 6, 0),
          child: Row(
            children: [
              Icon(Icons.search, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('搜索歌曲、歌手、专辑'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ),
              ),
              // 识曲入口：有启用插件或已绑定网盘任一即显示——
              // 识别结果可经插件在线匹配，也可在网盘曲库内命中
              if (onRecognize != null)
                ListenableBuilder(
                  listenable: ref.read(cloudCredentialsStoreProvider),
                  builder: (context, _) {
                    if (!(hasPlugin ||
                        ref.read(cloudCredentialsStoreProvider).hasAnyBound)) {
                      return const SizedBox.shrink();
                    }
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(width: 8),
                        PressableScale(
                          pressScale: 0.88,
                          child: GestureDetector(
                            onTap: onRecognize,
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFFEC4141,
                                ).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Icon(
                                Icons.mic_none,
                                size: 17,
                                color: Color(0xFFEC4141),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );

    return PressableScale(
      pressScale: 0.92,
      child: FloatingGlassSurface(chromeFrame: chromeFrame, child: content),
    );
  }
}

class FloatingGlassSurface extends ConsumerWidget {
  const FloatingGlassSurface({
    super.key,
    required this.child,
    this.radius = 22,
    this.chromeFrame = false,
  });

  final Widget child;

  final double radius;

  // chrome 缓存帧：仅 shell 常驻 chrome 条开启（见 XianyuGlass.useChromeFrame）
  final bool chromeFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    final budget = watchBlurBudget(ref, BlurSurfaceType.header);
    final liquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.liquidGlass),
            ) ??
            false) &&
        !lowPerf;

    if (liquid) {
      final quality = liquidGlassQualitySetting(ref);
      // 液态分支半径视觉补偿：squircle（n=2.2）视觉角半径 0.86r，26≈
      // 毛玻璃分支 RRect 22 的角部观感，两材质切换形状不变
      final liquidRadius = radius / 0.86;
      final glass = XianyuGlass(
        radius: liquidRadius,
        useChromeFrame: chromeFrame,
        refract: xianyuRefractOf(quality),
        chroma: xianyuChromaOf(quality),
        blurSigma: surfaceBlurSigma(
          base: xianyuBackdropBlurOf(quality),
          budget: budget,
          type: BlurSurfaceType.header,
          crispAtRest: true,
        ),
        backgroundColor: xianyuSurfaceTint(context, ref, quality),
        specular: xianyuSpecularOf(quality),
        edgeAmount: xianyuEdgeOf(quality),
        saturation: xianyuSaturationOf(quality),
        child: child,
      );
      return liquidGlassShell(context, child: glass, radius: liquidRadius);
    }
    return pseudoLiquidSurface(
      context: context,
      ref: ref,
      radius: radius,
      child: child,
      surfaceType: BlurSurfaceType.header,
      budget: budget,
      frostedScale: frostedBlurScale(ref),
    );
  }
}

class XianyuPill extends ConsumerWidget {
  const XianyuPill({
    super.key,
    required this.child,
    this.onTap,
    this.radius = 20,
    this.alwaysLive = false,
    this.freshBackdrop = false,
    this.chromeFrame = false,
  });

  final Widget child;

  final VoidCallback? onTap;

  final double radius;

  final bool alwaysLive;

  final bool freshBackdrop;

  // chrome 缓存帧：仅 shell 常驻 chrome 条开启（见 XianyuGlass.useChromeFrame）
  final bool chromeFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lowPerf = ref.watch(
      settingsProvider.select(
        (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
      ),
    );
    final budget = watchBlurBudget(ref, BlurSurfaceType.header);
    final liquid =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.liquidGlass),
            ) ??
            false) &&
        !lowPerf;

    final content = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: child,
      ),
    );

    if (liquid) {
      final quality = liquidGlassQualitySetting(ref);
      final glass = XianyuGlass(
        radius: radius,
        alwaysLive: alwaysLive,
        freshBackdrop: freshBackdrop,
        useChromeFrame: chromeFrame,
        refract: xianyuRefractOf(quality),
        chroma: xianyuChromaOf(quality),
        blurSigma: surfaceBlurSigma(
          base: xianyuBackdropBlurOf(quality),
          budget: budget,
          type: BlurSurfaceType.header,
          crispAtRest: true,
        ),
        backgroundColor: xianyuSurfaceTint(context, ref, quality),
        specular: xianyuSpecularOf(quality),
        edgeAmount: xianyuEdgeOf(quality),
        saturation: xianyuSaturationOf(quality),
        child: content,
      );
      // 可点胶囊整体按压缩放；无 onTap 的标题/装饰胶囊不参与
      return PressableScale(
        pressScale: 0.92,
        child: liquidGlassShell(context, child: glass, radius: radius),
      );
    }
    return PressableScale(
      pressScale: 0.92,
      child: pseudoLiquidSurface(
        context: context,
        ref: ref,
        radius: radius,
        child: content,
        surfaceType: BlurSurfaceType.header,
        budget: budget,
        frostedScale: frostedBlurScale(ref),
      ),
    );
  }
}

class FloatingSourcePill extends ConsumerWidget {
  const FloatingSourcePill({
    super.key,
    required this.name,
    required this.selected,
    required this.onTap,
    this.height = 40,
  });

  final String name;

  final bool selected;

  final VoidCallback onTap;

  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final radius = height / 2;
    return XianyuPill(
      onTap: onTap,
      radius: radius,
      alwaysLive: true,
      freshBackdrop: true,
      child: Container(
        height: height,
        constraints: BoxConstraints(minWidth: height + 12),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        // sr.pill 的底色画在这层内层 Container 上，不必改公共玻璃原语 XianyuPill。
        // 未启用主题时 themeTintOrNull 返回 null，即不上色——观感与接线前一致。
        // 必须带圆角：这一层自身没有圆角，方形底色会从胶囊圆角边缘漏出来。
        decoration: BoxDecoration(
          color: themeTintOrNull(ref, 'sr.pill'),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class XianyuIconButton extends StatelessWidget {
  const XianyuIconButton({
    super.key,
    this.icon,
    this.iconChild,
    this.onTap,
    this.color,
    this.tooltip,
  });

  final IconData? icon;
  final Widget? iconChild;
  final VoidCallback? onTap;
  final Color? color;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final iconWidget = SizedBox(
      width: 40,
      height: 40,
      child: IconTheme(
        data: const IconThemeData(size: 20).copyWith(
          color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        child:
            iconChild ??
            Icon(
              icon,
              size: 20,
              color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      ),
    );
    return XianyuPill(
      onTap: onTap,
      child: tooltip == null
          ? iconWidget
          : Tooltip(message: tooltip!, child: iconWidget),
    );
  }
}
