// ignore_for_file: avoid_dynamic_calls
// 兼容动态 JSON fixture 的回归测试，字段读取走动态访问。
// Core 防漂移同步测试：移动端 Dart fallback 常量 vs Core 生成的 fixture。
// fixture 来源：XianYu-Music-Core/tests/fixtures/quality_ladder.json 与
// version_vectors.json（cargo test --test core_fixtures 生成）。
// 再生成命令见 fixture 内 regenerate 字段；Core 侧变更后需重新生成并复制
// 到本目录（test/fixtures/core/）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_client_shared/plugin_quality_rules.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_engine.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_updates.dart';

// flutter test 默认以包根为 cwd；用 Directory.current 兜底。
Map<String, dynamic> loadFixture(String name) {
  var file = File('test/fixtures/core/$name');
  if (!file.existsSync()) {
    file = File('fixtures/core/$name');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

final quality = loadFixture('quality_ladder.json');
final version = loadFixture('version_vectors.json');
final failurePolicy = loadFixture('failure_ledger_policy.json');

void main() {
  group('Dart fallback 表与 Core fixture 一致（quality_ladder.json）', () {
    test('梯子顺序一致', () {
      final ladder = (quality['ladder'] as List).cast<String>();
      expect(pluginQualityLadderFallback, ladder);
    });

    test('别名表逐键一致', () {
      final aliases = (quality['aliases'] as List)
          .map((e) => (e as List).cast<String>())
          .toList();
      expect(aliases, isNotEmpty);
      expect(pluginQualityAliasesFallback.length, aliases.length);
      for (final pair in aliases) {
        expect(
          pluginQualityAliasesFallback[pair[0]],
          pair[1],
          reason: 'alias ${pair[0]}',
        );
      }
    });

    test('MF 档位顺序一致', () {
      expect(pluginQualityAliasesFallback.length, greaterThan(0));
      final mfOrder = (quality['mf_quality_order'] as List).cast<String>();
      expect(mfOrder, ['low', 'standard', 'high', 'super']);
    });

    test('Baka legacy 降级映射一致', () {
      for (final pair in (quality['baka_legacy'] as List).map(
        (e) => (e as List).cast<String>(),
      )) {
        expect(
          pluginQualityBakaLegacy[pair[0]],
          pair[1],
          reason: 'legacy ${pair[0]}',
        );
      }
    });
  });

  group('Dart fallback 版本比较与 Core fixture 一致（version_vectors.json）', () {
    test('向量逐条一致', () {
      for (final v in version['vectors'] as List) {
        final a = v['a'] as String;
        final b = v['b'] as String;
        final expected = v['expected'] as String;
        final got = compareVersionsFallbackForTest(a, b);
        final want = expected == 'less'
            ? -1
            : expected == 'greater'
            ? 1
            : 0;
        expect(got, want, reason: '$a vs $b');
      }
    });
  });

  group('插件失败熔断 TTL 与 Core fixture 一致（failure_ledger_policy.json）', () {
    Map<String, dynamic> ruleOf(String cls) =>
        ((failurePolicy['ttl'] as Map<String, dynamic>)[cls]
                as Map<String, dynamic>)
            .cast<String, dynamic>();

    test('固定档 TTL 一致', () {
      expect(
        pluginFailureLedgerDeterministicBanTtl.inSeconds,
        ruleOf('deterministic')['base'],
      );
      expect(
        pluginFailureLedgerCapabilityBanTtl.inSeconds,
        ruleOf('capability')['base'],
      );
    });

    test('Auth 熔断参数一致（base/threshold/cap）', () {
      final auth = ruleOf('auth');
      expect(pluginFailureLedgerAuthBanTtlBase.inSeconds, auth['base']);
      expect(pluginFailureLedgerAuthBanThreshold, auth['threshold']);
      // 行为变化点：上限统一为 600s（原 5min，Mobile 持久档 10min 映射）。
      expect(pluginFailureLedgerAuthBanTtlMax.inSeconds, auth['cap']);
    });

    test('Auth 递增向量逐条一致（Core ban_ttl）', () {
      for (final v in failurePolicy['ttl_vectors'] as List) {
        if ((v as Map)['class'] != 'auth') continue;
        expect(
          pluginFailureAuthBanTtlFor(
            v['consecutive_failures'] as int,
          ).inSeconds,
          v['expected'],
          reason: 'streak=${v['consecutive_failures']}',
        );
      }
    });
  });
}
