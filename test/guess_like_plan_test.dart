import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/home/guess_like_plan.dart';
import 'package:xianyu_music_mobile/src/home/guess_like_rules.dart';

void main() {
  group('recommend rules bridge', () {
    test('extractReleaseTimestampSeconds 跳过非 Map 并透传桥返回的首个正值', () {
      final seen = <String>[];
      bindRecommendRulesBridge(
        extractReleaseTs: (String rawJson) {
          seen.add(rawJson);
          return rawJson == '{"v":1}' ? 1765000000 : 0;
        },
      );
      final ts = extractReleaseTimestampSeconds(<Object?>[
        'not a map',
        {'v': 0},
        {'v': 1},
      ]);
      expect(ts, 1765000000);
      expect(seen, ['{"v":0}', '{"v":1}']);
    });

    test('pickGuessMatchIndex 透传目标与候选 JSON，按返回下标供调用方取条目', () {
      String? seenTitle;
      String? seenSinger;
      List<dynamic>? seenItems;
      bindRecommendRulesBridge(
        pickGuessMatchIndex:
            (String title, String singer, String candidatesJson) {
              seenTitle = title;
              seenSinger = singer;
              final decoded = jsonDecode(candidatesJson);
              if (decoded is List) seenItems = decoded;
              return 1;
            },
      );
      final idx = pickGuessMatchIndex('晴天', '周杰伦', [
        {'title': '晴天', 'artist': '翻唱', 'duration_ms': 240000},
        {'title': '晴天', 'artist': '周杰伦', 'duration_ms': 269000},
      ]);
      expect(idx, 1);
      expect(seenTitle, '晴天');
      expect(seenSinger, '周杰伦');
      expect(seenItems, hasLength(2));
    });
  });

  group('guess_like_plan spec', () {
    test('tryFromMap 容错与字段截断', () {
      final s = GuessLikeCandidateSpec.tryFromMap({
        'song_name': '测试歌',
        'singer': '歌手A',
        'reason': '',
        'song_key': 'k1',
      });
      expect(s, isNotNull);
      expect(s!.reason, '猜你喜欢');
      expect(GuessLikeCandidateSpec.tryFromMap({'singer': 'x'}), isNull);
      expect(s.searchQuery, '测试歌 歌手A');
    });
  });
}
