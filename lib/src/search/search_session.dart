import 'package:flutter_riverpod/flutter_riverpod.dart';

// 搜索会话状态：从 pages/search/search_page.dart 下沉到 search 域，
// 供页面、横屏导航与搜索组件共享，避免跨层反向依赖页面文件。
class SearchSession {
  final String query;
  final String sourceId;
  const SearchSession({this.query = '', this.sourceId = ''});
}

final searchSessionProvider =
    NotifierProvider<SearchSessionNotifier, SearchSession>(
      SearchSessionNotifier.new,
    );

class SearchSessionNotifier extends Notifier<SearchSession> {
  @override
  SearchSession build() => const SearchSession();

  void startSearch(String query, String sourceId) =>
      state = SearchSession(query: query, sourceId: sourceId);

  void setSource(String id) =>
      state = SearchSession(query: state.query, sourceId: id);
}
