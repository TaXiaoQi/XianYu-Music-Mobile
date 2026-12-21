// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：Mobile _pluginContentHash / _pluginHasHttpSource
// vs Core 生成的 fixture（test/fixtures/core/sync_fingerprint.json）。
// 期望 hash 由桌面 TS 实现现算写入 fixture；Core、桌面 vitest 消费同一份
// 文件，任何一端语义漂移都会在此暴露（参照 core_fixture_sync_test.dart 模式）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/sync/sync_provider.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('sync_fingerprint.json');

void main() {
  group('Mobile contentHash 与 Core fixture 一致（sync_fingerprint.json）', () {
    test('内容指纹向量逐条一致（含键排序/unicode/astral 键）', () {
      for (final v in fixture['content_hash_vectors'] as List) {
        final script = v['script'] as String;
        final userVars = (v['userVars'] as Map).cast<String, String>();
        final expected = v['expected'] as String;
        expect(
          pluginContentHashForTest(script, userVars),
          expected,
          reason: 'vector ${v['name']}',
        );
      }
    });
  });

  group('Mobile pluginHasHttpSource 与 Core fixture 一致', () {
    test('http 源判定向量逐条一致（大小写不敏感、不 trim）', () {
      for (final v in fixture['http_source_vectors'] as List) {
        expect(
          pluginHasHttpSourceForTest(
            v['sourceUrl'] as String,
            v['filePath'] as String,
          ),
          v['expected'] as bool,
          reason: 'sourceUrl=${v['sourceUrl']} filePath=${v['filePath']}',
        );
      }
    });
  });
}
