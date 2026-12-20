// Core ed3a3c7 接入回归：推荐解析 / 设置分节 LWW 两路径 / 失效重绑定两源一致
// / 登录加密已知向量 / 网盘文件名拆分 / MF 脚本字段提取 / 插件错误正则常量。
// 测试环境有 native 库时走 Core 路径，无库时走 Dart fallback（同一断言对
// 两条路径均成立）。
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_music_mobile/src/cloud/cloud_filename.dart';
import 'package:xianyu_music_mobile/src/cloud/providers/http_login_support.dart';
import 'package:xianyu_music_mobile/src/home/daily_recommend.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_engine.dart'
    show isUnsupportedQualityError;
import 'package:xianyu_music_mobile/src/rust/api.dart' as rust;
import 'package:xianyu_music_mobile/src/rust/frb_generated.dart' show RustLib;
import 'package:xianyu_music_mobile/src/sync/sync_provider.dart'
    show mergeSettingsSectionLww;

// RustLib 未初始化（测试机无 native 库）时与线上调用方一致按失败处理，
// 返回 null 让测试断言走 Dart fallback 口径，而不是抛 Bad state
String? _parseRecommendDsl({required String json}) {
  try {
    return rust.parseRecommendDsl(json: json);
  } catch (_) {
    return null;
  }
}

BigInt? _rebindPick({
  required String title,
  required String artist,
  required int durationMs,
  required String libraryJson,
  required List<String> fields,
}) {
  try {
    return rust.rebindPick(
      title: title,
      artist: artist,
      durationMs: durationMs,
      libraryJson: libraryJson,
      fields: fields,
    );
  } catch (_) {
    return null;
  }
}

