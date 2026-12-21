import 'json_safe.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../rust/api.dart';

/// 宿主平台标识（共享核心的能力矩阵以这个字符串查表）。
///
/// 约定：core 是跨平台静态库，不靠编译期 cfgs 猜宿主，平台始终由端侧声明。
String hostPlatformId() {
  if (kIsWeb) return 'unknown';
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  if (Platform.isMacOS) return 'macos';
  if (Platform.operatingSystem == 'ohos') return 'harmony_os';
  return 'unknown';
}

/// 本地音乐文件管理能力矩阵的 Dart 视图，字段与 core
/// `music::library_platform::LibraryPlatformCaps` 一一对应。
///
/// 「文件夹添加 / 文件扫描 / 文件删除 / 歌曲排序」的平台差异只在这里读，
/// 页面不再写 `Platform.isAndroid || Platform.isIOS` 这类分支。
class LibraryPlatformCaps {
  const LibraryPlatformCaps({
    required this.platform,
    required this.folderAccess,
    required this.persistentGrant,
    required this.canEnumerateTree,
    required this.scanStrategy,
    required this.hasMediaStoreIndex,
    required this.canDeleteOriginal,
    required this.needsPlatformDeleteChannel,
    required this.needsSystemDeleteConfirm,
    required this.removalSupport,
    required this.exportStrategy,
    required this.sortModes,
    required this.librarySyncOnly,
  });

  final String platform;

  /// direct_path / saf_tree / security_scope_bookmark / sandbox_copy / none
  final String folderAccess;
  final bool persistentGrant;
  final bool canEnumerateTree;

  /// recursive_walk / enumerate_tree_docs / materialize_then_walk / none
  final String scanStrategy;
  final bool hasMediaStoreIndex;
  final bool canDeleteOriginal;
  final bool needsPlatformDeleteChannel;
  final bool needsSystemDeleteConfirm;

  /// full_files / platform_channel / record_only
  final String removalSupport;

  /// none / system_picker_export（当前仅鸿蒙提供导出到公共目录）
  final String exportStrategy;
  final List<String> sortModes;
  final bool librarySyncOnly;

  /// 「添加目录」入口是否出现
  bool get showsAddFolderEntry => folderAccess != 'none';

  /// 「彻底删除原始文件」这一档是否出现（Android 11+ 仍会再插系统确认）
  bool get showsDeleteFileEntry =>
      canDeleteOriginal && removalSupport != 'record_only';

  /// 是否走「先复制进沙盒再扫描」（鸿蒙选择器的实际形态）
  bool get isSandboxLibrary => scanStrategy == 'materialize_then_walk';

  /// 曲库文件是否需先进入「应用可见范围」（沙盒复制 / 书签授权）：
  /// 这类平台的「添加文件夹」本质是导入授权目录。
  bool get usesSandboxLibrary =>
      folderAccess == 'sandbox_copy' ||
      folderAccess == 'security_scope_bookmark';

  /// 是否支持直接枚举系统目录做扫描（SAF tree / 真实路径）
  bool get supportsDirectScan =>
      folderAccess == 'saf_tree' || folderAccess == 'direct_path';

  /// 是否提供「导出到系统公共目录」入口
  bool get supportsPublicDirExport => exportStrategy != 'none';

  /// 目录是否需要长期授权（SAF / iOS 书签）
  bool get needsPersistentGrant =>
      folderAccess == 'saf_tree' || folderAccess == 'security_scope_bookmark';

  factory LibraryPlatformCaps.fromJson(Map<String, dynamic> j) =>
      LibraryPlatformCaps(
        platform: jsonString(j['platform'], 'unknown'),
        folderAccess: jsonString(j['folder_access'], 'none'),
        persistentGrant: jsonBool(j['persistent_grant'], false),
        canEnumerateTree: jsonBool(j['can_enumerate_tree'], false),
        scanStrategy: jsonString(j['scan_strategy'], 'none'),
        hasMediaStoreIndex: jsonBool(j['has_media_store_index'], false),
        canDeleteOriginal: jsonBool(j['can_delete_original'], false),
        needsPlatformDeleteChannel: jsonBool(
          j['needs_platform_delete_channel'],
          false,
        ),
        needsSystemDeleteConfirm: jsonBool(
          j['needs_system_delete_confirm'],
          false,
        ),
        removalSupport: jsonString(j['removal_support'], 'record_only'),
        exportStrategy: jsonString(j['export_strategy'], 'none'),
        sortModes: [for (final m in jsonList(j['sort_modes'])) '$m'],
        librarySyncOnly: jsonBool(j['library_sync_only'], false),
      );

