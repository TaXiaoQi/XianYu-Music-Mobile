import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/pages/cloud/cloud_login_form_kit.dart';
import 'package:xianyu_music_mobile/src/widgets/modern_dialog.dart';

void main() {
  testWidgets('showModernInputDialog 确认返回输入值，退场动画不因 controller 释放报错', (
    tester,
  ) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showModernInputDialog(
                    context: context,
                    title: '输入名称',
                    initialValue: 'abc',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(result, 'hello');
    expect(tester.takeException(), isNull);
  });

  testWidgets('showCloudSmsCodeDialog 取消返回 null，Timer/controller 清理不报错', (
    tester,
  ) async {
    String? result = 'sentinel';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showCloudSmsCodeDialog(
                    context,
                    onSend: () async {},
                    hint: '输入验证码',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(tester.takeException(), isNull);
  });
}
