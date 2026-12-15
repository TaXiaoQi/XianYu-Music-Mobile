import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'application_logger.dart';

/// 媒体资产库：所有「会被长期引用」的本地媒体都必须在应用私有数据目录
/// 里有一份自己的副本，和实体插件同等待遇。
///
/// 外部路径（相册 picker 的缓存文件、聊天软件/微信临时目录、下载目录里
/// 用户自己放的图、主题编辑器在桌面上引用的本地文件）随时会被系统或用户
/// 清掉。直接引用这些路径的后果：
/// - 背景/主题图静默消失；
/// - Flutter 侧反复重试解码并发 PathNotFoundException（见 2026-12-11 的
///   FATAL 日志风暴）。
///
/// 目录约定（均在 `getApplicationDocumentsDirectory()` 下）：
/// - `XianYuWallpapers/`  市场壁纸资产（壁纸中心下载落盘；有下载记录或正被
///                        应用的文件不会被缓存淘汰）
/// - `custom_background/` 自定义背景（相册/文件导入落盘）
/// - `themes/<pkgId>/`    主题包资产（页面壁纸 / 图标 / 贴纸）
///
/// 用户删除入口仍由壁纸中心/主题中心提供——删的是数据目录里的这份副本，
/// 与外部原文件无关。
class MediaAssets {
  MediaAssets._();

  /// 市场壁纸资产目录名（历史命名，沿用以免迁移存量下载记录）
  static const wallpaperDirName = 'XianYuWallpapers';

  /// 自定义背景目录名（相册/文件导入）
  static const customBackgroundDirName = 'custom_background';

  /// 主题包资产根目录名
  static const themeDirName = 'themes';

  static const _videoExts = {
    '.mp4',
    '.mov',
    '.m4v',
    '.webm',
    '.mkv',
    '.avi',
    '.3gp',
  };

  static Future<Directory> wallpaperDir() => _ensure(wallpaperDirName);

  static Future<Directory> customBackgroundDir() =>
      _ensure(customBackgroundDirName);

  static Future<Directory> themeDir(String pkgId) =>
      _ensure(p.join(themeDirName, safeSegment(pkgId)));

  /// 目录/文件名的安全化：主题包 id 由 name|author|preview 派生，可能含
  /// 空白、斜杠等，直接拼路径会造出非法名或越级写入。
  static String safeSegment(String raw) {
    final s = raw.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
    // 空串/纯空白/纯非法字符：替换后只剩 '_'（此时 trim 已无效），
    // 回落固定名，避免造出空语义目录名
    if (s.replaceAll('_', '').isEmpty) return 'asset';
    return s;
  }

  /// 路径是否落在某个资产子目录内（统一用 `/` 比较，兼容 Windows 反斜杠；
  /// 仅文件名里含目录名不算，必须出现在路径分隔符之间）
  static bool isInDir(String path, String dirName) {
    if (path.isEmpty || dirName.isEmpty) return false;
    final normPath = path.replaceAll('\\', '/');
    final normDir = dirName.replaceAll('\\', '/');
    return normPath.contains('/$normDir/');
  }

  /// 是否已由资产库托管（无需再复制）
  static bool isManaged(String path) =>
      isInDir(path, wallpaperDirName) ||
      isInDir(path, customBackgroundDirName) ||
      isInDir(path, themeDirName);

  /// 魔数嗅探图片格式；识别不出返回 null。GIF 保留原样以维持动图。
  static String? sniffImageExt(Uint8List bytes) {
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return 'jpg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    return null;
  }

