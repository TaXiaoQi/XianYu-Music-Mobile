import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_music_mobile/src/ui/blur_budget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    globalIsScrolling.value = false;
    globalIsTransitioning.value = false;
    globalIsTabSwitching.value = false;
  });

  tearDown(() {
    globalIsScrolling.value = false;
    globalIsTransitioning.value = false;
    globalIsTabSwitching.value = false;
  });

  Future<void> pumpBudget(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final budget = watchBlurBudget(ref, BlurSurfaceType.generic);
              return Text('level=${budget.maxBlurLevel}');
            },
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Android 滚动/转场不摘 generic 毛玻璃', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      globalIsScrolling.value = true;
      await pumpBudget(tester);
      expect(find.text('level=1'), findsOneWidget);

      globalIsScrolling.value = false;
      await tester.pump();
      globalIsTransitioning.value = true;
      await pumpBudget(tester);
      expect(find.text('level=1'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('iOS 滚动/转场仍按预算摘层', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      globalIsScrolling.value = true;
      await pumpBudget(tester);
      expect(find.text('level=0'), findsOneWidget);

      globalIsScrolling.value = false;
      await tester.pump();
      globalIsTransitioning.value = true;
      await pumpBudget(tester);
      expect(find.text('level=0'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
