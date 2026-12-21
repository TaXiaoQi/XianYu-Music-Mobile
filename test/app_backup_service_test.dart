import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/backup/app_backup.dart';

void main() {
  group('AppBackupService 边界解析', () {
    late ProviderContainer container;
    late AppBackupService service;

    setUp(() {
      container = ProviderContainer();
      service = container.read(appBackupProvider);
    });

    tearDown(() => container.dispose());

    test('parse 校验 JSON、schema、加密密码与 data', () {
      expect(() => service.parse('not-json'), throwsFormatException);
      expect(
        () => service.parse('{"schema":"other","data":{}}'),
        throwsFormatException,
      );
      expect(
        () => service.parse('{"schema":"xianyu-music.app-backup"}'),
        throwsFormatException,
      );
      expect(
        () => service.parse(
          '{"schema":"xianyu-music.app-backup","encrypted":true}',
        ),
        throwsA(isA<BackupPasswordRequiredException>()),
      );
      final parsed = service.parse(
        '{"schema":"xianyu-music.app-backup","data":{"playlists":[]}}',
      );
      expect(parsed['schema'], 'xianyu-music.app-backup');
      expect(parsed['data'], {'playlists': <dynamic>[]});
    });

    test('summarize 统计歌单/歌曲/收藏/插件/设置', () {
      final summary = service.summarize({
        'createdAt': '2026-01-02',
        'data': {
          'playlists': [
            {
              'name': 'p1',
              'songs': [
                {'title': 'a'},
                {'title': 'b'},
              ],
            },
            {
              'name': 'p2',
              'songs': [
                {'title': 'c'},
              ],
            },
            'bad',
          ],
          'favorites': [
            {'path': '/a.mp3'},
          ],
          'favoriteCollections': [
            {'name': 'c1'},
            {'name': 'c2'},
          ],
          'plugins': [
            {'id': 'x'},
          ],
          'settings': {'mobile': <String, dynamic>{}},
        },
      });
      expect(summary.playlistCount, 3);
      expect(summary.totalSongs, 3);
      expect(summary.favoriteCount, 1);
      expect(summary.favoriteCollectionCount, 2);
      expect(summary.pluginCount, 1);
      expect(summary.hasSettings, isTrue);
      expect(summary.createdAt, '2026-01-02');
    });
  });
}
