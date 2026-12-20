import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import '../home/daily_recommend.dart';
import '../player/player_provider.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_search.dart';
import '../plugin/sheet_cache.dart';
import '../rust/api.dart' as rust;
import '../sync/sync_trigger.dart';

class FavoriteEntry {
  final String path;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String? onlineSongJson;
  final String? onlineQuality;
  final String? coverUrl;
  final String? source;
  final String? onlineInfoJson;
  final int addedAt;

  /// 本地形态条目文件丢失且重扫无法重匹配：标灰保留（QQ 音乐同款），
  /// 重扫匹配/插件转在线后自动清除
  final bool stale;

  FavoriteEntry({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    this.durationMs = 0,
    this.onlineSongJson,
    this.onlineQuality,
    this.coverUrl,
    this.source,
    this.onlineInfoJson,
    required this.addedAt,
    this.stale = false,
  });

  bool get isOnline => path.startsWith('lx://') || path.startsWith('plugin://');

  QueueItem toQueueItem() => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    onlineSongJson: onlineSongJson,
    onlineQuality: onlineQuality,
    coverUrl: coverUrl,
    source: source,
    onlineInfoJson: onlineInfoJson,
  );

  Map<String, dynamic> toJson() => {
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
    'onlineSongJson': onlineSongJson,
    'onlineQuality': onlineQuality,
    'coverUrl': coverUrl,
    'source': source,
    'onlineInfoJson': onlineInfoJson,
    'addedAt': addedAt,
    if (stale) 'stale': true,
  };

  factory FavoriteEntry.fromJson(Map<String, dynamic> j) => FavoriteEntry(
    path: j['path'] as String? ?? '',
    title: j['title'] as String? ?? '',
    artist: j['artist'] as String? ?? '',
    album: j['album'] as String? ?? '',
    durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
    onlineSongJson: j['onlineSongJson'] as String?,
    onlineQuality: j['onlineQuality'] as String?,
    coverUrl: j['coverUrl'] as String?,
    source: j['source'] as String?,
    onlineInfoJson: j['onlineInfoJson'] as String?,
    addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
    stale: j['stale'] == true,
  );

  FavoriteEntry copyWith({
    String? path,
    int? durationMs,
    String? onlineSongJson,
    String? onlineQuality,
    String? coverUrl,
    String? source,
    String? onlineInfoJson,
    bool? stale,
  }) => FavoriteEntry(
    path: path ?? this.path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs ?? this.durationMs,
    onlineSongJson: onlineSongJson ?? this.onlineSongJson,
    onlineQuality: onlineQuality ?? this.onlineQuality,
    coverUrl: coverUrl ?? this.coverUrl,
    source: source ?? this.source,
    onlineInfoJson: onlineInfoJson ?? this.onlineInfoJson,
    addedAt: addedAt,
    stale: stale ?? this.stale,
  );
}

class FavoriteCollection {
  final String key;
  final String kind;
  final String pluginId;
  final String title;
  final String subtitle;
  final String? coverUrl;
  final Map<String, dynamic> raw;
  final int addedAt;

  FavoriteCollection({
    required this.key,
    required this.kind,
    required this.pluginId,
    required this.title,
    required this.subtitle,
    this.coverUrl,
    required this.raw,
    required this.addedAt,
  });

  Map<String, dynamic> toJson() => {
    'key': key,
    'kind': kind,
    'pluginId': pluginId,
    'title': title,
    'subtitle': subtitle,
    'coverUrl': coverUrl,
    'raw': raw,
    'addedAt': addedAt,
  };

  factory FavoriteCollection.fromJson(Map<String, dynamic> j) =>
      FavoriteCollection(
        key: j['key'] as String? ?? '',
        kind: j['kind'] as String? ?? 'playlist',
        pluginId: j['pluginId'] as String? ?? '',
        title: j['title'] as String? ?? '',
        subtitle: j['subtitle'] as String? ?? '',
        coverUrl: j['coverUrl'] as String?,
        raw: (j['raw'] as Map? ?? const {}).cast<String, dynamic>(),
        addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
      );
}

class FavoritesStore {
  static const _key = 'xianyu_favorites_v1';

  Future<List<FavoriteEntry>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => FavoriteEntry.fromJson(e.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveAll(List<FavoriteEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(entries.map((e) => e.toJson()).toList()),
    );
  }
}

