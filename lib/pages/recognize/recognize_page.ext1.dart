part of 'recognize_page.dart';

extension _RecognizePageStatePart1 on _RecognizePageState {
  AnimationController get _pulse => _pulseC ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  CurvedAnimation get _pulseAnim =>
      _pulseCurved ??= CurvedAnimation(parent: _pulse, curve: Curves.easeInOut);

  bool get _active =>
      _phase == _Phase.recording || _phase == _Phase.recognizing;

  Future<void> _start() async {
    if (_active) return;
    _setState(() {
      _phase = _Phase.recording;
      _progress = 0;
      _error = null;
      _matches = const [];
    });
    try {
      final matches = await _service.recordAndRecognize(
        onProgress: (p) {
          if (mounted) _setState(() => _progress = p);
        },
        onRecorded: () {
          if (mounted) _setState(() => _phase = _Phase.recognizing);
        },
      );
      if (!mounted) return;
      if (matches.isNotEmpty) {
        triggerHaptic(HapticStrength.normal);
      }
      _setState(() {
        _matches = matches;
        _phase = _Phase.done;
        if (matches.isEmpty && _error == null) {
          _error = tr('没有识别到匹配的歌曲，请靠近音源重试');
        }
      });
    } on RecognizeException catch (e) {
      if (!mounted) return;
      _setState(() {
        _phase = _Phase.idle;
        if (e.message == tr('识别已取消')) {
          _error = null;
        } else {
          _error = e.message;
        }
      });
    } catch (e) {
      if (!mounted) return;
      _setState(() {
        _phase = _Phase.idle;
        _error = tr('识别失败：{e}', {'e': e});
      });
    }
  }

  Future<void> _cancel() async {
    await _service.cancel();
  }

  QueueItem _toQueueItem(RecognizeMatch m) {
    final musicInfo = <String, dynamic>{
      'name': m.name,
      'singer': m.singer,
      'albumName': m.albumName,
      'songmid': m.songmid,
      'source': 'kg',
      'interval': m.interval,
      'img': m.img,
      'hash': m.hash,
      'types': [
        for (final e in m.types.entries)
          {
            'type': e.key,
            'size': '',
            'hash': (jsonMap(e.value) ?? const <String, dynamic>{})['hash'],
          },
      ],
      '_types': m.types,
    };
    return QueueItem(
      path: 'lx://kg/${m.songmid}',
      title: m.name,
      artist: m.singer,
      album: m.albumName,
      durationMs: 0,
      onlineSongJson: jsonEncode(musicInfo),
      onlineQuality: _bestQuality(m),
      coverUrl: m.img,
      source: 'kg',
    );
  }

  String _bestQuality(RecognizeMatch m) {
    for (final q in ['flac', '320k', '128k']) {
      if (m.types.containsKey(q)) return q;
    }
    return '320k';
  }

  Future<void> _play(RecognizeMatch m) async {
    final notifier = ref.read(playerProvider.notifier);
    final local = await _findLocalMatch(m);
    if (local != null) {
      await ref.read(libraryProvider.notifier).playList([local], 0);
      if (mounted) {
        showXianYuToast(
          context,
          tr('已匹配本地歌曲'),
          duration: const Duration(seconds: 1),
        );
      }
      return;
    }
    if (mounted) {
      showXianYuToast(
        context,
        tr('正在搜索可播放音源…'),
        duration: const Duration(seconds: 2),
      );
    }
    final online = await _findOnlineMatch(m);
    QueueItem? toPlay = online;
    toPlay ??= await _buildKgFallbackItem(m);
    if (toPlay == null) {
      if (mounted) {
        showXianYuToast(
          context,
          tr('无法播放：请安装支持该音源（酷狗等）的插件'),
          duration: const Duration(seconds: 2),
        );
      }
      return;
    }
    try {
      await notifier.playQueue([toPlay]);
    } catch (e) {
      if (mounted) {
        showXianYuToast(
          context,
          tr('播放失败：{e}', {'e': e.toString()}),
          duration: const Duration(seconds: 2),
        );
      }
      return;
    }
    if (mounted) {
      showXianYuToast(
        context,
        tr('正在解析播放链接…'),
        duration: const Duration(seconds: 1),
      );
    }
  }

  Future<Song?> _findLocalMatch(RecognizeMatch m) async {
    try {
      final dbPath = await ref.read(dbPathProvider.future);
      final json = await searchLibrarySongs(
        dbPath: dbPath,
        query: m.name,
        limit: BigInt.from(50),
      );
      final list = jsonMapList(jsonDecode(json)).map(Song.fromJson).toList();
      Song? titleOnly;
      for (final s in list) {
        if (!_RecognizePageState._titleMatches(m.name, s.title)) continue;
        if (_RecognizePageState._artistMatches(m.singer, s.artist)) return s;
        titleOnly ??= s;
      }
      return titleOnly;
    } catch (_) {
      return null;
    }
  }
}
