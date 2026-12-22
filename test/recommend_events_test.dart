import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/json_safe.dart';
import 'package:xianyu_music_mobile/src/analytics/recommend_events.dart';

class _FakeSender {
  final List<({String action, Map<String, dynamic> body})> calls = [];
  bool failNext = false;

  Future<Map<String, dynamic>> call(
    String action,
    Map<String, dynamic> body, {
    int? fetchTimeoutMs,
  }) async {
    calls.add((action: action, body: body));
    if (failNext) {
      failNext = false;
      throw StateError('network down');
    }
    return const <String, dynamic>{};
  }
}

List<Map<String, dynamic>> _eventsOf(
  ({String action, Map<String, dynamic> body}) call,
) => jsonList(call.body['events']).whereType<Map<String, dynamic>>().toList();

void main() {
  setUp(resetRecommendEventStateForTests);

  group('RecommendEventMeta.toEvent', () {
    test('截断超长字段、归一负值与空 scene', () {
      final meta = RecommendEventMeta(
        songName: '  ${'a' * 250}  ',
        singer: 's' * 220,
        strategyId: 'x' * 40,
        source: 'q' * 40,
        sourceId: 'i' * 150,
        position: -3,
        scene: '',
      );
      final event = meta.toEvent('expose', playMs: -5);
      expect(event['event_type'], 'expose');
      expect(event['song_name'], 'a' * 200);
      expect(event['singer'], 's' * 200);
      expect(event['strategy_id'], 'x' * 32);
      expect(event['source'], 'q' * 32);
      expect(event['source_id'], 'i' * 128);
      expect(event['position'], 0);
      expect(event['scene'], 'daily');
      expect(event['play_ms'], 0);
    });

    test('保留自定义 scene / position / playMs', () {
      const meta = RecommendEventMeta(
        songName: 'Song',
        singer: 'Singer',
        scene: 'watch',
        position: 2,
      );
      final event = meta.toEvent('click', playMs: 1234);
      expect(event['scene'], 'watch');
      expect(event['position'], 2);
      expect(event['play_ms'], 1234);
      expect(event['strategy_id'], '');
    });
  });

  group('元数据注册与回查', () {
    test('按路径与标题歌手归一化回查，忽略空歌名', () {
      const meta = RecommendEventMeta(
        songName: ' Song ',
        singer: ' Singer ',
        strategyId: 's1',
        position: 2,
      );
      expect(
        lookupRecommendMeta(path: '/p1', title: 'Song', artist: 'Singer'),
        isNull,
      );
      registerRecommendMeta(
        const RecommendEventMeta(songName: '   ', singer: 'x'),
        path: '/blank',
      );
      expect(lookupRecommendMeta(path: '/blank'), isNull);

      registerRecommendMeta(meta, path: '  /p1  ');
      expect(lookupRecommendMeta(path: '/p1')?.strategyId, 's1');
      expect(
        lookupRecommendMeta(title: ' song ', artist: 'SINGER')?.position,
        2,
      );
      expect(lookupRecommendMeta(title: 'song', artist: 'other'), isNull);
      expect(lookupRecommendMeta(), isNull);
    });

    test('有界缓存超出上限后淘汰最旧条目', () {
      for (var i = 0; i < 510; i++) {
        registerRecommendMeta(
          RecommendEventMeta(songName: 's$i', singer: 'a'),
          path: '/p$i',
        );
      }
      expect(lookupRecommendMeta(path: '/p0'), isNull);
      expect(lookupRecommendMeta(title: 's0', artist: 'a'), isNull);
      expect(lookupRecommendMeta(path: '/p509')?.songName, 's509');
      expect(lookupRecommendMeta(title: 's509', artist: 'a')?.songName, 's509');
    });
  });

  group('sendRecommendEvents', () {
    test('空用户/空事件直接返回', () async {
      final fake = _FakeSender();
      await sendRecommendEvents(fake.call, '   ', [
        {'event_type': 'click'},
      ]);
      await sendRecommendEvents(fake.call, 'u1', const []);
      expect(fake.calls, isEmpty);
    });

    test('补充公共字段、去空白并按 200 条分片，450 条拆成 200/200/50', () async {
      final fake = _FakeSender();
      final events = List<Map<String, dynamic>>.generate(
        450,
        (i) => {'event_type': 'expose', 'song_name': 's$i'},
      );
      await sendRecommendEvents(fake.call, '  u1  ', events);
      expect(fake.calls, hasLength(3));
      expect(fake.calls.map((c) => c.action).toSet(), {
        'report_recommend_events',
      });
      expect(fake.calls.every((c) => c.body['ciyuanxi_id'] == 'u1'), isTrue);
      final chunks = fake.calls.map(_eventsOf).toList();
      expect(chunks.map((c) => c.length).toList(), [200, 200, 50]);
      final all = chunks.expand((c) => c).toList();
      expect(all, hasLength(450));
      expect(all.map((e) => e['event_id']).toSet(), hasLength(450));
      expect(
        all.every(
          (e) =>
              e['scene'] == 'daily' &&
              e['model_version'] == recommendModelVersion,
        ),
        isTrue,
      );
    });

    test('事件自带的 scene 覆盖默认 scene，请求异常被吞掉不抛出', () async {
      final fake = _FakeSender()..failNext = true;
      await sendRecommendEvents(fake.call, 'u1', [
        {'event_type': 'click', 'scene': 'watch'},
      ]);
      expect(fake.calls, hasLength(1));
      expect(_eventsOf(fake.calls.single).single['scene'], 'watch');
    });
  });

  group('曝光与点击', () {
    test('曝光 30 秒内相同批次去重，不同批次或用户重新上报', () async {
      final fake = _FakeSender();
      const meta = RecommendEventMeta(
        songName: 'S',
        singer: 'A',
        strategyId: 'st',
        position: 1,
      );
      trackRecommendExposure(fake.call, '   ', [meta]);
      trackRecommendExposure(fake.call, 'u1', const <RecommendEventMeta>[]);
      await pumpEventQueue();
      expect(fake.calls, isEmpty);

      trackRecommendExposure(fake.call, 'u1', [meta]);
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));
      final first = _eventsOf(fake.calls.single).single;
      expect(first['event_type'], 'expose');
      expect(first['song_name'], 'S');
      expect(first['strategy_id'], 'st');

      // 相同批次去重
      trackRecommendExposure(fake.call, 'u1', [meta]);
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));

      // 批次位置变化视为新批次
      trackRecommendExposure(fake.call, 'u1', [
        const RecommendEventMeta(
          songName: 'S',
          singer: 'A',
          strategyId: 'st',
          position: 2,
        ),
      ]);
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));

      // 不同用户不去重
      trackRecommendExposure(fake.call, 'u2', [meta]);
      await pumpEventQueue();
      expect(fake.calls, hasLength(3));
    });

    test('点击上报 click 并注册元数据', () async {
      final fake = _FakeSender();
      const meta = RecommendEventMeta(songName: 'S', singer: 'A', position: 3);
      trackRecommendClick(fake.call, '   ', meta);
      await pumpEventQueue();
      expect(fake.calls, isEmpty);

      trackRecommendClick(fake.call, 'u1', meta);
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));
      expect(_eventsOf(fake.calls.single).single['event_type'], 'click');
      expect(lookupRecommendMeta(title: 's', artist: 'a')?.position, 3);
    });
  });

  group('播放生命周期', () {
    test('start 去重，finish 按时长上限截断播放毫秒并清理活动曲目', () async {
      final fake = _FakeSender();
      registerRecommendMeta(
        const RecommendEventMeta(songName: 'S', singer: 'A', position: 1),
        path: '/p1',
      );
      trackRecommendPlaybackStart(
        fake.call,
        '   ',
        path: '/p1',
        title: 'S',
        artist: 'A',
      );
      await pumpEventQueue();
      expect(fake.calls, isEmpty);

      trackRecommendPlaybackStart(
        fake.call,
        'u1',
        path: '/p1',
        title: 'S',
        artist: 'A',
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));
      expect(_eventsOf(fake.calls[0]).single['event_type'], 'play');

      // 同一路径重复起播不重复上报
      trackRecommendPlaybackStart(
        fake.call,
        'u1',
        path: '/p1',
        title: 'S',
        artist: 'A',
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));

      // 非活动路径 finish 被忽略
      trackRecommendPlaybackFinish(fake.call, 'u1', path: '/other');
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));

      trackRecommendPlaybackFinish(
        fake.call,
        'u1',
        path: '/p1',
        positionSecs: 150,
        durationSecs: 100,
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      final finish = _eventsOf(fake.calls[1]).single;
      expect(finish['event_type'], 'finish');
      expect(finish['play_ms'], 100000);

      // 已结束的曲目再次 finish 不重复
      trackRecommendPlaybackFinish(
        fake.call,
        'u1',
        path: '/p1',
        positionSecs: 10,
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
    });

    test('未知路径可按标题歌手回查；无总时长时直接使用当前位置', () async {
      final fake = _FakeSender();
      registerRecommendMeta(
        const RecommendEventMeta(songName: 'S', singer: 'A'),
        path: '/known',
      );
      trackRecommendPlaybackStart(
        fake.call,
        'u1',
        path: '/unknown',
        title: ' s ',
        artist: 'a',
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));

      trackRecommendPlaybackFinish(
        fake.call,
        'u1',
        path: '/unknown',
        positionSecs: 7.5,
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      expect(_eventsOf(fake.calls[1]).single['play_ms'], 7500);
    });

    test('skip 记录已播放时长，未起播/重复调用忽略', () async {
      final fake = _FakeSender();
      registerRecommendMeta(
        const RecommendEventMeta(songName: 'S', singer: 'A'),
        path: '/p2',
      );
      trackRecommendPlaybackSkip(fake.call, 'u1', path: '/p2', positionSecs: 5);
      await pumpEventQueue();
      expect(fake.calls, isEmpty);

      trackRecommendPlaybackStart(
        fake.call,
        'u1',
        path: '/p2',
        title: 'S',
        artist: 'A',
      );
      await pumpEventQueue();
      trackRecommendPlaybackSkip(
        fake.call,
        'u1',
        path: '/p2',
        positionSecs: 12.5,
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      final skip = _eventsOf(fake.calls[1]).single;
      expect(skip['event_type'], 'skip');
      expect(skip['play_ms'], 12500);

      trackRecommendPlaybackSkip(fake.call, 'u1', path: '/p2', positionSecs: 3);
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
    });

    test('skip 负位置夹到 0；埋点异常不影响调用方', () async {
      final fake = _FakeSender()..failNext = true;
      registerRecommendMeta(
        const RecommendEventMeta(songName: 'S', singer: 'A'),
        path: '/p3',
      );
      trackRecommendPlaybackStart(
        fake.call,
        'u1',
        path: '/p3',
        title: 'S',
        artist: 'A',
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));

      fake.failNext = true;
      trackRecommendPlaybackSkip(
        fake.call,
        'u1',
        path: '/p3',
        positionSecs: -4,
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      expect(_eventsOf(fake.calls[1]).single['play_ms'], 0);
    });
  });

  group('反馈信号', () {
    test('收藏/加歌单仅记录日推曲目，dislike 例外', () async {
      final fake = _FakeSender();
      trackRecommendFeedback(
        fake.call,
        '   ',
        songName: 'X',
        singer: 'Y',
        eventType: 'favorite',
      );
      trackRecommendFeedback(
        fake.call,
        'u1',
        songName: 'X',
        singer: 'Y',
        eventType: 'favorite',
      );
      trackRecommendFeedback(
        fake.call,
        'u1',
        songName: '   ',
        singer: 'Y',
        eventType: 'dislike',
      );
      await pumpEventQueue();
      expect(fake.calls, isEmpty);

      trackRecommendFeedback(
        fake.call,
        'u1',
        songName: ' X ',
        singer: 'Y',
        eventType: 'dislike',
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(1));
      final ev = _eventsOf(fake.calls.single).single;
      expect(ev['event_type'], 'dislike');
      expect(ev['song_name'], 'X');
      expect(ev['singer'], 'Y');

      registerRecommendMeta(
        const RecommendEventMeta(
          songName: 'Known',
          singer: 'Artist',
          strategyId: 'st-1',
          position: 4,
        ),
        path: '/k',
      );
      trackRecommendFeedback(
        fake.call,
        'u1',
        songName: 'known',
        singer: 'artist',
        eventType: 'playlist',
      );
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      final known = _eventsOf(fake.calls[1]).single;
      expect(known['event_type'], 'playlist');
      expect(known['strategy_id'], 'st-1');
      expect(known['position'], 4);
    });

    test('reportDailyDislike 上报 dislike 并写流水，接口失败仍继续', () async {
      final fake = _FakeSender();
      await reportDailyDislike(fake.call, '   ', 'Song', 'Singer');
      expect(fake.calls, isEmpty);

      fake.failNext = true;
      await reportDailyDislike(fake.call, ' u1 ', ' Song ', 'Singer');
      await pumpEventQueue();
      expect(fake.calls.map((c) => c.action).toList(), [
        'report_daily_dislike',
        'report_recommend_events',
      ]);
      expect(fake.calls[0].body, {
        'ciyuanxi_id': 'u1',
        'song_name': ' Song ',
        'singer': 'Singer',
      });
      final ev = _eventsOf(fake.calls[1]).single;
      expect(ev['event_type'], 'dislike');
      expect(ev['song_name'], 'Song');
      expect(ev['singer'], 'Singer');
    });
  });
}
