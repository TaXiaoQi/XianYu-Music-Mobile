import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/core/library_platform.dart';

/// 能力矩阵的 Dart 视图：字段映射与两个入口判定。
/// 真值来自共享核心 `music::library_platform`（Rust 侧 8 项单测覆盖全平台），
/// 这里守住「JSON 字段名 ↔ Dart 字段」和「入口判定」两层，防止一边改了名字
/// 另一边静默读成默认 false。
void main() {
  group('LibraryPlatformCaps.fromJson', () {
    test('解析核心下发的完整字段', () {
      final caps = LibraryPlatformCaps.fromJson({
        'platform': 'android',
        'folder_access': 'saf_tree',
        'persistent_grant': true,
        'can_enumerate_tree': true,
        'scan_strategy': 'enumerate_tree_docs',
        'has_media_store_index': true,
        'can_delete_original': true,
        'needs_platform_delete_channel': true,
        'needs_system_delete_confirm': true,
        'removal_support': 'platform_channel',
        'export_strategy': 'none',
        'sort_modes': ['title', 'artist', 'track_number'],
        'library_sync_only': false,
      });
      expect(caps.platform, 'android');
      expect(caps.folderAccess, 'saf_tree');
      expect(caps.scanStrategy, 'enumerate_tree_docs');
      expect(caps.sortModes, ['title', 'artist', 'track_number']);
      expect(caps.needsPersistentGrant, isTrue);
      expect(caps.showsAddFolderEntry, isTrue);
      expect(caps.showsDeleteFileEntry, isTrue);
      expect(caps.isSandboxLibrary, isFalse);
      expect(caps.supportsDirectScan, isTrue, reason: 'Android 走 SAF 直接枚举');
      expect(caps.usesSandboxLibrary, isFalse);
      expect(caps.supportsPublicDirExport, isFalse);
    });

    test('字段缺失时全部取保守默认值（不误开入口）', () {
      final caps = LibraryPlatformCaps.fromJson({});
      expect(caps.platform, 'unknown');
      expect(caps.folderAccess, 'none');
      expect(caps.removalSupport, 'record_only');
      expect(caps.sortModes, isEmpty);
      expect(caps.showsAddFolderEntry, isFalse);
      expect(caps.showsDeleteFileEntry, isFalse);
    });
  });

  group('平台兜底表与入口判定', () {
    test('Android：可导入目录、可彻底删除', () {
      final caps = LibraryPlatformCaps.fallback('android');
      expect(caps.showsAddFolderEntry, isTrue);
      expect(caps.showsDeleteFileEntry, isTrue);
      expect(caps.needsPersistentGrant, isTrue);
      expect(caps.sortModes.length, greaterThanOrEqualTo(9));
    });

    test('HarmonyOS：只能导入（复制进沙盒），不给彻底删除', () {
      final caps = LibraryPlatformCaps.fallback('harmony_os');
      expect(caps.folderAccess, 'sandbox_copy');
      expect(caps.isSandboxLibrary, isTrue);
      expect(caps.usesSandboxLibrary, isTrue);
      expect(caps.supportsDirectScan, isFalse);
      expect(caps.supportsPublicDirExport, isTrue, reason: '鸿蒙有公共目录写权限');
      expect(caps.showsAddFolderEntry, isTrue);
      expect(caps.showsDeleteFileEntry, isFalse);
    });

    test('iOS：书签授权、不提供彻底删除原始文件', () {
      final caps = LibraryPlatformCaps.fallback('ios');
      expect(caps.folderAccess, 'security_scope_bookmark');
      expect(caps.needsPersistentGrant, isTrue);
      expect(caps.usesSandboxLibrary, isTrue);
      expect(caps.supportsDirectScan, isFalse);
      expect(caps.supportsPublicDirExport, isFalse);
      expect(caps.showsAddFolderEntry, isTrue);
      expect(caps.showsDeleteFileEntry, isFalse);
    });

    test('桌面三端：直接路径、可彻底删除、无需持久授权', () {
      for (final platform in ['windows', 'linux', 'macos']) {
        final caps = LibraryPlatformCaps.fallback(platform);
        expect(caps.folderAccess, 'direct_path', reason: platform);
        expect(caps.supportsDirectScan, isTrue, reason: platform);
        expect(caps.usesSandboxLibrary, isFalse, reason: platform);
        expect(caps.showsDeleteFileEntry, isTrue, reason: platform);
        expect(caps.needsPersistentGrant, isFalse, reason: platform);
      }
    });
  });
}
