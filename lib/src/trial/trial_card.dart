import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../i18n/i18n.dart';
import '../widgets/glass_settings.dart';
import 'trial_service.dart';

/// 账号设置页的完整版/试用状态卡片。
class TrialCard extends ConsumerWidget {
  const TrialCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(trialStateProvider).valueOrNull;
    final scheme = Theme.of(context).colorScheme;
    final String title;
    final String subtitle;
    if (state == null) {
      title = tr('完整版');
      subtitle = tr('正在检查试用状态…');
    } else if (state.unlocked) {
      title = tr('已解锁完整版');
      subtitle = state.allPlatform ? tr('已解锁全平台客户端') : tr('所有功能已永久解锁，感谢支持');
    } else if (state.expired) {
      title = tr('试用已结束');
      subtitle = tr('购买完整版 ¥15 后继续使用全部功能');
    } else {
      title = tr('完整功能试用中，剩余 {days} 天', {'days': state.remainingDays});
      subtitle = tr('所有功能完整开放，到期后一次性买断');
    }
    return frostedCardSurface(
      context: context,
      ref: ref,
      radius: 16,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(
              state?.unlocked == true
                  ? Icons.verified_rounded
                  : Icons.lock_clock_rounded,
              size: 26,
              color: scheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => ref.invalidate(trialStateProvider),
              icon: const Icon(Icons.refresh_rounded, size: 20),
              tooltip: tr('刷新状态'),
            ),
          ],
        ),
      ),
    );
  }
}
