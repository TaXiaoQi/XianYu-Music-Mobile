import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/navigation/routes_cover.zoom.dart';

void main() {
  testWidgets('缩放转场：FittedBox(0.9) 内点击采集到设计坐标的控件整行矩形', (tester) async {
    tester.view.physicalSize = const Size(1344, 2772);
    tester.view.devicePixelRatio = 2.975;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scr = tester.view.physicalSize / tester.view.devicePixelRatio;
    const uiScale = 0.9;
    final inner = scr / uiScale;
    zoomTransitionRect.value = null;
    zoomTransitionAtMs = 0;
    int taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: inner.width,
            height: inner.height,
            child: ZoomOriginRecorder(
              child: MediaQuery(
                data: MediaQueryData(size: inner),
                child: Scaffold(
                  body: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 220),
                      child: SizedBox(
                        width: 400,
                        height: 72,
                        child: Material(
                          color: Colors.blueGrey,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            onTap: () => taps++,
                            child: const Center(child: Text('设置项')),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 设计坐标里 tile 为 (51,220) 400x72；外层按 0.9 缩放中心 = (225.9, 230.4)
    await tester.tapAt(const Offset(225.9, 230.4));
    await tester.pump();
    final rect = zoomTransitionRect.value!;
    expect(rect.left, closeTo(51.0, 1.5));
    expect(rect.top, closeTo(220.0, 1.5));
    expect(rect.width, closeTo(400.0, 1.5));
    expect(rect.height, closeTo(72.0, 1.5));
    expect(zoomTransitionAtMs, greaterThan(0));
    expect(taps, 1);
  });
}
