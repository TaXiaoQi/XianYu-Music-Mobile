part of 'watch_link_provider.dart';

extension WatchLinkControllerMessages on WatchLinkController {
  // ---- 字节入口与消息分发 ----

  void _onRaw(Uint8List bytes) {
    for (final msg in _decoder.feed(bytes)) {
      for (final opened in _openInbound(msg, fromCloud: false)) {
        _onMessage(opened);
      }
    }
  }

  /// 入站解密（fail-closed）：握手帧明文放行；通道鉴权通过后，其余帧必须
  /// 是合法加密信封，明文/篡改/错密钥帧一律丢弃。
  Iterable<LinkMessage> _openInbound(
    LinkMessage msg, {
    required bool fromCloud,
  }) sync* {
    if (kIsLinkHandshakeType(msg.type)) {
      yield msg;
      return;
    }
    final auth = fromCloud ? _cloudAuth : _btAuth;
    if (!auth.authed) {
      // 未鉴权阶段保持明文（心跳保活；业务帧仍由 _requireAuthed 丢弃）
      yield msg;
      return;
    }
    final cipher = auth.recvCipher;
    if (cipher == null) return;
    final plain = cipher.openPayload(msg.type, msg.payload);
    if (plain == null) return;
    try {
      final decoded = jsonDecode(plain);
      if (decoded is! Map) return;
      yield LinkMessage(msg.type, Map<String, dynamic>.from(decoded));
    } catch (_) {
      return;
    }
  }

  void _onMessage(LinkMessage msg, {bool fromCloud = false}) {
    switch (msg.type) {
      case LinkMsgType.hello:
        final ver = jsonNullableInt(msg.payload['ver']);
        if (ver != null && ver < kLinkProtocolVersion) {
          // 仅告警：旧腕端收不到推迟后的业务推送，需升级腕上端
          AppLog.warn('watch', '腕端协议版本过低（$ver），无法完成应用层鉴权');
        }
        // 仅作废本通道会话：蓝牙 hello 不清云端中继已通过的鉴权（反之亦然）
        _resetAuth(fromCloud: fromCloud);
        if (fromCloud) {
          _cloudWatchName = jsonString(msg.payload['name']);
          _send(
            LinkMessage.hello(
              ver: kLinkProtocolVersion,
              role: 'phone',
              name: '弦予音乐',
            ),
            cloud: true,
          );
        } else {
          _send(
            LinkMessage.hello(
              ver: kLinkProtocolVersion,
              role: 'phone',
              name: '弦予音乐',
            ),
          );
        }
        _startAuth(fromCloud: fromCloud);
      case LinkMsgType.authChallenge:
        _onAuthChallenge(msg, fromCloud: fromCloud);
      case LinkMsgType.authProof:
        _onAuthProof(msg, fromCloud: fromCloud);
      case LinkMsgType.ping:
        _send(
          LinkMessage(LinkMsgType.pong, {'t': msg.payload['t']}),
          cloud: fromCloud,
        );
      case LinkMsgType.bye:
        break;
      case LinkMsgType.cmd:
        if (!_requireAuthed(msg.type, fromCloud: fromCloud)) break;
        _onCmd(msg);
      case LinkMsgType.backupFile:
        if (!_requireAuthed(msg.type, fromCloud: fromCloud)) break;
        _handleIncomingBackup(msg);
      case LinkMsgType.watchLogFile:
        if (!_requireAuthed(msg.type, fromCloud: fromCloud)) break;
        _handleIncomingLog(msg, fromCloud: fromCloud);
      default:
        break;
    }
  }

  // ---- 链路鉴权（HMAC-SHA256 挑战-应答，详见 link_auth.dart） ----

  /// 只作废指定通道的鉴权会话；`fromCloud=false`（蓝牙）绝不影响云端中继会话。
  void _resetAuth({bool fromCloud = false}) {
    (fromCloud ? _cloudAuth : _btAuth).reset();
  }

  bool _requireAuthed(int type, {required bool fromCloud}) {
    final auth = fromCloud ? _cloudAuth : _btAuth;
    if (auth.authed) return true;
    AppLog.debug(
      'watch',
      '未鉴权丢弃业务帧[${fromCloud ? "cloud" : "bt"}]: 0x${type.toRadixString(16)}',
    );
    return false;
  }

  /// 回完 hello 后等待手表发起 v4 挑战（手表为配对密钥授予方与握手发起方）。
  Future<void> _startAuth({required bool fromCloud}) async {
    final auth = fromCloud ? _cloudAuth : _btAuth;
    auth.startTimeout(() {
      AppLog.warn(
        'watch',
        '链路鉴权未在超时内完成[${fromCloud ? "cloud" : "bt"}]（腕端版本过低或链路异常）',
      );
    }, kLinkAuthTimeout);
    if (_pairSecret == null) {
      try {
        _pairSecret = await readPairSecret();
      } catch (e) {
        AppLog.warn('watch', '读取配对密钥失败: $e');
      }
    }
  }

