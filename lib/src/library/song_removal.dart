import '../core/json_safe.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/application_logger.dart';
import '../core/db_path.dart';
import '../favorites/favorites_provider.dart';
import '../playlist/playlist_provider.dart';
import '../rust/api.dart';
import 'library_provider.dart';
import '../core/saf_channel.dart';
import 'song_delete_channel.dart';

/// 曲库「移除」的三档动作，风险从低到高（语义与核心 `RemovalMode` 一一对应）：
/// - [hideOnly] 仅从曲库隐去（记录级，文件/收藏/歌单条目全不动，随时可恢复）
/// - [moveToTrash] 移入应用回收站（可恢复、可清空）
/// - [deleteFile] 彻底删除文件（系统确认框；仅真实路径与 SAF 授权目录生效）
///
/// 三档的判定、计划分类、回收站布局与配额都在共享核心
/// `xianyu_core::music::removal` 里，本文件只做「平台派发」：
/// 真实路径交给核心，SAF/MediaStore 交给 Android 通道。
enum SongRemovalMode { hideOnly, moveToTrash, deleteFile }

String _wireMode(SongRemovalMode mode) => switch (mode) {
  SongRemovalMode.hideOnly => 'hide_only',
  SongRemovalMode.moveToTrash => 'move_to_trash',
  SongRemovalMode.deleteFile => 'delete_file',
};

/// 回收站条目（对应核心 `TrashEntry`）
class TrashEntry {
  const TrashEntry({
    required this.slot,
    required this.sourcePath,
    required this.name,
    required this.size,
    required this.trashedAt,
  });

  final String slot;
  final String sourcePath;
  final String name;
  final int size;
  final DateTime trashedAt;

  factory TrashEntry.fromJson(Map<String, dynamic> j) => TrashEntry(
    slot: jsonString(j['slot']),
    sourcePath: jsonString(j['source_path']),
    name: jsonString(j['name']),
    size: (jsonInt(j['size'])),
    trashedAt: DateTime.fromMillisecondsSinceEpoch(
      (jsonInt(j['trashed_at_ms'])),
    ),
  );
}

/// 回收站根目录：`{docs}/trash`（由端侧决定，核心不猜路径）
Future<String> songTrashRoot() async {
  final docs = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(docs.path, 'trash'));
  await dir.create(recursive: true);
  return dir.path;
}

/// 回收站内容（按搬入时间升序）
final trashEntriesProvider = FutureProvider<List<TrashEntry>>((ref) async {
  final root = await songTrashRoot();
  final raw = await removalTrashList(trashRoot: root);
  return (jsonList(jsonDecode(raw)))
      .map((e) => TrashEntry.fromJson(jsonMap(e) ?? const <String, dynamic>{}))
      .toList();
});

/// 一次移除的结果，供 UI 提示与撤销
class SongRemovalOutcome {
  const SongRemovalOutcome({
    required this.mode,
    required this.removed,
    required this.failed,
    required this.trashed,
    this.note,
  });

  final SongRemovalMode mode;
  final List<String> removed;
  final List<String> failed;
  final List<TrashEntry> trashed;

  /// 需要额外告知用户的约束（SAF 目录只能出库、系统确认被拒等）
  final String? note;

  bool get isEmpty => removed.isEmpty && failed.isEmpty;
}

/// 曲库移除编排：停播保护 → 按档派发（核心 + 平台）→ 出库 → 刷新 → 对账
class SongRemovalService {
  SongRemovalService(this._ref);

  final Ref _ref;

