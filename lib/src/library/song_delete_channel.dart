import 'dart:io';

import 'package:flutter/services.dart';

import '../core/application_logger.dart';

/// 曲库删除的平台通道（Android）：系统级删除确认 + 直删能力探测。
///
/// 设计取舍：共享存储上的音乐文件不属于本应用，Android 11+ 的 scoped
/// storage 不允许 `File.delete` 直接抹掉别人的文件。安全通道是
/// `MediaStore.createDeleteRequest`——系统弹「允许删除」确认框，用户点
/// 允许才真正删除。已授予「所有文件访问」(MANAGE_EXTERNAL_STORAGE) 或
/// API < 30 时才允许直删。
class SongDeleteChannel {
  SongDeleteChannel._();

  static const _channel = MethodChannel('xianyu/song_delete');

  static bool get isSupported => Platform.isAndroid;

  /// 当前能否直接删除共享存储文件（已授予所有文件访问，或 API < 30）。
  static Future<bool> canDeleteDirect() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('canDeleteDirect') ?? false;
    } catch (e) {
      AppLog.warn('library', '查询直删能力失败: $e');
      return false;
    }
  }

  static Future<int> sdkInt() async {
    if (!isSupported) return 0;
    try {
      return await _channel.invokeMethod<int>('sdkInt') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 弹系统级删除确认框（Android 11+）。true = 用户允许且系统已完成删除。
  /// 返回 false 表示系统版本不支持 / 文件不在媒体库索引里 / 用户取消。
  static Future<bool> requestDelete(List<String> paths) async {
    if (!isSupported || paths.isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('requestDelete', {
            'paths': paths,
          }) ??
          false;
    } catch (e) {
      AppLog.warn('library', '系统删除确认失败: $e');
      return false;
    }
  }

  /// 不弹窗的 MediaStore 删除兜底：只对本应用拥有的媒体条目有效，
  /// 返回成功删除的条数。
  static Future<int> deleteViaMediaStore(List<String> paths) async {
    if (!isSupported || paths.isEmpty) return 0;
    try {
      return await _channel.invokeMethod<int>('deleteViaMediaStore', {
            'paths': paths,
          }) ??
          0;
    } catch (e) {
      AppLog.warn('library', 'MediaStore 删除失败: $e');
      return 0;
    }
  }
}