  /// 手表挑战（nonce + X25519 临时公钥，可选 grant）：
  /// 生成手机临时密钥并回应「配对密钥证明 + 己方临时公钥」。
  Future<void> _onAuthChallenge(
    LinkMessage msg, {
    required bool fromCloud,
  }) async {
    final auth = fromCloud ? _cloudAuth : _btAuth;
    // 已鉴权后到达的重复/重放挑战一律忽略（不得重置已建立的加密会话）
    if (auth.authed) return;
    final watchNonce = jsonString(msg.payload['nonce'], '');
    final watchEph = jsonString(msg.payload['eph'], '');
    if (watchNonce.isEmpty || watchEph.isEmpty) {
      // 旧版 v2/v3 腕端挑战（无临时公钥）不兼容，忽略等待超时
      return;
    }
    final grant = jsonNullableString(msg.payload['grant']);
    if (grant != null && grant.isNotEmpty) {
      // 密钥授予仅出现在用户手动配对路径（手表端接受配对/重选设备后）
      try {
        if (base64Decode(grant).length != 32) {
          throw const FormatException('密钥长度异常');
        }
        await writePairSecret(grant);
        _pairSecret = grant;
      } catch (e) {
        AppLog.warn('watch', '采纳配对密钥失败: $e');
        return;
      }
    }
    List<int> watchPub;
    try {
      watchPub = base64Decode(watchEph);
    } catch (_) {
      return;
    }
    if (watchPub.length != 32) return;
    // 每个挑战使用全新临时密钥与 nonce（旧临时私钥立即擦除）
    auth.pendingKeyPair?.wipe();
    final keyPair = LinkX25519KeyPair.generate();
    final phoneNonce = randomNonceHex();
    final phoneEph = keyPair.publicKeyBase64;
    final shared = keyPair.agree(watchPub);
    if (shared == null) {
      keyPair.wipe();
      return;
    }
    auth
      ..watchNonce = watchNonce
      ..watchEph = watchEph
      ..phoneNonce = phoneNonce
      ..phoneEph = phoneEph
      ..pendingKeyPair = keyPair
      ..sharedSecret = shared;

    var secret = _pairSecret;
    if (secret == null) {
      try {
        secret = await readPairSecret();
        _pairSecret ??= secret;
      } catch (e) {
        AppLog.warn('watch', '读取配对密钥失败: $e');
      }
    }
    if (secret == null) {
      // 无密钥：请求手表授予（仅用户手动发起时才会授予）
      _send(LinkMessage.authProof(proof: '', request: true), cloud: fromCloud);
      return;
    }
    final proof = phoneAuthProofHex(
      secretBase64: secret,
      watchNonce: watchNonce,
      watchEph: watchEph,
      phoneNonce: phoneNonce,
      phoneEph: phoneEph,
    );
    _send(
      LinkMessage.authChallenge(nonce: phoneNonce, eph: phoneEph, proof: proof),
      cloud: fromCloud,
    );
  }

  /// 手表对手机应答的确认证明：验证通过后启用链路加密并补发业务推送。
  void _onAuthProof(LinkMessage msg, {required bool fromCloud}) {
    final auth = fromCloud ? _cloudAuth : _btAuth;
    if (auth.authed) return;
    final proof = jsonString(msg.payload['proof'], '');
    final secret = _pairSecret;
    final wN = auth.watchNonce;
    final wE = auth.watchEph;
    final pN = auth.phoneNonce;
    final pE = auth.phoneEph;
    if (proof.isEmpty ||
        secret == null ||
        wN == null ||
        wE == null ||
        pN == null ||
        pE == null) {
      return;
    }
    final expected = watchAuthProofHex(
      secretBase64: secret,
      watchNonce: wN,
      watchEph: wE,
      phoneNonce: pN,
      phoneEph: pE,
    );
    if (!linkConstantTimeEqualsStr(expected, proof)) {
      AppLog.warn('watch', '腕端配对密钥校验失败[${fromCloud ? "cloud" : "bt"}]，忽略本次鉴权');
      return;
    }
    try {
      auth.enableEncryption(secret);
    } catch (e) {
      AppLog.warn('watch', '派生链路会话密钥失败: $e');
      return;
    }
    _onAuthed(fromCloud: fromCloud);
  }

