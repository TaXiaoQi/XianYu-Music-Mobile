part of 'mini_player_bar.dart';

extension _MiniPlayerBarStatePart2 on _MiniPlayerBarState {
  Widget _liquidSurface(BuildContext context, Widget content) {
    final quality = liquidGlassQualitySetting(ref);
    return SizedBox(
      key: _glassMeasureKey,
      height: _barH,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: globalIsDragging,
            builder: (context, dragging, _) => dragging
                ? const Positioned(
                    left: 2,
                    top: 2,
                    width: 1,
                    height: 1,
                    child: ColoredBox(color: Color(0x02000000)),
                  )
                : const SizedBox.shrink(),
          ),
          // 不画悬浮投影：黑影子直接垫在 shader backdrop 采样区背后，新
          // 安卓真机（Impeller）把影子读进采样整条均匀发灰（比无投影的
          // 液态顶栏/底栏都黑一点；拖到屏幕顶部依旧黑=影子随条走，位置
          // 无关）；描边由 liquidGlassShell 的 rim 承担，与顶栏/底栏同源
          liquidGlassShell(
            context,
            radius: 999,
            child: LiveLiquidSurface(
              radius: _barH / 2,
              refract: xianyuRefractOf(quality),
              chroma: xianyuChromaOf(quality),
              blurSigma: xianyuBackdropBlurOf(quality),
              // chrome 帧快照背板：本面嵌套 backdrop 实时采样本机静息读黑
              // （见 _updateSnapBackdrop 注），走 shader uSnapOn 免疫路径；
              // null（帧未就绪）时 shader 回退实时采样
              snapshotImage: _snapTex,
              snapshotOriginPx: Offset(
                _snapRect.left * _snapDpr,
                _snapRect.top * _snapDpr,
              ),
              snapshotExtentPx: Size(
                _snapRect.width * _snapDpr,
                _snapRect.height * _snapDpr,
              ),
              backgroundColor: themeTint(
                ref,
                'mini.bar',
                xianyuSurfaceTint(context, ref, quality),
              ),
              specular: xianyuSpecularOf(quality),
              edgeAmount: xianyuEdgeOf(quality),
              saturation: xianyuSaturationOf(quality),
              degraded: widget.degraded,
              child: content,
            ),
          ),
        ],
      ),
    );
  }

  Widget _frostedSurface(
    BuildContext context,
    Widget content, {
    bool lowPerf = false,
    BlurBudget? budget,
    bool forceSolid = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wallpaper = wallpaperGlassActive(ref);
    // 壁纸模式同步顶栏材质：不实底，恒走组件色块
    final solid =
        !wallpaper &&
        (forceSolid || glassShouldUseSolid(ref, lowPerf: lowPerf));
    final bg = solid
        ? (isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF))
        : (wallpaper
              ? wallpaperGlassFill(context, ref)
              : (isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.52)));
    final border = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.40);
    // 壁纸模式同步顶栏材质：顶栏无主题槽位，组件色块不被主题覆盖
    final fill = wallpaper
        ? bg
        : themeTint(
            ref,
            'mini.bar',
            (budget == null || solid || wallpaper)
                ? bg
                : surfaceFillWithBudget(bg, budget),
          );
    final navFloating =
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.floatingNavBar),
            ) ??
            false) ||
        (ref.watch(
              settingsProvider.select((s) => s.valueOrNull?.floatingSearchBar),
            ) ??
            false);
    final sigma = navFloating
        ? frostedBlurSigma(ref)
        : navSurfaceBlurSigma(ref);
    final surface = Container(
      height: _barH,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(999),
        // 壁纸模式同步顶栏材质：顶栏无描边
        border: wallpaper ? null : Border.all(color: border),
        // 投影按材质区分（同主 mini）：毛玻璃/降级材质不画，防灰黑横带；
        // 实底（玻璃全关）无 backdrop 采样，保留投影
        boxShadow: solid ? navFloatShadows(context, ref) : const [],
      ),
      child: content,
    );
    if (solid) return surface;
    // 静态帧方案：显隐/转场动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
    // （同 glass_appbar 顶栏）
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          // 与顶栏/底栏共享一次 backdrop 回读（同 sigma、区域不重叠）
          backdropGroupKey: navGlassKey,
          child: surface,
        ),
      ),
    );
  }
}
