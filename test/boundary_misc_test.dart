import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/analytics/listen_stats.dart';
import 'package:xianyu_music_mobile/src/home/most_played.dart';
import 'package:xianyu_music_mobile/src/library/song_removal.dart';
import 'package:xianyu_music_mobile/src/lyrics/lyrics_repository.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_backup_import.dart';

void main() {
  group('home 统计模型与路径分类', () {
    test('isOnlineSongPath 只识别在线协议前缀', () {
      expect(isOnlineSongPath('lx://song/1'), isTrue);
      expect(isOnlineSongPath('plugin://source/1'), isTrue);
      expect(isOnlineSongPath('/local/a.mp3'), isFalse);
      expect(isOnlineSongPath('cloud://baidu/1'), isFalse);
    });

    test('ListenStatsData 时长格式化覆盖 0/分钟/小时/长时长', () {
      expect(const ListenStatsData().totalDurationText, contains('0'));
      expect(
        const ListenStatsData(todaySeconds: 125).todayDurationText,
        contains('2'),
      );
      expect(
        const ListenStatsData(totalSeconds: 3660).totalDurationText,
        contains('1'),
      );
      expect(
        const ListenStatsData(totalSeconds: 72000).totalDurationText,
        contains('20'),
      );
    });

    test('ListenServerSnapshot.copyWith 更新 pending 字段', () {
      const snap = ListenServerSnapshot(
        total: 10,
        daily: 2,
        weekly: 5,
        uid: 'u1',
      );
      final next = snap.copyWith(pendingTotal: 3, pendingDaily: 1);
      expect(next.total, 10);
      expect(next.daily, 2);
      expect(next.weekly, 5);
      expect(next.uid, 'u1');
      expect(next.pendingTotal, 3);
      expect(next.pendingDaily, 1);
    });
  });

  group('歌词与回收站边界解析', () {
    test('pickPluginMainText 按优先级取值并容错非字符串', () {
      expect(pickPluginMainText({'lxlyric': 'a', 'lyric': 'b'}), 'a');
      expect(pickPluginMainText({'qrc': 'q'}), 'q');
      expect(pickPluginMainText({'rawLrc': 'r'}), 'r');
      expect(pickPluginMainText({'lyric': 123}), '123');
      expect(pickPluginMainText(const {}), '');
    });

    test('pluginLyricLooksEncrypted 识别长十六进制且非时间戳歌词', () {
      expect(pluginLyricLooksEncrypted('short'), isFalse);
      expect(pluginLyricLooksEncrypted('A' * 64), isTrue);
      expect(
        pluginLyricLooksEncrypted('[00:01.00]hello world this is normal lyric'),
        isFalse,
      );
      expect(
        pluginLyricLooksEncrypted('${'a' * 24}${'Z' * 10}${'b' * 30}'),
        isFalse,
      );
    });

    test('TrashEntry.fromJson 对缺省/错误类型回退', () {
      final entry = TrashEntry.fromJson(const {
        'slot': 's1',
        'source_path': '/music/a.mp3',
        'name': null,
        'size': '42',
        'trashed_at_ms': '1700000000000',
      });
      expect(entry.slot, 's1');
      expect(entry.sourcePath, '/music/a.mp3');
      expect(entry.name, '');
      expect(entry.size, 42);
      expect(entry.trashedAt.millisecondsSinceEpoch, 1700000000000);
    });
  });

  group('PluginBackup 模型边界', () {
    test('ImportedSong JSON 往返与缺省容错', () {
      final song = ImportedSong.fromJson(const {
        'title': null,
        'artist': 12,
        'album': 'al',
        'duration': '90',
        'path': '',
        'addedInApp': 1,
      });
      expect(song.title, '');
      expect(song.artist, '12');
      expect(song.album, 'al');
      expect(song.duration, 90);
      expect(song.path, '');
      expect(song.addedInApp, isFalse);
      expect(song.isLocal, isFalse);

      final local = ImportedSong(
        title: 't',
        artist: 'a',
        album: 'b',
        duration: 10,
        path: '/a.mp3',
        localPath: '/a.mp3',
      );
      expect(local.isLocal, isTrue);
      expect(local.toJson()['localPath'], '/a.mp3');
    });

    test('describeBackupVersion 覆盖纯歌单与插件备份文案', () {
      PreparedPluginBackupImport make({
        String format = 'bakamusic',
        int? version = 2,
        bool migrated = false,
      }) => PreparedPluginBackupImport(
        format: format,
        sourcePlaylistCount: 0,
        totalSongCount: 0,
        importedSongCount: 0,
        playlists: const [],
        failures: const [],
        associations: const [],
        missingPlugins: const [],
        backupVersion: version,
        migratedTrackIds: migrated,
        migratedTrackIdCount: 0,
      );
      expect(describeBackupVersion(make(format: 'm3u')), isNotEmpty);
      expect(
        describeBackupVersion(make(format: 'bakamusic', version: 1)),
        contains('BakaMusic v1'),
      );
      expect(
        describeBackupVersion(make(format: 'lxmusic', version: null)),
        contains('备份'),
      );
      expect(
        describeBackupVersion(make(format: 'musicfree', migrated: true)),
        contains('MusicFree v2'),
      );
    });
  });
}
