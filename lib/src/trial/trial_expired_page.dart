import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../i18n/i18n.dart';
import '../widgets/app_toast.dart';
import 'store_purchase_service.dart';
import 'trial_service.dart';

/// 30 天全功能试用到期后的购买页（不分 Pro，一次性买断全部功能）。
class TrialExpiredPage extends ConsumerStatefulWidget {
  const TrialExpiredPage({super.key});

  @override
  ConsumerState<TrialExpiredPage> createState() => _TrialExpiredPageState();
}

class _TrialExpiredPageState extends ConsumerState<TrialExpiredPage> {
  bool _busy = false;

  Future<void> _run(Future<StorePurchaseOutcome> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final outcome = await action();
      if (!mounted) return;
      switch (outcome) {
        case StorePurchaseOutcome.success:
          ref.invalidate(trialStateProvider);
          showXianYuToast(context, tr('完整版已解锁'));
        case StorePurchaseOutcome.cancelled:
          break;
        case StorePurchaseOutcome.pending:
          showXianYuToast(context, tr('购买处理中，请稍后刷新状态'));
        case StorePurchaseOutcome.unavailable:
          showXianYuToast(context, tr('商店内购尚未接入，请稍后再试'));
        case StorePurchaseOutcome.failed:
          showXianYuToast(context, tr('购买未完成，请稍后重试'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final purchase = ref.read(storePurchaseServiceProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_clock_rounded,
                    size: 56,
                    color: scheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    tr('试用已结束'),
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    tr('试用已结束，购买完整版后继续使用全部功能'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _run(purchase.purchaseLifetime),
                      child: Text(tr('购买完整版 ¥15')),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _run(purchase.restorePurchases),
                      child: Text(tr('恢复购买')),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => ref.invalidate(trialStateProvider),
                    child: Text(tr('刷新状态')),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    tr('购买或恢复购买遇到问题？请联系支持'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
