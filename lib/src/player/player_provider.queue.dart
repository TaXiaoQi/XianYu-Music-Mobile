import 'dart:async';
import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../core/settings.dart';
import '../analytics/recommend_events.dart';
import '../core/online_quality_probe.dart';
import 'player_provider.dart';

extension PlayerNotifierQueue on PlayerNotifier {
  Future<void> playQueue(
    List<QueueItem> items, {
    int startIndex = 0,
    bool shareLinkPlayback = false,
  }) async {
    if (items.isEmpty) return;
    // 快速双击同一首歌的防抖：300ms 内同参（首曲 path/长度/起点）重复
    // 调用直接忽略，避免并发两条解析链
    final sig = <Object>[
      items.first.path,
      items.length,
      startIndex,
      shareLinkPlayback,
    ];
    final lastSig = lastPlayQueueSig;
    final lastAt = lastPlayQueueAt;
    if (lastSig != null &&
        lastAt != null &&
        lastSig.length == sig.length &&
        lastSig.first == sig.first &&
        lastSig[1] == sig[1] &&
        lastSig[2] == sig[2] &&
        lastSig[3] == sig[3] &&
        DateTime.now().difference(lastAt) < const Duration(milliseconds: 300)) {
      AppLog.debug('play', 'playQueue 300ms 内重复调用，忽略: ${items.first.path}');
      return;
    }
    lastPlayQueueAt = DateTime.now();
    lastPlayQueueSig = sig;
    AppLog.info('play', 'playQueue ${items.length} 首 startIndex=$startIndex');
    // 防御钳制：调用方传入越界索引（如收藏页列表换血后 indexOf=-1）
    // 曾在 items[startIndex] 处 RangeError 直接崩 UI 线程（try 只包
    // 到 _playAt）。任何非法索引都回落到 0，保证不崩
    final start = (startIndex < 0 || startIndex >= items.length)
        ? 0
        : startIndex;
    isShareLinkPlayback = shareLinkPlayback;
    tempQueue.clear();
    _resetShuffleState();
    state = state.copyWith(
      queue: items,
      queueIndex: start,
      current: items[start],
    );
    _syncShuffleRemaining();
    try {
      // 起始曲是用户点播的：不做「已失败音源」快速拦截，真实尝试播放
      await playAt(start, userPicked: true);
    } catch (e, st) {
      AppLog.error('play', 'playQueue 异常: $e\n$st');
      state = state.copyWith(isPlaying: false, resolving: false);
    }
  }

  Future<void> removeFromQueue(int index) async {
    final queue = [...state.queue];
    if (index < 0 || index >= queue.length) return;
    final wasCurrent = index == state.queueIndex;
    queue.removeAt(index);
    tempQueue.removeWhere((t) => t.path == state.queue[index].path);
    if (queue.isEmpty) {
      final leaving = state.current;
      if (leaving != null) {
        final auth = stateRef.read(authProvider.notifier);
        final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
        trackRecommendPlaybackSkip(
          auth.requestAction,
          uid,
          path: leaving.path,
          positionSecs: state.position,
        );
      }
      playEpoch++;
      _resetShuffleState();
      await stopExclusive();
      await player.stop();
      state = const PlaybackState();
      return;
    }
    var newIndex = state.queueIndex;
    if (index < state.queueIndex) {
      newIndex = state.queueIndex - 1;
    } else if (index == state.queueIndex) {
      newIndex = index.clamp(0, queue.length - 1);
    }
    if (wasCurrent) {
      // 先落新队列再续播：_playAt 按 state.queue 取歌，旧队列坐标系
      // 下 newIndex 指向错位（删首元素时会播回刚删的歌）
      state = state.copyWith(queue: queue, queueIndex: newIndex);
      await playAt(newIndex);
    } else {
      state = state.copyWith(queue: queue, queueIndex: newIndex);
    }
    _syncShuffleRemaining();
  }

