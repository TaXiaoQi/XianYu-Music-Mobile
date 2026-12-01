import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../cloud/cloud_credentials_store.dart';
import '../i18n/i18n.dart';
import '../plugin/plugin_provider.dart';
import '../theme/theme_tint.dart';
import 'bilipai_glass.dart';
import 'blur_budget.dart';
import 'glass_settings.dart';
import 'liquid_glass_tab_indicator.dart';
import 'page_search_bar.dart';
import 'press_scale.dart';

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
    final hasPlugin = ref.watch(pluginManagerProvider
        .select((s) => s.sources.any((p) => p.enabled)));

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
                  listenable: CloudCredentialsStore.instance,
                  builder: (context, _) {
                    if (!(hasPlugin ||
                        CloudCredentialsStore.instance.hasAnyBound)) {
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
                                  horizontal: 7, vertical: 5),
                              decoration: BoxDecoration(
                                color:
                                    const Color(0xFFEC4141).withValues(alpha: 0.12),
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

  // chrome 缓存帧：仅 shell 常驻 chrome 条开启（见 BiliPaiGlass.useChromeFrame）
  final bool chromeFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lowPerf = ref.watch(
      settingsProvider.select(
          (s) => performancePriority(s.valueOrNull ?? const AppSettings())),
    );
    final budget = watchBlurBudget(ref, BlurSurfaceType.header);
    final liquid =
        (ref.watch(settingsProvider.select((s) => s.valueOrNull?.liquidGlass)) ??
            false) &&
            !lowPerf;

    if (liquid) {
      final quality = liquidGlassQualitySetting(ref);
      // 液态分支半径视觉补偿：squircle（n=2.2）视觉角半径 0.86r，26≈
      // 毛玻璃分支 RRect 22 的角部观感，两材质切换形状不变
      final liquidRadius = radius / 0.86;
      final glass = BiliPaiGlass(
        radius: liquidRadius,
        useChromeFrame: chromeFrame,
        refract: bilipaiRefractOf(quality),
        chroma: bilipaiChromaOf(quality),
        blurSigma: surfaceBlurSigma(
          base: bilipaiBackdropBlurOf(quality),
          budget: budget,
          type: BlurSurfaceType.header,
          crispAtRest: true,
        ),
        backgroundColor: bilipaiSurfaceTint(context, ref, quality),
        specular: bilipaiSpecularOf(quality),
        edgeAmount: bilipaiEdgeOf(quality),
        saturation: bilipaiSaturationOf(quality),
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

class BiliPaiPill extends ConsumerWidget {
  const BiliPaiPill({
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

  // chrome 缓存帧：仅 shell 常驻 chrome 条开启（见 BiliPaiGlass.useChromeFrame）
  final bool chromeFrame;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lowPerf = ref.watch(
      settingsProvider.select(
          (s) => performancePriority(s.valueOrNull ?? const AppSettings())),
    );
    final budget = watchBlurBudget(ref, BlurSurfaceType.header);
    final liquid =
        (ref.watch(settingsProvider.select((s) => s.valueOrNull?.liquidGlass)) ??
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
      final glass = BiliPaiGlass(
        radius: radius,
        alwaysLive: alwaysLive,
        freshBackdrop: freshBackdrop,
        useChromeFrame: chromeFrame,
        refract: bilipaiRefractOf(quality),
        chroma: bilipaiChromaOf(quality),
        blurSigma: surfaceBlurSigma(
          base: bilipaiBackdropBlurOf(quality),
          budget: budget,
          type: BlurSurfaceType.header,
          crispAtRest: true,
        ),
        backgroundColor: bilipaiSurfaceTint(context, ref, quality),
        specular: bilipaiSpecularOf(quality),
        edgeAmount: bilipaiEdgeOf(quality),
        saturation: bilipaiSaturationOf(quality),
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
    return BiliPaiPill(
      onTap: onTap,
      radius: radius,
      alwaysLive: true,
      freshBackdrop: true,
      child: Container(
        height: height,
        constraints: BoxConstraints(
          minWidth: height + 12,
        ),
        padding: EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        // sr.pill 的底色画在这层内层 Container 上，不必改公共玻璃原语 BiliPaiPill。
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
            color: selected
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class BiliPaiIconButton extends StatelessWidget {
  const BiliPaiIconButton({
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
        child: iconChild ??
            Icon(
              icon,
              size: 20,
              color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      ),
    );
    return BiliPaiPill(
      onTap: onTap,
      child: tooltip == null
          ? iconWidget
          : Tooltip(message: tooltip!, child: iconWidget),
    );
  }
}

class FloatingTopBar extends StatelessWidget {
  const FloatingTopBar({
    super.key,
    required this.title,
    required this.onSearchTap,
    this.onRecognize,
    this.actions = const [],
    this.chromeFrame = false,
  });

  final Widget title;

  final VoidCallback onSearchTap;

  final VoidCallback? onRecognize;

  final List<Widget> actions;

  // shell 常驻悬浮顶栏传入 true：转场降级窗口复用 chrome 缓存帧
  final bool chromeFrame;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        BiliPaiPill(
          radius: 20,
          chromeFrame: chromeFrame,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: SizedBox(
              height: 40,
              child: Align(alignment: Alignment.centerLeft, child: title),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FloatingSearchBar(
            onTap: onSearchTap,
            onRecognize: onRecognize,
            chromeFrame: chromeFrame,
          ),
        ),
        for (final action in actions) ...[
          const SizedBox(width: 10),
          action,
        ],
      ],
    );
  }
}

class FloatingGlassSearchField extends ConsumerWidget {
  const FloatingGlassSearchField({
    super.key,
    required this.controller,
    this.hint,
    this.readOnly = false,
    this.autofocus = false,
    this.isDense = true,
    this.onChanged,
    this.onTap,
    this.onSubmitted,
    this.showClear = false,
    this.onClear,
  });

  final TextEditingController controller;
  final String? hint;
  final bool readOnly;
  final bool autofocus;

  final bool isDense;

  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final ValueChanged<String>? onSubmitted;
  final bool showClear;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return FloatingGlassSurface(
      radius: 22,
      child: SizedBox(
        height: 44,
        child: TextField(
          controller: controller,
          readOnly: readOnly,
          autofocus: autofocus,
          textInputAction: TextInputAction.search,
          style: TextStyle(
            fontSize: 14.5,
            color: scheme.onSurface,
          ),
          textAlignVertical: TextAlignVertical.center,
          cursorColor: scheme.primary,
          onChanged: onChanged,
          onTap: onTap,
          onSubmitted: onSubmitted,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              fontSize: 14.5,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            isDense: isDense,
            contentPadding: const EdgeInsets.symmetric(horizontal: 15),
            border: InputBorder.none,
            prefixIcon: Icon(Icons.search, size: 19, color: scheme.onSurfaceVariant),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 40, minHeight: 44),
            suffixIcon: showClear
                ? PressableScale(
                    pressScale: 0.88,
                    child: IconButton(
                      icon: const Icon(Icons.clear, size: 19),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                          width: 32, height: 44),
                      onPressed: onClear,
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

class FloatingTabPill extends ConsumerWidget {
  const FloatingTabPill({
    super.key,
    required this.child,
    this.height = 48,
    this.controller,
  });

  final Widget child;

  final double height;

  /// 传入时启用底栏同款水滴选择块(位置弹簧+拖拽形变),
  /// child TabBar 自身的指示块转为透明;为 null 时退静态胶囊指示块
  final TabController? controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 单 tab 无需选中指示:水滴与胶囊都省掉,只留标签文字
    // (如未登录时壁纸/主题中心只剩单个本地 tab)
    final tabBar = child is TabBar ? child as TabBar : null;
    final tabCount = controller?.length ?? tabBar?.controller?.length;
    final singleTab = tabCount != null && tabCount <= 1;
    return FloatingGlassSurface(
      radius: height / 2,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          // sr.chips 的底色画在这层内层 Container 上，不改公共玻璃原语。
          // 未启用主题时 themeTintOrNull 返回 null → 不上色，观感与接线前一致。
          // 这一层被外层 Padding(6) 内缩，故圆角取 height/2-6 才与玻璃圆角贴合。
          child: Container(
            decoration: BoxDecoration(
              color: themeTintOrNull(ref, 'sr.chips'),
              borderRadius:
                  BorderRadius.circular((height / 2 - 6).clamp(0.0, 999.0)),
            ),
            child: singleTab
                ? Theme(
                    data: Theme.of(context).copyWith(
                      tabBarTheme: TabBarThemeData(
                        dividerColor: Colors.transparent,
                        // 单 tab 不画任何指示块,透明即可
                        indicator: const BoxDecoration(),
                        // hover/按压高亮一并关掉,避免第二指示块观感
                        overlayColor:
                            const WidgetStatePropertyAll(Colors.transparent),
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                    child: child,
                  )
                : controller == null
                ? Theme(
                    data: Theme.of(context).copyWith(
                      tabBarTheme: TabBarThemeData(
                        dividerColor: Colors.transparent,
                        // 选中器与悬浮底栏选择器同口径:胶囊指示块(primary@12%),
                        // 去掉 Material 默认下划线
                        indicator: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        indicatorSize: TabBarIndicatorSize.tab,
                        // hover/按压高亮一并关掉:镜像窗口里鼠标悬停会被当成
                        // 第二颗指示块,且底栏选择器本身无水波纹
                        overlayColor:
                            const WidgetStatePropertyAll(Colors.transparent),
                        // 等分后单 tab 宽度有限,收窄标签内边距,
                        // 避免「自定义壁纸」等长标签被裁
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                    child: child,
                  )
                : Stack(
                    children: [
                      // TabBar 在底层;水滴层在最上但 translucent 命中,
                      // 点击仍归 TabBar,横向拖动归水滴(底栏同款拖动换页)
                      Theme(
                        data: Theme.of(context).copyWith(
                          tabBarTheme: TabBarThemeData(
                            dividerColor: Colors.transparent,
                            // 指示块由 _TabDroplet 绘制,TabBar 自身透明
                            indicator: const BoxDecoration(),
                            indicatorSize: TabBarIndicatorSize.tab,
                            // 同上:关掉 hover/按压高亮,避免第二指示块观感
                            overlayColor: const WidgetStatePropertyAll(
                                Colors.transparent),
                            labelPadding:
                                const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                        child: child,
                      ),
                      Positioned.fill(
                        child: LiquidGlassTabIndicator(
                          controller: controller!,
                          barHeight: height,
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

class FloatingSearchTopBar extends StatelessWidget {
  const FloatingSearchTopBar({
    super.key,
    required this.field,
    this.onBack,
    this.action,
    this.tabPill,
    this.bottomPill,
  });

  final Widget field;

  final VoidCallback? onBack;

  final Widget? action;

  final Widget? tabPill;

  final Widget? bottomPill;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (onBack != null) ...[
              BiliPaiIconButton(icon: Icons.arrow_back, onTap: onBack),
              const SizedBox(width: 10),
            ],
            Expanded(child: field),
            if (action != null) ...[
              const SizedBox(width: 10),
              action!,
            ],
          ],
        ),
        if (tabPill != null) ...[
          const SizedBox(height: 10),
          tabPill!,
        ],
        if (bottomPill != null) ...[
          const SizedBox(height: 10),
          bottomPill!,
        ],
      ],
    );
  }
}

Widget floatingChromeBar(
  BuildContext context, {
  Widget? leading,
  required Widget title,
  List<Widget> actions = const [],
  PreferredSizeWidget? bottom,
  TabController? bottomTabController,
  /// true：title 自带胶囊形态（横屏悬浮搜索条），直接 Expanded 撑满，
  /// 不再包 BiliPaiPill（防双层胶囊）；默认 false 走竖屏页签标题胶囊
  bool expandedTitle = false,
  /// 顶距覆盖：横屏延伸进摄像头区时 statusBar 是挖孔高度（60+），
  /// 悬浮 chrome 要贴顶，由调用方传 8 绕开
  double? topInset,
  /// 品牌胶囊：贴左独立悬浮（横屏悬浮态左缘「弦予音乐」，Rail 上方），
  /// 调用方自带胶囊形态与挖孔避让；工具行不从它续排
  Widget? brand,

  /// 工具行（leading/title/actions）左缩进：横屏悬浮态传 rail 宽-12，
  /// 工具行从 rail 中线起排跟手分隔线；默认 0 紧贴左缘（竖屏）
  double leadIndent = 0,
  }) {
  final statusBar = topInset ?? MediaQuery.paddingOf(context).top;
  final bottomH = bottom?.preferredSize.height ?? 0;
  // leadIndent > 0（横屏首页 chrome）：品牌贴左独立悬浮、工具行从缩进处
  // 起排；leadIndent == 0（pane 内 chrome/竖屏）：品牌在流内续排不遮返回
  final brandInFlow = leadIndent <= 0 && brand != null;
  final lead = <Widget>[
    if (brandInFlow) ...[
      brand,
      const SizedBox(width: 10),
    ],
    if (leading != null) ...[
      _chromeGlassAction(context, leading),
      const SizedBox(width: 10),
    ],
  ];
  Widget? bottomRow;
  if (bottom is PageSearchBarBottom) {
    bottomRow = SizedBox(
      height: bottomH,
      child: Align(
        alignment: Alignment.center,
        child: FloatingSearchBar(
          onTap: bottom.onTap,
          onRecognize: bottom.onRecognize,
        ),
      ),
    );
  } else if (bottom != null) {
    bottomRow = FloatingTabPill(
      height: bottomH,
      controller: bottomTabController,
      child: bottom,
    );
  }
  return RepaintBoundary(
    child: Padding(
      padding: EdgeInsets.fromLTRB(12, statusBar + 8, 12, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: kToolbarHeight - 8,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                // 工具行：leadIndent 从 rail 中线起排（拖分隔线联动）；
                // 无缩进时品牌已在 lead 流内
                Padding(
                  padding: EdgeInsets.only(left: leadIndent),
                  child: Row(
                    children: [
                      ...lead,
                      if (expandedTitle)
                        Expanded(child: title)
                      else ...[
                        BiliPaiPill(
                          radius: 20,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: SizedBox(
                              height: 40,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: DefaultTextStyle(
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.3,
                                    color:
                                        Theme.of(context).colorScheme.onSurface,
                                  ),
                                  child: title,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const Spacer(),
                      ],
                      for (final a in actions) ...[
                        const SizedBox(width: 10),
                        _chromeGlassAction(context, a),
                      ],
                    ],
                  ),
                ),
                // 品牌胶囊：贴左独立悬浮（Rail 上方），仅缩进布局时叠加
                if (brand != null && !brandInFlow)
                  Align(alignment: Alignment.centerLeft, child: brand),
              ],
            ),
          ),
          ?bottomRow,
        ],
      ),
    ),
  );
}

Widget _chromeGlassAction(BuildContext context, Widget w) {
  if (w is BackButton) {
    return BiliPaiIconButton(
      icon: Icons.arrow_back,
      onTap: w.onPressed ?? () => Navigator.of(context).maybePop(),
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    );
  }
  if (w is IconButton) {
    final ic = w.icon;
    return BiliPaiIconButton(
      icon: ic is Icon ? ic.icon : null,
      iconChild: ic is Icon ? null : ic,
      color: w.color ?? (ic is Icon ? ic.color : null),
      tooltip: w.tooltip,
      onTap: w.onPressed,
    );
  }
  if (w is SizedBox) return w;
  return BiliPaiPill(
    radius: 20,
    child: IconTheme(
      data: const IconThemeData(size: 20)
          .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      child: w,
    ),
  );
}
