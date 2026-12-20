// app_http.dart - Dart 侧统一 HTTP 出口
//
// 背景：仓库内约 18 处直接 `HttpClient()` 的调用此前各自建连、自动跟随
// 重定向，不带任何 SSRF 校验——下载 URL 若来自远端数据（主题包壁纸 ref、
// 分享图、MV 兜底源等），可能被恶意重定向到内网。Rust 侧
// (rust/src/security/ssrf.rs + plugin_host/http.rs) 已有同款防护，本文件
// 把 Dart 侧散落的请求收口到同一出口。
//
// 防护语义与 Rust 侧对齐：
// - 逐跳校验：手动跟随重定向，每一跳的目标 host 都重新校验
// - 默认拒绝私网/回环/链路本地地址；访问本地 DLNA httpd、音频代理等
//   受信目标时由调用方显式传 `allowPrivateHost: true`
// - 已知局限：校验与建连之间存在 DNS TOCTOU 窗口（与主流客户端一致；
//   Rust 侧用 DNS pinning 收得更紧）

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'network_policy.dart';

HttpClient _newClient() => HttpClient()
  ..connectionTimeout = NetworkPolicy.connectionTimeout
  ..autoUncompress = true
  // 强制直连：走环境代理时目标域名由代理侧解析，本地 SSRF 校验形同虚设
  ..findProxy = ((_) => 'DIRECT');

HttpClient _clientInstance = _newClient();

/// 共享客户端：复用连接池，避免每请求重建。
HttpClient get sharedHttpClient => _clientInstance;

/// 去掉 IPv6 方括号与 zone id 后解析 IP 字面量；非 IP 返回 null。
InternetAddress? _tryParseIpLiteral(String host) {
  var h = host.trim();
  if (h.startsWith('[') && h.endsWith(']')) {
    h = h.substring(1, h.length - 1);
  }
  final zone = h.indexOf('%');
  if (zone > 0) h = h.substring(0, zone);
  return InternetAddress.tryParse(h);
}

bool _isPrivateV4(List<int> b) {
  if (b.length != 4) return false;
  final a = b[0];
  return a == 0 || // 0.0.0.0/8 本网络
      a == 10 || // 10/8
      a == 127 || // 回环
      (a == 100 && b[1] >= 64 && b[1] <= 127) || // CGNAT 100.64/10
      (a == 169 && b[1] == 254) || // 链路本地
      (a == 172 && b[1] >= 16 && b[1] <= 31) || // 172.16/12
      (a == 192 && b[1] == 168) || // 192.168/16
      a >= 224; // 组播与保留段
}

bool _isPrivateAddress(InternetAddress addr) {
  final raw = addr.rawAddress;
  if (raw.length == 4) return _isPrivateV4(raw);
  if (raw.length != 16) return addr.isLoopback || addr.isLinkLocal;
  bool allZero(int from, int to) {
    for (var i = from; i < to; i++) {
      if (raw[i] != 0) return false;
    }
    return true;
  }

  // ::（未指定地址）与 ::1（回环）
  if (allZero(0, 16)) return true;
  if (allZero(0, 15) && raw[15] == 1) return true;
  // IPv4-mapped ::ffff:a.b.c.d
  if (allZero(0, 10) && raw[10] == 0xff && raw[11] == 0xff) {
    return _isPrivateV4(raw.sublist(12));
  }
  // IPv4-compatible ::a.b.c.d（已废弃，仍按内嵌 IPv4 判定）
  if (allZero(0, 12)) return _isPrivateV4(raw.sublist(12));
  // 6to4 2002::/16 内嵌 IPv4
  if (raw[0] == 0x20 && raw[1] == 0x02) {
    return _isPrivateV4(raw.sublist(2, 6));
  }
  // 链路本地 fe80::/10 与旧站点本地 fec0::/10
  if (raw[0] == 0xfe && (raw[1] & 0x80) != 0) return true;
  // ULA fc00::/7
  if ((raw[0] & 0xfe) == 0xfc) return true;
  // 组播 ff00::/8
  if (raw[0] == 0xff) return true;
  return false;
}

/// 是否私网/回环/链路本地地址（IP 字面量直接判定；域名返回 false，
/// 域名的私网判定走 DNS 解析，见 [hostResolvesPrivate]）。
///
/// 注意：`Uri.host` 对 IPv6 字面量会去掉方括号，这里统一按 IP 字面量解析，
/// 不再依赖 `startsWith('[')` 判断 IPv6。
bool isPrivateHost(String host) {
  final h = host.trim().toLowerCase();
  if (h.isEmpty || h == 'localhost') return true;
  final ip = _tryParseIpLiteral(h);
  if (ip == null) return false;
  return _isPrivateAddress(ip);
}

/// 解析域名并检查是否解析到私网/回环地址。
Future<bool> hostResolvesPrivate(String host) async {
  try {
    final addrs = await InternetAddress.lookup(host);
    for (final a in addrs) {
      if (_isPrivateAddress(a)) return true;
    }
    return false;
  } on SocketException {
    return false; // 解析失败交给后续连接报错
  }
}

