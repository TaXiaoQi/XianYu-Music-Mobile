// 可重复运行的性能基准（优化前后运行同一脚本）：
// flutter test test/perf/mobile_perf_benchmark_test.dart --reporter expanded
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_music_mobile/pages/download/download_page.dart';
import 'package:xianyu_music_mobile/src/download/download_provider.dart';
import 'package:xianyu_music_mobile/src/favorites/favorites_provider.dart';
import 'package:xianyu_music_mobile/src/player/player_provider.dart';
import 'package:xianyu_music_mobile/src/core/db_path.dart';
import 'package:xianyu_music_mobile/src/ui/cover_image.dart';

class _FakeDownloadManager extends DownloadManager {
  _FakeDownloadManager(super.ref);

  void seed(DownloadState next) {
    state = next;
  }
}

void _printMetric(Map<String, Object?> m) {
  // ignore: avoid_print
  print('PERF_METRIC ${jsonEncode(m)}');
}

int? _measuredFallbackCacheWidth;
Uint8List? _lastThumbBytes;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('favorites contains hot lookup benchmark', () {
    SharedPreferences.setMockInitialValues({});
    const n = 12000;
    const queries = 30000;
    final entries = [
      for (var i = 0; i < n; i++)
        FavoriteEntry(
          path: 'file:///music/song_$i.flac',
          title: 'Song $i',
          artist: 'Artist ${i % 500}',
          album: '',
          addedAt: i,
        ),
    ];
    final state = FavoritesState(entries: entries, loading: false);
    final paths = [
      for (var i = 0; i < queries; i++)
        'file:///music/song_${(i * 7919) % (n + 2000)}.flac',
    ];
    // 预热 + 正确性抽样
    var hits = 0;
    for (var i = 0; i < 200; i++) {
      if (state.contains(paths[i])) hits++;
    }
    final runs = <double>[];
    for (var r = 0; r < 5; r++) {
      var h = 0;
      final sw = Stopwatch()..start();
      for (final p in paths) {
        if (state.contains(p)) h++;
      }
      sw.stop();
      hits = h;
      runs.add(sw.elapsedMicroseconds / 1000.0);
    }
    runs.sort();
    final medianMs = runs[runs.length ~/ 2];
    _printMetric({
      'scenario': 'favorites_contains',
      'entries': n,
      'queries': queries,
      'median_ms': medianMs,
      'all_runs_ms': runs,
      'hits': hits,
    });
    expect(hits, greaterThan(0));
  });

  testWidgets('download history eager vs lazy list benchmark', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final history = [
      for (var i = 0; i < 4000; i++)
        DownloadHistoryEntry(
          songPath: '/nonexistent_perf/song_$i.flac',
          filePath: '/nonexistent_perf/song_$i.flac',
          fileName: 'song_$i.flac',
          quality: 'flac',
          downloadedAt: i,
          title: 'Downloaded Song $i',
          artist: 'Artist',
        ),
    ];
    final container = ProviderContainer(
      overrides: [
        downloadProvider.overrideWith((ref) => _FakeDownloadManager(ref)),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: DownloadContent())),
      ),
    );
    await tester.pumpAndSettle();
    final manager =
        container.read(downloadProvider.notifier) as _FakeDownloadManager;

    final swBuild = Stopwatch()..start();
    manager.seed(DownloadState(history: history));
    await tester.pump();
    swBuild.stop();

    final listView = tester.widget<ListView>(find.byType(ListView));
    final delegate = listView.childrenDelegate;
    final prebuiltWidgets = delegate is SliverChildListDelegate
        ? delegate.children.length
        : 0;
    final mountedTiles = tester
        .widgetList(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_HistoryTile',
          ),
        )
        .length;

    // 模拟下载进度更新导致的 20 次整表重建，测累计耗时
    final sw20Rebuilds = Stopwatch()..start();
    for (var r = 0; r < 20; r++) {
      manager.seed(manager.state.copyWith(tasks: const []));
      await tester.pump();
    }
    sw20Rebuilds.stop();

    // 验证滚动到底部后列表仍正常产出尾部记录且不爆栈
    final scrollable = find.byType(Scrollable).first;
    final state = tester.state<ScrollableState>(scrollable);
    state.position.jumpTo(state.position.maxScrollExtent);
    await tester.pump();
    final bottomTextFound = find
        .byWidgetPredicate(
          (w) => w is Text && (w.data ?? '').startsWith('Downloaded Song '),
          skipOffstage: false,
        )
        .evaluate()
        .isNotEmpty;

    final childCount = switch (delegate) {
      SliverChildListDelegate() => delegate.children.length,
      SliverChildBuilderDelegate() => delegate.childCount ?? -1,
      _ => -1,
    };
    _printMetric({
      'scenario': 'download_history_list',
      'history_entries': history.length,
      'prebuilt_widget_configs_in_delegate': prebuiltWidgets,
      'mounted_tiles_after_one_pump': mountedTiles,
      'delegate_child_count': childCount,
      'initial_build_pump_ms': swBuild.elapsedMicroseconds / 1000.0,
      'twenty_rebuilds_total_ms': sw20Rebuilds.elapsedMicroseconds / 1000.0,
      'tail_rows_built_after_jump': bottomTextFound,
      'max_scroll_extent': state.position.maxScrollExtent,
      'pixels_after_jump': state.position.pixels,
    });
    expect(childCount, greaterThanOrEqualTo(history.length));
    expect(tester.takeException(), isNull);
    // 只取消周期 Timer 并标记 disposed，避免在测试环境销毁音频引擎触发长超时
    try {
      final pn = container.read(playerProvider.notifier);
      pn.listenTimer?.cancel();
      pn.stallTimer?.cancel();
      pn.exclusiveTimer?.cancel();
      pn.sfxSyncTimer?.cancel();
      pn.disposed = true;
    } catch (_) {}
  });

  testWidgets('cover thumbnail fallback widget cacheWidth probe', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('cover_perf_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final raw = img.Image(width: 512, height: 512);
    for (var y = 0; y < 512; y++) {
      for (var x = 0; x < 512; x++) {
        raw.setPixelRgb(x, y, (x * 255) ~/ 512, (y * 255) ~/ 512, 128);
      }
    }
    final file = File('${dir.path}/thumb.png')
      ..writeAsBytesSync(Uint8List.fromList(img.encodePng(raw)));
    _lastThumbBytes = file.readAsBytesSync();

    // ignore: avoid_print
    print('COVER_STEP image encoded');
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dbPathProvider.overrideWith((ref) async => dir.path),
            coverCacheRootProvider.overrideWith((ref) async => dir.path),
          ],
          child: MaterialApp(
            home: Center(
              child: CoverImage(
                songPath: 'file:///nonexistent_perf/full_cover_missing.flac',
                thumbPath: file.path,
                width: 48,
                height: 48,
                highQuality: true,
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30)).timeout(
          const Duration(seconds: 2),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
    }).timeout(const Duration(seconds: 30));
    await tester.pump();

    // ignore: avoid_print
    print('COVER_STEP pump finished');
    final images = find.byType(Image);
    expect(images, findsWidgets);
    final imageWidget = tester.widget<Image>(images.first);
    final provider = imageWidget.image;
    final cacheWidth = provider is ResizeImage ? provider.width : null;

    _measuredFallbackCacheWidth = cacheWidth;
    _printMetric({
      'scenario': 'cover_thumbnail_widget_config',
      'widget_cache_width': cacheWidth,
      'image_provider_type': provider.runtimeType.toString(),
    });
    expect(tester.takeException(), isNull);
  });

  test('cover thumbnail decode with measured cacheWidth benchmark', () async {
    // cacheWidth 为 null（基线未设置）时，组件实际就是按原尺寸解码
    final cacheWidth = _measuredFallbackCacheWidth;
    final bytes = _lastThumbBytes!;
    late int fullW = 0, fullH = 0, thumbW = 0, thumbH = 0;
    late double fullDecodeMs, targetDecodeMs;
    for (var pass = 0; pass < 2; pass++) {
      final target = pass == 0 ? null : cacheWidth;
      final sw = Stopwatch()..start();
      var firstImage = true;
      for (var i = 0; i < 10; i++) {
        final c = await ui.instantiateImageCodec(bytes, targetWidth: target);
        final f = await c.getNextFrame();
        if (firstImage) {
          if (pass == 0) {
            fullW = f.image.width;
            fullH = f.image.height;
          } else {
            thumbW = f.image.width;
            thumbH = f.image.height;
          }
          firstImage = false;
        }
        f.image.dispose();
        c.dispose();
      }
      sw.stop();
      if (pass == 0) {
        fullDecodeMs = sw.elapsedMicroseconds / 10.0 / 1000.0;
      } else {
        targetDecodeMs = sw.elapsedMicroseconds / 10.0 / 1000.0;
      }
    }
    final fullPixels = fullW * fullH;
    final shownPixels = thumbW * thumbH;
    _printMetric({
      'scenario': 'cover_thumbnail_fallback',
      'source_px': [fullW, fullH],
      'widget_cache_width': cacheWidth,
      'decoded_without_resize_px': [fullW, fullH],
      'decoded_with_cache_width_px': [thumbW, thumbH],
      'rgba_bytes_full': fullPixels * 4,
      'rgba_bytes_current_target': shownPixels * 4,
      'pixel_memory_reduction_factor': fullPixels / shownPixels,
      'avg_10_decode_full_ms': fullDecodeMs,
      'avg_10_decode_target_ms': targetDecodeMs,
    });
  });
}