class FavoritesState {
  final List<FavoriteEntry> entries;
  final List<FavoriteCollection> collections;
  final bool loading;

  const FavoritesState({
    this.entries = const [],
    this.collections = const [],
    this.loading = true,
  });

  FavoritesState copyWith({
    List<FavoriteEntry>? entries,
    List<FavoriteCollection>? collections,
    bool? loading,
  }) {
    return FavoritesState(
      entries: entries ?? this.entries,
      collections: collections ?? this.collections,
      loading: loading ?? this.loading,
    );
  }

  bool contains(String path) => entries.any((e) => e.path == path);

  bool isCollectionFavorite(String key) => collections.any((c) => c.key == key);
}

class FavoritesCollectionStore {
  static const _key = 'xianyu_favorite_collections_v1';

  Future<List<FavoriteCollection>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => FavoriteCollection.fromJson(e.cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveAll(List<FavoriteCollection> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }
}

class FavoritesManager extends StateNotifier<FavoritesState> {
  FavoritesManager(this._ref) : super(const FavoritesState()) {
    refresh();
  }

  final Ref _ref;
  final FavoritesStore _store = FavoritesStore();
  final FavoritesCollectionStore _collectionStore = FavoritesCollectionStore();
  Future<void> _persistQueue = Future<void>.value();
  // 歌单收藏写盘也串行化：并发 toggle/reorder 时，后者会覆盖前者的结果
  Future<void> _collectionQueue = Future<void>.value();

