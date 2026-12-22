import '../core/json_safe.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../auth/auth_provider.dart';
import '../backup/app_backup.dart';
import '../core/application_logger.dart';
import '../core/link_crypto.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../desktop_link/desktop_link_provider.dart';
import '../effects/sound_effect_provider.dart';
import '../favorites/favorites_provider.dart';
import '../home/recommend_events.dart';
import '../i18n/i18n.dart';
import '../library/saf_channel.dart';
import '../lyrics/lyrics_repository.dart';
import '../navigation/routes.dart';
import '../online/cover_proxy.dart';
import '../player/mv_provider.dart';
import '../player/player_provider.dart';
import '../widgets/app_toast.dart';
import '../widgets/modern_dialog.dart';
import '../widgets/predictive_dialog_route.dart';
import '../widgets/press_scale.dart';
import 'cloud_channel.dart';
import 'link_auth.dart';
import 'protocol.dart';
import 'watch_link_channel.dart';

part 'watch_link_provider_connection.dart';
part 'watch_link_provider_dialogs.dart';
part 'watch_link_provider_messages.dart';
part 'watch_link_provider_playback.dart';
part 'watch_link_provider_sync.dart';

const String kWatchCloudRelayUrl = 'wss://api.xianyumusic.cn/watch-relay';

class WatchLinkController {
  WatchLinkController(this._container);

  final ProviderContainer _container;
  final WatchLinkChannel _channel = WatchLinkChannel();
  final WatchCloudChannel _cloud = WatchCloudChannel();
  FrameDecoder _decoder = FrameDecoder();

  final FrameDecoder _cloudDecoder = FrameDecoder();
  final int Function() _nextSeq = makeSeqGenerator();

  final List<StreamSubscription<dynamic>> _subs = [];
  final List<ProviderSubscription<dynamic>> _providerSubs = [];

  bool _running = false;
  bool _connected = false;
  String _connectedName = '';

  // ---- 云端兜底通道状态 ----

  bool _cloudRunning = false;

  Timer? _fxPushTimer;

  Timer? _mvPushTimer;

  bool _cloudWatchOnline = false;

  String _cloudWatchName = '';

  Timer? _cloudReconnect;
  Duration _cloudBackoff = const Duration(seconds: 5);

  bool _transferActive = false;

  bool _sessionDenied = false;

  Future<void>? _askInFlight;

  // ---- 链路鉴权（HMAC 挑战-应答；手表为密钥授予方，手机只采纳） ----
  // 蓝牙与云端中继两条通道各自持有独立会话：蓝牙连接事件只作废蓝牙侧，
  // 云端中继已通过的鉴权不受影响（否则腕表命令在云链路上被未鉴权丢弃）。

  final LinkChannelAuth _btAuth = LinkChannelAuth(false);
  final LinkChannelAuth _cloudAuth = LinkChannelAuth(true);
  String? _pairSecret;

  bool _backupDialogActive = false;

  bool _logDialogActive = false;

  String get connectedName => _connectedName;

  String? _songKey;

  final Map<String, String> _coverDataCache = {};

  String? _lyricSentSongId;

  final Set<String> _precachedPaths = {};
  bool _lastPlaying = false;
  bool _lastSeenPlaying = false;
  LinkPlayMode _lastMode = LinkPlayMode.order;
  bool _lastLiked = false;
  DateTime _lastPosPush = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- 起播自动唤起 ----

  bool _wakeInFlight = false;
  DateTime _lastWakeAttempt = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _wakeRetryGap = Duration(seconds: 60);

  void init() {
    if (!PlatformCaps.isAndroid) return;
    _channel.bind();
    _container.read(playerRuntimeProvider).beforePlayGate = _playGate;
    _subs.add(_channel.onRaw.listen(_onRaw));
    _subs.add(_channel.onConnection.listen(_onConnection));
    _subs.add(_channel.onPermission.listen(_onPermission));
    _subs.add(_cloud.onRaw.listen(_onCloudRaw));
    _subs.add(_cloud.onEvent.listen(_onCloudEvent));

    _providerSubs.add(
      _container.listen<AsyncValue<AppSettings>>(settingsProvider, (
        prev,
        next,
      ) {
        final s = next.valueOrNull;
        if (s != null) _applyLinkSettings(s);
      }, fireImmediately: true),
    );

    _providerSubs.add(
      _container.listen<PlaybackState>(
        playerProvider,
        (_, st) => _onPlayback(st),
      ),
    );

    _providerSubs.add(
      _container.listen<FavoritesState>(
        favoritesProvider,
        (_, _) => _pushState(),
      ),
    );

    _providerSubs.add(
      _container.listen<AsyncValue<AppSettings>>(settingsProvider, (
        prev,
        next,
      ) {
        if (next.hasValue && _connected) _pushState();
      }),
    );

    _providerSubs.add(
      _container.listen<SoundEffectState>(
        soundEffectProvider,
        (_, _) => _pushEffectsDebounced(),
      ),
    );

    _providerSubs.add(
      _container.listen<MvState>(mvProvider, (_, _) => _pushMvPhaseDebounced()),
    );
  }

