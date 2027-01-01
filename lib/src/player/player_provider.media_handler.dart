import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart' as as_pkg;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' as ja;
import '../core/application_logger.dart';
import '../favorites/favorites_provider.dart';
import '../playlist/playlist_provider.dart';
import '../core/cover_proxy.dart';
import '../recent/recent_provider.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

class XianYuAudioHandler extends as_pkg.BaseAudioHandler
    with as_pkg.SeekHandler, WidgetsBindingObserver {
  PlayerNotifier? _notifier;

  // 划掉多任务后的生命周期证据：只有收到「非 resumed → resumed」转变才认为
  // 用户真的切回了 App，避免 onTaskRemoved 早于 onPause 派发的 ROM 误判。
  bool _lifecycleObserving = false;
  int _taskRemovalEpoch = 0;
  int _lastResumeEpoch = -1;
  bool _sawNonResumedAfterTaskRemoval = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_taskRemovalEpoch == 0) return;
    if (state == AppLifecycleState.resumed) {
      _lastResumeEpoch = _taskRemovalEpoch;
    } else {
      _sawNonResumedAfterTaskRemoval = true;
    }
  }

  void bindNotifier(PlayerNotifier? notifier) {
    _notifier = notifier;
    _materializerCache = notifier == null
        ? null
        : CoverMaterializer(notifier.stateRef.read(coverProxyProvider));
  }

  Future<void> syncMediaItem(QueueItem item, double durationSecs) async {
    _lastSyncItem = item;
    _lastSyncDuration = durationSecs;
    final artUri = await _materializer.artUriFor(item);
    if (_lastSyncItem?.path != item.path) return;
    mediaItem.add(_buildMediaItem(item, durationSecs, artUri));
    unawaited(
      guardFuture(
        _materializer.materializeOnlineArt(item).then((path) {
          if (path != null && _lastSyncItem?.path == item.path) {
            mediaItem.add(
              _buildMediaItem(item, _lastSyncDuration, Uri.file(path)),
            );
          }
        }),
        tag: 'lib/src/player/player_provider.media_handler.dart:51',
      ),
    );
  }

  Future<void> syncQueue(
    List<QueueItem> items,
    Map<String, String> artCache,
  ) async {
    final out = <as_pkg.MediaItem>[];
    for (final item in items) {
      final artUri = await _materializer.artUriForWithCache(item, artCache);
      out.add(
        _buildMediaItem(
          item,
          _lastSyncItem?.path == item.path ? _lastSyncDuration : 0,
          artUri,
        ),
      );
    }
    queue.add(out);
  }

  QueueItem? _lastSyncItem;
  double _lastSyncDuration = 0;

  // ---- Android Auto / MediaBrowser 浏览树 ----
  // root → 收藏 / 最近播放 / 歌单（二级） → 歌曲。歌曲 mediaId 与队列一致
  // （item.path），AA 点击播放经 playMediaItem 按目录上下文整单替换队列后
  // 定位播放。音频类车机端（AA/AudioBrowser 客户端）通用，HiCar 后续可复用。
  // 每目录列表上限 500 首：MediaBrowser 无分页，超大集合会拖慢车机端渲染。
  static const _browseFavorites = 'xy:favorites';
  static const _browseRecent = 'xy:recent';
  static const _browsePlaylists = 'xy:playlists';
  static const _browsePlaylistPrefix = 'xy:playlist:';
  static const _browseMaxChildren = 500;

  final Map<String, List<QueueItem>> _browseContexts = {};

  Ref? get _browseRef => _notifier?.stateRef;

  as_pkg.MediaItem _browseFolder(String mediaId, String title) {
    return as_pkg.MediaItem(
      id: mediaId,
      title: title,
      playable: false, // 0.18 原生侧以 playable 区分 BROWSABLE/PLAYABLE
    );
  }

  Future<as_pkg.MediaItem> _browseSong(QueueItem item) async {
    return as_pkg.MediaItem(
      id: item.path,
      title: item.title,
      artist: item.artist.isEmpty ? null : item.artist,
      album: item.album.isEmpty ? null : item.album,
      duration: item.durationMs > 0
          ? Duration(milliseconds: item.durationMs)
          : null,
      artUri: await _materializer.artUriFor(item),
      playable: true,
    );
  }

  Future<List<QueueItem>?> _resolveSongList(String mediaId, Ref ref) async {
    if (mediaId == _browseFavorites) {
      return [
        for (final e in ref.read(favoritesProvider).entries) e.toQueueItem(),
      ];
    }
    if (mediaId == _browseRecent) {
      return [
        for (final e in ref.read(recentProvider).entries)
          if (e.toQueueItem() != null) e.toQueueItem()!,
      ];
    }
    if (mediaId.startsWith(_browsePlaylistPrefix)) {
      final pid = mediaId.substring(_browsePlaylistPrefix.length);
      for (final p in ref.read(playlistManagerProvider).playlists) {
        if (p.id == pid) {
          return [for (final s in p.songs) importedSongToQueueItem(s)];
        }
      }
      return null;
    }
    return null;
  }

  @override
  Future<List<as_pkg.MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    final ref = _browseRef;
    if (ref == null) return const [];
    if (parentMediaId == 'root') {
      return [
        _browseFolder(_browseFavorites, tr('收藏')),
        _browseFolder(_browseRecent, tr('最近播放')),
        _browseFolder(_browsePlaylists, tr('歌单')),
      ];
    }
    if (parentMediaId == _browsePlaylists) {
      return [
        for (final p in ref.read(playlistManagerProvider).playlists)
          _browseFolder('$_browsePlaylistPrefix${p.id}', p.name),
      ];
    }
    final items = await _resolveSongList(parentMediaId, ref);
    if (items == null) return const [];
    final capped = items.length > _browseMaxChildren
        ? items.sublist(0, _browseMaxChildren)
        : items;
    _browseContexts[parentMediaId] = capped;
    final out = <as_pkg.MediaItem>[];
    for (final item in capped) {
      out.add(await _browseSong(item));
    }
    return out;
  }

  @override
  Future<as_pkg.MediaItem?> getMediaItem(String mediaId) async {
    final ref = _browseRef;
    if (ref == null) return null;
    if (mediaId == _browseFavorites) return _browseFolder(mediaId, tr('收藏'));
    if (mediaId == _browseRecent) {
      return _browseFolder(mediaId, tr('最近播放'));
    }
    if (mediaId == _browsePlaylists) return _browseFolder(mediaId, tr('歌单'));
    if (mediaId.startsWith(_browsePlaylistPrefix)) {
      final pid = mediaId.substring(_browsePlaylistPrefix.length);
      for (final p in ref.read(playlistManagerProvider).playlists) {
        if (p.id == pid) return _browseFolder(mediaId, p.name);
      }
      return null;
    }
    for (final items in _browseContexts.values) {
      final idx = items.indexWhere((e) => e.path == mediaId);
      if (idx >= 0) return await _browseSong(items[idx]);
    }
    return null;
  }

  @override
  Future<void> playMediaItem(as_pkg.MediaItem mediaItem) async {
    final ref = _browseRef;
    final notifier = _notifier;
    if (ref == null || notifier == null) return;
    final id = mediaItem.id;
    if (id.startsWith('xy:')) return; // 目录节点不可播
    // 命中已缓存的目录上下文 → 整单替换队列并定位播放（车机上下文 = 完整列表）
    for (final entry in _browseContexts.entries) {
      final idx = entry.value.indexWhere((e) => e.path == id);
      if (idx >= 0) {
        await notifier.playQueue(entry.value, startIndex: idx);
        return;
      }
    }
    // 缓存未命中（车机残留项 / 冷启动）：解析本地目录兜底
    for (final dir in const [_browseFavorites, _browseRecent]) {
      final items = await _resolveSongList(dir, ref);
      if (items == null) continue;
      final idx = items.indexWhere((e) => e.path == id);
      if (idx >= 0) {
        final capped = items.length > _browseMaxChildren
            ? items.sublist(0, _browseMaxChildren)
            : items;
        _browseContexts[dir] = capped;
        await notifier.playQueue(capped, startIndex: idx);
        return;
      }
    }
    // 不在任何本地目录：若恰好在当前队列则跳播，否则忽略
    final idx = notifier.state.queue.indexWhere((e) => e.path == id);
    if (idx >= 0) await notifier.playQueueItem(idx);
  }

  /// 蓝牙歌词：把当前歌词行写入 MediaSession 元数据标题，车机经蓝牙
  /// AVRCP 读取后即可在屏幕上滚动显示歌词（仅作用于 path 匹配的曲目，
  /// 切歌后自动失效回退真实标题，无需依赖监听顺序）。
  String? _bluetoothLyric;
  String? _bluetoothLyricPath;

  Future<void> setBluetoothLyric(
    String? line, {
    required String songPath,
  }) async {
    if (line == null) {
      if (_bluetoothLyricPath == songPath) _bluetoothLyricPath = null;
      _bluetoothLyric = null;
    } else {
      _bluetoothLyric = line;
      _bluetoothLyricPath = songPath;
    }
    final item = _lastSyncItem;
    if (item != null) {
      final artUri = await _materializer.artUriFor(item);
      mediaItem.add(_buildMediaItem(item, _lastSyncDuration, artUri));
    }
  }

  /// 通知栏逐行歌词：把当前歌词行写进 MediaItem.extras（NOTIF_LYRICS_LINE），
  /// 原生 AudioService.buildNotification 读取后渲染为「标题=歌名 / 正文=歌词 /
  /// 副标题=歌手」。与蓝牙歌词同一套防串台策略：仅作用于 path 匹配的曲目，
  /// 切歌后 extras 自动失效回退原排版。
  String? _notifLyric;
  String? _notifLyricPath;

  Future<void> setNotifLyric(String? line, {required String songPath}) async {
    if (line == null) {
      if (_notifLyricPath == songPath) _notifLyricPath = null;
      _notifLyric = null;
    } else {
      _notifLyric = line;
      _notifLyricPath = songPath;
    }
    final item = _lastSyncItem;
    if (item != null) {
      final artUri = await _materializer.artUriFor(item);
      mediaItem.add(_buildMediaItem(item, _lastSyncDuration, artUri));
    }
  }

  CoverMaterializer? _materializerCache;
  CoverMaterializer get _materializer => _materializerCache ??=
      CoverMaterializer(_browseRef?.read(coverProxyProvider) ?? CoverProxy());

  as_pkg.MediaItem _buildMediaItem(
    QueueItem item,
    double durationSecs,
    Uri? artUri,
  ) {
    final lyricTitle =
        _bluetoothLyric != null && item.path == _bluetoothLyricPath
        ? _bluetoothLyric
        : null;
    final notifLyric = _notifLyric != null && item.path == _notifLyricPath
        ? _notifLyric
        : null;
    // iOS（darwin 侧 setMediaItem）只认 extras['artCacheFile'] 本地路径
    // 加载 MPMediaItemArtwork，file:// artUri 不生效——播控中心/锁屏封面
    // 必须随 extras 下发。Android 走 artUri file://，两条路互不影响
    final artCacheFile = artUri?.scheme == 'file' ? artUri!.toFilePath() : null;
    return as_pkg.MediaItem(
      id: item.path,
      album: item.album.isEmpty ? tr('弦予音乐') : item.album,
      title: lyricTitle ?? item.title,
      artist: item.artist.isEmpty ? tr('未知歌手') : item.artist,
      duration: durationSecs > 0
          ? Duration(milliseconds: (durationSecs * 1000).round())
          : null,
      artUri: artUri,
      // audio_service 序列化：字符串 extras 落 MediaMetadataCompat.putString，
      // 原生经 mediaMetadata.getString 直读
      extras: (notifLyric == null && artCacheFile == null)
          ? null
          : <String, dynamic>{
              'NOTIF_LYRICS_LINE': ?notifLyric,
              'artCacheFile': ?artCacheFile,
            },
    );
  }

  void syncPlaybackState({
    required bool isPlaying,
    required double positionSecs,
    required double durationSecs,
    required bool isFavorite,
    required int playMode,
    int? queueIndex,
  }) {
    playbackState.add(
      as_pkg.PlaybackState(
        controls: [
          as_pkg.MediaControl.skipToPrevious,
          if (isPlaying)
            as_pkg.MediaControl.pause
          else
            as_pkg.MediaControl.play,
          as_pkg.MediaControl.skipToNext,
          as_pkg.MediaControl(
            androidIcon: isFavorite
                ? 'drawable/ic_notif_favorite_filled'
                : 'drawable/ic_notif_favorite',
            label: isFavorite ? tr('取消收藏') : tr('收藏'),
            action: as_pkg.MediaAction.custom,
            customAction: const as_pkg.CustomMediaAction(
              name: 'toggleFavorite',
            ),
          ),
          as_pkg.MediaControl(
            androidIcon: _playModeIcon(playMode),
            label: _playModeLabel(playMode),
            action: as_pkg.MediaAction.custom,
            customAction: const as_pkg.CustomMediaAction(name: 'cyclePlayMode'),
          ),
        ],
        systemActions: const {
          as_pkg.MediaAction.seek,
          as_pkg.MediaAction.seekForward,
          as_pkg.MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: _mapProcessingState(),
        playing: isPlaying,
        updatePosition: Duration(milliseconds: (positionSecs * 1000).round()),
        bufferedPosition: _bufferedPosition(positionSecs),
        speed: _playbackSpeed(),
        queueIndex: queueIndex,
      ),
    );
  }

  /// 按 just_audio 播放器真实状态映射（audio_service 与 just_audio 枚举同名，
  /// just_audio 已前缀导入为 ja）。
  as_pkg.AudioProcessingState _mapProcessingState() {
    final notifier = _notifier;
    if (notifier == null) return as_pkg.AudioProcessingState.ready;
    if (notifier.state.resolving) return as_pkg.AudioProcessingState.loading;
    switch (notifier.player.processingState) {
      case ja.ProcessingState.loading:
        return as_pkg.AudioProcessingState.loading;
      case ja.ProcessingState.buffering:
        return as_pkg.AudioProcessingState.buffering;
      case ja.ProcessingState.completed:
        return as_pkg.AudioProcessingState.completed;
      case ja.ProcessingState.ready:
        return as_pkg.AudioProcessingState.ready;
      case ja.ProcessingState.idle:
        // DSP/USB 独占播放时 ExoPlayer 处于 idle；直接上报 idle 会让原生
        // AudioService 触发 stopSelf 退前台。曲目已加载时按 ready 处理，
        // 暂停时的前台退出由 playing=false + androidStopForegroundOnPause 控制。
        return notifier.state.current == null
            ? as_pkg.AudioProcessingState.idle
            : as_pkg.AudioProcessingState.ready;
    }
  }

  Duration _bufferedPosition(double positionSecs) {
    final posMs = (positionSecs * 1000).round();
    final notifier = _notifier;
    if (notifier == null ||
        notifier.state.usbExclusive ||
        notifier.state.dspActive) {
      return Duration(milliseconds: posMs);
    }
    final bufferedMs = notifier.player.bufferedPosition.inMilliseconds;
    return Duration(milliseconds: bufferedMs > posMs ? bufferedMs : posMs);
  }

  double _playbackSpeed() {
    final speed = _notifier?.player.speed ?? 1.0;
    return speed > 0 ? speed : 1.0;
  }

  String _playModeIcon(int mode) => switch (mode) {
    1 => 'drawable/ic_notif_mode_repeat_one',
    2 => 'drawable/ic_notif_mode_shuffle',
    _ => 'drawable/ic_notif_mode_repeat',
  };

  String _playModeLabel(int mode) => switch (mode) {
    1 => tr('单曲循环'),
    2 => tr('随机播放'),
    _ => tr('列表循环'),
  };

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case 'toggleFavorite':
        await _notifier?.toggleFavoriteFromSystem();
      case 'cyclePlayMode':
        await _notifier?.cyclePlayMode();
    }
  }

  @override
  Future<void> play() => _notifier?.resumeFromSystem() ?? Future.value();

  @override
  Future<void> pause() =>
      _notifier?.pauseFromSystem(origin: 'mediasession.pause') ??
      Future.value();

  @override
  Future<void> skipToNext() => _notifier?.next() ?? Future.value();

  @override
  Future<void> skipToPrevious() => _notifier?.previous() ?? Future.value();

  @override
  Future<void> seek(Duration position) =>
      _notifier?.seek(position.inMilliseconds / 1000.0) ?? Future.value();

  @override
  Future<void> stop() =>
      _notifier?.pauseFromSystem(origin: 'mediasession.stop') ?? Future.value();

  @override
  Future<void> onNotificationDeleted() async {
    // 用户划掉通知 = 真正停止：先暂停声音，再走 super.stop() 把
    // processingState 置 idle 触发原生 AudioService.stopSelf() 退出前台并释放
    // WakeLock。stop() 本身保持“暂停”语义不变，避免破坏其它调用方预期。
    try {
      await _notifier
          ?.pauseFromSystem(origin: 'notificationDeleted')
          .timeout(const Duration(seconds: 2));
    } catch (e) {
      AppLog.warn('playgate', '通知划除暂停异常(忽略): $e');
    }
    try {
      await super.stop();
    } catch (e) {
      AppLog.debug('app', 'onNotificationDeleted stop 忽略异常: $e');
    }
  }

  @override
  Future<void> onTaskRemoved() async {
    // 划掉多任务 = 彻底退出进程。暂停只是收尾动作（保存会话/统计），
    // 绝不能挡住 exit(0)：toggle 里 await _player.pause() 若撞上
    // ExoPlayer 主线程楔死（本项目有先例，见 xianyu/diag 楔死探测）
    // 或任何一环抛异常，进程就永远退不出去，表现为"划掉还在播"。
    // 因此 try/catch 全包 + 2 秒超时，无论暂停成败，退出必达。
    final epoch = ++_taskRemovalEpoch;
    _sawNonResumedAfterTaskRemoval =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    _lastResumeEpoch = -1;
    if (!_lifecycleObserving) {
      WidgetsBinding.instance.addObserver(this);
      _lifecycleObserving = true;
    }
    try {
      await _notifier
          ?.pauseFromSystem(origin: 'mediasession.taskRemoved')
          .timeout(const Duration(seconds: 2));
    } catch (e) {
      AppLog.warn('playgate', 'taskRemoved 收尾异常(忽略): $e');
    }
    // 刻意不调用 super.stop()：它会把 processingState 置 idle，原生
    // AudioService 收到 idle 会 stopSelf() -> onDestroy() -> 取消原生 3s 兜底
    // 击杀；暂停已让 playing=false 释放前台/WakeLock，保留原生 3s 兜底作双保险。
    bool userReturnedToForeground() =>
        _lastResumeEpoch == epoch && _sawNonResumedAfterTaskRemoval;
    if (userReturnedToForeground()) return;
    // 正常划卡 400ms 内 Activity 已收到 onPause -> lifecycleState 非 resumed，
    // 直接退出；若调用早于 onPause 派发，则延后 400ms 再判定，避免回调触发瞬间
    // 的 resumed 旧状态被误判为“用户已回到前台”。
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      exit(0);
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (userReturnedToForeground()) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
    exit(0);
  }
}
