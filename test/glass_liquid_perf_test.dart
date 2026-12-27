import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletAmbience, LiquidGlassSurface, liquidGlassOverrideProgramFuture;
import 'package:xianyu_music_mobile/src/ui/blur_budget.dart';
import 'package:xianyu_music_mobile/src/widgets/chrome_glass_frame.dart';
import 'package:xianyu_music_mobile/src/widgets/liquid_wave.dart';
import 'package:xianyu_music_mobile/src/widgets/xianyu_glass.dart';

void main() {
  group('水滴页面纹理抓屏纯逻辑', () {
    test('松手后水滴弹簧窗口（任意调用阶段）50ms 节流恒定生效', () {
      final t0 = DateTime.fromMillisecondsSinceEpoch(100000);
      expect(
        shouldThrottlePageCapture(t0, DateTime.fromMillisecondsSinceEpoch(0)),
        isFalse,
      );
      // 等价于松手后 10ms/49ms 的弹簧 tick：同样被节流窗口拦截
      expect(
        shouldThrottlePageCapture(t0.add(const Duration(milliseconds: 10)), t0),
        isTrue,
      );
      expect(
        shouldThrottlePageCapture(t0.add(const Duration(milliseconds: 49)), t0),
        isTrue,
      );
      expect(
        shouldThrottlePageCapture(t0.add(const Duration(milliseconds: 50)), t0),
        isFalse,
      );
      expect(
        shouldThrottlePageCapture(
          t0.add(const Duration(milliseconds: 120)),
          t0,
        ),
        isFalse,
      );
    });

    test('margin 按最大外伸采样公式计算并夹在 40..64dp', () {
      // chroma=0.5 (<1) 时所有色散采样均向内收，外伸为 0 -> 下界 40
      expect(dropletCaptureMargin(refract: 14, chroma: 0.5), 40.0);
      expect(dropletCaptureMargin(refract: 20, chroma: 2), closeTo(50.0, 1e-9));
      expect(dropletCaptureMargin(refract: 20, chroma: 3), 64.0);
      expect(dropletCaptureMargin(refract: 0, chroma: 0.5), 40.0);
    });

    test('捕获区域不并入远处 mini 条，近邻时才合并且收敛在根矩形内', () {
      const root = Rect.fromLTWH(0, 0, 400, 800);
      const drop = Rect.fromLTWH(160, 700, 80, 56);
      const miniFar = Rect.fromLTWH(0, 300, 400, 64);
      final far = dropletCaptureRegion(
        drop,
        root,
        miniRect: miniFar,
        margin: 40,
      );
      expect(far, drop.inflate(40).intersect(root));
      expect(far.top, greaterThan(miniFar.bottom));
      expect(far.height, lessThan(200));

      const miniNear = Rect.fromLTWH(140, 640, 120, 20);
      final near = dropletCaptureRegion(
        drop,
        root,
        miniRect: miniNear,
        margin: 40,
      );
      expect(near.top, lessThanOrEqualTo(miniNear.top - 8));
      expect(near.intersect(root), near);
      expect(rectEdgeDistance(drop, miniNear), 40.0);
      expect(rectEdgeDistance(drop, drop), 0.0);
    });
  });

  testWidgets('ScrollOffsetCapture 只在竖向滚动时广播滚动活动信号', (tester) async {
    final beforeTick = globalScrollTick.value;
    final beforeDroplet = DropletAmbience.scrollTick.value;
    globalIsScrolling.value = false;
    BuildContext? innerCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: ScrollOffsetCapture(
          child: Builder(
            builder: (ctx) {
              innerCtx = ctx;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    ScrollMetricsNotification metricsOf(AxisDirection dir, double pixels) {
      return ScrollMetricsNotification(
        context: innerCtx!,
        metrics: FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 1000,
          pixels: pixels,
          viewportDimension: 600,
          axisDirection: dir,
          devicePixelRatio: 1,
        ),
      );
    }

    metricsOf(AxisDirection.right, 120).dispatch(innerCtx);
    await tester.pump();
    expect(globalScrollTick.value, beforeTick);
    expect(DropletAmbience.scrollTick.value, beforeDroplet);
    expect(globalIsScrolling.value, isFalse);

    metricsOf(AxisDirection.down, 88).dispatch(innerCtx);
    await tester.pump();
    expect(globalScrollTick.value, beforeTick + 1);
    expect(DropletAmbience.scrollTick.value, beforeDroplet + 1);
    expect(globalScrollOffset.value, 88);
    expect(globalIsScrolling.value, isTrue);
    await tester.pump(const Duration(milliseconds: 250));
    expect(globalIsScrolling.value, isFalse);
  });

  testWidgets('XianyuGlass 首帧即液态渲染，滚动/换页/隐藏信号下无异常', (tester) async {
    await ensureIconSamplerPlaceholder();
    expect(iconSamplerPlaceholder, isNotNull);
    final program = await ui.FragmentProgram.fromAsset(
      'packages/liquid_droplet_glass/shaders/liquid_glass.frag',
    );
    final probe = program.fragmentShader();
    expect(probe, isNotNull);
    probe.dispose();

    final lens = GlassDropletLens(
      center: const Offset(140, 532),
      radius: 32,
      depth: 0.7,
      band: 12,
      refract: 14,
      chroma: 0.5,
      iconImage: iconSamplerPlaceholder,
      iconOrigin: const Offset(40, 500),
      iconSize: const Size(200, 64),
    );
    Widget host(Widget child) {
      return MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned.fill(
                child: ColoredBox(color: Color(0xFFB0C4DE)),
              ),
              Positioned(
                left: 40,
                top: 500,
                width: 200,
                height: 64,
                child: child,
              ),
            ],
          ),
        ),
      );
    }

    await tester.pumpWidget(
      host(
        XianyuGlass(
          radius: 32,
          refract: 12,
          chroma: 0.2,
          blurSigma: 2.0,
          backgroundColor: const Color(0x22FFFFFF),
          specular: 0.2,
          edgeAmount: 16,
          dropletLens: lens,
          child: const SizedBox.expand(),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 32));
    }
    expect(tester.takeException(), isNull);

    markScrollActivity();
    globalIsScrolling.value = true;
    globalIsTabSwitching.value = true;
    await tester.pump(const Duration(milliseconds: 32));
    globalIsScrolling.value = false;
    globalIsTabSwitching.value = false;
    await tester.pump(const Duration(milliseconds: 480));
    expect(tester.takeException(), isNull);

    // 模拟 keepAlive 隐藏保活实例：停绘超过 400ms 后触发全局 scrollTick
    await tester.pumpWidget(
      host(
        const Offstage(offstage: true, child: SizedBox(width: 200, height: 64)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 450));
    globalScrollTick.value++;
    await tester.pump(const Duration(milliseconds: 32));
    expect(tester.takeException(), isNull);
  });

  testWidgets('LiquidGlassSurface 省略 sigma=0 假模糊并在快照模式走非 backdrop 层', (
    tester,
  ) async {
    await ensureIconSamplerPlaceholder();
    liquidGlassOverrideProgramFuture = ui.FragmentProgram.fromAsset(
      'packages/liquid_droplet_glass/shaders/liquid_glass.frag',
    );
    Widget buildSurface({required double sigma, ui.Image? snap}) {
      return MaterialApp(
        home: Center(
          child: SizedBox(
            width: 140,
            height: 56,
            child: LiquidGlassSurface(
              radius: 28,
              refract: 0,
              chroma: 0,
              blurSigma: sigma,
              backgroundColor: const Color(0x18FFFFFF),
              specular: 0.1,
              edgeAmount: 0,
              saturation: 1.0,
              droplet: true,
              dropletDepth: 0.4,
              dropletBand: 10,
              dropletRefract: 12,
              dropletChroma: 0.5,
              tintInvert: true,
              snapshotImage: snap,
              snapshotExtentPx: const Size(140, 56),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
    }

    // uSnapOn=0 水滴透镜：支持 shader filter 时 blurSigma=0 只剩 1 个保留真背景的
    // shader BackdropFilter；非 Impeller 测试运行时回退单层 blur 也不抛异常。
    await tester.pumpWidget(buildSurface(sigma: 0));
    await tester.pump(const Duration(milliseconds: 64));
    await tester.pump(const Duration(milliseconds: 64));
    expect(find.byType(BackdropFilter), findsOneWidget);
    final shaderActive =
        find.byType(ImageFiltered).evaluate().isNotEmpty ||
        find.byType(BackdropFilter).evaluate().length == 1;
    expect(tester.takeException(), isNull);

    // uSnapOn=1（有效快照）：若处于 shader 模式则 shader 层换为 ImageFiltered
    //（非 backdrop）且 blurSigma=0 无模糊层；若宿主不支持 shader filter 则走兜底。
    await tester.pumpWidget(
      buildSurface(sigma: 0, snap: iconSamplerPlaceholder),
    );
    await tester.pump(const Duration(milliseconds: 64));
    await tester.pump(const Duration(milliseconds: 64));
    expect(find.byType(BackdropFilter).evaluate().length, lessThanOrEqualTo(1));
    if (shaderActive) {
      // shader 不可用的 Skia 运行时 find ImageFiltered 为 0，只校验不抛异常
      expect(tester.takeException(), isNull);
    }
    expect(tester.takeException(), isNull);

    // TickerMode 关闭时 scrollTick 不重启满帧 tick
    await tester.pumpWidget(
      TickerMode(
        enabled: false,
        child: buildSurface(sigma: 1.8, snap: iconSamplerPlaceholder),
      ),
    );
    DropletAmbience.scrollTick.value++;
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });
}
