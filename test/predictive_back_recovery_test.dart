import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_music_mobile/src/navigation/routes_cover.cover.dart';
import 'package:xianyu_music_mobile/src/navigation/routes_player_host.dart';
import 'package:xianyu_music_mobile/src/ui/predictive_back_claims.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('预测返回途中被新路由覆盖后 cancel：重新露出时控制器自动回弹到 1.0', (tester) async {
    final navKey = GlobalKey<NavigatorState>();
    late final CoverRoute<void> target;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('HOME')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    target = CoverRoute<void>(
      settings: const RouteSettings(name: '/target'),
      builder: (_) => const Scaffold(body: Text('TARGET')),
      predictiveBack: true,
      coverBack: true,
    );
    navKey.currentState!.push<void>(target);
    await tester.pumpAndSettle();
    expect(target.animation!.value, 1.0);

    // 手势开始并滑到 0.58（整页右移半路），随后上方压入新路由使 isCurrent=false
    target.handleStartBackGesture(progress: 0.58);
    target.handleUpdateBackGestureProgress(progress: 0.58);
    await tester.pump();
    expect(target.animation!.value, closeTo(0.58, 1e-6));

    final cover = PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => const Scaffold(body: Text('COVER')),
    );
    navKey.currentState!.push<void>(cover);
    await tester.pumpAndSettle();
    expect(target.isCurrent, isFalse);

    // 被覆盖期间收到 cancel：SDK 内部因 !isCurrent 跳过 forward()
    target.handleCancelBackGesture();
    await tester.pump(const Duration(milliseconds: 50));
    expect(target.isCurrent, isFalse);

    // 覆盖路由 pop，target 重新露出
    navKey.currentState!.pop();
    await tester.pumpAndSettle();
    // 触发 cancel/didPopNext 安排的延迟兜底检查
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(target.isCurrent, isTrue);
    expect(target.animation!.value, closeTo(1.0, 1e-6));
    expect(target.animation!.status, AnimationStatus.completed);
  });

  testWidgets('原地正常 cancel 仍平滑回弹且不回归', (tester) async {
    final navKey = GlobalKey<NavigatorState>();
    late final CoverRoute<void> target;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(navigatorKey: navKey, home: const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();

    target = CoverRoute<void>(
      settings: const RouteSettings(name: '/normal'),
      builder: (_) => const Scaffold(body: Text('NORMAL')),
      predictiveBack: true,
    );
    navKey.currentState!.push<void>(target);
    await tester.pumpAndSettle();

    target.handleStartBackGesture(progress: 0.5);
    target.handleUpdateBackGestureProgress(progress: 0.5);
    await tester.pump();
    expect(target.animation!.value, closeTo(0.5, 1e-6));

    target.handleCancelBackGesture();
    await tester.pumpAndSettle();
    expect(target.animation!.value, closeTo(1.0, 1e-6));
  });

  test('认领协调器：owner 与候选登记、移除后状态同步归零', () {
    expect(PredictiveBackClaims.hasActiveOwner, isFalse);
    PredictiveBackClaims.addOwner('owner');
    expect(PredictiveBackClaims.hasActiveOwner, isTrue);
    PredictiveBackClaims.removeOwner('owner');
    expect(PredictiveBackClaims.hasActiveOwner, isFalse);

    final fallback = PredictiveBackOffFallback();
    expect(fallback, isNotNull);
  });

  test('认领协调器：同 owner 重新 addOwner 后旧 token 的移除不影响新认领', () {
    final owner = Object();
    addTearDown(() => PredictiveBackClaims.removeOwner(owner));
    expect(PredictiveBackClaims.hasActiveOwner, isFalse);

    final oldToken = PredictiveBackClaims.addOwner(owner);
    final newToken = PredictiveBackClaims.addOwner(owner);
    expect(newToken, isNot(oldToken));

    PredictiveBackClaims.removeOwnerToken(owner, oldToken);
    expect(PredictiveBackClaims.hasActiveOwner, isTrue);

    PredictiveBackClaims.removeOwnerToken(owner, newToken);
    expect(PredictiveBackClaims.hasActiveOwner, isFalse);
  });

  testWidgets('认领协调器：连续快速两次手势的延迟清理不会误删当前 owner', (tester) async {
    final owner = Object();
    addTearDown(() => PredictiveBackClaims.removeOwner(owner));
    expect(PredictiveBackClaims.hasActiveOwner, isFalse);

    final firstToken = PredictiveBackClaims.addOwner(owner);
    final firstTimer = Timer(const Duration(milliseconds: 50), () {
      PredictiveBackClaims.removeOwnerToken(owner, firstToken);
    });
    addTearDown(firstTimer.cancel);

    // 第一次延迟清理尚未触发，立即开始第二次手势并签发新 token
    await tester.pump(const Duration(milliseconds: 20));
    final secondToken = PredictiveBackClaims.addOwner(owner);
    final secondTimer = Timer(const Duration(milliseconds: 250), () {
      PredictiveBackClaims.removeOwnerToken(owner, secondToken);
    });
    addTearDown(secondTimer.cancel);

    await tester.pump(const Duration(milliseconds: 60));
    expect(PredictiveBackClaims.hasActiveOwner, isTrue);

    await tester.pump(const Duration(milliseconds: 200));
    expect(PredictiveBackClaims.hasActiveOwner, isFalse);
    await tester.pumpAndSettle();
  });
}
