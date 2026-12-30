import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/pages/player/player_page.controls.cover.preview.dart';
import 'package:xianyu_music_mobile/src/player/player_provider.dart';
import 'package:xianyu_music_mobile/src/ui/cover_image.dart';

class _FakePlayerNotifier extends StateNotifier<PlaybackState>
    implements PlayerNotifier {
  _FakePlayerNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('LyricPreview 正常接收播放进度与播放态流更新不抛异常', (tester) async {
    final fake = _FakePlayerNotifier(
      const PlaybackState(isPlaying: true, position: 10),
    );
    final container = ProviderContainer(
      overrides: [playerProvider.overrideWith((ref) => fake)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: LyricPreview(current: null)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);

    fake.state = fake.state.copyWith(position: 11, isPlaying: false);
    await tester.pump();
    expect(tester.takeException(), isNull);

    fake.state = fake.state.copyWith(position: 12, isPlaying: true);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('关键回调与闭包不持有 widget ref.read（防 No ProviderScope 与灰屏）', () {
    String read(String p) => File(p).readAsStringSync();

    final mini = read('lib/src/widgets/mini_player_bar.dart');
    final tpStart = mini.indexOf('targetProvider: () =>');
    expect(tpStart, greaterThan(-1));
    final tpBlock = mini.substring(tpStart, tpStart + 140);
    expect(tpBlock.contains('ref.read'), isFalse);
    expect(tpBlock.contains('flyingCover.outboundTargetProvider'), isTrue);

    final preview = read(
      'lib/pages/player/player_page.controls.cover.preview.dart',
    );
    final syncStart = preview.indexOf('void _syncPreviewTicker() {');
    expect(syncStart, greaterThan(-1));
    final syncBlock = preview.substring(syncStart, syncStart + 360);
    expect(syncBlock.contains('ref.read('), isFalse);
    expect(syncBlock.contains('_container.read(playerProvider)'), isTrue);

    final fc = read('lib/src/widgets/flying_cover.dart');
    final anchorDisp = fc.indexOf('class _FlyingCoverAnchorState');
    final anchorDispFn = fc.indexOf('void dispose() {', anchorDisp);
    final disposeBlock = fc.substring(anchorDispFn, anchorDispFn + 360);
    expect(disposeBlock.contains('ref.read('), isFalse);
  });

  testWidgets('CoverImage 首帧同步使用已有 thumbPath，不回退图标占位', (tester) async {
    // 1x1 PNG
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
    final path = (await tester.runAsync(() async {
      final f = File(
        '${Directory.systemTemp.path}/cover_seed_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await f.writeAsBytes(bytes);
      return f.path;
    }))!;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CoverImage(
              songPath: '/nonexistent_song_file.mp3',
              thumbPath: path,
              width: 100,
              height: 100,
              highQuality: true,
              cacheWidth: 256,
            ),
          ),
        ),
      ),
    );
    // 首次 pump（未等待任何异步 File.exists）即已播种 thumb 并绘制图片。
    expect(find.byIcon(Icons.music_note), findsNothing);
    expect(find.byType(Image), findsOneWidget);

    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    imageCache.clear();
    imageCache.clearLiveImages();
    // Windows 下图片句柄可能延迟释放，临时文件清理失败不影响测试结果。
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  });
}