  /// 鉴权通过：标记会话已鉴权并补发握手期推迟的业务推送。
  void _onAuthed({required bool fromCloud}) {
    (fromCloud ? _cloudAuth : _btAuth).markAuthed();
    AppLog.debug('watch', '链路鉴权通过（已启用 v4 加密）[${fromCloud ? "cloud" : "bt"}]');
    if (fromCloud) {
      _pushSnapshot(cloud: true);
      _sendEffects();
      _maybeAskOnHandshake();
    } else {
      _pushSnapshot();
      _sendEffects();
      _maybePushCloudBind();
      _maybeAskOnHandshake();
    }
  }

  void _maybePushCloudBind() {
    final s = _container.read(settingsProvider).valueOrNull;
    if (s?.watchLinkCloudEnabled != true) return;
    final key = s?.watchLinkCloudKey ?? '';
    if (key.isEmpty) return;
    _send(LinkMessage.cloudBind(key: key, url: kWatchCloudRelayUrl));
  }

  Future<void> _onCmd(LinkMessage msg) async {
    // 桌面联动已连接：腕表指令转发给桌面端遥控，不再控本机
    if (_container.read(desktopLinkProvider).phase ==
            DesktopLinkPhase.connected &&
        _container.read(desktopLinkProvider.notifier).relayCmd(msg)) {
      return;
    }
    final notifier = _container.read(playerProvider.notifier);
    switch (msg.action()) {
      case LinkCmdAction.toggle:
        await notifier.toggle(origin: 'watchLink');
      case LinkCmdAction.next:
        await notifier.next();
      case LinkCmdAction.prev:
        await notifier.previous();
      case LinkCmdAction.like:
        await notifier.toggleFavoriteFromSystem();
      case LinkCmdAction.dislike:
        await _dislikeAndSkip();
      case LinkCmdAction.mode:
        await notifier.cyclePlayMode();
      case LinkCmdAction.seek:
        final arg = msg.payload['arg'];
        final pos = arg is Map ? jsonNullableDouble(arg['pos']) : null;
        if (pos != null) await notifier.seek(pos);
      case LinkCmdAction.volume:
        final arg = msg.payload['arg'];
        final v = arg is Map ? jsonNullableDouble(arg['v']) : null;
        if (v != null) {
          await _container
              .read(settingsProvider.notifier)
              .setVolume(v.clamp(0.0, 1.0));
          _pushState();
        }
      case LinkCmdAction.fx:
        _onFxCommand(msg);
      default:
        break;
    }
  }

  Future<void> _dislikeAndSkip() async {
    final item = _container.read(playerProvider).current;
    if (item == null) return;
    final ciyuanxiId =
        _container.read(authProvider).user?.ciyuanxiId?.trim() ?? '';
    if (ciyuanxiId.isNotEmpty) {
      await reportDailyDislike(
        _container.read(authProvider.notifier).requestAction,
        ciyuanxiId,
        item.title,
        item.artist,
      );
    }
    await _container.read(playerProvider.notifier).next();
  }

  Future<void> _handleIncomingBackup(LinkMessage msg) async {
    if (_backupDialogActive) {
      _send(LinkMessage.backupAck(result: 'cancelled'));
      return;
    }
    final content = jsonString(msg.payload['backup'], '');
    if (content.isEmpty) {
      _send(LinkMessage.backupAck(result: 'cancelled'));
      return;
    }
    final name = (jsonString(msg.payload['name'], '')).trim();
    _backupDialogActive = true;
    try {
      final context = appNavigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      final result = await showPredictiveDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _IncomingBackupDialog(
          fileName: name.isEmpty ? backupFileName() : name,
          content: content,
        ),
      );
      _send(
        LinkMessage.backupAck(
          result: result == 'saved' ? 'saved' : 'cancelled',
        ),
      );
    } finally {
      _backupDialogActive = false;
    }
  }

  Future<void> _handleIncomingLog(
    LinkMessage msg, {
    bool fromCloud = false,
  }) async {
    if (_logDialogActive) {
      _send(LinkMessage.backupAck(result: 'cancelled'), cloud: fromCloud);
      return;
    }
    final content = jsonString(msg.payload['log'], '');
    if (content.isEmpty) {
      _send(LinkMessage.backupAck(result: 'cancelled'), cloud: fromCloud);
      return;
    }
    final name = (jsonString(msg.payload['name'], '')).trim();
    _logDialogActive = true;
    try {
      final context = appNavigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      final result = await showPredictiveDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _IncomingLogDialog(
          fileName: name.isEmpty ? 'xianyu-watch-log.txt' : name,
          content: content,
        ),
      );
      _send(
        LinkMessage.backupAck(
          result: result == 'saved' ? 'saved' : 'cancelled',
        ),
        cloud: fromCloud,
      );
    } finally {
      _logDialogActive = false;
    }
  }
}
