import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_music_mobile/src/core/app_paths.dart';
import 'package:xianyu_music_mobile/src/core/cover_index_service.dart';
import 'package:xianyu_music_mobile/src/core/network_cover_store.dart';
import 'package:xianyu_music_mobile/src/library/library_bundle_codec.dart';
import 'package:xianyu_music_mobile/src/library/library_provider.dart';
import 'package:xianyu_music_mobile/src/ui/cover_image.dart';

void _addU32(BytesBuilder builder, int value) {
  final data = ByteData(4)..setUint32(0, value, Endian.little);
  builder.add(data.buffer.asUint8List());
}

void _addU64(BytesBuilder builder, int value) {
  final data = ByteData(8)..setUint64(0, value, Endian.little);
  builder.add(data.buffer.asUint8List());
}

Uint8List _encodeSnapshot(List<String> parts, String hash) {
  final b = BytesBuilder();
  b.add(const <int>[0x58, 0x59, 0x4C, 0x49, 0x42, 0x53, 0x30, 0x31]);
  _addU32(b, 1);
  final hashBytes = utf8.encode(hash);
  _addU32(b, hashBytes.length);
  b.add(hashBytes);
  for (final part in parts) {
    final bytes = utf8.encode(part);
    _addU64(b, bytes.length);
    b.add(bytes);
  }
  return b.toBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CoverIndexService.instance.debugReset();
    NetworkCoverStore.instance.debugReset();
    AppPaths.resetForTesting();
  });

  testWidgets('封面索引：同步查表命中零 FFI，未命中同帧合并为一次批量解析', (tester) async {
    AppPaths.seedForTesting(rootDir: '/tmp/xianyu_cover_index_test');
    var initCalls = 0;
    var prewarmCalls = 0;
    List<String> lastBatch = const <String>[];
    CoverIndexService.debugInitFn = (_, _) async {
      initCalls++;
    };
    CoverIndexService.debugLookupFn = (_, song, hq) {
      if (song == '/known_thumb.jpg') {
        return hq ? null : '/cache/known_thumb.jpg';
      }
      if (song == '/known_missing.jpg') return '';
      return null;
    };
    CoverIndexService.debugPrewarmFn = (_, paths) async {
      prewarmCalls++;
      lastBatch = paths;
      return [
        for (final song in paths)
          if (song == '/b.mp3')
            '$song\u001f/cache/b_thumb.jpg'
          else
            '$song\u001f',
      ];
    };
    CoverIndexService.debugMarkRustReady();
    await CoverIndexService.instance.warmUp();
    expect(CoverIndexService.instance.ready, isTrue);
    expect(initCalls, 1);
    expect(CoverIndexService.instance.warmUp, returnsNormally);

    expect(
      CoverIndexService.instance.lookupSync(
        '/known_thumb.jpg',
        highQuality: false,
      ),
      '/cache/known_thumb.jpg',
    );
    expect(
      CoverIndexService.instance.lookupSync(
        '/known_missing.jpg',
        highQuality: false,
      ),
      '',
    );
    expect(
      CoverIndexService.instance.lookupSync(
        '/known_thumb.jpg',
        highQuality: true,
      ),
      isNull,
    );

    final nb = CoverIndexService.instance.requestThumb('/b.mp3');
    final nc = CoverIndexService.instance.requestThumb('/c.mp3');
    final nbAgain = CoverIndexService.instance.requestThumb('/b.mp3');
    expect(identical(nb, nbAgain), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump();

    expect(prewarmCalls, 1);
    expect(lastBatch, containsAll(<String>['/b.mp3', '/c.mp3']));
    expect(lastBatch.length, 2);
    expect(nb.value, '/cache/b_thumb.jpg');
    expect(nc.value, '');
  });

  testWidgets('CoverImage：封面索引已热时首帧直接绘制，0 FFI/0 异步路径', (tester) async {
    final bytes = <int>[
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x48,
      0x44,
      0x52,
      0x00,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x08,
      0x06,
      0x00,
      0x00,
      0x00,
      0x1F,
      0x15,
      0xC4,
      0x89,
      0x00,
      0x00,
      0x00,
      0x0A,
      0x49,
      0x44,
      0x41,
      0x54,
      0x78,
      0x9C,
      0x63,
      0x00,
      0x01,
      0x00,
      0x00,
      0x05,
      0x00,
      0x01,
      0x0D,
      0x0A,
      0x2D,
      0xB4,
      0x00,
      0x00,
      0x00,
      0x00,
      0x49,
      0x45,
      0x4E,
      0x44,
      0xAE,
      0x42,
      0x60,
      0x82,
    ];
    final filePath = (await tester.runAsync(() async {
      final file = File(
        '${Directory.systemTemp.path}/cover_index_hit_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes);
      return file.path;
    }))!;

    AppPaths.seedForTesting(rootDir: '/tmp/xianyu_cover_image_test');
    var initCalls = 0;
    var prewarmCalls = 0;
    CoverIndexService.debugInitFn = (_, _) async => initCalls++;
    CoverIndexService.debugPrewarmFn = (_, _) async {
      prewarmCalls++;
      return const <String>[];
    };
    const song = '/songs/index_hit_only_98765.mp3';
    CoverIndexService.debugLookupFn = (_, s, hq) => s == song ? filePath : null;
    CoverIndexService.debugMarkRustReady();
    await CoverIndexService.instance.warmUp();

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CoverImage(songPath: song, width: 100, height: 100),
          ),
        ),
      ),
    );

    // 未经任何异步 pump 的首帧即已有 Image 且不是图标占位。
    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.music_note), findsNothing);
    expect(prewarmCalls, 0);
    expect(initCalls, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  test('曲库二进制快照：后台 isolate 解码五段模型与指纹，损坏拒绝', () async {
    final parts = <String>[
      '[{"path":"/m/1.flac","title":"One","artist":"A","album":"B","album_key":"k","duration":12,"format":"flac","cover_thumb_path":"/c/1.jpg","sample_rate":48000}]',
      '[{"path":"/m"}]',
      '[{"id":1,"name":"A","count":1}]',
      '[{"key":"k","name":"B","count":1,"artist":"A"}]',
      '[]',
    ];
    final bytes = _encodeSnapshot(parts, 'abc123');
    final data = await Isolate.run(() => decodeLibrarySnapshotBytes(bytes));
    expect(data.hash, 'abc123');
    final song = Song.fromJson(data.songs.single);
    expect(song.title, 'One');
    expect(song.sampleRate, 48000);
    expect(song.coverThumbPath, '/c/1.jpg');
    expect(data.folders, <String>['/m']);
    expect(data.artists.single['name'], 'A');
    expect(data.albums.single['key'], 'k');

    final badVersion = Uint8List.fromList(bytes);
    badVersion[8] = 9;
    expect(() => decodeLibrarySnapshotBytes(badVersion), throwsFormatException);
    expect(
      () => decodeLibrarySnapshotBytes(bytes.sublist(0, bytes.length - 3)),
      throwsA(isA<Object>()),
    );
  });

  test('网络封面持久映射：重启（重新 warmUp）后仍同步返回文件路径', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    NetworkCoverStore.instance.debugReset();
    await NetworkCoverStore.instance.warmUp();
    expect(NetworkCoverStore.instance.lookupSync('https://img/a.jpg'), isNull);
    NetworkCoverStore.instance.record('https://img/a.jpg', '/cache/img/a.jpg');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    NetworkCoverStore.instance.debugReset();
    await NetworkCoverStore.instance.warmUp();
    expect(
      NetworkCoverStore.instance.lookupSync('https://img/a.jpg'),
      '/cache/img/a.jpg',
    );

    NetworkCoverStore.instance.remove('https://img/a.jpg');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    NetworkCoverStore.instance.debugReset();
    await NetworkCoverStore.instance.warmUp();
    expect(NetworkCoverStore.instance.lookupSync('https://img/a.jpg'), isNull);
  });
}
