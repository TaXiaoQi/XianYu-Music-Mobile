import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../src/home/daily_recommend.dart' show DailyRecommendItem;
import '../../src/home/guess_like_provider.dart';
import '../../src/i18n/i18n.dart';
import '../../src/responsive/landscape.dart';
import '../../src/ui/glass_settings.dart';
import '../../src/ui/online_cover.dart';
import '../../src/ui/press_scale.dart';

/// 首页独立「猜你喜欢」区块：卡片视觉结构、行密度、多列排布完全对齐日推卡片，
/// 点击单条直接按当前批次队列起播；右上「换一批」请求下一批。
class GuessLikeSection extends ConsumerWidget {
  const GuessLikeSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr('猜你喜欢'),
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            PressableScale(
              pressScale: 0.92,
              child: InkWell(
                onTap: () => ref.read(guessLikeProvider.notifier).nextBatch(),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr('换一批'),
                        style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Icon(
                        Icons.refresh,
                        size: 16,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const _GuessLikeCard(),
      ],
    );
  }
}

class _GuessLikeCard extends ConsumerWidget {
  const _GuessLikeCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final async = ref.watch(guessLikeProvider);
    final state = async.valueOrNull;
    final items = state?.items ?? const <DailyRecommendItem>[];
    final loading =
        (async.isLoading || (state?.isRefreshing ?? false)) && items.isEmpty;
    final failed = state != null && state.failed && items.isEmpty;

    Widget body;
    VoidCallback? onTap;
    if (loading) {
      body = const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    } else if (state != null && !state.loggedIn) {
      body = _hintRow(
        scheme,
        Icons.auto_awesome_outlined,
        tr('登录后解锁猜你喜欢'),
        Icons.chevron_right,
      );
      onTap = () => context.push('/account');
    } else if (items.isEmpty) {
      body = _hintRow(
        scheme,
        Icons.refresh,
        failed ? tr('猜你喜欢获取失败，点击重试') : tr('点这里换一批试试'),
        Icons.refresh,
      );
      onTap = () => ref.read(guessLikeProvider.notifier).retry();
    } else {
      body = LayoutBuilder(
        builder: (context, cons) => _rows(ref, scheme, items, cons.maxWidth),
      );
    }

    final card = frostedCardSurface(
      context: context,
      ref: ref,
      themeSlot: useLandscape(ref) ? 'ls-home.guessLike' : null,
      radius: 13,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: Container(padding: const EdgeInsets.all(14), child: body),
        ),
      ),
    );
    return onTap == null ? card : PressableScale(child: card);
  }

  Widget _hintRow(
    ColorScheme scheme,
    IconData icon,
    String text,
    IconData trailing,
  ) {
    return Row(
      children: [
        Icon(icon, size: 22, color: scheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
        Icon(trailing, size: 18, color: scheme.onSurfaceVariant),
      ],
    );
  }

  Widget _rows(
    WidgetRef ref,
    ColorScheme scheme,
    List<DailyRecommendItem> items,
    double maxWidth,
  ) {
    final landscape = useLandscape(ref);
    final shown = items.take(landscape ? 12 : 5).toList();
    final columns = landscape
        ? (maxWidth / 200).floor().clamp(1, 3).toInt()
        : 1;
    if (columns <= 1) {
      return Column(
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            _row(ref, scheme, shown[i], i),
            if (i != shown.length - 1) const SizedBox(height: 8),
          ],
        ],
      );
    }
    final per = (shown.length / columns).ceil();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var c = 0; c < columns; c++) ...[
          if (c > 0) const SizedBox(width: 18),
          Expanded(
            child: Column(
              children: [
                for (
                  var i = c * per;
                  i < (c + 1) * per && i < shown.length;
                  i++
                )
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: i == ((c + 1) * per - 1) || i == shown.length - 1
                          ? 0
                          : 8,
                    ),
                    child: _row(ref, scheme, shown[i], i),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _row(
    WidgetRef ref,
    ColorScheme scheme,
    DailyRecommendItem item,
    int index,
  ) {
    return InkWell(
      onTap: () => ref.read(guessLikeProvider.notifier).play(index),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            OnlineCover(url: item.coverUrl, size: 38, radius: 8),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    item.reason.isNotEmpty ? item.reason : item.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
