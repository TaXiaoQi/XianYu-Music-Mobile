import 'dart:async';
import 'dart:math';

import '../core/application_logger.dart';

/// 推荐埋点与 dislike 接口的请求发送器（生产传 `AuthNotifier.requestAction`，
/// 测试注入内存假实现，避免依赖真实账号网络）。
typedef RecommendActionSender =
    Future<Map<String, dynamic>> Function(
      String action,
      Map<String, dynamic> body, {
      int? fetchTimeoutMs,
    });

const String recommendModelVersion = 'daily-v1-rules';
const String _defaultScene = 'daily';
const int _maxBatch = 200;
const int _maxMetaEntries = 500;

class RecommendEventMeta {
  final String songName;
  final String singer;
  final String strategyId;
  final String source;
  final String sourceId;
  final int position;
  final String scene;

  const RecommendEventMeta({
    required this.songName,
    required this.singer,
    this.strategyId = '',
    this.source = '',
    this.sourceId = '',
    this.position = 0,
    this.scene = _defaultScene,
  });

  Map<String, dynamic> toEvent(String eventType, {int playMs = 0}) => {
    'event_type': eventType,
    'song_name': _clip(songName, 200),
    'singer': _clip(singer, 200),
    'strategy_id': _clip(strategyId, 32),
    'source': _clip(source, 32),
    'source_id': _clip(sourceId, 128),
    'position': position < 0 ? 0 : position,
    'scene': scene.isEmpty ? _defaultScene : scene,
    'play_ms': playMs < 0 ? 0 : playMs,
  };
}

final Map<String, RecommendEventMeta> _metaByPath = {};
final Map<String, RecommendEventMeta> _metaBySong = {};
String? _activePath;
RecommendEventMeta? _activeMeta;
String _lastExposureSignature = '';
int _lastExposureAt = 0;
int _eventSeq = 0;

String _clip(String value, int maxChars) {
  final trimmed = value.trim();
  if (trimmed.length <= maxChars) return trimmed;
  return String.fromCharCodes(trimmed.runes.take(maxChars));
}

String _songKey(String title, String artist) =>
    '${title.trim().toLowerCase()}\u001f${artist.trim().toLowerCase()}';

String _nextEventId() {
  _eventSeq += 1;
  final rand = Random().nextInt(1 << 32).toRadixString(36);
  return 'evt-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-$_eventSeq-$rand';
}

/// 写入有界缓存：刷新命中键的最近使用顺序，超出上限时淘汰最旧条目。
void _putMeta(
  Map<String, RecommendEventMeta> map,
  String key,
  RecommendEventMeta meta,
) {
  map.remove(key);
  map[key] = meta;
  while (map.length > _maxMetaEntries) {
    map.remove(map.keys.first);
  }
}

void registerRecommendMeta(RecommendEventMeta meta, {String? path}) {
  if (meta.songName.trim().isEmpty) return;
  final p = path?.trim() ?? '';
  if (p.isNotEmpty) _putMeta(_metaByPath, p, meta);
  _putMeta(_metaBySong, _songKey(meta.songName, meta.singer), meta);
}

RecommendEventMeta? lookupRecommendMeta({
  String? path,
  String? title,
  String? artist,
}) {
  final p = path?.trim() ?? '';
  if (p.isNotEmpty) {
    final byPath = _metaByPath[p];
    if (byPath != null) return byPath;
  }
  if ((title ?? '').trim().isNotEmpty) {
    return _metaBySong[_songKey(title ?? '', artist ?? '')];
  }
  return null;
}

Future<void> sendRecommendEvents(
  RecommendActionSender send,
  String ciyuanxiId,
  List<Map<String, dynamic>> events,
) async {
  final uid = ciyuanxiId.trim();
  if (uid.isEmpty || events.isEmpty) return;
  final prepared = <Map<String, dynamic>>[];
  for (final event in events) {
    prepared.add({
      'event_id': _nextEventId(),
      'scene': _defaultScene,
      'model_version': recommendModelVersion,
      ...event,
    });
  }
  for (var offset = 0; offset < prepared.length; offset += _maxBatch) {
    final end = min(offset + _maxBatch, prepared.length);
    final chunk = prepared.sublist(offset, end);
    try {
      await send('report_recommend_events', {
        'ciyuanxi_id': uid,
        'events': chunk,
      });
    } catch (e) {
      // 埋点属尽力而为的非关键路径：失败降级为 debug，避免刷屏或影响播放主流程。
      AppLog.debug('recommend', '行为埋点上报失败: $e');
    }
  }
}

/// 当前展示的日推列表曝光（30 秒内相同批次去重）。
void trackRecommendExposure(
  RecommendActionSender send,
  String ciyuanxiId,
  List<RecommendEventMeta> metas,
) {
  final uid = ciyuanxiId.trim();
  if (uid.isEmpty || metas.isEmpty) return;
  for (final meta in metas) {
    registerRecommendMeta(meta);
  }
  final signature =
      '$uid|${metas.map((m) => '${m.songName}\u001f${m.singer}\u001f${m.strategyId}\u001f${m.position}').join('\u001e')}';
  final now = DateTime.now().millisecondsSinceEpoch;
  if (signature == _lastExposureSignature &&
      now - _lastExposureAt < 30 * 1000) {
    return;
  }
  _lastExposureSignature = signature;
  _lastExposureAt = now;
  unawaited(
    guardFuture(
      sendRecommendEvents(send, uid, [
        for (final meta in metas) meta.toEvent('expose'),
      ]),
      tag: 'lib/src/analytics/recommend_events.dart:163',
    ),
  );
}

