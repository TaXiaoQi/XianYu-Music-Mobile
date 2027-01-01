/// 推荐纯规则宿主薄适配：默认调用 Core Rust `recommend_match`（FRB 同步绑定单一实现），
/// 支持测试/预热阶段注入替身以免依赖 native 库。
library;

import 'dart:convert';

import '../rust/api.dart' as frb;

typedef RecommendExtractReleaseTsFn = int Function(String rawJson);
typedef RecommendPickGuessMatchIndexFn =
    int Function(
      String targetTitle,
      String targetSinger,
      String candidatesJson,
    );

RecommendExtractReleaseTsFn? _extractReleaseTsHook;
RecommendPickGuessMatchIndexFn? _pickGuessMatchHook;

/// 注入测试替身（幂等覆盖非空参数）；未注入时调用 Core FRB 绑定。
void bindRecommendRulesBridge({
  RecommendExtractReleaseTsFn? extractReleaseTs,
  RecommendPickGuessMatchIndexFn? pickGuessMatchIndex,
}) {
  if (extractReleaseTs != null) _extractReleaseTsHook = extractReleaseTs;
  if (pickGuessMatchIndex != null) _pickGuessMatchHook = pickGuessMatchIndex;
}

/// 解释单条原始条目（Map）的发行时间：返回 UTC 秒级时间戳，无法解析返回 0。
int extractReleaseTimestampObject(Object? raw) {
  if (raw is! Map) return 0;
  final json = jsonEncode(raw);
  final hook = _extractReleaseTsHook;
  if (hook != null) return hook(json);
  return frb.recommendExtractReleaseTs(rawJson: json).toInt();
}

/// 依次取 sources 中首个能解析出有效发行时间的条目（兼容旧调用形态）。
int extractReleaseTimestampSeconds(Iterable<Object?> sources) {
  for (final source in sources) {
    final ts = extractReleaseTimestampObject(source);
    if (ts > 0) return ts;
  }
  return 0;
}

/// 在候选列表中返回 Core Rust 选出的最佳可播匹配下标，无匹配返回 -1。
int pickGuessMatchIndex(
  String targetTitle,
  String targetSinger,
  List<Map<String, Object?>> candidates,
) {
  final json = jsonEncode(candidates);
  final hook = _pickGuessMatchHook;
  if (hook != null) return hook(targetTitle, targetSinger, json);
  return frb
      .recommendPickGuessMatchIndex(
        targetTitle: targetTitle,
        targetSinger: targetSinger,
        candidatesJson: json,
      )
      .toInt();
}