  Future<SongRemovalOutcome> apply(
    List<Song> songs,
    SongRemovalMode mode,
  ) async {
    if (songs.isEmpty) {
      return SongRemovalOutcome(
        mode: mode,
        removed: const [],
        failed: const [],
        trashed: const [],
      );
    }
    final paths = songs.map((s) => s.path).toList();
    final dbPath = await _ref.read(dbPathProvider.future);
    final trashRoot = await songTrashRoot();

    // 核心负责分类：真实路径 vs SAF 文档（后者必须由平台通道处理）
    final planRaw = await removalBuildPlan(paths: paths, mode: _wireMode(mode));
    final plan = jsonMap(jsonDecode(planRaw)) ?? const <String, dynamic>{};
    final realPaths = [
      for (final item in jsonMapList(plan['items']))
        if (jsonMap(item['locator'])?['kind'] == 'real_path')
          jsonString(item['path']),
    ];
    final safPaths = [
      for (final item in jsonMapList(plan['items']))
        if (jsonMap(item['locator'])?['kind'] == 'saf_doc')
          jsonString(item['path']),
    ];

    final removed = <String>[];
    final failed = <String>[];
    final trashed = <TrashEntry>[];
    String? note;

    switch (mode) {
      case SongRemovalMode.hideOnly:
        await removalSetHidden(dbPath: dbPath, paths: paths, hidden: true);
        removed.addAll(paths);

      case SongRemovalMode.moveToTrash:
        if (realPaths.isNotEmpty) {
          final reportMap =
              jsonMap(
                jsonDecode(
                  await removalMoveToTrash(
                    trashRoot: trashRoot,
                    paths: realPaths,
                  ),
                ),
              ) ??
              const <String, dynamic>{};
          for (final item in jsonMapList(reportMap['outcomes'])) {
            final path = jsonString(item['path']);
            if (item['ok'] == true) {
              removed.add(path);
              trashed.add(
                TrashEntry(
                  slot: jsonString(item['slot']),
                  sourcePath: path,
                  name: p.basename(path),
                  size: 0,
                  trashedAt: DateTime.now(),
                ),
              );
            } else {
              failed.add(path);
            }
          }
          note = jsonNullableString(reportMap['note']);
        }
        if (safPaths.isNotEmpty) {
          // SAF 文档无法搬进应用目录也无法原样搬回：只出库，文件保留
          removed.addAll(safPaths);
          note ??= '部分歌曲位于系统授权目录，已从曲库移除，文件保留';
        }
        if (removed.isNotEmpty) {
          await removalSetHidden(dbPath: dbPath, paths: removed, hidden: true);
        }
        await removalTrashEnforceQuota(trashRoot: trashRoot);

      case SongRemovalMode.deleteFile:
        for (final path in safPaths) {
          final split = SafChannel.splitSafPath(path);
          final ok =
              split != null &&
              await SafChannel.deleteTreeDoc(split.$1, split.$2);
          if (ok) {
            removed.add(path);
          } else {
            failed.add(path);
          }
        }
        if (realPaths.isNotEmpty) {
          final canDirect =
              await SongDeleteChannel.canDeleteDirect() ||
              !SongDeleteChannel.isSupported;
          if (!canDirect) {
            // Android 11+ 共享存储：先走系统确认框，允许后文件由系统删除
            final allowed = await SongDeleteChannel.requestDelete(realPaths);
            if (!allowed) {
              await SongDeleteChannel.deleteViaMediaStore(realPaths);
            }
          }
          // 核心删一次：已被系统删掉的文件按 NotFound 视作已删
          final report = jsonDecode(await removalDeleteFiles(paths: realPaths));
          final reportMap = jsonMap(report) ?? const <String, dynamic>{};
          for (final item in jsonMapList(reportMap['outcomes'])) {
            if (item['ok'] == true) {
              removed.add(jsonString(item['path']));
            } else {
              failed.add(jsonString(item['path']));
            }
          }
          if (failed.isNotEmpty) {
            note ??= '部分文件被系统保护，未删除（可在系统文件管理器里手动删除）';
          }
        }
        if (removed.isNotEmpty) {
          await removalSetHidden(dbPath: dbPath, paths: removed, hidden: true);
        }
    }

    await _refreshLibrary();
    return SongRemovalOutcome(
      mode: mode,
      removed: removed,
      failed: failed,
      trashed: trashed,
      note: note,
    );
  }

  /// 撤销：回收站槽位搬回去 + 取消隐藏（彻底删除不可撤销，调用方不给入口）
  Future<void> undo(SongRemovalOutcome outcome) async {
    final trashRoot = await songTrashRoot();
    for (final entry in outcome.trashed) {
      if (entry.slot.isEmpty) continue;
      try {
        await removalTrashRestore(trashRoot: trashRoot, slot: entry.slot);
      } catch (e) {
        AppLog.warn('library', '从回收站恢复失败 ${entry.sourcePath}: $e');
      }
    }
    if (outcome.removed.isNotEmpty) {
      final dbPath = await _ref.read(dbPathProvider.future);
      await removalSetHidden(
        dbPath: dbPath,
        paths: outcome.removed,
        hidden: false,
      );
    }
    await _refreshLibrary();
  }

  Future<void> _refreshLibrary() async {
    try {
      await _ref.read(libraryProvider.notifier).load();
    } catch (e) {
      AppLog.warn('library', '删除后刷新曲库失败: $e');
    }
    try {
      final records = [
        for (final s in _ref.read(libraryProvider).songs)
          (
            path: s.path,
            title: s.title,
            artist: s.artist,
            durationMs: s.duration * 1000,
          ),
      ];
      await _ref.read(favoritesProvider.notifier).reconcileWithLibrary(records);
      await _ref
          .read(playlistManagerProvider.notifier)
          .reconcileWithLibrary(records);
    } catch (e) {
      AppLog.warn('library', '删除后收藏/歌单对账失败: $e');
    }
  }
}

final songRemovalProvider = Provider<SongRemovalService>(
  (ref) => SongRemovalService(ref),
);

/// 已隐藏（从曲库移除但保留文件）的歌曲，供「已隐藏的歌曲」页恢复
final hiddenSongsProvider = FutureProvider<List<Song>>((ref) async {
  final dbPath = await ref.read(dbPathProvider.future);
  final json = await listHiddenLibrarySongs(dbPath: dbPath);
  final list = jsonList(jsonDecode(json));
  return list
      .map((e) => Song.fromJson(jsonMap(e) ?? const <String, dynamic>{}))
      .toList();
});

/// 回收站操作统一出口：恢复/隐藏/清空回收站槽位，页面不直接调用 Rust FFI。
extension SongRemovalTrashActions on SongRemovalService {
  Future<String> restoreTrashSlot(String slot) async {
    final root = await songTrashRoot();
    return removalTrashRestore(trashRoot: root, slot: slot);
  }

  Future<int> setHiddenPaths(List<String> paths, {required bool hidden}) async {
    final dbPath = await _ref.read(dbPathProvider.future);
    return removalSetHidden(dbPath: dbPath, paths: paths, hidden: hidden);
  }

  Future<int> purgeTrashSlots(List<String> slots) async {
    final root = await songTrashRoot();
    return removalTrashPurge(trashRoot: root, slots: slots);
  }
}
