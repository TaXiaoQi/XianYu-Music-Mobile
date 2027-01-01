library;

import '../core/json_safe.dart';
import '../core/platform_caps.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../core/application_logger.dart';
import '../core/bounded_cache.dart';
import '../core/settings.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import 'audio_proxy_server.dart';
import 'mv_auto_sync.dart';
import 'mv_host_fallback.dart';
import '../core/mv_source.dart';
import 'player_provider.dart';
part 'mv_provider.ext1.dart';
part 'mv_provider.ext2.dart';

String normalizeMvQuality(String q) {
  final t = q.trim();
  if (t.isEmpty) return '';
  if (t.toLowerCase() == '4k') return '4K';
  return t.toUpperCase();
}

const _kMvIdKeys = [
  'mv',
  'mvHash',
  'mvdata',
  'mvVid',
  'mvId',
  'vid',
  'vid_hash',
  'vhash',
  'bvid',
  'aid',
  'cid',
  'id',
  'songmid',
  'mvid',
  'mid',
  'hash',
];

final BoundedCache<String, bool> _mvProbeResult = BoundedCache(256);

/// 供 Core fixture 锁测试复用：对合并后 song map 按移动语义判定
/// （Core 单点 src/music/mv_id.rs，键序表 _kMvIdKeys 锁于
/// test/core_mv_id_fixture_test.dart）。
bool hasMvIdentityHintForTest(Map<String, dynamic> song) {
  for (final key in _kMvIdKeys) {
    final v = song[key];
    if (v == null) continue;
    final s = v is String ? v.trim() : v.toString();
    if (s.isNotEmpty &&
        s != '0' &&
        s.toLowerCase() != 'false' &&
        s.toLowerCase() != 'null') {
      return true;
    }
  }
  return false;
}

const List<String> mvIdKeysForTest = _kMvIdKeys;

String _mvProbeKey(QueueItem c) {
  try {
    final raw = jsonDecode(c.onlineSongJson ?? '');
    if (raw is! Map) return '';
    final pluginId = raw['pluginId']?.toString() ?? '';
    final songId = _songIdentity(c);
    if (pluginId.isEmpty || songId.isEmpty) return '';
    return '$pluginId|$songId';
  } catch (_) {
    return '';
  }
}

bool _hasMvIdentityHint(QueueItem c) {
  try {
    final song = mvSongOf(c);
    for (final key in _kMvIdKeys) {
      final v = song[key];
      if (v == null) continue;
      final s = v is String ? v.trim() : v.toString();
      if (s.isNotEmpty &&
          s != '0' &&
          s.toLowerCase() != 'false' &&
          s.toLowerCase() != 'null') {
        return true;
      }
    }
  } catch (_) {
    /* 解析失败按默认值处理 */
  }
  return false;
}

bool mvSupports(QueueItem? c) {
  if (c == null) return false;
  final key = _mvProbeKey(c);
  if (key.isNotEmpty && _mvProbeResult.containsKey(key)) {
    return _mvProbeResult[key]!;
  }
  return _hasMvIdentityHint(c);
}

Map<String, dynamic> mvSongOf(QueueItem c) {
  final js = c.onlineSongJson;
  if (js != null && js.isNotEmpty) {
    try {
      final raw = (jsonMap(jsonDecode(js)) ?? const <String, dynamic>{});
      if ((raw['format'] == 'musicfree' || raw['format'] == 'anime') &&
          raw['musicInfo'] is Map) {
        final song = Map<String, dynamic>.from(
          jsonMap(raw['musicInfo']) ?? const <String, dynamic>{},
        );
        final rawMap = song['rawData'];
        if (rawMap is Map) {
          for (final k in const ['mv', 'mvVid', 'mvId', 'vid']) {
            if (rawMap[k] != null && song[k] == null) song[k] = rawMap[k];
          }
        }
        if (raw['pluginId'] != null) {
          song['pluginId'] = raw['pluginId'];
        }
        final plugin = raw['plugin'];
        if (plugin != null) {
          song['plugin'] = plugin;
        }
        return song;
      }
      return raw;
    } catch (_) {
      /* 解析失败按默认值处理 */
    }
  }
  return {
    'source': c.source,
    'path': c.path,
    'title': c.title,
    'artist': c.artist,
  };
}

