import '../core/json_safe.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/application_logger.dart';
import '../rust/api.dart';

class SafAudioFile {
  final String docId;
  final String name;
  final String ext;
  final int size;
  const SafAudioFile({
    required this.docId,
    required this.name,
    required this.ext,
    required this.size,
  });

  factory SafAudioFile.fromJson(Map<String, dynamic> j) => SafAudioFile(
    docId: jsonString(j['docId'], ''),
    name: jsonString(j['name'], ''),
    ext: jsonString(j['ext'], ''),
    size: jsonInt(j['size']),
  );
}

class MediaFolderInfo {
  final String path;
  final int count;
  const MediaFolderInfo({required this.path, required this.count});

  factory MediaFolderInfo.fromJson(Map<String, dynamic> j) => MediaFolderInfo(
    path: jsonString(j['path'], ''),
    count: jsonInt(j['count']),
  );
}

class SafChannel {
  static const _channel = MethodChannel('xianyu/saf');

  static bool get isSupported => Platform.isAndroid;

  static Future<int> androidSdkInt() async {
    if (!isSupported) return 0;
    return await _channel.invokeMethod<int>('getSdkInt') ?? 0;
  }

  static Future<String?> chooseFolderTree({bool persist = true}) async {
    if (!isSupported) return null;
    final raw = await _channel.invokeMethod<String>('chooseFolderTree', {
      'persist': persist,
    });
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  static Future<void> persistPermission(String treeUri) async {
    if (!isSupported) return;
    await _channel.invokeMethod('persistPermission', {'uri': treeUri});
  }

  static Future<bool> isTreePersisted(String treeUri) async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('isTreePersisted', {
          'uri': treeUri,
        }) ??
        false;
  }

