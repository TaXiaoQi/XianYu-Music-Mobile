import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../search/search_history_store.dart';
import '../search/search_session.dart';

// ==================== 横屏搜索状态 ====================
// 从 pages/search/search_page.dart 下沉到 navigation 层，避免共享组件
// （src/widgets/landscape_top_bar.dart）反向依赖具体页面。

final landscapeSearchOpenProvider = StateProvider<bool>((ref) => false);

final landscapeSearchResultsProvider = StateProvider<bool>((ref) => false);

final landscapeSearchCtrlProvider = Provider<TextEditingController>((ref) {
  final ctrl = TextEditingController();
  ref.onDispose(ctrl.dispose);
  return ctrl;
});

final landscapeSearchFocusProvider = Provider<FocusNode>((ref) {
  final node = FocusNode();
  ref.onDispose(node.dispose);
  return node;
});

void closeLandscapeSearch(WidgetRef ref) {
  ref.read(landscapeSearchOpenProvider.notifier).state = false;
  ref.read(landscapeSearchResultsProvider.notifier).state = false;
}

void submitLandscapeSearch(WidgetRef ref, String raw) {
  final q = raw.trim();
  if (q.isEmpty) return;
  FocusManager.instance.primaryFocus?.unfocus();
  ref.read(landscapeSearchCtrlProvider).text = q;
  ref.read(searchHistoryProvider.notifier).add(q);
  final sourceId = ref.read(searchSessionProvider).sourceId;
  ref.read(searchSessionProvider.notifier).startSearch(q, sourceId);
  ref.read(landscapeSearchResultsProvider.notifier).state = true;
}