class MvState {
  final bool requested;

  final bool ready;

  final bool loading;

  final MvSource? source;

  final VideoPlayerController? controller;

  final String phase;

  final int bufferedSec;

  final bool audioTakenOver;

  const MvState({
    this.requested = false,
    this.ready = false,
    this.loading = false,
    this.source,
    this.controller,
    this.phase = '',
    this.bufferedSec = 0,
    this.audioTakenOver = false,
  });

  bool get active => requested;

  MvState copyWith({String? phase, int? bufferedSec, bool? audioTakenOver}) =>
      MvState(
        requested: requested,
        ready: ready,
        loading: loading,
        source: source,
        controller: controller,
        phase: phase ?? this.phase,
        bufferedSec: bufferedSec ?? this.bufferedSec,
        audioTakenOver: audioTakenOver ?? this.audioTakenOver,
      );

  MvState refresh() => MvState(
    requested: requested,
    ready: ready,
    loading: loading,
    source: source,
    controller: controller,
    phase: phase,
    bufferedSec: bufferedSec,
    audioTakenOver: audioTakenOver,
  );
}

String _songIdentity(QueueItem? c) {
  if (c == null) return '';
  final song = mvSongOf(c);
  final buf = <String>[];
  for (final k in _kMvIdKeys) {
    final v = song[k];
    if (_isValidIdValue(v)) {
      buf.add('$k=$v');
      break;
    }
  }
  buf.add('${c.title}|${c.artist}');
  return buf.join('&');
}

bool _isValidIdValue(Object? v) {
  if (v == null) return false;
  final s = v.toString().trim();
  return s.isNotEmpty &&
      s != '0' &&
      s != 'false' &&
      s != 'null' &&
      s != '{}' &&
      s != '[]';
}

bool _sameSong(QueueItem? a, QueueItem? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return _songIdentity(a) == _songIdentity(b);
}

class MvNotifier extends StateNotifier<MvState> {
  MvState get _extState => state;
  set _extState(MvState value) => state = value;

