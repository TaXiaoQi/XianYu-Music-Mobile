import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/bounded_cache.dart';
import 'package:xianyu_music_mobile/src/core/temp_file_cache.dart';

void main() {
  group('BoundedCache', () {
    test('超过条目上限淘汰最旧条目，命中刷新 LRU 顺序', () {
      final cache = BoundedCache<String, int>(2);
      cache['a'] = 1;
      cache['b'] = 2;
      expect(cache['a'], 1); // a 变最近
      cache['c'] = 3;
      expect(cache.containsKey('b'), isFalse);
      expect(cache['a'], 1);
      expect(cache['c'], 3);
      expect(cache.length, 2);
    });

    test('覆盖写回退字节预算，且至少保留最新一条', () {
      final cache = BoundedCache<String, Uint8List>(
        10,
        maxBytes: 6,
        sizeOf: (v) => v.length,
      );
      cache['a'] = Uint8List(3);
      cache['b'] = Uint8List(3);
      expect(cache.keys.toList(), ['a', 'b']);
      cache['c'] = Uint8List(3);
      expect(cache.keys.toList(), ['b', 'c']);
      cache['huge'] = Uint8List(20);
      expect(cache.keys.toList(), ['huge']);
    });

    test('Map 接口方法覆盖：remove/clear/contains/entries/负值尺寸', () {
      final cache = BoundedCache<String, int>(
        3,
        maxBytes: 10,
        sizeOf: (v) => v,
      );
      cache['a'] = 2;
      cache['b'] = 4;
      expect(cache.isNotEmpty, isTrue);
      expect(cache.isEmpty, isFalse);
      expect(cache.containsValue(4), isTrue);
      expect(cache.containsValue(99), isFalse);
      expect(cache.entries.map((e) => e.key).toList(), ['a', 'b']);
      expect(cache.remove('missing'), isNull);
      expect(cache.remove('a'), 2);
      expect(cache.values.toList(), [4]);
      cache['neg'] = -5; // 负尺寸按 0 计入
      expect(cache['neg'], -5);
      cache.clear();
      expect(cache.isEmpty, isTrue);
      expect(cache.length, 0);

      final plain = BoundedCache<String, int>(2);
      plain['x'] = 1;
      plain['x'] = 2; // 覆盖旧值
      expect(plain['x'], 2);
      expect(plain['missing'], isNull);
    });
  });

  group('BoundedSet', () {
    test('重复 add 返回 false 并刷新顺序，溢出淘汰最旧', () {
      final set = BoundedSet<String>(2);
      expect(set.add('a'), isTrue);
      expect(set.add('b'), isTrue);
      expect(set.add('a'), isFalse); // 刷新 a
      expect(set.add('c'), isTrue); // 淘汰 b
      expect(set.contains('b'), isFalse);
      expect(set.contains('a'), isTrue);
      expect(set.contains('c'), isTrue);
      expect(set.lookup('a'), 'a');
      expect(set.length, 2);
      expect(set.toSet(), {'a', 'c'});
      expect(set.remove('a'), isTrue);
      expect(set.remove('missing'), isFalse);
      set.clear();
      expect(set.iterator.moveNext(), isFalse);
    });
  });

  group('pruneTempFiles', () {
    test('按有效期与数量上限清理指定前缀文件', () async {
      final dir = await Directory.systemTemp.createTemp('xianyu_prune_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final now = DateTime(2026, 1, 10, 12);
      final old = File('${dir.path}/media_art_old.jpg')..writeAsBytesSync([1]);
      old.setLastModifiedSync(now.subtract(const Duration(days: 10)));
      final keepNewest = <File>[];
      for (var i = 0; i < 3; i++) {
        final f = File('${dir.path}/media_art_$i.jpg')..writeAsBytesSync([i]);
        f.setLastModifiedSync(now.subtract(Duration(hours: 3 - i)));
        keepNewest.add(f);
      }
      final other = File('${dir.path}/other_keep.jpg')..writeAsBytesSync([9]);
      other.setLastModifiedSync(now.subtract(const Duration(days: 30)));

      await pruneTempFiles(
        dir,
        prefix: 'media_art_',
        maxFiles: 2,
        maxAge: const Duration(days: 7),
        now: now,
      );

      expect(old.existsSync(), isFalse);
      expect(keepNewest[0].existsSync(), isFalse);
      expect(keepNewest[1].existsSync(), isTrue);
      expect(keepNewest[2].existsSync(), isTrue);
      expect(other.existsSync(), isTrue); // 非目标前缀不动
    });
  });
}
