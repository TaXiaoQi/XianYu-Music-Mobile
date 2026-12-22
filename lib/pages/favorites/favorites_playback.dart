import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../src/favorites/favorites_provider.dart';
import '../../src/player/player_provider.dart';

/// 收藏条目点播（含失效条目插件转在线），集中放在页面层避免领域层依赖 player。
Future<bool> playFavoriteEntry(
  WidgetRef ref,
  FavoritesManager notifier,
  FavoriteEntry entry,
) async {
  final entries = notifier.currentState.entries;
  if (entries.isEmpty) return false;
  final index = entries.indexWhere((e) => e.path == entry.path);
  if (index < 0) return false;
  var current = entries[index];
  if (current.stale && !current.isOnline) {
    final activated = await notifier.activateStaleEntry(current);
    if (activated == null) return false;
    current = activated;
  }
  final latest = notifier.currentState.entries;
  final items = latest.map((e) => e.toQueueItem()).toList();
  if (items.isEmpty) return false;
  final startAt = latest.indexWhere((e) => e.path == current.path);
  await ref
      .read(playerProvider.notifier)
      .playQueue(items, startIndex: startAt < 0 ? 0 : startAt);
  return true;
}