  Future<void> clearQueue() async {
    final leaving = state.current;
    if (leaving != null) {
      final auth = stateRef.read(authProvider.notifier);
      final uid = stateRef.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
      trackRecommendPlaybackSkip(
        auth.requestAction,
        uid,
        path: leaving.path,
        positionSecs: state.position,
      );
    }
    playEpoch++;
    if (activeProbeKey != null) {
      try {
        onlineQualityProbeRegistry.invalidate(activeProbeKey!);
      } catch (e) {
        AppLog.debug('player', '探测任务清理失败: $e');
      }
      activeProbeKey = null;
    }
    skipDepth = 0;
    sessionQualityOverride = null;
    await stopExclusive();
    try {
      await player.stop();
    } catch (e) {
      AppLog.warn('player', '播放器停止失败: $e');
    }
    state = const PlaybackState();
    tempQueue.clear();
    _resetShuffleState();
    await persistSession();
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= state.queue.length) return;
    if (newIndex < 0 || newIndex >= state.queue.length) return;
    final queue = [...state.queue];
    final item = queue.removeAt(oldIndex);
    queue.insert(newIndex, item);
    var qi = state.queueIndex;
    if (oldIndex == qi) {
      qi = newIndex;
    } else if (oldIndex < qi && newIndex >= qi) {
      qi--;
    } else if (oldIndex > qi && newIndex <= qi) {
      qi++;
    }
    state = state.copyWith(queue: queue, queueIndex: qi);
  }

  Future<void> playQueueItem(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    await playAt(index, userPicked: true);
  }

  Future<void> playNextShare(QueueItem item) async {
    if (state.queue.isEmpty) {
      state = state.copyWith(
        queue: [item],
        queueIndex: 0,
        current: null,
        isPlaying: false,
      );
      return;
    }
    // 对齐桌面端 playNext：进临时队列（最新添加最先播），不插主队列，
    // 下一次正常切歌时优先消费
    tempQueue.insert(0, item);
  }

  /// 消费临时队列首元素：播放瞬间才插入主队列 qi+1 并续播。
  /// 返回是否消费（调用方据此决定是否跳过常规下一首选择）。
  Future<bool> playFromTempQueue() async {
    if (tempQueue.isEmpty) return false;
    final qi = state.queueIndex;
    if (qi < 0 || qi >= state.queue.length) return false;
    final item = tempQueue.removeAt(0);
    final queue = [...state.queue];
    final insertAt = (qi + 1).clamp(0, queue.length);
    queue.insert(insertAt, item);
    state = state.copyWith(queue: queue, queueIndex: qi);
    _syncShuffleRemaining();
    await playAt(insertAt);
    return true;
  }

  Future<void> cyclePlayMode() async {
    final next = (state.playMode + 1) % 3;
    state = state.copyWith(playMode: next);
    _resetShuffleState();
    await stateRef.read(settingsProvider.notifier).setPlayMode(next);
    syncToSystemMediaSession();
  }

  int pickNextIndex() {
    final n = state.queue.length;
    if (n == 0) return -1;
    if (state.playMode == 2) {
      return _randomNextIndex();
    }
    if (state.queueIndex < 0) return 0;
    return (state.queueIndex + 1) % n;
  }

  int _randomNextIndex() {
    // 回退后前进：优先原路消费 future 栈（消费的歌由 _playAt 钩子记账，
    // 当前歌压回 history，对齐桌面端 nextSong 的 future 分支）
    while (shuffleFuture.isNotEmpty) {
      final path = shuffleFuture.removeLast();
      final i = state.queue.indexWhere((q) => q.path == path);
      if (i >= 0) return i;
    }
    return _takeRemainingIndex();
  }

  /// 从本轮洗牌待播序列取下一首：一轮不重播，播完自动重洗。
  int _takeRemainingIndex() {
    _syncShuffleRemaining();
    while (shuffleRemaining.isNotEmpty) {
      final path = shuffleRemaining.removeAt(0);
      final i = state.queue.indexWhere((q) => q.path == path);
      if (i >= 0 && path != state.current?.path) return i;
    }
    return _randomDistinctIndex();
  }

  int randomPrevIndex() {
    if (shuffleHistory.isNotEmpty) {
      final path = shuffleHistory.removeLast();
      final i = state.queue.indexWhere((q) => q.path == path);
      if (i >= 0) {
        if (state.current != null) shuffleFuture.add(state.current!.path);
        return i;
      }
      // 历史项对应的歌曲可能已被移出队列：不把当前歌压回 future，
      // 否则下一次 next() 会立刻弹回到刚离开的歌
    }
    return _takeRemainingIndex();
  }

  int _randomDistinctIndex() {
    final n = state.queue.length;
    if (n <= 1) return 0;
    final cur = state.current?.path;
    final candidates = <int>[];
    for (var i = 0; i < n; i++) {
      if (state.queue[i].path != cur) candidates.add(i);
    }
    if (candidates.isEmpty) return 0;
    return candidates[rand.nextInt(candidates.length)];
  }
}

