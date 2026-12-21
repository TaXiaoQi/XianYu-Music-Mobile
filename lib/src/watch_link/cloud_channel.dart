import '../core/json_safe.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/application_logger.dart';

class CloudLinkEvent {
  const CloudLinkEvent._(this.kind, {this.peerName = ''});

  static const ready = 'ready';

  static const peerLost = 'peer_lost';

  static const replaced = 'replaced';

  static const closed = 'closed';

  final String kind;
  final String peerName;
}

class WatchCloudChannel {
  WebSocket? _ws;
  StreamSubscription<dynamic>? _sub;
  bool _closed = true;
  int _connectGen = 0;

  final _rawCtrl = StreamController<Uint8List>.broadcast();
  final _eventCtrl = StreamController<CloudLinkEvent>.broadcast();

  Stream<Uint8List> get onRaw => _rawCtrl.stream;

  Stream<CloudLinkEvent> get onEvent => _eventCtrl.stream;

  bool get isConnected => !_closed && _ws != null;

  Future<void> connect({
    required String url,
    required String key,
    String name = '弦予音乐',
    String? token,
  }) async {
    await close();
    final gen = ++_connectGen;
    _closed = false;
    try {
      final ws = await WebSocket.connect(url).timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw TimeoutException('relay connect timeout'),
      );
      // close() 可能在 WebSocket.connect 等待期间被调用（设置开关/断开）：
      // 此时绝不能再接管新 socket，否则会留一个无人管理的连接
      if (gen != _connectGen || _closed) {
        await ws.close();
        return;
      }
      _ws = ws;
      final hello = <String, dynamic>{
        'op': 'hello',
        'role': 'phone',
        'key': key,
        'name': name,
      };
      // 用户 token：服务端据此校验并绑定房间归属（渗透 V-08），未登录不携带。
      if (token != null && token.isNotEmpty) hello['token'] = token;
      ws.add(jsonEncode(hello));
      _sub = ws.listen(
        (data) {
          if (data is String) {
            _onText(data);
          } else if (data is List<int> && data.isNotEmpty) {
            _rawCtrl.add(data is Uint8List ? data : Uint8List.fromList(data));
          }
        },
        onError: (_) => close(),
        onDone: () {
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.closed));
          close();
        },
        cancelOnError: true,
      );
    } catch (_) {
      _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.closed));
      _closed = true;
      _ws = null;
    }
  }

  void _onText(String text) {
    try {
      final map = (jsonMap(jsonDecode(text)) ?? const <String, dynamic>{});
      switch (map['op']) {
        case 'ready':
          _eventCtrl.add(
            CloudLinkEvent._(
              CloudLinkEvent.ready,
              peerName: (jsonString(map['peer'])),
            ),
          );
        case 'peer_lost':
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.peerLost));
        case 'replaced':
          _eventCtrl.add(const CloudLinkEvent._(CloudLinkEvent.replaced));
          close();
        default:
          break;
      }
    } catch (_) {
      /* 解析失败按默认值处理 */
    }
  }

  Future<void> send(Uint8List bytes) async {
    final ws = _ws;
    if (ws == null || _closed) return;
    try {
      ws.add(bytes);
    } catch (e) {
      AppLog.debug('watch', '云端通道发送失败: $e');
    }
  }

  Future<void> close() async {
    _closed = true;
    await _sub?.cancel();
    _sub = null;
    final ws = _ws;
    _ws = null;
    try {
      await ws?.close();
    } catch (e) {
      AppLog.debug('watch', '关闭云端通道失败: $e');
    }
  }
}
