/// 猜你喜欢请求规格与匹配适配（规则单点实现在 Core Rust `recommend_match`，构建/解析纯 Dart）。
library;

export 'guess_like_rules.dart' show pickGuessMatchIndex;

class GuessLikeCandidateSpec {
  final String songName;
  final String singer;
  final String reason;
  final String songKey;

  const GuessLikeCandidateSpec({
    required this.songName,
    required this.singer,
    required this.reason,
    required this.songKey,
  });

  static String _s(Object? v) => v is String ? v.trim() : '';

  static GuessLikeCandidateSpec? tryFromMap(Map<String, dynamic> m) {
    final name = _s(m['song_name']);
    if (name.isEmpty) return null;
    final reason = _s(m['reason']);
    return GuessLikeCandidateSpec(
      songName: name.length > 200 ? name.substring(0, 200) : name,
      singer: _s(m['singer']),
      reason: reason.isEmpty ? '猜你喜欢' : reason,
      songKey: _s(m['song_key']),
    );
  }

  String get searchQuery => '$songName $singer'.trim();
}