extension PlayerNotifierShuffle on PlayerNotifier {
  void pushBounded(List<String> target, String path) {
    target.add(path);
    if (target.length > 256) {
      target.removeRange(0, target.length - 256);
    }
  }

  void removeFromShuffleRemaining(String path) {
    final i = shuffleRemaining.indexOf(path);
    if (i >= 0) shuffleRemaining.removeAt(i);
  }

  List<String> _shufflePaths(List<String> paths) {
    final shuffled = [...paths];
    for (var i = shuffled.length - 1; i > 0; i -= 1) {
      final j = rand.nextInt(i + 1);
      final tmp = shuffled[i];
      shuffled[i] = shuffled[j];
      shuffled[j] = tmp;
    }
    return shuffled;
  }

  /// 队列变化后增量同步随机待播序列：删歌剔除、加歌洗入、一轮播完重洗。
  void _syncShuffleRemaining() {
    final paths = state.queue.map((q) => q.path).toSet();
    final currentPath = state.current?.path;

    shuffleCyclePlayed.removeWhere((p) => !paths.contains(p));

    shuffleRemaining.removeWhere(
      (p) =>
          !paths.contains(p) ||
          p == currentPath ||
          shuffleCyclePlayed.contains(p),
    );

    if (!shuffleInitialized) {
      shuffleInitialized = true;
      if (currentPath != null && paths.contains(currentPath)) {
        shuffleCyclePlayed.add(currentPath);
      }
      shuffleRemaining
        ..clear()
        ..addAll(
          _shufflePaths(
            paths
                .where(
                  (p) => p != currentPath && !shuffleCyclePlayed.contains(p),
                )
                .toList(),
          ),
        );
    } else {
      final newlyAdded = paths
          .where(
            (p) =>
                !shuffleKnownPaths.contains(p) &&
                p != currentPath &&
                !shuffleCyclePlayed.contains(p) &&
                !shuffleRemaining.contains(p),
          )
          .toList();
      if (newlyAdded.isNotEmpty) {
        shuffleRemaining
          ..clear()
          ..addAll(_shufflePaths([...shuffleRemaining, ...newlyAdded]));
      }
    }

    shuffleKnownPaths = paths;

    // 一轮播完（或全失效）：清已播集合重新洗一轮
    if (shuffleRemaining.isEmpty && paths.any((p) => p != currentPath)) {
      shuffleCyclePlayed.clear();
      if (currentPath != null) shuffleCyclePlayed.add(currentPath);
      shuffleRemaining
        ..clear()
        ..addAll(_shufflePaths(paths.where((p) => p != currentPath).toList()));
    }
  }

  void _resetShuffleState() {
    shuffleHistory.clear();
    shuffleFuture.clear();
    shuffleRemaining.clear();
    shuffleCyclePlayed.clear();
    shuffleKnownPaths = {};
    shuffleInitialized = false;
  }
}