  /// Rust 侧尚未就绪（app 启动早期）时的保守兜底：与 core 表同值，
  /// 避免首帧出现「添加目录」后又消失的抖动。
  factory LibraryPlatformCaps.fallback(String platform) {
    switch (platform) {
      case 'android':
        return const LibraryPlatformCaps(
          platform: 'android',
          folderAccess: 'saf_tree',
          persistentGrant: true,
          canEnumerateTree: true,
          scanStrategy: 'enumerate_tree_docs',
          hasMediaStoreIndex: true,
          canDeleteOriginal: true,
          needsPlatformDeleteChannel: true,
          needsSystemDeleteConfirm: true,
          removalSupport: 'platform_channel',
          exportStrategy: 'none',
          sortModes: _commonSortModes,
          librarySyncOnly: false,
        );
      case 'ios':
        return const LibraryPlatformCaps(
          platform: 'ios',
          folderAccess: 'security_scope_bookmark',
          persistentGrant: true,
          canEnumerateTree: true,
          scanStrategy: 'recursive_walk',
          hasMediaStoreIndex: false,
          canDeleteOriginal: false,
          needsPlatformDeleteChannel: false,
          needsSystemDeleteConfirm: false,
          removalSupport: 'record_only',
          exportStrategy: 'none',
          sortModes: _commonSortModes,
          librarySyncOnly: false,
        );
      case 'harmony_os':
        return const LibraryPlatformCaps(
          platform: 'harmony_os',
          folderAccess: 'sandbox_copy',
          persistentGrant: false,
          canEnumerateTree: true,
          scanStrategy: 'materialize_then_walk',
          hasMediaStoreIndex: false,
          canDeleteOriginal: false,
          needsPlatformDeleteChannel: false,
          needsSystemDeleteConfirm: false,
          removalSupport: 'record_only',
          exportStrategy: 'system_picker_export',
          sortModes: _commonSortModes,
          librarySyncOnly: false,
        );
      default:
        return LibraryPlatformCaps(
          platform: platform,
          folderAccess: 'direct_path',
          persistentGrant: true,
          canEnumerateTree: true,
          scanStrategy: 'recursive_walk',
          hasMediaStoreIndex: false,
          canDeleteOriginal: true,
          needsPlatformDeleteChannel: false,
          needsSystemDeleteConfirm: false,
          removalSupport: 'full_files',
          exportStrategy: 'none',
          sortModes: _commonSortModes,
          librarySyncOnly: false,
        );
    }
  }

  static const _commonSortModes = <String>[
    'title',
    'name',
    'artist',
    'album',
    'added_at',
    'added_at_asc',
    'file_modified_at',
    'file_modified_at_asc',
    'track_number',
  ];

  static LibraryPlatformCaps? _cached;

  /// 当前宿主能力。同步读核心表（纯查表、无 IO）；Rust 未初始化时返回
  /// 兜底但不缓存，等下次调用再取真值。
  static LibraryPlatformCaps get current {
    final cached = _cached;
    if (cached != null) return cached;
    final platform = hostPlatformId();
    try {
      final parsed = LibraryPlatformCaps.fromJson(
        jsonMap(jsonDecode(libraryCapabilities(platform: platform))) ??
            const <String, dynamic>{},
      );
      _cached = parsed;
      return parsed;
    } catch (_) {
      return LibraryPlatformCaps.fallback(platform);
    }
  }

  /// 测试用：注入固定能力
  static void debugOverride(LibraryPlatformCaps? caps) => _cached = caps;
}