/// 校验单跳目标；[allowPrivateHost] 为 true 时跳过私网校验
/// （本地 DLNA httpd、音频代理、桌面协同等受信链路专用）。
Future<void> validateHop(Uri uri, bool allowPrivateHost) async {
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw HttpException('不支持的协议: ${uri.scheme}', uri: uri);
  }
  if (allowPrivateHost) return;
  final host = uri.host;
  if (isPrivateHost(host)) {
    throw HttpException('拒绝访问私网地址: $host', uri: uri);
  }
  // IP 字面量已在 isPrivateHost 判定；仅域名需要 DNS 解析复查
  if (_tryParseIpLiteral(host) == null && await hostResolvesPrivate(host)) {
    throw HttpException('拒绝解析到私网的域名: $host', uri: uri);
  }
}

typedef HopValidator = Future<void> Function(Uri uri);

bool _isForbiddenLanV4(List<int> b) {
  if (b.length != 4) return false;
  final a = b[0];
  return a == 0 || // 0.0.0.0/8
      a == 127 || // 回环
      (a == 169 && b[1] == 254) || // 链路本地
      a >= 224; // 组播/保留/广播
}

bool _isForbiddenLanAddress(InternetAddress addr) {
  final raw = addr.rawAddress;
  if (raw.length == 4) return _isForbiddenLanV4(raw);
  if (raw.length != 16) return addr.isLoopback || addr.isLinkLocal;
  bool allZero(int from, int to) {
    for (var i = from; i < to; i++) {
      if (raw[i] != 0) return false;
    }
    return true;
  }

  if (allZero(0, 16)) return true; // ::
  if (allZero(0, 15) && raw[15] == 1) return true; // ::1
  if (allZero(0, 10) && raw[10] == 0xff && raw[11] == 0xff) {
    return _isForbiddenLanV4(raw.sublist(12)); // ::ffff:a.b.c.d
  }
  if (allZero(0, 12)) return _isForbiddenLanV4(raw.sublist(12)); // ::a.b.c.d
  if (raw[0] == 0x20 && raw[1] == 0x02) {
    return _isForbiddenLanV4(raw.sublist(2, 6)); // 6to4
  }
  if (raw[0] == 0xfe && (raw[1] & 0x80) != 0) return true; // fe80::/10
  if (raw[0] == 0xff) return true; // ff00::/8
  // 允许 ULA fc00::/7，其余按公网处理
  return false;
}

/// 受信局域网媒体校验：允许 10/8、172.16/12、192.168/16 等局域网地址
/// （桌面 DLNA httpd 等），但仍拒绝回环、链路本地、组播与 localhost。
/// 用于 DLNA 投屏与局域网歌词，避免 `allowPrivateHost: true` 把本机/云元数据
/// 地址一并放行；对每一跳重定向都调用。
Future<void> validateLanMediaHop(Uri uri) async {
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw HttpException('不支持的协议: ${uri.scheme}', uri: uri);
  }
  final host = uri.host.trim().toLowerCase();
  if (host.isEmpty) {
    throw HttpException('缺少主机名', uri: uri);
  }
  if (host == 'localhost' || host.endsWith('.localhost')) {
    throw HttpException('拒绝访问本机地址: $host', uri: uri);
  }
  final ip = _tryParseIpLiteral(host);
  if (ip != null) {
    if (_isForbiddenLanAddress(ip)) {
      throw HttpException('拒绝访问本机或链路本地地址: $host', uri: uri);
    }
    return;
  }
  try {
    final addrs = await InternetAddress.lookup(host);
    for (final a in addrs) {
      if (_isForbiddenLanAddress(a)) {
        throw HttpException('拒绝解析到本机或链路本地地址的域名: $host', uri: uri);
      }
    }
  } on SocketException {
    // 解析失败交给后续建连报错
  }
}

