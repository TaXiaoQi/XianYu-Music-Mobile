// XYW1 链路帧协议防漂移测试：Dart protocol.dart vs Core 生成的 fixture。
// fixture 来源：XianYu-Music-Core/tests/fixtures/link_frames.json
// （cargo test --test core_fixtures 生成；src/link_protocol.rs 为单点实现）。
// 再生成后需同步复制到 Mobile test/fixtures/ 与 Watch test/fixtures/。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/watch_link/protocol.dart';

Uint8List hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String bytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Map<String, dynamic> loadFixture() {
  var file = File('test/fixtures/link_frames.json');
  if (!file.existsSync()) {
    file = File('../XianYu-Music-Core/tests/fixtures/link_frames.json');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  final fixture = loadFixture();
  final vectors = (fixture['vectors'] as List).cast<Map<String, dynamic>>();

  List<LinkMessage> feedFrames(
    FrameDecoder decoder,
    List<Uint8List> frames,
    String feedMode,
  ) {
    final out = <LinkMessage>[];
    if (feedMode == 'bytes') {
      for (final f in frames) {
        for (final b in f) {
          out.addAll(decoder.feed([b]));
        }
      }
    } else {
      final all = BytesBuffer();
      for (final f in frames) {
        all.add(f);
      }
      out.addAll(decoder.feed(all.asBytes()));
    }
    return out;
  }

  group('encode 向量：Dart encodeFrames 与 Core 字节级一致', () {
    for (final v in vectors.where((v) => v['mode'] == 'encode')) {
      test(v['name'] as String, () {
        final msg = LinkMessage(
          v['type'] as int,
          jsonDecode(v['message_json'] as String) as Map<String, dynamic>,
        );
        final seq = v['seq'] as int;
        final got = encodeFrames(msg, nextSeq: () => seq);
        expect(
          got.map(bytesToHex).toList(),
          (v['frames_hex'] as List)
              .map((h) => (h as String).toLowerCase())
              .toList(),
        );
      });
    }
  });

  group('decode 向量：Dart FrameDecoder 与 Core 解码结果一致', () {
    for (final v in vectors.where((v) => v['mode'] == 'decode')) {
      test('${v['name']}（${v['note']}）', () {
        final frames = (v['frames_hex'] as List)
            .map((h) => hexToBytes(h as String))
            .toList();
        final out = feedFrames(FrameDecoder(), frames, v['feed'] as String);
        final expected = v['expected'];
        if (expected == null) {
          expect(out, isEmpty, reason: '${v['name']} 应无解码输出');
        } else {
          expect(
            out.length,
            (expected as List).length,
            reason: '${v['name']} 输出条数',
          );
          for (var i = 0; i < out.length; i++) {
            final want = expected[i] as Map<String, dynamic>;
            expect(out[i].type, want['type'], reason: '${v['name']} #$i type');
            expect(
              out[i].payload,
              want['payload'],
              reason: '${v['name']} #$i payload',
            );
          }
        }
        // 每条向量同时用逐字节喂入复跑一遍，保证缓冲逻辑一致。
        final byBytes = feedFrames(FrameDecoder(), frames, 'bytes');
        expect(byBytes.length, out.length, reason: '${v['name']} 逐字节喂入');
      });
    }
  });

  test('fixture 向量数量健全性', () {
    expect(vectors.length, greaterThanOrEqualTo(12));
  });
}