  void dispose() {
    _container.read(playerRuntimeProvider).beforePlayGate = null;
    _fxPushTimer?.cancel();
    _mvPushTimer?.cancel();
    _btAuth.reset();
    _cloudAuth.reset();
    for (final s in _subs) {
      s.cancel();
    }
    for (final s in _providerSubs) {
      s.close();
    }
    _cloudReconnect?.cancel();
    _cloud.close();
    _channel.stop();
  }

  // ---- 帧发送队列（背压） ----

  final List<(Uint8List, bool)> _txQueue = [];

  final List<(Uint8List, bool)> _txLowQueue = [];

  bool _txDraining = false;

  int _txGen = 0;
}

final watchLinkControllerProvider = Provider<WatchLinkController>((ref) {
  final controller = WatchLinkController(ref.container);
  ref.onDispose(controller.dispose);
  return controller;
});

final watchLinkConnectedNameProvider = StateProvider<String>((ref) => '');

final watchLinkCloudOnlineProvider = StateProvider<bool>((ref) => false);

Future<String?> _encodeLinkCoverData(String path) async {
  try {
    final f = File(path);
    if (!await f.exists()) return null;
    return await _encodeLinkCoverBytes(await f.readAsBytes());
  } catch (_) {
    return null;
  }
}

Future<String?> _encodeLinkCoverBytes(List<int> raw) async {
  try {
    final decoded = img.decodeImage(Uint8List.fromList(raw));
    if (decoded == null) return null;
    final resized = img.copyResize(
      decoded,
      width: decoded.width <= 512 ? decoded.width : 512,
    );
    final jpg = img.encodeJpg(resized, quality: 78);
    if (jpg.isEmpty) return null;
    return base64Encode(jpg);
  } catch (_) {
    return null;
  }
}

Future<String?> showTransferConfirmDialog(
  BuildContext context, {
  String? watchName,
}) {
  return showPredictiveDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _TransferConfirmDialog(watchName: watchName ?? tr('测试手表')),
  );
}

extension WatchLinkControllerTransport on WatchLinkController {
  /// 出站封装：握手帧明文；鉴权通过后其余消息载荷封进加密信封
  /// （该通道尚未鉴权时保持明文握手/心跳，业务推送本就在鉴权前被对端丢弃）。
  LinkMessage _sealOutbound(LinkMessage msg, {required bool useCloud}) {
    final auth = useCloud ? _cloudAuth : _btAuth;
    final cipher = auth.sendCipher;
    if (!auth.authed || cipher == null || kIsLinkHandshakeType(msg.type)) {
      return msg;
    }
    return LinkMessage(
      msg.type,
      cipher.sealPayload(msg.type, jsonEncode(msg.payload)),
    );
  }

  void _send(LinkMessage msg, {bool cloud = false, bool low = false}) {
    final useCloud = cloud || (!_connected && _cloudWatchOnline);
    try {
      final outbound = _sealOutbound(msg, useCloud: useCloud);
      final q = low ? _txLowQueue : _txQueue;
      for (final frame in encodeFrames(outbound, nextSeq: _nextSeq)) {
        q.add((frame, useCloud));
      }
      _drainTx();
    } catch (e) {
      AppLog.warn('watch', '发送手表消息失败: $e');
    }
  }

  Future<void> _drainTx() async {
    if (_txDraining) return;
    _txDraining = true;
    final gen = _txGen;
    try {
      while (gen == _txGen) {
        if (!_connected && !_cloudWatchOnline) {
          _txQueue.clear();
          _txLowQueue.clear();
          return;
        }
        final q = _txQueue.isNotEmpty ? _txQueue : _txLowQueue;
        if (q.isEmpty) return;
        final (frame, useCloud) = q.first;
        if (useCloud) {
          await _cloud.send(frame);
        } else {
          await _channel.send(frame).timeout(const Duration(seconds: 5));
        }
        q.removeAt(0);
      }
      if (gen != _txGen) {
        _txQueue.clear();
        _txLowQueue.clear();
      }
    } catch (_) {
      _txQueue.clear();
      _txLowQueue.clear();
    } finally {
      if (gen == _txGen) _txDraining = false;
    }
  }
}