bool _sameOrigin(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    a.port == b.port;

bool _isSensitiveHeader(String name) {
  final lower = name.trim().toLowerCase();
  if (lower == 'cookie' ||
      lower == 'authorization' ||
      lower == 'proxy-authorization') {
    return true;
  }
  return lower.contains('token') ||
      lower.contains('secret') ||
      lower.contains('session') ||
      lower.contains('api-key') ||
      lower.contains('apikey');
}

/// 跨源跳转时剥离凭据类请求头，避免 Cookie/鉴权信息泄露到跳转目标域。
Map<String, String> _stripSensitiveHeaders(Map<String, String> headers) {
  final out = <String, String>{};
  headers.forEach((k, v) {
    if (!_isSensitiveHeader(k)) out[k] = v;
  });
  return out;
}

/// 创建每次建立 TCP 连接前都重新校验目标的 HttpClient。
///
/// 适用于流式下载、音频代理等不能直接走 [appRequest] 的调用点；
/// 自动跟随重定向时，每个新连接目标也会被 [validateHop] 拦截。
HttpClient createValidatedHttpClient({
  Duration? connectionTimeout,
  bool allowPrivateHost = false,
  HopValidator? hopValidator,
}) {
  final client = HttpClient();
  if (connectionTimeout != null) client.connectionTimeout = connectionTimeout;
  // 强制直连：避免环境代理绕过本地校验与建连逻辑
  client.findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, proxyHost, proxyPort) async {
    if (hopValidator != null) {
      await hopValidator(uri);
    } else {
      await validateHop(uri, allowPrivateHost);
    }
    final socket = await Socket.connect(
      uri.host,
      uri.port,
      timeout: connectionTimeout,
    );
    // HttpClient 不会为 connectionFactory 返回的 Socket 自动升级 TLS，
    // https 必须在此完成握手（host 用于 SNI 与证书域名校验）。
    Socket out = socket;
    if (uri.scheme.toLowerCase() == 'https') {
      try {
        out = await SecureSocket.secure(
          socket,
          host: uri.host,
          context: SecurityContext.defaultContext,
        );
      } catch (_) {
        socket.destroy();
        rethrow;
      }
    }
    return ConnectionTask.fromSocket(
      Future<Socket>.value(out),
      () => out.destroy(),
    );
  };
  return client;
}

/// 统一 HTTP 请求入口：逐跳 SSRF 校验 + 手动跟随重定向。
///
/// - [method] GET/POST/HEAD 等
/// - [headers] 逐跳都携带（不自动透传 Cookie 到跳转目标域，避免凭据外漏）
/// - [bodyBytes]/[body] 二选一；重定向方法降级语义与 dart:io 默认一致
/// - [allowPrivateHost] 允许私网目标（本地受信链路专用）
/// - [hopValidator] 自定义逐跳校验器（优先于 [allowPrivateHost]，如
///   [validateLanMediaHop]）；重定向后的每一跳都会重新调用
/// - [maxRedirects] 重定向上限，超限抛 HttpException
/// - [redirectSetCookies] 非空时收集中间 3xx 响应的 Set-Cookie（手动
///   跟随会丢弃中间响应头，而登录类接口常在 302 跳转上 Set-Cookie）
///
/// 返回最终（非 3xx）响应；响应体由调用方负责消费/关闭。
Future<HttpClientResponse> appRequest(
  String method,
  Uri uri, {
  Map<String, String>? headers,
  List<int>? bodyBytes,
  String? body,
  bool allowPrivateHost = false,
  HopValidator? hopValidator,
  int maxRedirects = NetworkPolicy.defaultMaxRedirects,
  List<String>? redirectSetCookies,
}) async {
  var headersForHop = headers;
  var current = uri;
  var m = method.toUpperCase();
  for (var hop = 0; hop <= maxRedirects; hop++) {
    if (hopValidator != null) {
      await hopValidator(current);
    } else {
      await validateHop(current, allowPrivateHost);
    }
    final req = await sharedHttpClient.openUrl(m, current);
    req.followRedirects = false;
    req.maxRedirects = 0;
    headersForHop?.forEach(req.headers.set);
    if (bodyBytes != null) {
      req.add(bodyBytes);
    } else if (body != null) {
      req.add(utf8.encode(body));
    }
    final resp = await req.close();
    final status = resp.statusCode;
    if (status >= 300 && status < 400) {
      redirectSetCookies?.addAll(resp.headers['set-cookie'] ?? const []);
      final loc = resp.headers.value(HttpHeaders.locationHeader);
      await resp.drain<void>();
      if (loc == null || loc.isEmpty) {
        throw HttpException('重定向缺少 Location: $current', uri: current);
      }
      if (hop == maxRedirects) {
        throw HttpException('重定向次数超限: $current', uri: current);
      }
      // 303 / 302(非 GET) 按惯例降级为 GET；307/308 保持方法
      if (status == 303 || (status == 302 && m != 'GET')) {
        m = 'GET';
        bodyBytes = null;
        body = null;
      }
      final next = current.resolve(loc);
      if (headersForHop != null && !_sameOrigin(current, next)) {
        headersForHop = _stripSensitiveHeaders(headersForHop);
      }
      current = next;
      continue;
    }
    return resp;
  }
  throw HttpException('请求未完成: $uri', uri: uri);
}

/// 便捷 GET：内容下载场景（公网资源），默认拒绝私网目标。
Future<HttpClientResponse> appGet(
  Uri uri, {
  Map<String, String>? headers,
  bool allowPrivateHost = false,
  HopValidator? hopValidator,
  int maxRedirects = NetworkPolicy.defaultMaxRedirects,
}) => appRequest(
  'GET',
  uri,
  headers: headers,
  allowPrivateHost: allowPrivateHost,
  hopValidator: hopValidator,
  maxRedirects: maxRedirects,
);
