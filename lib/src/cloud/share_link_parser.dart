import 'package:xianyu_client_shared/share_link_parser.dart';

import '../rust/api.dart' as rust;

export 'package:xianyu_client_shared/share_link_parser.dart';

/// 优先调 Rust（Core cloud/parser 单点实现），失败回退共享 Dart 正则表。
Future<ShareLinkInfo?> parseUrlToProvider(String raw) async {
  // Core 优先：未识别返回 null（与 Dart 语义一致）
  try {
    final i = await rust.parseShareLink(url: raw);
    if (i != null) {
      return ShareLinkInfo(
        providerId: i.providerId,
        shareId: i.shareId,
        passcode: i.passcode,
        url: i.url,
      );
    }
    return null;
  } catch (_) {
    // 回退共享 Dart 正则表
  }
  return parseShareLinkLocal(raw);
}