  MvNotifier(this._ref) : super(const MvState()) {
    _syncTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _syncTimeline(),
    );
    _ref.listen<QueueItem?>(playerProvider.select((s) => s.current), (
      prev,
      next,
    ) {
      if (prev == next) return;
      syncSong(next);
    });
    _ref.listen<bool>(playerProvider.select((s) => s.isPlaying), (
      prev,
      playing,
    ) {
      if (playing) return;
      if (!state.requested || !state.ready) return;
      final pn = _ref.read(playerProvider.notifier);
      if (pn.lastPauseOrigin == 'audioInterruption' ||
          pn.lastPauseOrigin == 'becomingNoisy' ||
          pn.lastPauseOrigin == 'queueEnded') {
        return;
      }
      if (DateTime.now().difference(pn.lastUserPauseAt).inMilliseconds < 1500) {
        return;
      }
      final now = DateTime.now();
      if (now.difference(_guardWindowStart) > const Duration(minutes: 1)) {
        _guardWindowStart = now;
        _guardCount = 0;
      }
      _guardCount++;
      if (_guardCount > 8) {
        AppLog.warn('mv', 'focus-fight guard give up (8/min)');
        return;
      }
      AppLog.warn(
        'mv',
        'non-user pause while mv active, auto resume #$_guardCount',
      );
      Future<void>.delayed(const Duration(milliseconds: 450), () async {
        if (!mounted || !state.requested || !state.ready) return;
        final s = _ref.read(playerProvider);
        if (s.isPlaying || s.current == null) return;
        await _ref.read(playerProvider.notifier).resumeAfterMvPause();
      });
    });
    _ref.listen<double>(volumeProvider, (_, v) {
      final c = state.controller;
      if (_audioTakenOver && c != null && c.value.isInitialized) {
        unawaited(
          guardFuture(
            c.setVolume(v.clamp(0.0, 1.0)),
            tag: 'lib/src/player/mv_provider.dart:295',
          ),
        );
      }
    });
  }

  bool _audioTakenOver = false;

  bool _mvResolveAmbiguous = false;

  // —— MV 解析降噪（仅影响日志与重复探测，不改变解析结果）——
  /// 本源插件已明确答复"无 MV"的歌曲：会话内不再重复走三档梯次
  final Set<String> _mvNoResultCache = {};

  /// 本源插件确定性答复过"无 MV"（方法存在且返回空），才允许写缓存
  bool _mvResolvedDefinitive = false;

  /// 已告警过一次"全链路无 MV"的插件，后续同类告警降为 debug
  final Set<String> _mvFailWarned = {};

  int _guardCount = 0;

  DateTime _guardWindowStart = DateTime.fromMillisecondsSinceEpoch(0);

  final Ref _ref;

  Timer? _syncTimer;

  int _requestVersion = 0;

  QueueItem? _song;

  int _syncOffsetMs = 0;

  String? _lastInitError;

  Timer? _initProgressTimer;

  /// 歌曲在 MV 探测里的会话级标识：源插件 + 尽力而为的歌曲唯一键
  static String? _mvEmptyKey(Map<String, dynamic> song) {
    final sourceId =
        song['pluginId']?.toString() ?? song['source']?.toString() ?? '';
    final id =
        (song['songmid'] ??
                song['songId'] ??
                song['vid'] ??
                song['hash'] ??
                song['id'])
            ?.toString();
    final title = song['title']?.toString() ?? '';
    final artist = song['artist']?.toString() ?? '';
    if ((id == null || id.isEmpty) && (title.isEmpty || artist.isEmpty)) {
      return null;
    }
    return '$sourceId|$id|$title|$artist';
  }

  static List<String> _qualityCandidates(String quality) {
    const ladder = ['4K', '1080P', '720P', '480P', '360P'];
    final idx = ladder.indexOf(quality);
    final start = idx < 0 ? 2 : idx;
    return [
      for (var i = start; i < ladder.length && i < start + 3; i++) ladder[i],
    ];
  }

  static String _songIdentityForPluginMatch(
    Map<String, dynamic> song,
    String sourceId,
  ) {
    final raw = song['rawData'];
    final rawMap = raw is Map ? raw : null;
    return [
      sourceId,
      song['source'],
      song['platform'],
      rawMap?['source'],
      rawMap?['platform'],
      song['plugin'],
      song['plugin'] is Map
          ? (jsonMap(song['plugin']) ?? const <String, dynamic>{})['name']
          : song['plugin']?.toString(),
    ].whereType<String>().join(' ');
  }

  static const _kSourceToMfKeywords = <String, List<String>>{
    'kg': ['酷狗', 'kugou'],
    'kugou': ['酷狗', 'kugou'],
    'kw': ['酷我', 'kuwo'],
    'kuwo': ['酷我', 'kuwo'],
    'qq': ['QQ音乐', 'qq', 'tencent'],
    'tencent': ['QQ音乐', 'qq', 'tencent'],
    'wy': ['网易云', 'netease', '163'],
    'netease': ['网易云', 'netease', '163'],
    '163': ['网易云', 'netease', '163'],
    'migu': ['咪咕', 'migu', 'mg'],
    'mg': ['咪咕', 'migu', 'mg'],
    'bili': ['bilibili', 'bili', 'B站'],
    'bilibili': ['bilibili', 'bili', 'B站'],
    'qishui': ['汽水', 'qishui'],
    'qishu': ['汽水', 'qishui'],
  };

  int _missCount = 0;

  bool _lastBuffering = false;

  int _stallTicks = 0;

  int _lastVposMs = -1;

  double _lastApMs = -1;

  DateTime? _lastRestartAt;

  int _restartCount = 0;

  DateTime? _lastSeekAt;

  @override
  void dispose() {
    _syncTimer?.cancel();
    _initProgressTimer?.cancel();
    state.controller?.dispose();
    super.dispose();
  }
}

final mvProvider = StateNotifierProvider<MvNotifier, MvState>(
  (ref) => MvNotifier(ref),
);
