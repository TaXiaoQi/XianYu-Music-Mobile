// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：移动端同名替换护栏（installFromScript 护栏段本地
// 镜像）vs Core 生成的 fixture（test/fixtures/core/plugin_update_guard.json）。
// 移动端保持本地实现 + fixture 锁死；Core 侧 src/plugins/update_guard.rs
// 变更后重生成 fixture 并复制到本目录。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_updates.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('plugin_update_guard.json');

class GuardMeta {
  final String id;
  final String name;
  final String format;
  final String version;
  GuardMeta(this.id, this.name, this.format, this.version);

  factory GuardMeta.fromJson(Map<String, dynamic> j) => GuardMeta(
    j['id'] as String,
    j['name'] as String,
    j['format'] as String,
    j['version'] as String,
  );
}

// —— installFromScript 同名护栏本地镜像（改这里须同步 Core update_guard.rs） ——
String guardDecision(GuardMeta? old, GuardMeta neu, bool skipVersionCheck) {
  if (old == null) return 'install';
  if (skipVersionCheck) {
    // 桌面「跳过版本检查」豁免；Mobile 无此入口（恒 false），判定折叠为放行
    return neu.id == old.id ? 'silent_update' : 'replace_with_migration';
  }
  if (old.id == neu.id) return 'silent_update';
  final sameFormat = old.format == neu.format;
  if (sameFormat) {
    final cmp = compareVersionsFallbackForTest(
      neu.version.isEmpty ? '0' : neu.version,
      old.version.isEmpty ? '0' : old.version,
    );
    if (cmp <= 0) return 'reject';
  }
  return 'replace_with_migration';
}

// —— stripInvisibleChars + trim 同名判定本地镜像（对齐
//    lib/src/plugin/plugin_provider.dart _invisibleChars） ——
final RegExp _invisibleChars = RegExp(
  '[\u200b-\u200f\u202a-\u202e\u2060\u2066-\u2069\ufeff\u00ad\u3164]',
);

bool namesakeMatchForTest(String stored, String incoming) {
  String norm(String s) => s.replaceAll(_invisibleChars, '').trim();
  return norm(stored) == norm(incoming);
}

void main() {
  group('移动端同名替换护栏与 Core fixture 一致（plugin_update_guard.json）', () {
    test('护栏分支向量逐条一致', () {
      for (final v in fixture['vectors'] as List) {
        final old = v['old'] == null
            ? null
            : GuardMeta.fromJson(
                Map<String, dynamic>.from(v['old'] as Map<String, dynamic>),
              );
        final neu = GuardMeta.fromJson(
          Map<String, dynamic>.from(v['new'] as Map<String, dynamic>),
        );
        expect(
          guardDecision(old, neu, v['skip_version_check'] as bool),
          v['expected'] as String,
          reason:
              '${old?.id ?? 'null'} → ${neu.id} skip=${v['skip_version_check']}',
        );
      }
    });

    test('同名判定向量：stripInvisibleChars+trim 归一', () {
      for (final v in fixture['namesake_vectors'] as List) {
        expect(
          namesakeMatchForTest(
            v['stored_name'] as String,
            v['incoming_name'] as String,
          ),
          v['expected'] as bool,
          reason: 'stored=${v['stored_name']} incoming=${v['incoming_name']}',
        );
      }
    });
  });
}
