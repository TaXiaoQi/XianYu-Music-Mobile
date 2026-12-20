part of 'player_provider.dart';

extension PlayerNotifierShuffle on PlayerNotifier {
  void _pushBounded(List<String> target, String path) {
    target.add(path);
    if (target.length > 256) {
      target.removeRange(0, target.length - 256);
    }
  }

  void _removeFromShuffleRemaining(String path) {
    final i = _shuffleRemaining.indexOf(path);
    if (i >= 0) _shuffleRemaining.removeAt(i);
  }

  List<String> _shufflePaths(List<String> paths) {
    final shuffled = [...paths];
    for (var i = shuffled.length - 1; i > 0; i -= 1) {
      final j = _rand.nextInt(i + 1);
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

    _shuffleCyclePlayed.removeWhere((p) => !paths.contains(p));

    _shuffleRemaining.removeWhere(
      (p) =>
          !paths.contains(p) ||
          p == currentPath ||
          _shuffleCyclePlayed.contains(p),
    );

    if (!_shuffleInitialized) {
      _shuffleInitialized = true;
      if (currentPath != null && paths.contains(currentPath)) {
        _shuffleCyclePlayed.add(currentPath);
      }
      _shuffleRemaining
        ..clear()
        ..addAll(
          _shufflePaths(
            paths
                .where(
                  (p) => p != currentPath && !_shuffleCyclePlayed.contains(p),
                )
                .toList(),
          ),
        );
    } else {
      final newlyAdded = paths
          .where(
            (p) =>
                !_shuffleKnownPaths.contains(p) &&
                p != currentPath &&
                !_shuffleCyclePlayed.contains(p) &&
                !_shuffleRemaining.contains(p),
          )
          .toList();
      if (newlyAdded.isNotEmpty) {
        _shuffleRemaining
          ..clear()
          ..addAll(_shufflePaths([..._shuffleRemaining, ...newlyAdded]));
      }
    }

    _shuffleKnownPaths = paths;

    // 一轮播完（或全失效）：清已播集合重新洗一轮
    if (_shuffleRemaining.isEmpty && paths.any((p) => p != currentPath)) {
      _shuffleCyclePlayed.clear();
      if (currentPath != null) _shuffleCyclePlayed.add(currentPath);
      _shuffleRemaining
        ..clear()
        ..addAll(_shufflePaths(paths.where((p) => p != currentPath).toList()));
    }
  }

  void _resetShuffleState() {
    _shuffleHistory.clear();
    _shuffleFuture.clear();
    _shuffleRemaining.clear();
    _shuffleCyclePlayed.clear();
    _shuffleKnownPaths = {};
    _shuffleInitialized = false;
  }
}
