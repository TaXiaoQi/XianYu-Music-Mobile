import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SearchHistoryStore {
  static const _key = 'xianyu_search_history_v1';
  static const int maxItems = 10;

  Future<List<String>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key) ?? const [];
  }

  Future<List<String>> saveAll(List<String> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, items);
    return items;
  }
}

class SearchHistoryNotifier extends StateNotifier<List<String>> {
  SearchHistoryNotifier() : super(const []) {
    _init();
  }

  final SearchHistoryStore _store = SearchHistoryStore();
  // 串行化读写：冷启动的 loadAll 与立刻发起的 add/remove/clear 会互相竞争，
  // 用一条队列保证状态读取与磁盘写入顺序一致，避免后者覆盖前者的结果
  Future<void> _queue = Future.value();

  Future<void> _init() {
    _queue = _queue.then((_) async {
      state = await _store.loadAll();
    });
    return _queue;
  }

  Future<void> add(String query) {
    _queue = _queue.then((_) async {
      final trimmed = query.trim();
      if (trimmed.isEmpty) return;
      final filtered = state
          .where((e) => e != trimmed)
          .take(SearchHistoryStore.maxItems - 1)
          .toList();
      state = await _store.saveAll([trimmed, ...filtered]);
    });
    return _queue;
  }

  Future<void> remove(String query) {
    _queue = _queue.then((_) async {
      state = await _store.saveAll(
          state.where((e) => e != query).toList());
    });
    return _queue;
  }

  Future<void> clear() {
    _queue = _queue.then((_) async {
      state = await _store.saveAll(const []);
    });
    return _queue;
  }
}

final searchHistoryProvider =
    StateNotifierProvider<SearchHistoryNotifier, List<String>>(
  (ref) => SearchHistoryNotifier(),
);