  Future<void> _runCollectionSerialized(Future<void> Function() task) {
    final result = _collectionQueue.then((_) => task());
    _collectionQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _persist(List<FavoriteEntry> entries) {
    final task = _persistQueue.then((_) => _store.saveAll(entries));
    _persistQueue = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  Future<void> refresh() async {
    await _persistQueue;
    final entries = await _store.loadAll();
    final loaded = await _collectionStore.loadAll();
    final collections = loaded.where((c) => c.kind != 'toplist').toList();
    if (collections.length != loaded.length) {
      await _runCollectionSerialized(
        () => _collectionStore.saveAll(collections),
      );
    }
    state = FavoritesState(
      entries: entries,
      collections: collections,
      loading: false,
    );
  }

  bool isFavorite(String path) => state.entries.any((e) => e.path == path);

  Future<void> toggle(QueueItem item) async {
    final existing = state.entries.where((e) => e.path == item.path).toList();
    if (existing.isNotEmpty) {
      await remove(item.path);
    } else {
      await add(item);
    }
  }

  Future<void> add(QueueItem item) async {
    if (isFavorite(item.path)) return;
    final entry = FavoriteEntry(
      path: item.path,
      title: item.title,
      artist: item.artist,
      album: item.album,
      durationMs: item.durationMs,
      onlineSongJson: item.onlineSongJson,
      onlineQuality: item.onlineQuality,
      coverUrl: item.coverUrl,
      source: item.source,
      onlineInfoJson: item.onlineInfoJson,
      addedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final entries = [entry, ...state.entries];
    state = FavoritesState(entries: entries, loading: false);
    await _persist(entries);
    SyncTrigger.markDirty(const {SyncTrigger.favorites});
    unawaited(
      reportDailyLikeSignals(
        _ref.read(authProvider.notifier),
        _ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '',
        signalType: 'favorite',
        songs: [(songName: item.title, singer: item.artist)],
      ),
    );
  }

  Future<void> addAll(List<QueueItem> items) async {
    if (items.isEmpty) return;
    final existing = state.entries;
    final existingPaths = existing.map((e) => e.path).toSet();
    final now = DateTime.now().millisecondsSinceEpoch;
    final newEntries = <FavoriteEntry>[];
    final signalSongs = <({String songName, String singer})>[];
    for (final item in items) {
      if (existingPaths.contains(item.path)) continue;
      newEntries.add(
        FavoriteEntry(
          path: item.path,
          title: item.title,
          artist: item.artist,
          album: item.album,
          durationMs: item.durationMs,
          onlineSongJson: item.onlineSongJson,
          onlineQuality: item.onlineQuality,
          coverUrl: item.coverUrl,
          source: item.source,
          onlineInfoJson: item.onlineInfoJson,
          addedAt: now,
        ),
      );
      signalSongs.add((songName: item.title, singer: item.artist));
    }
    if (newEntries.isEmpty) return;
    final entries = [...newEntries, ...existing];
    state = FavoritesState(entries: entries, loading: false);
    await _persist(entries);
    SyncTrigger.markDirty(const {SyncTrigger.favorites});
    if (signalSongs.isNotEmpty) {
      unawaited(
        reportDailyLikeSignals(
          _ref.read(authProvider.notifier),
          _ref.read(authProvider).user?.ciyuanxiId?.trim() ?? '',
          signalType: 'favorite',
          songs: signalSongs,
        ),
      );
    }
  }

  Future<void> remove(String path) async {
    final entries = state.entries.where((e) => e.path != path).toList();
    state = FavoritesState(entries: entries, loading: false);
    await _persist(entries);
    SyncTrigger.markDirty(const {SyncTrigger.favorites});
  }

  /// 整表替换（手动覆盖下载专用）：不经 add/addAll 的去重与信号上报，
  /// 不触发每日红心信号，直接以给定列表落盘。
  Future<void> replaceAll(List<FavoriteEntry> entries) async {
    state = FavoritesState(entries: entries, loading: false);
    await _persist(entries);
  }

  Future<void> reorderEntries(List<String> orderedPaths) async {
    final current = state.entries;
    final pathSet = orderedPaths.toSet();
    final byPath = {for (final e in current) e.path: e};
    final entries = <FavoriteEntry>[
      for (final path in orderedPaths)
        if (byPath.containsKey(path)) byPath[path]!,
      for (final e in current)
        if (!pathSet.contains(e.path)) e,
    ];
    state = state.copyWith(entries: entries, loading: false);
    await _persist(entries);
    SyncTrigger.markDirty(const {SyncTrigger.favorites});
  }

  Future<void> clear() async {
    state = FavoritesState(
      entries: const [],
      collections: state.collections,
      loading: false,
    );
    await _persist(const []);
    SyncTrigger.markDirty(const {SyncTrigger.favorites});
  }

  Future<void> toggleCollection({
    required String kind,
    required String pluginId,
    required String title,
    String subtitle = '',
    String? coverUrl,
    required Map<String, dynamic> raw,
  }) {
    return _runCollectionSerialized(() async {
      final key = '$kind:$pluginId:$title';
      final current = state.collections;
      if (current.any((c) => c.key == key)) {
        final removed = current.firstWhere((c) => c.key == key);
        final next = current.where((c) => c.key != key).toList();
        await _collectionStore.saveAll(next);
        state = state.copyWith(collections: next);
        // 取消收藏歌单时同步清理详情页缓存
        if (kind == 'playlist') {
          await SheetCache.deleteFor(
            pluginId: removed.pluginId,
            title: removed.title,
            raw: removed.raw,
          );
        }
        return;
      }
      final item = FavoriteCollection(
        key: key,
        kind: kind,
        pluginId: pluginId,
        title: title,
        subtitle: subtitle,
        coverUrl: coverUrl,
        raw: raw,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );
      final next = [item, ...current];
      await _collectionStore.saveAll(next);
      state = state.copyWith(collections: next);
    });
  }

  Future<void> reorderCollections(List<String> orderedKeys) {
    return _runCollectionSerialized(() async {
      final current = state.collections;
      final keySet = orderedKeys.toSet();
      final byKey = {for (final c in current) c.key: c};
      final result = <FavoriteCollection>[
        for (final k in orderedKeys)
          if (byKey.containsKey(k)) byKey[k]!,
        for (final c in current)
          if (!keySet.contains(c.key)) c,
      ];
      await _collectionStore.saveAll(result);
      state = state.copyWith(collections: result);
    });
  }

  /// 按条目播放：点击时在【当前】收藏列表里按 path 实时解析索引。
  /// 页面闭包持有的行快照可能因同步/刷新与 provider 最新状态错位
  ///（旧实现先 indexOf 预算索引再透传，列表换血后得到 -1，
  /// playQueue 里 items[-1] 直接 RangeError 崩 UI 线程）。
  /// 重扫对账（2026-12-05 用户定稿：死收藏绝不自动移除，QQ 音乐同款标灰保留）。
  ///
  /// 收藏以 path 为键的快照，本地文件删除/搬移后感知不到：死条目在收藏/
  /// 「听过最多」里恒显示「本地」角标且播放必失败（用户反馈根因）。本地
  /// 曲库重扫完成后由 scanAllFolders 调用，把收藏快照对齐到新库：
  /// - path 仍在库中：保留，已标失效的自动恢复激活；
  /// - path 失效：按「曲名一致 + 时长±2s（未知则放行）+ 歌手加分」在库内
  ///   重匹配（文件改名/搬移/重新下载场景），命中改写 path，收藏不丢；
  /// - 无法重匹配：保留条目并标失效（stale），UI 标灰 +「失效」角标，
  ///   等新本地文件/重扫匹配时自动激活，或点播时插件转在线。
  /// 在线/云盘收藏不参与（path 不是本地文件系统概念）。返回是否变更。
  Future<bool> reconcileWithLibrary(
    List<({String path, String title, String artist, int durationMs})> library,
  ) async {
    // Core 优先（music/match_norm::simple_norm，7202283）；桥异常回退 Dart 原实现
    String norm(String s) {
      try {
        return rust.simpleNorm(text: s);
      } catch (e) {
        AppLog.debug('app', 'favorites_provider 忽略异常: $e');
      }
      return s.trim().toLowerCase();
    }

    final byPath = {for (final s in library) s.path: true};
    // 曲库候选快照 JSON 化一次，整批重绑定共用（避免逐条重复序列化）。
    // 匹配核心在 Rust core（rebind_match::rebind_pick），失败/未加载时回退
    // 内联实现；仅 path 失效条目进入匹配，通常为少量条目。
    final libraryJson = jsonEncode([
      for (final s in library)
        {
          'path': s.path,
          'title': s.title,
          'artist': s.artist,
          'durationMs': s.durationMs,
        },
    ]);
    var coreRebindOk = true;
    int? corePick(FavoriteEntry e) {
      if (!coreRebindOk) return null;
      try {
        return rust
            .rebindPick(
              title: e.title,
              artist: e.artist,
              durationMs: e.durationMs,
              libraryJson: libraryJson,
              fields: const ['title', 'artist', 'durationMs'],
            )
            ?.toInt();
      } catch (_) {
        coreRebindOk = false;
        return null;
      }
    }

    var changed = false;
    var rebound = 0;
    var staled = 0;
    final next = <FavoriteEntry>[];
    for (final e in state.entries) {
      if (e.isOnline ||
          e.path.startsWith('cloud://') ||
          byPath.containsKey(e.path)) {
        // path 回到库中（或本就在线）：清除历史失效标记，重新激活
        if (e.stale) {
          next.add(e.copyWith(stale: false));
          changed = true;
        } else {
          next.add(e);
        }
        continue;
      }
      // path 已不在库中：曲名一致 + 时长门槛内找替身
      FavoriteEntry? best;
      final picked = corePick(e);
      if (picked != null) {
        final s = library[picked];
        best = FavoriteEntry(
          path: s.path,
          title: e.title,
          artist: e.artist,
          album: e.album,
          durationMs: e.durationMs,
          onlineSongJson: e.onlineSongJson,
          onlineQuality: e.onlineQuality,
          coverUrl: e.coverUrl,
          source: e.source,
          onlineInfoJson: e.onlineInfoJson,
          addedAt: e.addedAt,
        );
      } else if (!coreRebindOk) {
        // Dart fallback：与 Core rebind_pick 语义对齐的原始实现
        var bestScore = -1;
        for (final s in library) {
          if (s.title.trim().isEmpty || norm(s.title) != norm(e.title)) {
            continue;
          }
          final diff = (s.durationMs - e.durationMs).abs();
          final durOk = e.durationMs <= 0 || s.durationMs <= 0 || diff <= 2000;
          if (!durOk) continue;
          final artistHit =
              e.artist.trim().isEmpty ||
              s.artist.trim().isEmpty ||
              norm(s.artist).contains(norm(e.artist)) ||
              norm(e.artist).contains(norm(s.artist));
          final score = (artistHit ? 1000000 : 0) - diff;
          if (score > bestScore) {
            bestScore = score;
            best = FavoriteEntry(
              path: s.path,
              title: e.title,
              artist: e.artist,
              album: e.album,
              durationMs: e.durationMs,
              onlineSongJson: e.onlineSongJson,
              onlineQuality: e.onlineQuality,
              coverUrl: e.coverUrl,
              source: e.source,
              onlineInfoJson: e.onlineInfoJson,
              addedAt: e.addedAt,
            );
          }
        }
      }
      if (best != null) {
        next.add(best);
        rebound++;
        changed = true;
      } else {
        // 无法重匹配：保留并标失效，绝不删条目
        if (!e.stale) {
          next.add(e.copyWith(stale: true));
          staled++;
          changed = true;
        } else {
          next.add(e);
        }
      }
    }
    if (!changed) return false;
    state = FavoritesState(entries: next, loading: false);
    await _persist(next);
    SyncTrigger.markDirty(const {SyncTrigger.favorites});
    AppLog.info(
      'favorites',
      '重扫收藏对账：重绑定 $rebound 条，标失效 $staled 条（保留条目，'
          '等重扫匹配或插件转在线恢复）',
    );
    return true;
  }

  /// 点播收藏条目，返回是否已开始播放。本地形态且已标失效（文件丢失）时
  /// 先尝试插件转在线：按「曲名+歌手」搜索，命中即把条目改写为在线形态
  ///（path=lx://|plugin://，收藏不丢）并直接播放；无插件/未命中返回
  /// false 由 UI 提示「失效」。
  Future<bool> playEntry(FavoriteEntry entry) async {
    final entries = state.entries;
    if (entries.isEmpty) return false;
    final index = entries.indexWhere((e) => e.path == entry.path);
    if (index < 0) return false;
    var current = entries[index];
    if (current.stale && !current.isOnline) {
      final activated = await _activateStaleViaPlugin(current);
      if (activated == null) return false;
      final replaced = [...entries];
      final at = replaced.indexWhere((e) => e.path == current.path);
      if (at < 0) return false;
      replaced[at] = activated;
      state = FavoritesState(
        entries: replaced,
        collections: state.collections,
        loading: false,
      );
      await _persist(replaced);
      SyncTrigger.markDirty(const {SyncTrigger.favorites});
      AppLog.info('favorites', '失效收藏已转在线激活: ${current.title}');
      current = activated;
    }
    final items = state.entries.map((e) => e.toQueueItem()).toList();
    final startAt = state.entries.indexWhere((e) => e.path == current.path);
    await _ref
        .read(playerProvider.notifier)
        .playQueue(items, startIndex: startAt < 0 ? 0 : startAt);
    return true;
  }

  /// 失效本地条目转在线：插件搜索「曲名 歌手」，标题归一化全等才采纳
  ///（防张冠李戴），按插件顺序取首个命中。返回在线形态条目；无插件/
  /// 未命中/异常返回 null。
  Future<FavoriteEntry?> _activateStaleViaPlugin(FavoriteEntry entry) async {
    try {
      final manager = _ref.read(pluginManagerProvider);
      if (!manager.sources.any((s) => s.enabled)) return null;
      final engine = await _ref.read(pluginEngineProvider.future);
      final service = PluginSearchService(engine, manager.sources);
      final keyword = entry.artist.trim().isEmpty
          ? entry.title
          : '${entry.title} ${entry.artist}';
      final all = await service.searchAll(keyword, limit: 10);
      // Core 优先（music/match_norm::simple_norm，7202283）；桥异常回退 Dart 原实现
      String norm(String s) {
        try {
          return rust.simpleNorm(text: s);
        } catch (e) {
          AppLog.debug('app', 'favorites_provider 忽略异常: $e');
        }
        return s.trim().toLowerCase();
      }

      final title = norm(entry.title);
      for (final (source, items) in all) {
        for (final r in items) {
          if (norm(r.name) != title) continue;
          final qi = service.toQueueItem(source, r);
          return FavoriteEntry(
            path: qi.path,
            title: entry.title,
            artist: entry.artist,
            album: qi.album.isNotEmpty ? qi.album : entry.album,
            durationMs: qi.durationMs > 0 ? qi.durationMs : entry.durationMs,
            onlineSongJson: qi.onlineSongJson,
            onlineQuality: qi.onlineQuality,
            coverUrl: qi.coverUrl ?? entry.coverUrl,
            source: qi.source,
            onlineInfoJson: qi.onlineInfoJson,
            addedAt: entry.addedAt,
          );
        }
      }
    } catch (e) {
      AppLog.warn('favorites', '失效收藏插件转在线失败: $e');
    }
    return null;
  }
}

final favoritesProvider =
    StateNotifierProvider<FavoritesManager, FavoritesState>((ref) {
      return FavoritesManager(ref);
    });
