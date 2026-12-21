// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：Mobile _kMvIdKeys / _hasMvIdentityHint
// vs Core 生成的 fixture（test/fixtures/core/mv_id_vectors.json）。
// Core 单点：XianYu-Music-Core src/music/mv_id.rs（extract_mv_id /
// has_mv_identity_hint）；参照 sync_fingerprint_fixture_test.dart 模式。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/player/mv_provider.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('mv_id_vectors.json');

// Mobile 镜像：返回首个有效 (key, value)，与 Core extract_mv_id 的顶层口径对齐。
MapEntry<String, String>? mobileExtract(Map<String, dynamic> song) {
  for (final key in mvIdKeysForTest) {
    final v = song[key];
    if (v == null) continue;
    final s = v is String ? v.trim() : v.toString();
    if (s.isNotEmpty &&
        s != '0' &&
        s.toLowerCase() != 'false' &&
        s.toLowerCase() != 'null') {
      return MapEntry(key, s);
    }
  }
  return null;
}

void main() {
  group('Mobile MV 标识键表与 Core fixture 一致（mv_id_vectors.json）', () {
    test('键序表逐键一致（_kMvIdKeys）', () {
      expect(mvIdKeysForTest, (fixture['mv_id_keys'] as List).cast<String>());
    });

    test('向量逐条一致（优先级/占位值/合并顶层语义）', () {
      for (final v in fixture['vectors'] as List) {
        final song = (v['song'] as Map).cast<String, dynamic>();
        final wantKey = v['expected_hit_key'] as String?;
        final hit = mobileExtract(song);
        if (hit == null && wantKey != null) {
          // Core 超集语义：顶层无果回退 rawData（桌面形态向量）。Mobile 仅在
          // musicfree/anime 合并下回填 rawData 的 mv/mvVid/mvId/vid 四键，
          // 其他键不动——此向量属已知分叉，断言命中键确在 rawData 内。
          final raw = song['rawData'];
          expect(raw, isA<Map<String, dynamic>>(), reason: '$song');
          expect(
            (raw as Map<String, dynamic>).keys,
            contains(wantKey),
            reason: '$song',
          );
          continue;
        }
        expect(hit?.key, wantKey, reason: 'key $song');
        if (wantKey != null) {
          expect(hit!.value, v['expected_hit_value'], reason: 'value $wantKey');
        }
        expect(hit != null, v['expected_hint'], reason: 'hint $song');
      }
    });

    test('判定函数（lib 导出）与向量 hint 一致（Mobile 顶层口径）', () {
      for (final v in fixture['vectors'] as List) {
        final song = (v['song'] as Map).cast<String, dynamic>();
        final want = v['expected_hint'] as bool;
        final hint = hasMvIdentityHintForTest(song);
        if (!hint && want) {
          // rawData-only 向量：Mobile 顶层口径下无标识（已知分叉）
          expect(song['rawData'], isNotNull, reason: '$song');
          continue;
        }
        expect(hint, want, reason: '$song');
      }
    });

    test('musicfree 合并形态：rawData 四键回填后命中', () {
      // mv_provider._hasMvIdentityHint 实际输入是 mvSongOf 合并后 map
      final raw = (fixture['vectors'] as List)
          .map((v) => v['song'] as Map)
          .firstWhere((s) => s['format'] == 'musicfree');
      final merged = Map<String, dynamic>.from(raw.cast<String, dynamic>());
      final rawMap = (raw['musicInfo'] as Map?) ?? const {};
      for (final k in const ['mv', 'mvVid', 'mvId', 'vid']) {
        if (rawMap[k] != null && merged[k] == null) merged[k] = rawMap[k];
      }
      expect(hasMvIdentityHintForTest(merged), true);
    });

    test('错误短文案/插件门控/探测缓存不下沉（端上保留清单一致）', () {
      expect(
        (fixture['not_sunk'] as List).cast<String>(),
        contains(contains('错误短文案 _shortMvError')),
      );
    });
  });
}