  /// 收养一张图片/视频到壁纸资产库，返回库内路径；失败返回 null。
  ///
  /// - 已在目标目录内且非空 → 原样返回（幂等，重复调用不产生副本）
  /// - 图片：按魔数决定扩展名后原样复制（GIF 保动画）；未知格式（HEIC 等）
  ///   尽力转码为 JPEG
  /// - 视频：按原扩展名复制
  /// - [stem] 为文件名主干，默认 `asset_<毫秒时间戳>`
  static Future<String?> adoptWallpaper(
    String srcPath, {
    String? stem,
    String subdir = customBackgroundDirName,
  }) async {
    if (srcPath.isEmpty) return null;
    final src = File(srcPath);
    try {
      if (!src.existsSync() || src.lengthSync() <= 0) return null;
      if (isInDir(srcPath, subdir)) return srcPath;
      final dir = await _ensure(subdir);
      final base = (stem == null || stem.isEmpty)
          ? 'asset_${DateTime.now().millisecondsSinceEpoch}'
          : '${safeSegment(stem)}_${DateTime.now().millisecondsSinceEpoch}';

      final ext = p.extension(srcPath).toLowerCase();
      if (_videoExts.contains(ext)) {
        return await _copyInto(src, dir, '$base$ext');
      }

      final bytes = await src.readAsBytes();
      final sniffed = sniffImageExt(bytes);
      if (sniffed != null) return await _copyInto(src, dir, '$base.$sniffed');

      // 未知图片格式：转 JPEG 后再入库，转不动就放弃（调用方给用户提示）
      final out = p.join(dir.path, '$base.jpg');
      final converted = await FlutterImageCompress.compressAndGetFile(
        srcPath,
        out,
        quality: 92,
        format: CompressFormat.jpeg,
      );
      final convertedPath = converted?.path;
      if (convertedPath != null) {
        final f = File(convertedPath);
        if (f.existsSync() && f.lengthSync() > 0) return convertedPath;
      }
      return null;
    } catch (e) {
      AppLog.warn('media', '资产入库失败 $srcPath: $e');
      return null;
    }
  }

  /// 把一段内存数据直接写进资产库（主题包 data URL / 下载字节用）
  static Future<String?> adoptBytes(
    Uint8List bytes, {
    required String dirName,
    required String stem,
    String? extOverride,
  }) async {
    if (bytes.isEmpty) return null;
    final ext = extOverride ?? sniffImageExt(bytes) ?? 'jpg';
    try {
      final dir = await _ensure(dirName);
      final target = p.join(dir.path, '${safeSegment(stem)}.$ext');
      await File(target).writeAsBytes(bytes, flush: true);
      return target;
    } catch (e) {
      AppLog.warn('media', '资产写入失败 $stem: $e');
      return null;
    }
  }

  /// 主题包内联资产：把本地/内存资产落到 `themes/<pkgId>/<stem>.<ext>`
  static Future<String?> adoptThemeBytes(
    Uint8List bytes, {
    required String pkgId,
    required String stem,
    String? extOverride,
  }) async {
    if (bytes.isEmpty) return null;
    final ext = extOverride ?? sniffImageExt(bytes) ?? 'jpg';
    try {
      final dir = await themeDir(pkgId);
      final target = p.join(dir.path, '${safeSegment(stem)}.$ext');
      await File(target).writeAsBytes(bytes, flush: true);
      return target;
    } catch (e) {
      AppLog.warn('media', '主题资产写入失败 $pkgId/$stem: $e');
      return null;
    }
  }

  /// 主题包引用的本地文件 → 复制进 `themes/<pkgId>/`。
  /// 原文件被删除/移动后，主题仍然可用。
  static Future<String?> adoptThemeFile(
    String srcPath, {
    required String pkgId,
    required String stem,
  }) => adoptWallpaper(
    srcPath,
    stem: stem,
    subdir: p.join(themeDirName, safeSegment(pkgId)),
  );

  static Future<String?> _copyInto(File src, Directory dir, String name) async {
    final target = File(p.join(dir.path, name));
    if (target.path == src.path) return src.path;
    await src.copy(target.path);
    if (!target.existsSync() || target.lengthSync() <= 0) return null;
    return target.path;
  }

  static Future<Directory> _ensure(String relative) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, relative));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }
}
