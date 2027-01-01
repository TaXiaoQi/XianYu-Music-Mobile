import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/widgets/predictive_cover_return.dart';

void main() {
  testWidgets('PredictiveCoverReturnView 重复挂载卸载不访问已销毁 ref 且 returning 复位', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final coverReturn = container.read(predictiveCoverReturnProvider);

    for (var round = 0; round < 3; round++) {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: PredictiveCoverReturnView(
              animation: AlwaysStoppedAnimation<double>(1.0),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(coverReturn.returning.value, isTrue);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SizedBox.shrink(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(coverReturn.returning.value, isFalse);
    }
  });
}