  static Future<bool> isTreeAvailable(String treeUri) async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('isTreeAvailable', {
          'uri': treeUri,
        }) ??
        false;
  }

  static Future<void> releasePermission(String treeUri) async {
    if (!isSupported) return;
    await _channel.invokeMethod('releasePermission', {'uri': treeUri});
  }

  static Future<String> friendlyTreeName(String treeUri) async {
    if (!isSupported) return treeUri;
    return await _channel.invokeMethod<String>('friendlyTreeName', {
          'uri': treeUri,
        }) ??
        treeUri;
  }

  static Future<List<MediaFolderInfo>> listMediaAudioFolders() async {
    if (!isSupported) return const [];
    final raw =
        await _channel.invokeMethod<String>('listMediaAudioFolders') ?? '[]';
    return jsonMapList(jsonDecode(raw)).map(MediaFolderInfo.fromJson).toList();
  }

  static Future<List<SafAudioFile>> listAudioTree(
    String treeUri,
    List<String> extensions,
  ) async {
    if (!isSupported) return const [];
    final raw =
        await _channel.invokeMethod<String>('listAudioTree', {
          'uri': treeUri,
          'extensions': extensions,
        }) ??
        '[]';
    return jsonMapList(jsonDecode(raw)).map(SafAudioFile.fromJson).toList();
  }

  static Future<int> openFd(String treeUri, String docId) async {
    if (!isSupported) return -1;
    return await _channel.invokeMethod<int>('openFd', {
          'uri': treeUri,
          'docId': docId,
        }) ??
        -1;
  }

  static Future<String> createTreeFile(
    String treeUri,
    String fileName,
    String content,
  ) async {
    if (!isSupported) return '';
    return await _channel.invokeMethod<String>('createTreeFile', {
          'uri': treeUri,
          'fileName': fileName,
          'content': content,
        }) ??
        '';
  }

  /// 把应用临时目录中的文件流式复制到 SAF 树根目录，返回新文档 docId。
  /// 失败返回空串；用于自定义下载目录落盘（无需所有文件访问权限）。
  static Future<String> copyFileToTree({
    required String treeUri,
    required String fileName,
    required String mime,
    required String srcPath,
  }) async {
    if (!isSupported) return '';
    try {
      return await _channel.invokeMethod<String>('copyFileToTree', {
            'uri': treeUri,
            'fileName': fileName,
            'mime': mime,
            'srcPath': srcPath,
          }) ??
          '';
    } catch (e) {
      AppLog.warn('library', 'SAF 写入文件失败($fileName): $e');
      return '';
    }
  }

  static Future<void> closeFd(int fd) async {
    if (!isSupported) return;
    await _channel.invokeMethod('closeFd', {'fd': fd});
  }

  static Future<String> copyTreeDocToInternal(
    String treeUri,
    String docId,
    String destDir,
  ) async {
    if (!isSupported) return '';
    return await _channel.invokeMethod<String>('copyTreeDocToInternal', {
          'uri': treeUri,
          'docId': docId,
          'destDir': destDir,
        }) ??
        '';
  }

  /// 删除 SAF 授权目录内的真实文件（DocumentsContract.deleteDocument）。
  /// 失败（只读授权/目录被移除/文件已不存在）返回 false，调用方据此降级。
  static Future<bool> deleteTreeDoc(String treeUri, String docId) async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('deleteTreeDoc', {
          'uri': treeUri,
          'docId': docId,
        }) ??
        false;
  }

  /// 把 `content://…/document/<docId>` 形态的曲库路径反解成 (treeUri, docId)。
  static (String, String)? splitSafPath(String songPath) {
    const marker = '/document/';
    final idx = songPath.indexOf(marker);
    if (idx < 0) return null;
    return (
      songPath.substring(0, idx),
      songPath.substring(idx + marker.length),
    );
  }

  static final Map<String, String> _playbackCopies = {};
  static const _maxPlaybackCopies = 3;

  static Future<void> clearScannedCopiesRoot(String tempRoot) async {
    final dir = Directory(tempRoot);
    if (!await dir.exists()) return;
    try {
      await for (final e in dir.list()) {
        if (e is File) await e.delete();
      }
    } catch (e) {
      AppLog.debug('library', '清理扫描临时文件失败: $e');
    }
  }

  static Future<String> ensureLocalPlaybackCopy(
    String songPath,
    String tempRoot,
  ) async {
    if (!isSafPath(songPath)) return songPath;

    final cached = _playbackCopies.remove(songPath);
    if (cached != null && await File(cached).exists()) {
      _playbackCopies[songPath] = cached;
      return cached;
    }

    final marker = '/document/';
    final idx = songPath.indexOf(marker);
    if (idx < 0) return songPath;
    final treeUri = songPath.substring(0, idx);
    final docId = songPath.substring(idx + marker.length);

    final dir = Directory(tempRoot);
    await dir.create(recursive: true);
    if (_playbackCopies.isEmpty) {
      try {
        await for (final e in dir.list()) {
          if (e is File) await e.delete();
        }
      } catch (e) {
        AppLog.debug('library', '清理播放缓存失败: $e');
      }
    }
    final copied = await copyTreeDocToInternal(treeUri, docId, dir.path);
    if (copied.isEmpty) return songPath;

    _playbackCopies[songPath] = copied;
    while (_playbackCopies.length > _maxPlaybackCopies) {
      final oldestKey = _playbackCopies.keys.first;
      final oldest = _playbackCopies.remove(oldestKey);
      if (oldest != null && oldest != copied) {
        try {
          final f = File(oldest);
          if (await f.exists()) await f.delete();
        } catch (e) {
          AppLog.debug('library', '删除旧播放副本失败: $e');
        }
      }
    }
    return copied;
  }

  static Future<String> extractCoverToCache(
    String songPath,
    String cacheRoot,
  ) async {
    if (!isSupported || !isSafPath(songPath)) return '';
    final marker = '/document/';
    final idx = songPath.indexOf(marker);
    if (idx < 0) return '';
    final treeUri = songPath.substring(0, idx);
    final docId = songPath.substring(idx + marker.length);

    final fd = await openFd(treeUri, docId);
    if (fd < 0) return '';
    try {
      return await extractSongCoverThumbnailFromFd(
        cacheRoot: cacheRoot,
        path: songPath,
        fd: fd,
      );
    } catch (_) {
      return '';
    } finally {
      await closeFd(fd);
    }
  }

  static String treeRootDocId(String treeUri) {
    try {
      final uri = Uri.parse(treeUri);
      final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
      return Uri.decodeComponent(seg);
    } catch (_) {
      // Dart Uri 对百分号编码严格校验（Kotlin 宽松），ROM 撤权/异常存储
      // 后的 URI 可能带非法 % 序列——解析失败返回原文，绝不抛异常打断
      // 扫描/错误提示链路（曾在 per-folder catch 内二次抛错逃逸）
      return treeUri;
    }
  }

  static String treeRootPath(String treeUri) =>
      '$treeUri/document/${treeRootDocId(treeUri)}';

  static String songPath(String treeUri, String docId) =>
      '$treeUri/document/$docId';

  static bool isSafPath(String pathOrUri) => pathOrUri.startsWith('content://');

  static bool isSafTree(String pathOrUri) =>
      isSupported && pathOrUri.startsWith('content://');

  /// Dart 侧能否安全解析（Uri.parse 对非法 % 宽松，但 pathSegments/
  /// decodeComponent 解码阶段抛 "Illegal percent encoding in URI"——
  /// Kotlin 宽松、Dart 严格，存储的 tree URI 异常时扫描必须提前走
  /// 可理解的失败路径，而不是在 scan 中途抛 Invalid argument）。
  static bool canParseUri(String uriStr) {
    try {
      final uri = Uri.parse(uriStr);
      final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
      Uri.decodeComponent(seg);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// SAF tree URI → 用户可读路径（primary:Music → 内部存储/Music），
  /// 非 SAF 路径原样返回。错误提示专用：content URI 全长百分号编码
  /// 会把 toast/日志占满，掩盖尾部的真实错误文本。
  static String friendlyFolderName(String pathOrUri) {
    if (!pathOrUri.startsWith('content://')) return pathOrUri;
    final docId = treeRootDocId(pathOrUri);
    final idx = docId.indexOf(':');
    if (idx < 0) return docId;
    final volume = docId.substring(0, idx);
    final path = docId.substring(idx + 1);
    final label = (volume == 'primary' || volume == 'home') ? '内部存储' : '存储卡';
    return path.isEmpty ? label : '$label/$path';
  }
}
