import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_music_mobile/src/rust/api.dart' as rust_api;
import 'package:xianyu_music_mobile/src/rust/frb_generated.dart' show RustLib;

// ==================== mf 原生音质候选：Rust Core 与 Dart 回退实现一致性 ====================
// Core mf_native_candidates（c91c401，对齐 Mobile plugin_engine_quality.dart
// 的 _pluginMusicFreeNativeCandidates）：无损档位后插 super；declared_keys 非空时
// 候选先归一再比对声明键；declared_keys 为空时取首个候选。
// 本文件用 Dart 参考实现（照抄 plugin_engine_quality.dart 回退算法）逐用例对照。

final dllPath =
    Platform.environment['XIANYU_DLL'] ??
    p.join('rust', 'target', 'debug', 'xianyu_core.dll');
final hasDll = File(dllPath).existsSync();

const ladder = [
  'mgg',
  '128k',
  '192k',
  '320k',
  'flac',
  'flac24bit',
  'hires',
  'vinyl',
  'dolby',
  'dts',
  'atmos',
  'atmos_plus',
  'atmos_pro',
  'master',
];

const aliases = {
  '96k': 'mgg',
  'ogg96': 'mgg',
  'mgg': 'mgg',
  '128': '128k',
  '128k': '128k',
  '192': '192k',
  '192k': '192k',
  'ogg192': '192k',
  '320': '320k',
  '320k': '320k',
  'ogg320': '320k',
  'exhigh': '320k',
  'flac': 'flac',
  'sq': 'flac',
  'super': 'flac',
  'lossless': 'flac',
  'flac24': 'flac24bit',
  '24bit': 'flac24bit',
  '24bits': 'flac24bit',
  '24_bit': 'flac24bit',
  'flac24bit': 'flac24bit',
  'hires': 'hires',
  'hi-res': 'hires',
  'hi_res': 'hires',
  'hr': 'hires',
  'vinyl': 'vinyl',
  'dolby': 'dolby',
  'dts': 'dts',
  'atmos': 'atmos',
  'galaxy': 'atmos',
  'atmosplus': 'atmos_plus',
  'atmos_plus': 'atmos_plus',
  'atmos+': 'atmos_plus',
  'galaxy51': 'atmos_plus',
  'atmospro': 'atmos_pro',
  'atmos_pro': 'atmos_pro',
  'galaxy916': 'atmos_pro',
  'master': 'master',
};

String? normalizeKey(dynamic raw) {
  if (raw is! String) return null;
  final normalized = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('-', '_');
  if (normalized.isEmpty) return null;
  return ladder.contains(normalized) ? normalized : aliases[normalized];
}

String keyToPluginString(String q) => q == 'mgg' ? '96k' : q;

bool isLossless(String q) => ladder.indexOf(q) >= ladder.indexOf('flac');

/// 照抄 plugin_engine_quality.dart 的 Dart 回退实现
List<String> dartReference(
  String preferred,
  String fallback,
  Set<String> declaredKeys,
) {
  final ladderDesc = ladder.reversed.toList();
  final candidates = <String>[];
  final seen = <String>{};
  void add(String qk) {
    final pluginQ = keyToPluginString(qk);
    if (seen.add(pluginQ)) candidates.add(pluginQ);
    if (isLossless(qk) && seen.add('super')) candidates.add('super');
  }

  if (fallback == 'pause') {
    add(preferred);
  } else if (fallback == 'higher') {
    final start = ladder.indexOf(preferred);
    if (start >= 0) {
      for (var i = start; i < ladder.length; i++) {
        add(ladder[i]);
      }
    } else {
      add(preferred);
    }
  } else {
    final start = ladderDesc.indexOf(preferred);
    if (start >= 0) {
      for (var i = start; i < ladderDesc.length; i++) {
        add(ladderDesc[i]);
      }
    } else {
      add(preferred);
    }
  }

  if (declaredKeys.isNotEmpty) {
    final filtered = candidates.where((c) {
      final norm = normalizeKey(c);
      return norm != null && declaredKeys.contains(norm);
    }).toList();
    if (filtered.isNotEmpty) return filtered;
  }
  return candidates.take(1).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  test('Rust Core 与 Dart 回退实现逐用例一致', () async {
    if (!hasDll) {
      markTestSkipped('需要 Rust 动态库: $dllPath');
      return;
    }
    const cases = <(String, String, Set<String>)>[
      ('flac', 'pause', {}),
      ('mgg', 'lower', {}),
      ('mgg', 'lower', {'mgg'}),
      ('192k', 'higher', {'flac'}),
      ('mgg', 'higher', {'mgg', '128k'}),
      ('320k', 'higher', {'nosuch'}),
      ('weird', 'lower', {}),
      ('master', 'lower', {'master', 'flac'}),
      ('flac24bit', 'lower', {'flac24bit', '128k'}),
      ('atmos_pro', 'higher', {}),
      ('mgg', 'unknown-policy', {}),
    ];
    for (final (preferred, policy, declared) in cases) {
      final rust = await rust_api.mfNativeCandidates(
        preferred: preferred,
        policy: policy,
        declaredKeys: declared.toList(),
      );
      final dart = dartReference(preferred, policy, declared);
      expect(
        rust,
        dart,
        reason: 'preferred=$preferred policy=$policy declared=$declared',
      );
    }
  });

  test('Core 语义锚点：无损后插 super / 声明键归一过滤 / 空声明键取首个候选', () async {
    if (!hasDll) {
      markTestSkipped('需要 Rust 动态库: $dllPath');
      return;
    }
    // 无损档位后插 super：pause + declared 命中（super 归一为 flac）时可见
    expect(
      await rust_api.mfNativeCandidates(
        preferred: 'flac',
        policy: 'pause',
        declaredKeys: const ['flac', 'super'],
      ),
      ['flac', 'super'],
    );
    // 空声明键 → take(1)，super 被裁掉
    expect(
      await rust_api.mfNativeCandidates(
        preferred: 'mgg',
        policy: 'higher',
        declaredKeys: const [],
      ),
      ['96k'],
    );
    // 声明键过滤前先归一（96k → mgg）
    expect(
      await rust_api.mfNativeCandidates(
        preferred: 'mgg',
        policy: 'lower',
        declaredKeys: const ['mgg'],
      ),
      ['96k'],
    );
    // 声明键全不命中时取首个候选
    expect(
      await rust_api.mfNativeCandidates(
        preferred: '320k',
        policy: 'higher',
        declaredKeys: const ['nosuch'],
      ),
      ['320k'],
    );
  });
}