void trackRecommendClick(
  RecommendActionSender send,
  String ciyuanxiId,
  RecommendEventMeta meta,
) {
  if (ciyuanxiId.trim().isEmpty) return;
  registerRecommendMeta(meta);
  unawaited(
    guardFuture(
      sendRecommendEvents(send, ciyuanxiId, [meta.toEvent('click')]),
      tag: 'lib/src/analytics/recommend_events.dart:180',
    ),
  );
}

/// 真正起播后记录一次 play；同一路径重复调用去重。
void trackRecommendPlaybackStart(
  RecommendActionSender send,
  String ciyuanxiId, {
  required String path,
  required String title,
  required String artist,
}) {
  if (ciyuanxiId.trim().isEmpty) return;
  final meta = lookupRecommendMeta(path: path, title: title, artist: artist);
  if (meta == null) return;
  if (_activePath == path) return;
  _activePath = path;
  _activeMeta = meta;
  unawaited(
    guardFuture(
      sendRecommendEvents(send, ciyuanxiId, [meta.toEvent('play')]),
      tag: 'lib/src/analytics/recommend_events.dart:202',
    ),
  );
}

/// 自然播完：记录 finish 与已播放时长；仅当前正在跟踪的曲目生效。
void trackRecommendPlaybackFinish(
  RecommendActionSender send,
  String ciyuanxiId, {
  required String path,
  double positionSecs = 0,
  double durationSecs = 0,
}) {
  if (ciyuanxiId.trim().isEmpty) return;
  if (_activePath != path || _activeMeta == null) return;
  final meta = _activeMeta!;
  _activePath = null;
  _activeMeta = null;
  final played = durationSecs > 0
      ? min(max(0.0, positionSecs), durationSecs)
      : max(0.0, positionSecs);
  unawaited(
    guardFuture(
      sendRecommendEvents(send, ciyuanxiId, [
        meta.toEvent('finish', playMs: (played * 1000).round()),
      ]),
      tag: 'lib/src/analytics/recommend_events.dart:226',
    ),
  );
}

/// 切歌/清空队列等提前离开：记录 skip 与已播放时长。
void trackRecommendPlaybackSkip(
  RecommendActionSender send,
  String ciyuanxiId, {
  required String path,
  double positionSecs = 0,
}) {
  if (ciyuanxiId.trim().isEmpty) return;
  if (_activePath != path || _activeMeta == null) return;
  final meta = _activeMeta!;
  _activePath = null;
  _activeMeta = null;
  unawaited(
    guardFuture(
      sendRecommendEvents(send, ciyuanxiId, [
        meta.toEvent('skip', playMs: (max(0.0, positionSecs) * 1000).round()),
      ]),
      tag: 'lib/src/analytics/recommend_events.dart:248',
    ),
  );
}

/// 收藏/加歌单/不喜欢：与既有反馈接口并行写入推荐行为流水。
void trackRecommendFeedback(
  RecommendActionSender send,
  String ciyuanxiId, {
  required String songName,
  required String singer,
  required String eventType,
}) {
  if (ciyuanxiId.trim().isEmpty) return;
  final title = songName.trim();
  if (title.isEmpty) return;
  final found = lookupRecommendMeta(title: title, artist: singer);
  // 收藏/加歌单是全站通用入口：只记录属于日推条目的信号，避免污染日推漏斗
  if (found == null && eventType != 'dislike') return;
  final meta =
      found ?? RecommendEventMeta(songName: title, singer: singer.trim());
  unawaited(
    guardFuture(
      sendRecommendEvents(send, ciyuanxiId, [meta.toEvent(eventType)]),
      tag: 'lib/src/analytics/recommend_events.dart:274',
    ),
  );
}

/// 不喜欢：上报服务端 dislike 并同步写入推荐行为流水（日推 / 手表联动共用）。
Future<void> reportDailyDislike(
  RecommendActionSender send,
  String ciyuanxiId,
  String songName,
  String singer,
) async {
  final uid = ciyuanxiId.trim();
  if (uid.isEmpty) return;
  try {
    await send('report_daily_dislike', {
      'ciyuanxi_id': uid,
      'song_name': songName,
      'singer': singer,
    });
  } catch (e) {
    AppLog.warn('recommend', '上报每日推荐不喜欢失败: $e');
  }
  trackRecommendFeedback(
    send,
    uid,
    songName: songName,
    singer: singer,
    eventType: 'dislike',
  );
}

/// 收藏/加歌单后的每日推荐偏好信号：写入日推喜欢信号并同步行为流水。
Future<void> reportDailyLikeSignals(
  RecommendActionSender send,
  String ciyuanxiId, {
  required String signalType,
  required List<({String songName, String singer})> songs,
}) async {
  if (ciyuanxiId.isEmpty) return;
  final payload = [
    for (final s in songs)
      if (s.songName.trim().isNotEmpty)
        {'song_name': s.songName.trim(), 'singer': s.singer.trim()},
  ];
  if (payload.isEmpty) return;
  try {
    await send('report_daily_like', {
      'ciyuanxi_id': ciyuanxiId,
      'signal_type': signalType,
      'songs': payload,
    });
  } catch (e) {
    // 日推偏好属非关键埋点：失败只记 debug，避免影响收藏主流程。
    AppLog.debug('recommend', '上报每日推荐喜欢信号失败: $e');
  }
  for (final song in songs) {
    trackRecommendFeedback(
      send,
      ciyuanxiId,
      songName: song.songName,
      singer: song.singer,
      eventType: signalType == 'playlist' ? 'playlist' : 'favorite',
    );
  }
}

void resetRecommendEventStateForTests() {
  _metaByPath.clear();
  _metaBySong.clear();
  _activePath = null;
  _activeMeta = null;
  _lastExposureSignature = '';
  _lastExposureAt = 0;
  _eventSeq = 0;
}
