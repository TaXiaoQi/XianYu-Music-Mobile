import 'dart:convert';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import 'cloud_types.dart';

/// 网盘播放上下文：QueueItem.cloudInfoJson 的载荷。
class CloudPlayContext {
  const CloudPlayContext({
    required this.provider,
    required this.accountId,
    required this.file,
    this.share,
  });

  /// 网盘注册 id（cloud_registry）。
  final String provider;

  /// 绑定账号 id；分享免登录直链（无需凭据的盘）传 '_'。
  final String accountId;

  final CloudFile file;

  /// 分享上下文：免转存直链（directPlayable）播放时携带。
  final CloudShareParse? share;

  /// 播放标识：`cloud://<provider>/<accountId>/<urlEncodedFileJson>`。
  String get path =>
      'cloud://$provider/$accountId/${Uri.encodeComponent(jsonEncode(file.toJson()))}';

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'accountId': accountId,
    'file': file.toJson(),
    if (share != null)
      'share': {
        'providerId': share!.providerId,
        'shareId': share!.shareId,
        'shareToken': share!.shareToken,
        'passcode': share!.passcode,
        'directPlayable': share!.directPlayable,
        'files': share!.files.map((f) => f.toJson()).toList(),
      },
  };

  static CloudPlayContext? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonMap(jsonDecode(raw)) ?? const <String, dynamic>{};
      final shareJson = j['share'];
      return CloudPlayContext(
        provider: (j['provider'] ?? '').toString(),
        accountId: (j['accountId'] ?? '').toString(),
        file: CloudFile.fromJson(
          jsonMap(j['file']) ?? const <String, dynamic>{},
        ),
        share: shareJson is Map<String, dynamic>
            ? CloudShareParse(
                providerId: (shareJson['providerId'] ?? '').toString(),
                shareId: shareJson['shareId']?.toString(),
                shareToken: shareJson['shareToken']?.toString(),
                passcode: shareJson['passcode']?.toString(),
                directPlayable: shareJson['directPlayable'] == true,
                files: jsonMapList(
                  shareJson['files'],
                ).map(CloudFile.fromJson).toList(),
              )
            : null,
      );
    } catch (e) {
      AppLog.warn('cloud', '网盘播放上下文解析失败: $e');
      return null;
    }
  }

  /// 仅凭 cloud:// path 反解上下文（歌单条目等只存 path 的场景）。
  /// 分享上下文（share）无法从 path 恢复，恒为 null。
  static CloudPlayContext? fromPath(String path) {
    if (!path.startsWith('cloud://')) return null;
    final rest = path.substring('cloud://'.length);
    final p1 = rest.indexOf('/');
    if (p1 <= 0) return null;
    final p2 = rest.indexOf('/', p1 + 1);
    if (p2 <= 0) return null;
    try {
      return CloudPlayContext(
        provider: rest.substring(0, p1),
        accountId: rest.substring(p1 + 1, p2),
        file: CloudFile.fromJson(
          jsonMap(jsonDecode(Uri.decodeComponent(rest.substring(p2 + 1)))) ??
              const <String, dynamic>{},
        ),
      );
    } catch (_) {
      return null;
    }
  }
}
