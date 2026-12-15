// Core 防漂移同步测试：移动端 pluginLyricLooksEncrypted vs Core 生成的 fixture。
// fixture 来源：XianYu-Music-Core/tests/fixtures/lyric_encrypted_vectors.json
// （cargo test --test core_fixtures 生成；再生成命令见 fixture 内 regenerate 字段）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/lyrics/lyrics_repository.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('lyric_encrypted_vectors.json');

void main() {
  group('移动端 pluginLyricLooksEncrypted 与 Core fixture 一致'
      '（lyric_encrypted_vectors.json）', () {
    test('向量逐条一致（空串/短文本/hex 密文/5% 边界/时间戳混入/明文 JSON 与 QRC）',
        () {
      for (final v in fixture['vectors'] as List) {
        final input = (v as Map)['input'] as String;
        expect(
          pluginLyricLooksEncrypted(input),
          v['expected'] as bool,
          reason: 'vector ${v['name']}',
        );
      }
    });
  });
}
