// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：Mobile SyncTrigger.markDirty 域标识 + auto_sync.dart
// 8s 防抖 vs Core 生成的 fixture（test/fixtures/core/sync_trigger_vectors.json）。
// Core 单点：XianYu-Music-Core src/sync/trigger_policy.rs（DirtySection /
// DIRTY_DEBOUNCE_SECS / sections_for_change）；参照 core_fixture_sync_test.dart 模式。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/sync/sync_trigger.dart';

Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final fixture = loadFixture('sync_trigger_vectors.json');

// Mobile 现状：markDirty 只使用三业务域（playlists/plugins/favorites）；
// SyncTrigger.settings 常量已定义但从未 markDirty（设置域仅走周期同步）。
const mobileDirtyFacingDomains = ['playlists', 'plugins', 'favorites'];

void main() {
  group('Mobile 同步触发面与 Core fixture 一致（sync_trigger_vectors.json）', () {
    test('域标识字符串与 SyncTrigger 常量一致', () {
      final domains = (fixture['domain_strings'] as List).cast<String>();
      expect(domains.take(3), [
        SyncTrigger.playlists,
        SyncTrigger.plugins,
        SyncTrigger.favorites,
      ]);
      expect(domains, contains(SyncTrigger.settings));
    });

    test('映射向量逐条一致：业务域变更命中 Mobile dirty 触发面', () {
      for (final v in fixture['vectors'] as List) {
        final kind = v['change_kind'] as String;
        final sections = (v['expected_sections'] as List).cast<String>();
        final isKnown = ![
          '',
          'playlists_changed',
          'PLAYLIST_ADDED',
        ].contains(kind);
        final isMobileDirtyFacing =
            kind.startsWith('playlist') ||
            kind.startsWith('plugin') ||
            kind.startsWith('favorite');
        expect(sections.length, isKnown ? 1 : 0, reason: kind);
        if (isMobileDirtyFacing) {
          // _syncDomains 按 markDirty 域分发；业务域必须落在触发面内
          expect(
            sections,
            everyElement(isIn(mobileDirtyDomainsSet)),
            reason: kind,
          );
        }
      }
    });

    test('8s 防抖常量锁：Core DIRTY_DEBOUNCE_SECS 与 auto_sync.dart 一致', () {
      expect(fixture['dirty_debounce_secs'], 8);
      final source = File('lib/src/sync/auto_sync.dart').readAsStringSync();
      expect(source, contains('Duration(seconds: 8)'));
    });

    test('端内 timer 调度 / 端上分叉记录不下沉', () {
      expect(
        (fixture['not_sunk'] as List).cast<String>(),
        contains(contains('端内 timer 调度')),
      );
      expect(
        (fixture['known_divergences'] as List).cast<String>(),
        contains(contains('_syncDomains 按域分发')),
      );
    });
  });
}

final mobileDirtyDomainsSet = mobileDirtyFacingDomains.toSet();

Matcher isIn(Set<String> set) => predicate<String>(set.contains, 'in $set');
