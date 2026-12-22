import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'trial_expired_page.dart';
import 'trial_service.dart';

/// 30 天全功能试用闸门：试用中/已买断正常进入应用，到期后显示购买页。
class TrialGate extends ConsumerWidget {
  const TrialGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(trialStateProvider).valueOrNull;
    if (state == null || state.usable) return child;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF6750A4)),
      home: const TrialExpiredPage(),
    );
  }
}
