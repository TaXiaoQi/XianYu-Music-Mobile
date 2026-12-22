import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_models.dart';

void main() {
  group('normalizePluginMusicItem 插件歌曲条目归一化', () {
    test('rawData 展开并补齐 platform / title / artist / id / songmid', () {
      final item = normalizePluginMusicItem('酷我', {
        'name': '外层歌名',
        'singer': '外层歌手',
        'songmid': 'MID-1',
        'rawData': {'title': '内层歌名', 'artist': '内层歌手'},
      });
      expect(item['platform'], '酷我');
      expect(item['title'], '内层歌名');
      expect(item['artist'], '内层歌手');
      expect(item['id'], 'MID-1');
      expect(item['songmid'], 'MID-1');
      // 不污染原始输入
      expect(item.containsKey('name'), isFalse);
    });

    test('id 缺失或为空串时都用 songmid 回填（恒真条件回归）', () {
      final missing = normalizePluginMusicItem('QQ', {
        'name': '歌名',
        'songmid': 'MID-2',
      });
      expect(missing['id'], 'MID-2');
      expect(missing['title'], '歌名');
      expect(missing['platform'], 'QQ');

      final empty = normalizePluginMusicItem('QQ', {
        'name': '歌名',
        'songmid': 'MID-3',
        'rawData': {'id': '', 'title': 'T'},
      });
      expect(empty['id'], 'MID-3');
      expect(empty['songmid'], 'MID-3');

      final blank = normalizePluginMusicItem('QQ', {
        'songmid': 'MID-4',
        'rawData': {'id': '   '},
      });
      expect(blank['id'], 'MID-4');
    });

    test('已有非空 id 时不被 songmid 覆盖', () {
      final item = normalizePluginMusicItem('QQ', {
        'name': '歌名',
        'songmid': 'MID-5',
        'rawData': {'id': 'KEEP-ME', 'title': 'T'},
      });
      expect(item['id'], 'KEEP-ME');
      expect(item['songmid'], 'MID-5');
    });

    test('无 songmid 时不补 id / songmid，也不抛异常', () {
      final item = normalizePluginMusicItem('MF', {'name': '歌名'});
      expect(item.containsKey('id'), isFalse);
      expect(item.containsKey('songmid'), isFalse);
      expect(item['title'], '歌名');
    });

    test('rawData 非 Map 时退回 songInfo 拷贝，畸形值不崩溃', () {
      final item = normalizePluginMusicItem('MF', {
        'name': '歌名',
        'singer': '歌手',
        'songmid': 'MID-6',
        'rawData': 'not-a-map',
      });
      expect(item['title'], '歌名');
      expect(item['artist'], '歌手');
      expect(item['id'], 'MID-6');
      expect(item['rawData'], 'not-a-map');

      final numericId = normalizePluginMusicItem('MF', {
        'songmid': 'MID-7',
        'rawData': {'id': 0},
      });
      expect(numericId['id'], 0);
    });
  });
}
