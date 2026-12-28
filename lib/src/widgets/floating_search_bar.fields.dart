part of 'floating_search_bar.dart';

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
        XianyuPill(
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
        for (final action in actions) ...[const SizedBox(width: 10), action],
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
          style: TextStyle(fontSize: 14.5, color: scheme.onSurface),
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
            prefixIcon: Icon(
              Icons.search,
              size: 19,
              color: scheme.onSurfaceVariant,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 40,
              minHeight: 44,
            ),
            suffixIcon: showClear
                ? PressableScale(
                    pressScale: 0.88,
                    child: IconButton(
                      icon: const Icon(Icons.clear, size: 19),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 44,
                      ),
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
    // 液态玻璃总开关关闭或性能优先档时，外层胶囊走毛玻璃兜底，内层也不再
    // 挂水滴层——否则毛玻璃胶囊上会出现不透明灰饼并把真实标签裁掉。
    final liquidOn =
        (ref.watch(settingsProvider.select((s) => s.valueOrNull?.liquidGlass)) ??
            false) &&
        !ref.watch(
          settingsProvider.select(
            (s) => performancePriority(s.valueOrNull ?? const AppSettings()),
          ),
        );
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
              borderRadius: BorderRadius.circular(
                (height / 2 - 6).clamp(0.0, 999.0),
              ),
            ),
            child: singleTab
                ? Theme(
                    data: Theme.of(context).copyWith(
                      tabBarTheme: const TabBarThemeData(
                        dividerColor: Colors.transparent,
                        // 单 tab 不画任何指示块,透明即可
                        indicator: BoxDecoration(),
                        // hover/按压高亮一并关掉,避免第二指示块观感
                        overlayColor: WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        labelPadding: EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                    child: child,
                  )
                : (controller == null || !liquidOn)
                ? Theme(
                    data: Theme.of(context).copyWith(
                      tabBarTheme: TabBarThemeData(
                        dividerColor: Colors.transparent,
                        // 选中器与悬浮底栏选择器同口径:胶囊指示块(primary@12%),
                        // 去掉 Material 默认下划线
                        indicator: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        indicatorSize: TabBarIndicatorSize.tab,
                        // hover/按压高亮一并关掉:镜像窗口里鼠标悬停会被当成
                        // 第二颗指示块,且底栏选择器本身无水波纹
                        overlayColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        // 等分后单 tab 宽度有限,收窄标签内边距,
                        // 避免「自定义壁纸」等长标签被裁
                        labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                    child: child,
                  )
                : _TabDropletStack(
                    controller: controller!,
                    height: height,
                    child: child,
                  ),
          ),
        ),
      ),
    );
  }
}

/// 液态水滴顶栏分段栈：TabBar 包 RepaintBoundary（供 LiquidGlassTabIndicator
/// 捕获标签纹理）+ 胶囊孔裁剪（真实标签在水滴内让位 1:1 捕获纹理，防
/// 按压放大双影）；水滴层在最上 translucent 命中，点击归 TabBar、横向
/// 拖动归水滴（底栏同款拖动换页）
class _TabDropletStack extends StatefulWidget {
  const _TabDropletStack({
    required this.controller,
    required this.height,
    required this.child,
  });

  final TabController controller;

  final double height;

  /// TabBar（页签内容）
  final Widget child;

  @override
  State<_TabDropletStack> createState() => _TabDropletStackState();
}

class _TabDropletStackState extends State<_TabDropletStack> {
  final GlobalKey _contentKey = GlobalKey();
  final GlobalKey _boxKey = GlobalKey();
  late final DropletOverlayChannel _channel = DropletOverlayChannel();

  @override
  void dispose() {
    _channel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      key: _boxKey,
      children: [
        // 悬浮底栏同款孔裁剪：DropletHoleClipper 直接消费水滴全局快照并
        // 对角点 globalToLocal 转回本地（自动含 FittedBox 外观缩放）。孔只
        // 在顶层水滴+纹理都就绪时打开，与顶层水滴同帧出现/消失——基础标签
        // 全灰，水滴经过处由 compositeIcon 动态染红（底栏同机制）。
        ListenableBuilder(
          listenable: Listenable.merge([_channel.snapshot, _channel.barTexture]),
          builder: (ctx, _) {
            final snap = _channel.snapshot.value;
            final holeOn = snap != null && _channel.barTexture.value != null;
            return PaintOnlyHoleClip(
              clipper: DropletHoleClipper(
                contentKey: _contentKey,
                barKey: _boxKey,
                active: holeOn,
                snapshot: _channel.snapshot,
              ),
              child: RepaintBoundary(
                key: _contentKey,
                child: Theme(
                  data: Theme.of(ctx).copyWith(
                    tabBarTheme: TabBarThemeData(
                      dividerColor: Colors.transparent,
                      indicator: const BoxDecoration(),
                      indicatorSize: TabBarIndicatorSize.tab,
                      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 8),
                      labelColor: scheme.onSurfaceVariant,
                      unselectedLabelColor: scheme.onSurfaceVariant,
                    ),
                  ),
                  child: widget.child,
                ),
              ),
            );
          },
        ),
        Positioned.fill(
          child: LiquidGlassTabIndicator(
            controller: widget.controller,
            barHeight: widget.height,
            contentCaptureKey: _contentKey,
            channel: _channel,
            standaloneOverlay: true,
          ),
        ),
      ],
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
              XianyuIconButton(icon: Icons.arrow_back, onTap: onBack),
              const SizedBox(width: 10),
            ],
            Expanded(child: field),
            if (action != null) ...[const SizedBox(width: 10), action!],
          ],
        ),
        if (tabPill != null) ...[const SizedBox(height: 10), tabPill!],
        if (bottomPill != null) ...[const SizedBox(height: 10), bottomPill!],
      ],
    );
  }
}
