part of 'app.dart';

/// 新安卓（API 35+）三键区液态玻璃垫：液态底栏同款 XianyuGlass shader
/// （同 refract/specular/edge/blur 档位），radius 0 全宽矩形。
/// 转场/换页窗口降级纯色块：垫是三大键适配新增的液态采样面（此前液态
/// 导航优化时不存在），路由转场中页面在它身后滑动，合成器每帧对其
/// shader backdrop 重采样——retained 层不受任何信号静默管（合成期成本），
/// 我的→设置 push 掉帧残留源；色块 fill 与 shader 的 backgroundColor
/// 同源（48px 条带上折射本就弱），窗口两端跳变不可感
class _SystemNavLiquidPad extends ConsumerStatefulWidget {
  const _SystemNavLiquidPad({required this.fill});

  final Color fill;

  @override
  ConsumerState<_SystemNavLiquidPad> createState() =>
      _SystemNavLiquidPadState();
}

class _SystemNavLiquidPadState extends ConsumerState<_SystemNavLiquidPad> {
  bool _degraded = false;

  void _syncDegraded() {
    final degraded = globalIsTransitioning.value || globalIsTabSwitching.value;
    if (degraded == _degraded) return;
    setState(() => _degraded = degraded);
  }

  @override
  void initState() {
    super.initState();
    _degraded = globalIsTransitioning.value || globalIsTabSwitching.value;
    globalIsTransitioning.addListener(_syncDegraded);
    globalIsTabSwitching.addListener(_syncDegraded);
  }

  @override
  void dispose() {
    globalIsTransitioning.removeListener(_syncDegraded);
    globalIsTabSwitching.removeListener(_syncDegraded);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quality = liquidGlassQualitySetting(ref);
    final budget = watchBlurBudget(ref, BlurSurfaceType.bottomBar);
    return RepaintBoundary(
      child: ClipRect(
        child: _degraded
            ? ColoredBox(color: widget.fill)
            : XianyuGlass(
                radius: 0,
                refract: xianyuRefractOf(quality),
                chroma: xianyuChromaOf(quality),
                blurSigma: surfaceBlurSigma(
                  base: xianyuBackdropBlurOf(quality),
                  budget: budget,
                  type: BlurSurfaceType.bottomBar,
                  crispAtRest: true,
                ),
                backgroundColor: widget.fill,
                specular: xianyuSpecularOf(quality),
                edgeAmount: xianyuEdgeOf(quality),
                saturation: xianyuSaturationOf(quality),
                child: const SizedBox.expand(),
              ),
      ),
    );
  }
}

/// 玻璃材质开启时禁用 Android 12 的 stretch overscroll 效果。
///
/// 框架的 StretchingOverscrollIndicator 在 overscroll 时用
/// ImageFilter.shader（stretch_effect.frag）包裹整个列表内容，而 Impeller 上
/// BackdropFilter 的 backdrop 采样在该 shader filter 层之下会失效——表现为
/// 列表滑到最底部（fling 撞边界触发 stretch）时页内玻璃卡片瞬间只剩 tint
/// 变透明，反向滚动触发 ScrollUpdateNotification→scrollEnd(0) 才恢复。
/// 顶栏/底栏/mini 播放条在列表子树之外不受影响。材质关闭（纯色块）时
/// 无 backdrop 采样，保留原生 stretch 不受影响。
/// 投屏鼠标控制：iPhone 镜像注入的点击/拖动是 mouse 类型指针，而 Flutter
/// 滚动组件默认 dragDevices 不含 mouse（按住拖动无法滚动列表），全局放开
/// mouse 拖拽；触控/触控笔/触控板保持默认支持。
const _mirrorMouseDragDevices = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.trackpad,
};

class _NoStretchScrollBehavior extends MaterialScrollBehavior {
  const _NoStretchScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class _InitErrorScreen extends StatelessWidget {
  const _InitErrorScreen({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 16),
              Text(
                tr('核心初始化失败'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text('$error', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(tr('重试')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
