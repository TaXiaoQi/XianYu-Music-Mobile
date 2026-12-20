import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/player/mv_provider.dart';
import 'package:xianyu_music_mobile/src/player/player_provider.dart';

void main() {
  group('QueueItem 与 PlaybackState 纯逻辑', () {
    const online = QueueItem(
      path: 'lx://song/1',
      title: 'Online',
      artist: 'Singer',
      album: 'Album',
      durationMs: 123000,
      onlineSongJson: '{"source":"lx"}',
      onlineQuality: '320k',
      coverUrl: 'https://example.com/a.jpg',
      source: 'lx',
      onlineInfoJson: '{"quality":"320k"}',
      fromDailyRecommend: true,
    );

    test('isOnline/isCloud 依据路径与元数据判定', () {
      expect(online.isOnline, isTrue);
      expect(online.isCloud, isFalse);
      const plugin = QueueItem(
        path: 'plugin://x/1',
        title: 'P',
        artist: 'A',
        album: 'B',
      );
      expect(plugin.isOnline, isTrue);
      const local = QueueItem(
        path: '/music/a.flac',
        title: 'L',
        artist: 'A',
        album: 'B',
      );
      expect(local.isOnline, isFalse);
      expect(local.isCloud, isFalse);
      const cloud = QueueItem(
        path: 'cloud://baidu/1',
        title: 'C',
        artist: 'A',
        album: 'B',
        cloudInfoJson: '{"provider":"baidu"}',
      );
      expect(cloud.isCloud, isTrue);
      const cloudNoInfo = QueueItem(
        path: 'cloud://baidu/1',
        title: 'C',
        artist: 'A',
        album: 'B',
      );
      expect(cloudNoInfo.isCloud, isFalse);
    });

    test('withLocalFile 清除在线音源字段但保留展示元数据', () {
      final local = online.withLocalFile('/downloads/a.flac');
      expect(local.path, '/downloads/a.flac');
      expect(local.title, online.title);
      expect(local.artist, online.artist);
      expect(local.album, online.album);
      expect(local.durationMs, online.durationMs);
      expect(local.coverUrl, online.coverUrl);
      expect(local.fromDailyRecommend, isTrue);
      expect(local.isOnline, isFalse);
      expect(local.onlineSongJson, isNull);
      expect(local.onlineInfoJson, isNull);
      expect(local.onlineQuality, isNull);
    });

    test('copyWith 系列仅更新目标字段且保留共同元数据', () {
      final covered = online.copyWith(coverPath: '/cache/cover.jpg');
      expect(covered.coverPath, '/cache/cover.jpg');
      expect(covered.coverUrl, online.coverUrl);
      expect(covered.onlineSongJson, online.onlineSongJson);
      expect(covered.onlineQuality, online.onlineQuality);
      expect(covered.source, online.source);
      expect(covered.fromDailyRecommend, isTrue);

      final cloudCover = online.copyWithCloudCover('https://cdn/new.jpg');
      expect(cloudCover.coverUrl, 'https://cdn/new.jpg');
      expect(cloudCover.coverPath, online.coverPath);
      expect(cloudCover.onlineQuality, online.onlineQuality);

      final quality = online.copyWithQuality('flac');
      expect(quality.onlineQuality, 'flac');
      expect(quality.onlineInfoJson, online.onlineInfoJson);

      final source = online.copyWithOnlineSource(
        onlineSongJson: '{"source":"new"}',
        source: 'new',
        onlineInfoJson: '{"q":"flac"}',
        onlineQuality: 'flac',
      );
      expect(source.onlineSongJson, '{"source":"new"}');
      expect(source.source, 'new');
      expect(source.onlineInfoJson, '{"q":"flac"}');
      expect(source.onlineQuality, 'flac');
      expect(source.path, online.path);
    });

    test('PlaybackState.copyWith 支持清除 error 并保留其余字段', () {
      const state = PlaybackState(
        current: online,
        queue: [online],
        queueIndex: 0,
        isPlaying: true,
        position: 12.5,
        duration: 123,
        playMode: 2,
        error: 'boom',
        currentQuality: '320k',
        availableQualities: ['128k', '320k'],
        outSampleRate: 48000,
        outChannels: 2,
        outBitPerfect: true,
      );
      final next = state.copyWith(
        isPlaying: false,
        position: 30,
        error: null,
        currentQuality: 'flac',
      );
      expect(next.isPlaying, isFalse);
      expect(next.position, 30);
      expect(next.error, isNull);
      expect(next.currentQuality, 'flac');
      expect(next.current, same(online));
      expect(next.queue, same(state.queue));
      expect(next.duration, 123);
      expect(next.availableQualities, ['128k', '320k']);
      expect(next.outBitPerfect, isTrue);

      final kept = state.copyWith(position: 1);
      expect(kept.error, 'boom');
      expect(kept.currentQuality, '320k');
    });
  });

  group('MV 质量与识别', () {
    test('normalizeMvQuality 归一化空值/4k/大写', () {
      expect(normalizeMvQuality(''), '');
      expect(normalizeMvQuality('   '), '');
      expect(normalizeMvQuality('4k'), '4K');
      expect(normalizeMvQuality(' 4K '), '4K');
      expect(normalizeMvQuality('1080p'), '1080P');
    });

    test('mvSongOf 解包 musicfree musicInfo 并回填 rawData MV 标识', () {
      final item = QueueItem(
        path: 'lx://song/2',
        title: 'T',
        artist: 'A',
        album: 'B',
        onlineSongJson: jsonEncode({
          'format': 'musicfree',
          'musicInfo': {
            'name': 'T',
            'rawData': {'mv': 999, 'vid': 'vid-1'},
          },
        }),
      );
      final song = mvSongOf(item);
      expect(song['name'], 'T');
      expect(song['mv'], 999);
      expect(song['vid'], 'vid-1');
    });

    test('mvSupports 对空对象/无标识对象返回 false', () {
      expect(mvSupports(null), isFalse);
      expect(
        mvSupports(
          const QueueItem(
            path: '/local/no-mv.mp3',
            title: 'T',
            artist: 'A',
            album: 'B',
          ),
        ),
        isFalse,
      );
      expect(
        mvSupports(
          const QueueItem(
            path: 'lx://song/3',
            title: 'T',
            artist: 'A',
            album: 'B',
            onlineSongJson: '{"name":"T"}',
          ),
        ),
        isFalse,
      );
    });
  });
}
