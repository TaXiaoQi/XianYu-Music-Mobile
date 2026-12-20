import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/download/download_provider.dart';

void main() {
  group('Download 模型与路径工具', () {
    const task = DownloadTask(
      songPath: '/music/demo.flac',
      title: 'Demo',
      artist: 'Artist',
      album: 'Album',
      quality: 'flac',
      coverUrl: 'https://example.com/cover.jpg',
      source: 'local',
      onlineSongJson: '{"id":1}',
      onlineInfoJson: '{"quality":"flac"}',
      cloudInfoJson: '{"provider":"baidu"}',
      durationMs: 180000,
      startedAt: 1000,
    );

    test('DownloadTask.copyWith 仅更新指定字段', () {
      final next = task.copyWith(
        status: DownloadStatus.failed,
        error: 'network',
        filePath: '/music/out.flac',
        progressPercent: 42,
      );
      expect(next.songPath, task.songPath);
      expect(next.title, task.title);
      expect(next.quality, 'flac');
      expect(next.durationMs, 180000);
      expect(next.startedAt, 1000);
      expect(next.status, DownloadStatus.failed);
      expect(next.error, 'network');
      expect(next.filePath, '/music/out.flac');
      expect(next.progressPercent, 42);

      final unchanged = task.copyWith();
      expect(unchanged.status, DownloadStatus.downloading);
      expect(unchanged.error, isNull);
      expect(unchanged.progressPercent, 0);
    });

    test('DownloadHistoryEntry JSON 往返与缺省字段容错', () {
      const entry = DownloadHistoryEntry(
        songPath: '/music/demo.flac',
        filePath: '/downloads/demo.flac',
        fileName: 'demo.flac',
        quality: 'flac',
        downloadedAt: 1700000000000,
        title: 'Demo',
        artist: 'Artist',
        durationMs: 180000,
      );
      final json = entry.toJson();
      final back = DownloadHistoryEntry.fromJson(json);
      expect(back.songPath, entry.songPath);
      expect(back.filePath, entry.filePath);
      expect(back.fileName, entry.fileName);
      expect(back.quality, entry.quality);
      expect(back.downloadedAt, entry.downloadedAt);
      expect(back.title, 'Demo');
      expect(back.artist, 'Artist');
      expect(back.durationMs, 180000);

      final bare = DownloadHistoryEntry.fromJson(const {});
      expect(bare.songPath, '');
      expect(bare.filePath, '');
      expect(bare.downloadedAt, 0);
      expect(bare.durationMs, 0);
      expect(bare.title, isNull);
      expect(bare.artist, isNull);

      final queue = bare.toQueueItem();
      expect(queue.path, '');
      expect(queue.title, '');
      expect(queue.artist, '');
      expect(queue.album, '');
    });

    test('DownloadState.copyWith 保留未更新列表', () {
      const state = DownloadState(tasks: [task], history: [], loading: true);
      final stopped = state.copyWith(loading: false);
      expect(stopped.loading, isFalse);
      expect(stopped.tasks, same(state.tasks));
      expect(stopped.history, same(state.history));
      final replaced = state.copyWith(tasks: const [], loading: false);
      expect(replaced.tasks, isEmpty);
    });

    test('fileNameFromPath 处理多种分隔符与异常路径', () {
      expect(fileNameFromPath('/storage/emulated/0/Music/a.mp3'), 'a.mp3');
      expect(fileNameFromPath(r'C:\Music\专辑\b.flac'), 'b.flac');
      expect(fileNameFromPath('plain.mp3'), 'plain.mp3');
      expect(fileNameFromPath('/ends/with/slash/'), '/ends/with/slash/');
      expect(fileNameFromPath(''), '');
    });
  });
}
