import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/application_logger.dart';
import '../core/json_safe.dart';
import '../core/link_protocol.dart';
import 'desktop_link_crypto.dart';
import 'desktop_link_state.dart';

const String kDesktopLinkControlSt = 'urn:xianyu-music:control:1';
const Duration _scanWindow = Duration(milliseconds: 2500);
const String _probeDeviceName = '弦予音乐';

/// SSDP 组播发现（读 XY-CONTROL/XY-NAME 自定义头识别本家族桌面端）。
Future<List<DesktopCandidate>> ssdpScanDesktop() async {
  RawDatagramSocket? socket;
  try {
    socket = await _bindScanSocket();
    final found = <String, DesktopCandidate>{};
    final packet = _mSearchPacket();
    final target = InternetAddress('239.255.255.250');
    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket!.receive();
      if (dg == null) return;
      final candidate = _parseSsdpReply(
        utf8.decode(dg.data, allowMalformed: true),
      );
      if (candidate != null) {
        found['${candidate.host}:${candidate.port}'] = candidate;
      }
    });
    // 发两轮提升可靠性（SSDP 是 UDP，允许丢包）
    socket.send(utf8.encode(packet), target, 1900);
    Timer(const Duration(milliseconds: 400), () {
      try {
        socket?.send(utf8.encode(packet), target, 1900);
      } catch (e) {
        AppLog.debug('link', 'SSDP 二次探测发送失败: $e');
      }
    });
    await Future<void>.delayed(_scanWindow);
    sub.cancel();
    return found.values.toList();
  } catch (_) {
    return const [];
  } finally {
    socket?.close();
  }
}

/// 优先绑到 WLAN 所在私网地址：Android 上绑 anyIPv4 时组播常从蜂窝接口
/// 发出导致 M-SEARCH 出不了局域网，绑具体地址强制走对网卡。
Future<RawDatagramSocket> _bindScanSocket() async {
  final lan = await _privateLanAddress();
  if (lan != null) {
    try {
      return await RawDatagramSocket.bind(InternetAddress(lan), 0);
    } catch (_) {
      // 个别机型拒绝绑具体地址，回退通配
    }
  }
  return RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
}

/// 本机私网 IPv4（10.x / 172.16-31.x / 192.168.x），无则 null。
Future<String?> _privateLanAddress() async {
  try {
    final list = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );
    for (final addr in list.expand((i) => i.addresses)) {
      final o = addr.address.split('.');
      if (o.length != 4) continue;
      final a = int.tryParse(o[0]) ?? 0;
      final b = int.tryParse(o[1]) ?? -1;
      final priv =
          a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
      if (priv) return addr.address;
    }
  } catch (e) {
    AppLog.debug('app', 'desktop_link_provider 忽略异常: $e');
  }
  return null;
}

/// TCP 直连扫描兜底：对所在 /24 私网逐个连桌面控制端口（9979 主端口；
/// 端口顺延属罕见场景，仍由 SSDP/手动连接覆盖），并发探测约 1s。
Future<List<DesktopCandidate>> tcpSweepDesktop() async {
  final lan = await _privateLanAddress();
  if (lan == null) return const [];
  final o = lan.split('.').map(int.parse).toList();
  final probes = <Future<DesktopCandidate?>>[];
  for (var i = 1; i <= 254; i++) {
    probes.add(_probeDesktop('${o[0]}.${o[1]}.${o[2]}.$i', 9979));
  }
  final out = <DesktopCandidate>[];
  for (final c in await Future.wait(probes)) {
    if (c != null) out.add(c);
  }
  return out;
}

/// 探测单个地址：TCP 连上后发无凭据 hello，凭桌面端握手应答识别。
/// 未配对探测只收到 auth=bad_token 的 hello 即被断开，不留任何状态。
Future<DesktopCandidate?> _probeDesktop(String host, int port) async {
  Socket? sock;
  try {
    sock = await Socket.connect(
      host,
      port,
      timeout: const Duration(milliseconds: 350),
    );
    final decoder = FrameDecoder();
    final reply = Completer<LinkMessage?>();
    final sub = sock.listen(
      (data) {
        if (reply.isCompleted) return;
        for (final msg in decoder.feed(data)) {
          if (msg.type == LinkMsgType.hello && !reply.isCompleted) {
            reply.complete(msg);
          }
        }
      },
      onDone: () {
        if (!reply.isCompleted) reply.complete(null);
      },
      onError: (_) {
        if (!reply.isCompleted) reply.complete(null);
      },
    );
    final gen = makeSeqGenerator();
    final probe = LinkMessage.hello(
      ver: kDesktopLinkProtocolVersion,
      role: 'remote',
      name: _probeDeviceName,
    );
    probe.payload['enc'] = kDesktopLinkEncAlgo;
    probe.payload['nonce'] = desktopLinkRandomNonceHex();
    probe.payload['mode'] = 'probe';
    for (final frame in encodeFrames(probe, nextSeq: gen)) {
      sock.add(frame);
    }
    final msg = await reply.future.timeout(
      const Duration(milliseconds: 800),
      onTimeout: () => null,
    );
    sub.cancel();
    if (msg == null) return null;
    final name = jsonString(msg.payload['name']);
    return DesktopCandidate(
      host: host,
      port: port,
      name: name.isEmpty ? '$host:$port' : name,
    );
  } catch (_) {
    return null;
  } finally {
    sock?.destroy();
  }
}

String _mSearchPacket() =>
    'M-SEARCH * HTTP/1.1\r\n'
    'HOST: 239.255.255.250:1900\r\n'
    'MAN: "ssdp:discover"\r\n'
    'MX: 2\r\n'
    'ST: $kDesktopLinkControlSt\r\n'
    '\r\n';

DesktopCandidate? _parseSsdpReply(String reply) {
  if (!reply.startsWith('HTTP/1.1 200')) return null;
  String? control;
  String? name;
  for (final line in reply.split('\r\n')) {
    final idx = line.indexOf(':');
    if (idx <= 0) continue;
    final key = line.substring(0, idx).trim().toUpperCase();
    final value = line.substring(idx + 1).trim();
    if (key == 'XY-CONTROL') {
      control = value;
    } else if (key == 'XY-NAME') {
      name = value;
    }
  }
  if (control == null || control.isEmpty) return null;
  final parts = control.split(':');
  if (parts.length < 2) return null;
  final host = parts[0];
  final port = int.tryParse(parts[1]);
  if (host.isEmpty || port == null || port <= 0) return null;
  return DesktopCandidate(
    host: host,
    port: port,
    name: (name == null || name.isEmpty) ? '$host:$port' : name,
  );
}

// ---------------- 断开/忘记 ----------------

/// 主动断开（不自动重连）。
