// 需要在优化前后分别运行同一脚本（通过 XIANYU_DLL 指向同一基线 release DLL）：
// XIANYU_DLL=E:\...\xianyu_core.dll flutter test test/perf/text_ffi_benchmark_test.dart --reporter expanded
import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/text_match.dart';
import 'package:xianyu_music_mobile/src/core/text_norm.dart';
import 'package:xianyu_music_mobile/src/player/player_provider.dart';
import 'package:xianyu_music_mobile/src/rust/frb_generated.dart' show RustLib;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dll = Platform.environment['XIANYU_DLL'];
  test(
    'text normalization FFI hot path benchmark',
    () async {
      await RustLib.init(externalLibrary: ExternalLibrary.open(dll!));

    final titles = <String>[
      for (var i = 0; i < 4000; i++)
        [
          '  晴天 (Live 现场版) #$i  ',
          'Jay Chou - 七里香【珍藏版】_$i',
          'A・B～C！Hello, World. $i',
          '  未闭合 (括号 $i',
          '歌名【特别版】（Remix）$i',
          '  Solo / Feat. Someone $i',
          '',
          '   ',
          'ABC-def_GHI $i',
        ][i % 9],
    ];
    final artists = <String>[
      for (var i = 0; i < titles.length; i++)
        ['周杰伦 / 费玉清', 'A、B&C,D', '  Solo  ', 'Taylor & Swift', ''][i % 5],
    ];

    // 预热
    for (var i = 0; i < titles.length; i++) {
      simpleMatchNorm(titles[i]);
      looseMatchNormText(titles[i]);
      looseMatchContainsText(titles[i], titles[(i + 1) % titles.length]);
      PlayerNotifier.normSongText(titles[i]);
      PlayerNotifier.firstArtistOf(artists[i]);
      PlayerNotifier.matchOnlineTitle(titles[i], titles[(i + 3) % titles.length]);
    }

    double bench(String name, void Function() fn, int items) {
      final runs = <double>[];
      for (var r = 0; r < 5; r++) {
        final sw = Stopwatch()..start();
        fn();
        sw.stop();
        runs.add(sw.elapsedMicroseconds / 1000.0);
      }
      runs.sort();
      final metric = <String, Object?>{
        'scenario': name,
        'items_per_call_batch': items,
        'median_ms': runs[2],
        'all_runs_ms': runs,
      };
      // ignore: avoid_print
      print('PERF_METRIC ${jsonEncode(metric)}');
      return runs[2];
    }

    // 差分等价验证：Dart 纯计算结果对照 release DLL 内 Core 的 Rust 真值
    // ignore: invalid_use_of_internal_member
    final api = RustLib.instance.api;
    final tricky = [
      ...titles,
      '  ABC\u0085def  ',
      '  ABC\uFEFFdef  ',
      '未闭合(左括号 [方括号 【中括号】尾巴',
      'A((嵌套)括号)B【甲(乙)丙】',
      'ab', 'abc', 'ab😀', 'a😀b😀c', '', '   ', '（）',
    ];
    for (final s in tricky) {
      expect(simpleMatchNorm(s), api.crateApiSimpleNorm(text: s), reason: 'simple: $s');
      expect(looseMatchNormText(s), api.crateApiLooseNorm(text: s), reason: 'loose: $s');
      expect(PlayerNotifier.normSongText(s), api.crateApiStrongNorm(text: s), reason: 'strong: $s');
      expect(PlayerNotifier.firstArtistOf(s), api.crateApiFirstArtist(artist: s), reason: 'artist: $s');
      for (final t in tricky.take(20)) {
        expect(looseMatchContainsText(s, t), api.crateApiLooseContains(a: s, b: t), reason: 'contains: $s / $t');
      }
    }

    // checksum 验证优化前后在相同语料上的输出完全一致
    var checksum = 0;
    for (var i = 0; i < titles.length; i++) {
      final mix =
          checksum * 31 +
          simpleMatchNorm(titles[i]).hashCode +
          looseMatchNormText(titles[i]).hashCode +
          PlayerNotifier.normSongText(titles[i]).hashCode +
          PlayerNotifier.firstArtistOf(artists[i]).hashCode +
          (looseMatchContainsText(titles[i], titles[(i + 1) % titles.length])
              ? 1
              : 0) +
          (PlayerNotifier.matchOnlineTitle(
                      titles[i],
                      titles[(i + 3) % titles.length],
                    )
                    ? 2
                    : 0);
      checksum = (mix & 0x3fffffff).toInt();
    }

    bench('simpleMatchNorm_4000', () {
      for (final t in titles) {
        simpleMatchNorm(t);
      }
    }, titles.length);

    bench('looseMatchNormText_4000', () {
      for (final t in titles) {
        looseMatchNormText(t);
      }
    }, titles.length);

    bench('normSongText_4000', () {
      for (final t in titles) {
        PlayerNotifier.normSongText(t);
      }
    }, titles.length);

    bench('firstArtistOf_4000', () {
      for (final a in artists) {
        PlayerNotifier.firstArtistOf(a);
      }
    }, artists.length);

    bench('looseMatchContainsText_4000_pairs', () {
      for (var i = 0; i < titles.length; i++) {
        looseMatchContainsText(titles[i], titles[(i + 1) % titles.length]);
      }
    }, titles.length);

    bench('matchOnlineTitle_4000_pairs', () {
      for (var i = 0; i < titles.length; i++) {
        PlayerNotifier.matchOnlineTitle(
          titles[i],
          titles[(i + 3) % titles.length],
        );
      }
    }, titles.length);

    // ignore: avoid_print
    print('PERF_CHECKSUM $checksum');
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: dll == null ? '基线对照基准：需设置 XIANYU_DLL 指向基线 release DLL 后运行' : false,
  );
}