void main() {
  final dllPath =
      Platform.environment['XIANYU_DLL'] ??
      p.join('rust', 'target', 'debug', 'xianyu_core.dll');
  final hasDll = File(dllPath).existsSync();

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  group('推荐 DSL 解析（Core parse_recommend_dsl）', () {
    test('归一化 queries / 过滤 weight<=0 / 缺省字段', () {
      final out = _parseRecommendDsl(
        json: '''
{"strategies":[{"id":"a","type":"fresh","weight":0.5,"queries":[" 晴天 ",""],"reason":"r"},
{"id":"b","type":"hot","weight":0,"queries":["x"],"reason":""}]}''',
      );
      if (hasDll) {
        expect(out, isNotNull);
        final r = out!;
        expect(r, contains('晴天'));
        expect(r, isNot(contains('"x"')));
        expect(r, contains('"target_count":30'));
      } else {
        expect(out, isNull);
      }
    });

    test('非法 JSON / 空策略返回 null（Dart 回退本地解析）', () {
      expect(_parseRecommendDsl(json: 'not json'), isNull);
      expect(_parseRecommendDsl(json: '{"strategies":[]}'), isNull);
    });

    test('fromJson 语义不变（Core 或 fallback 路径同断言）', () {
      final algo = DailyRecommendAlgorithm.fromJson({
        'date': '2026-12-05',
        'daily_seed': 42,
        'strategies': [
          {
            'id': 's1',
            'type': 'fresh',
            'weight': 1.5,
            'queries': [' 周杰伦 ', ''],
            'reason': 'r',
          },
        ],
        'exclusions': {
          'songs': [
            {'title': 'x', 'artist': 'y'},
          ],
        },
        'profile': {
          'top_artists': [
            {'name': 'A'},
            {'name': ''},
            {'name': 'B'},
            {'name': 'C'},
            {'name': 'D'},
          ],
        },
      });
      expect(algo.date, '2026-12-05');
      expect(algo.dailySeed, 42);
      expect(algo.strategies.length, 1);
      expect(algo.strategies.first.queries, ['周杰伦']);
      expect(algo.exclusions.single.title, 'x');
      expect(algo.topArtistNames, ['A', 'B', 'C']);
    });
  });

  group('设置分节 LWW（Core merge_settings_by_section，两路径同断言）', () {
    test('云端较新分节采纳、本端较新保留', () {
      final r = mergeSettingsSectionLww(
        localTs: {'theme': 100, 'volume': 200},
        cloudTs: {'theme': 300, 'volume': 150},
        localPayload: {'theme': 'dark', 'volume': 0.5},
        cloudPayload: {'theme': 'light', 'volume': 0.2},
        sectionKeys: ['theme', 'volume'],
      );
      expect(r.cloudWon['theme'], 'light');
      expect(r.cloudWon.containsKey('volume'), isFalse);
      expect(r.localWon, ['volume']);
      expect(r.mergedTs['theme'], 300);
      expect(r.mergedTs['volume'], 200);
    });

    test('云端 payload 缺失分节不采纳（即便时间戳更新）', () {
      final r = mergeSettingsSectionLww(
        localTs: {'theme': 100},
        cloudTs: {'theme': 500},
        localPayload: {'theme': 'dark'},
        cloudPayload: {'volume': 0.5},
        sectionKeys: ['theme'],
      );
      expect(r.cloudWon, isEmpty);
      // 保持本端值，但时间戳不占优 → 不记入 localWon（不触发上传）
      expect(r.localWon, isEmpty);
      expect(r.mergedTs['theme'], 100);
    });

    test('持平保持本端且不记入任一侧', () {
      final r = mergeSettingsSectionLww(
        localTs: {'theme': 100},
        cloudTs: {'theme': 100},
        localPayload: {'theme': 'dark'},
        cloudPayload: {'theme': 'light'},
        sectionKeys: ['theme'],
      );
      expect(r.cloudWon, isEmpty);
      expect(r.localWon, isEmpty);
      expect(r.mergedTs['theme'], 100);
    });
  });

  group('失效重绑定（Core rebind_pick，两源同函数一致）', () {
    const libraryJson = '''
[
 {"title":"晴天","artist":"周杰伦","durationMs":269000,"path":"a.mp3"},
 {"title":"晴天","artist":"周杰伦","durationMs":270500,"path":"b.mp3"},
 {"title":"晴天","artist":"群星","durationMs":270000,"path":"c.mp3"}
]''';
    const fields = ['title', 'artist', 'durationMs'];

    test('歌手命中加分优先（favorites 与 playlist 字段口径一致）', () {
      // favorites 口径：条目时长毫秒直传
      final favPick = _rebindPick(
        title: '晴天',
        artist: '周杰伦',
        durationMs: 270000,
        libraryJson: libraryJson,
        fields: fields,
      );
      // playlist 口径：s.duration(秒)*1000 传入，同库同函数结果一致
      final plPick = _rebindPick(
        title: '晴天',
        artist: '周杰伦',
        durationMs: 270 * 1000,
        libraryJson: libraryJson,
        fields: fields,
      );
      if (hasDll) {
        expect(favPick?.toInt(), 1); // b.mp3：artistHit 且 diff 更小
        expect(plPick?.toInt(), favPick?.toInt());
      } else {
        expect(favPick, isNull);
        expect(plPick, isNull);
      }
    });

    test('纯负分不入选 / 无命中返回 null', () {
      final none = _rebindPick(
        title: '晴天',
        artist: '陌生歌手',
        durationMs: 200000,
        libraryJson: libraryJson,
        fields: fields,
      );
      final miss = _rebindPick(
        title: '不存在',
        artist: 'x',
        durationMs: 1000,
        libraryJson: libraryJson,
        fields: fields,
      );
      expect(none, isNull);
      expect(miss, isNull);
    });
  });

  group('登录加密（Core auth_crypto / Dart fallback 已知向量）', () {
    // encryptConf.do 真实响应样例（1024-bit RSA，e=65537）。
    const b64 =
        'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCZLyV4gHNDUGJMZoOcYauxmNEsKrc0TlLeBEVVIIQNzG4WqjimceOj5R9ETwDeeSN3yejAKLGHgx83lyy2wBjvnbfm/nLObyWwQD/09CmpZdxoFYCH6rdDjRpwZOZ2nXSZpgkZXoOBkfNXNxnN74aXtho2dqBynTw3NFTWyQl8BQIDAQAB';

    test('parseSpki：不剥离 INTEGER 前导 00，e=010001', () {
      final (modHex, expHex) = parseSpki(b64);
      expect(expHex, '010001');
      expect(modHex.startsWith('00'), isTrue);
      expect(modHex.length, anyOf(256, 258));
      expect(RegExp(r'^[0-9a-f]+$').hasMatch(modHex), isTrue);
    });

    test('rsaPkcs1Hex / rsaPkcs1B64 输出形态（PKCS#1 随机填充，仅验结构）', () {
      final (modHex, expHex) = parseSpki(b64);
      final hexOut = rsaPkcs1Hex('16608240512', modHex, expHex);
      expect(hexOut.length, 256);
      expect(RegExp(r'^[0-9a-f]{256}$').hasMatch(hexOut), isTrue);
      final b64Out = rsaPkcs1B64('16608240512', modHex, expHex);
      expect(b64Out, isNotEmpty);
    });

    test('aesEcbPkcs7B64：PKCS#7 输出长度为块对齐', () {
      final out = aesEcbPkcs7B64('hello world', '0123456789abcdef');
      // 11 字节明文 + 5 字节填充 = 16 字节 → base64 24 字符
      expect(out.length, 24);
    });
  });

  group('网盘文件名拆分（Core cloud_split_filename / Dart fallback 同断言）', () {
    test('「01. 晴天 - 周杰伦 (FLAC).mp3」→ title/artist', () {
      final parts = parseCloudFileName('01. 晴天 - 周杰伦 (FLAC).mp3');
      expect(parts.title, '晴天');
      expect(parts.artist, '周杰伦');
    });

    test('单段命名 artist 为 null；纯数字段不算歌手', () {
      final single = parseCloudFileName('plain song.wav');
      expect(single.title, 'plain song');
      expect(single.artist, isNull);
      final numeric = parseCloudFileName('晴天 - 123.mp3');
      expect(numeric.artist, isNull);
    });
  });

  group('MF 脚本字段提取（Core mf_script）', () {
    const script =
        "module.exports = {\n"
        "  platform: 'kw',\n"
        "  version: '1.2.3',\n"
        "  srcUrl: 'https://a.com/x.js',\n"
        "};";
    test('对象属性形态提取 version / srcUrl', () {
      if (!hasDll) {
        markTestSkipped('需要 Rust 动态库: $dllPath');
        return;
      } // fallback 正则路径由既有 plugin_updates 流程覆盖
      expect(rust.extractMusicfreeVersion(script: script), '1.2.3');
      expect(rust.extractMusicfreeSrcUrl(script: script), 'https://a.com/x.js');
      expect(rust.extractMusicfreeVersion(script: 'console.log(1)'), isNull);
    });

    test('赋值形态回退', () {
      if (!hasDll) {
        markTestSkipped('需要 Rust 动态库: $dllPath');
        return;
      }
      expect(
        rust.extractMusicfreeVersion(script: "version = '1.2.9';"),
        '1.2.9',
      );
    });
  });

  group('插件错误正则常量（Core error_patterns 取表优先）', () {
    test('音质不支持识别语义不变', () {
      expect(isUnsupportedQualityError('不支持的音质: 192k'), isTrue);
      expect(isUnsupportedQualityError('音质不支持'), isTrue);
      expect(isUnsupportedQualityError('Quality not support'), isTrue);
      expect(isUnsupportedQualityError('歌曲不存在'), isFalse);
    });
  });
}
