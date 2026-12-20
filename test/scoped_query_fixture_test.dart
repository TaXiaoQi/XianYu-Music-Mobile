// Core 防漂移同步测试：移动端 filterCachedAudio / CloudFile.isAudio vs Core 生成的 fixture。
// fixture 来源：XianYu-Music-Core/tests/fixtures/scoped_query_vectors.json
// （cargo test --test core_fixtures 生成；再生成命令见 fixture 内 regenerate 字段）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_scoped_query.dart';
import 'package:xianyu_music_mobile/src/cloud/cloud_types.dart';

// flutter test 默认以包根为 cwd；用 Directory.current 兜底。
Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('scoped_query_vectors.json');

CloudFile fileOf(Map<String, dynamic> j) => CloudFile(
  id: j['id'] as String,
  name: j['name'] as String,
  isDir: j['isDir'] == true,
);

void main() {
  group('移动端 audioExts 与 Core fixture 一致（scoped_query_vectors.json）', () {
    test('19 项扩展名清单一致', () {
      final exts = (fixture['audio_extensions'] as List).cast<String>();
      expect(exts.length, 19);
      expect(CloudFile.audioExts, exts.toSet());
    });

    test('isAudio 边界向量逐条一致（含 webm 差异点）', () {
      for (final v in fixture['is_audio_name_vectors'] as List) {
        final name = (v as Map)['name'] as String;
        expect(
          CloudFile(id: 'x', name: name).isAudio,
          v['expected'] as bool,
          reason: 'name $name',
        );
      }
    });

    test('filterCachedAudio 向量逐条一致', () {
      final files = (fixture['files'] as List)
          .map((j) => fileOf((j as Map).cast<String, dynamic>()))
          .toList();
      for (final v in fixture['filter_vectors'] as List) {
        final kw = (v as Map)['keyword'] as String;
        final got = filterCachedAudio(files, kw).map((f) => f.id).toList();
        expect(
          got,
          (v['expected_ids'] as List).cast<String>(),
          reason: 'keyword $kw',
        );
      }
    });
  });
}
