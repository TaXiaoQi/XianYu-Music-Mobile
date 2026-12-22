import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart' as rust;

/// 在线曲库搜索统一出口：页面不直接调用 Rust FFI。
class OnlineSearchService {
  Future<String> lxSearch({
    required String source,
    required String keyword,
    required int limit,
  }) => rust.lxSearch(source: source, keyword: keyword, limit: limit);
}

final onlineSearchServiceProvider = Provider<OnlineSearchService>(
  (ref) => OnlineSearchService(),
);
