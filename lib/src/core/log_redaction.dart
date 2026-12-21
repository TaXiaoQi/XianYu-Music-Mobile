/// 日志脱敏：统一在写入日志/落盘前移除 URL 凭据与常见密钥字段。
///
/// 目的是避免签名 query、userinfo、token/cookie 等敏感信息进入
/// `xianyu_application_logs.json` 或用户反馈导出内容。
String redactLogText(String input) {
  if (input.isEmpty) return input;
  var out = input.replaceAllMapped(
    RegExp(r'''https?://(?:[^\s<>"']|<redacted>)+'''),
    (m) => redactUrlForLog(m.group(0)!),
  );
  out = out.replaceAllMapped(
    RegExp(
      r'\b(authorization|proxy-authorization|cookie|set-cookie|token|'
      r'access_token|refresh_token|password|passwd|pwd|secret|'
      r'api[_-]?key|sign|signature)\b(\s*[:=]\s*)([^\s,;]+)',
      caseSensitive: false,
    ),
    (m) => '${m[1]}${m[2]}***',
  );
  return out;
}

/// 保留协议、主机与路径，移除 userinfo、query 与 fragment。
String redactUrlForLog(String raw) {
  final trimmed = raw.trim();
  Uri? uri;
  try {
    uri = Uri.tryParse(trimmed);
  } catch (_) {
    uri = null;
  }
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return trimmed
        .replaceFirst(RegExp(r'//[^/@\s]+@'), '//')
        .replaceFirst(RegExp(r'\?.*$'), '?<redacted>');
  }
  final buf = StringBuffer()
    ..write(uri.scheme)
    ..write('://')
    ..write(uri.host);
  if (uri.hasPort) buf.write(':${uri.port}');
  buf.write(uri.path);
  if (uri.hasQuery) buf.write('?<redacted>');
  if (uri.hasFragment) buf.write('#<redacted>');
  return buf.toString();
}
