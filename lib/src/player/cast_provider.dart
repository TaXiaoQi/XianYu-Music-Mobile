import '../core/json_safe.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/application_logger.dart';
import '../core/settings.dart';
import '../rust/api.dart';
import '../widgets/app_toast.dart';
import '../navigation/routes.dart';
import '../i18n/i18n.dart';
import 'player_provider.dart';

class CastState {
  final String phase;

  final String? deviceJson;
  final String deviceName;
  final String deviceModel;
  final double tvPosition;
  final double tvDuration;

  final String tvState;

  final bool rendererRunning;
  final int rendererPort;
  final String rendererName;

  const CastState({
    this.phase = 'idle',
    this.deviceJson,
    this.deviceName = '',
    this.deviceModel = '',
    this.tvPosition = 0,
    this.tvDuration = 0,
    this.tvState = 'STOPPED',
    this.rendererRunning = false,
    this.rendererPort = 0,
    this.rendererName = '',
  });

  bool get isCasting => phase == 'casting' && deviceJson != null;

  CastState dropCast() => CastState(
    rendererRunning: rendererRunning,
    rendererPort: rendererPort,
    rendererName: rendererName,
  );

  CastState copyWith({
    String? phase,
    String? deviceJson,
    String? deviceName,
    String? deviceModel,
    double? tvPosition,
    double? tvDuration,
    String? tvState,
    bool? rendererRunning,
    int? rendererPort,
    String? rendererName,
  }) {
    return CastState(
      phase: phase ?? this.phase,
      deviceJson: deviceJson ?? this.deviceJson,
      deviceName: deviceName ?? this.deviceName,
      deviceModel: deviceModel ?? this.deviceModel,
      tvPosition: tvPosition ?? this.tvPosition,
      tvDuration: tvDuration ?? this.tvDuration,
      tvState: tvState ?? this.tvState,
      rendererRunning: rendererRunning ?? this.rendererRunning,
      rendererPort: rendererPort ?? this.rendererPort,
      rendererName: rendererName ?? this.rendererName,
    );
  }
}

const int _ttlRefreshMs = 510000;

const MethodChannel _dlnaChannel = MethodChannel('xianyu/dlna');

const String _kRendererUdn = 'dlna.renderer.udn';

class CastNotifier extends StateNotifier<CastState> {
  CastNotifier(this._ref) : super(const CastState());

  final Ref _ref;

  Timer? _pollTimer;
  Timer? _reportTimer;
  bool _dmrLoopRunning = false;
  int _consecutiveErrors = 0;
  int _lastVolumeSent = -1;

  bool _batteryPromptShown = false;

  String _mediaToken = '';
  String _mediaUrl = '';
  Map<String, String> _mediaHeaders = {};
  bool _mediaIsRemote = false;
  int _resolvedAtMs = 0;

  // ---------------- 设备发现 ----------------

  Future<List<Map<String, dynamic>>> scanDevices({int timeoutMs = 2500}) async {
    final json = await dlnaSearchDevices(timeoutMs: BigInt.from(timeoutMs));
    final list = jsonList(jsonDecode(json));
    return list
        .map((e) => (jsonMap(e) ?? const <String, dynamic>{}))
        .where((e) => (jsonString(e['friendly_name'])).isNotEmpty)
        .toList();
  }

  // ---------------- 发送端（DMC） ----------------

  Future<void> connect(Map<String, dynamic> dev) async {
    state = state.copyWith(
      phase: 'connecting',
      deviceJson: jsonEncode(dev),
      deviceName: jsonString(dev['friendly_name'], 'DLNA'),
      deviceModel: jsonString(dev['model_name']),
    );
    try {
      final player = _ref.read(playerProvider.notifier);
      if (_ref.read(playerProvider).isPlaying) {
        await player.pauseLocalEngine();
      }
      _consecutiveErrors = 0;
      state = state.copyWith(
        phase: 'casting',
        tvPosition: 0,
        tvDuration: 0,
        tvState: 'NO_MEDIA_PRESENT',
      );
      _startPolling();
      unawaited(
        guardFuture(
          _ensureCastNetworkAlive(),
          tag: 'lib/src/player/cast_provider.dart:140',
        ),
      );
    } catch (e) {
      state = state.dropCast();
      rethrow;
    }
  }

  Future<void> _ensureCastNetworkAlive() async {
    if (!_batteryPromptShown) {
      _batteryPromptShown = true;
      try {
        final ignored = await _dlnaChannel.invokeMethod<bool>(
          'requestIgnoreBatteryOptimization',
        );
        if (ignored != true) {
          AppLog.info('dlna', '已拉起电池优化白名单授权框（灭屏投放必需）');
        }
      } catch (e) {
        AppLog.warn('cast', '电池优化白名单请求失败: $e');
      }
    }
    try {
      await _dlnaChannel.invokeMethod<void>('acquireWifiLock');
    } catch (e) {
      AppLog.warn('cast', '获取 Wi-Fi 锁失败: $e');
    }
  }

  Future<void> _releaseCastNetwork() async {
    try {
      await _dlnaChannel.invokeMethod<void>('releaseWifiLock');
    } catch (e) {
      AppLog.debug('cast', '释放 Wi-Fi 锁失败: $e');
    }
  }

  Future<void> disconnect({bool stopTv = true}) async {
    _stopPolling();
    final dev = state.deviceJson;
    state = state.dropCast();
    unawaited(
      guardFuture(
        _releaseCastNetwork(),
        tag: 'lib/src/player/cast_provider.dart:185',
      ),
    );
    if (dev != null && stopTv) {
      try {
        await dlnaCastStop(deviceJson: dev);
      } catch (e) {
        AppLog.warn('cast', '通知电视停止失败: $e');
      }
    }
  }

  Future<void> castMedia({
    required String title,
    required String artist,
    required String album,
    required String url,
    required bool isRemote,
    Map<String, String> headers = const {},
    int durationMs = 0,
    double startAtSecs = 0,
    String? coverUrl,
  }) async {
    final dev = state.deviceJson;
    if (dev == null) throw StateError(tr('未连接投屏设备'));
    _mediaIsRemote = isRemote;
    _mediaUrl = url;
    _mediaHeaders = headers;
    _resolvedAtMs = DateTime.now().millisecondsSinceEpoch;

    final mediaJson = isRemote
        ? jsonEncode(<String, dynamic>{
            'kind': 'remote',
            'url': url,
            'headers': headers,
            'resolved_at_ms': _resolvedAtMs,
          })
        : jsonEncode(<String, dynamic>{'kind': 'local', 'path': url});
    final cover = (coverUrl != null && coverUrl.startsWith('http'))
        ? jsonEncode(<String, dynamic>{'kind': 'cover', 'url': coverUrl})
        : null;
    final infoJson = await dlnaCastSetUri(
      deviceJson: dev,
      mediaJson: mediaJson,
      coverJson: cover,
      title: title,
      artist: artist,
      album: album,
      durationMs: BigInt.from(durationMs < 0 ? 0 : durationMs),
    );
    final info = (jsonMap(jsonDecode(infoJson)) ?? const <String, dynamic>{});
    _mediaToken = jsonString(info['media_token']);

    await dlnaCastPlay(deviceJson: dev);
    final startSec = startAtSecs < 0 ? 0.0 : startAtSecs;
    if (startSec > 0.5) {
      try {
        await dlnaCastSeek(deviceJson: dev, secs: startSec);
      } catch (e) {
        AppLog.debug('cast', '续播定位失败: $e');
      }
    }
    _lastVolumeSent = -1;
    _consecutiveErrors = 0;
    state = state.copyWith(
      phase: 'casting',
      tvPosition: startSec,
      tvDuration: durationMs / 1000.0,
      tvState: 'PLAYING',
    );
    _startPolling();
  }

  Future<void> castResume() async {
    final dev = state.deviceJson;
    if (dev == null) return;
    try {
      await dlnaCastPlay(deviceJson: dev);
    } catch (e) {
      AppLog.warn('cast', '投屏恢复播放失败: $e');
    }
  }

  Future<void> castPause() async {
    final dev = state.deviceJson;
    if (dev == null) return;
    try {
      await dlnaCastPause(deviceJson: dev);
    } catch (e) {
      AppLog.warn('cast', '投屏暂停失败: $e');
    }
  }

  Future<void> castSeek(double secs) async {
    final dev = state.deviceJson;
    if (dev == null) return;
    try {
      await dlnaCastSeek(deviceJson: dev, secs: secs < 0 ? 0 : secs);
      await _pollOnce();
    } catch (e) {
      AppLog.warn('cast', '投屏跳转失败: $e');
    }
  }

  Future<void> _pushVolumeIfChanged() async {
    final dev = state.deviceJson;
    if (dev == null) return;
    final vol = _ref.read(volumeProvider);
    final percent = (vol.clamp(0.0, 1.0) * 100).round();
    if (percent == _lastVolumeSent) return;
    _lastVolumeSent = percent;
    try {
      await dlnaCastSetVolume(deviceJson: dev, percent: percent);
    } catch (e) {
      AppLog.debug('cast', '投屏音量同步失败: $e');
    }
  }

  // ---------------- 状态轮询 ----------------

  void _startPolling() {
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(
        guardFuture(_pollOnce(), tag: 'lib/src/player/cast_provider.dart:311'),
      );
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _pollOnce() async {
    final dev = state.deviceJson;
    if (dev == null) {
      _stopPolling();
      return;
    }
    try {
      final stJson = await dlnaCastGetState(deviceJson: dev);
      final st = (jsonMap(jsonDecode(stJson)) ?? const <String, dynamic>{});
      _consecutiveErrors = 0;
      final pos = jsonDouble(st['position_secs']);
      final dur = jsonDouble(st['duration_secs']);
      final tvState = jsonString(st['state'], 'STOPPED');
      final playing = tvState == 'PLAYING';
      state = state.copyWith(
        tvPosition: pos < 0 ? 0 : pos,
        tvDuration: dur < 0 ? 0 : dur,
        tvState: tvState,
      );
      _ref.read(playerProvider.notifier).syncCastPosition(pos, dur, playing);
      unawaited(
        guardFuture(
          _pushVolumeIfChanged(),
          tag: 'lib/src/player/cast_provider.dart:342',
        ),
      );

      if (_mediaIsRemote &&
          _mediaToken.isNotEmpty &&
          DateTime.now().millisecondsSinceEpoch - _resolvedAtMs >
              _ttlRefreshMs) {
        try {
          final refreshed = await dlnaUpdateMediaToken(
            token: _mediaToken,
            payloadJson: jsonEncode(<String, dynamic>{
              'kind': 'remote',
              'url': _mediaUrl,
              'headers': _mediaHeaders,
              'resolved_at_ms': DateTime.now().millisecondsSinceEpoch,
            }),
          );
          if (refreshed) _resolvedAtMs = DateTime.now().millisecondsSinceEpoch;
        } catch (e) {
          AppLog.debug('cast', '媒体地址刷新失败: $e');
        }
      }
    } catch (e) {
      _consecutiveErrors += 1;
      if (_consecutiveErrors >= 6) {
        AppLog.warn('dlna', '投屏设备连接断开: $e');
        _stopPolling();
        state = state.dropCast();
        final overlay = appNavigatorKey.currentState?.overlay;
        if (overlay != null) {
          showXianYuToastByOverlay(overlay, tr('投屏设备连接已断开'));
        }
      }
    }
  }

  // ---------------- 接收端（DMR） ----------------

  Future<String> _rendererUdn() async {
    final prefs = await SharedPreferences.getInstance();
    var udn = prefs.getString(_kRendererUdn);
    if (udn == null || udn.isEmpty) {
      final rnd = Random();
      String hex4() =>
          (rnd.nextInt(0x10000) | 0x10000).toRadixString(16).substring(1);
      String hex8() => (rnd.nextInt(0x100000000) | 0x100000000)
          .toRadixString(16)
          .substring(1);
      udn =
          'uuid:${hex8()}-${hex4()}-4${hex4().substring(1)}'
          '-${['8', '9', 'a', 'b'][rnd.nextInt(4)]}${hex4().substring(1)}'
          '-${hex8()}${hex4()}';
      await prefs.setString(_kRendererUdn, udn);
    }
    return udn;
  }

  Future<void> applyRendererSetting() async {
    final s = _ref.read(settingsProvider).valueOrNull;
    final enabled = s?.dlnaRendererEnabled ?? false;
    final name = (s?.dlnaRendererName ?? '').trim().isEmpty
        ? tr('弦予音乐-移动端')
        : (s?.dlnaRendererName ?? '').trim();
    AppLog.info(
      'dlna',
      'applyRendererSetting: enabled=$enabled running=${state.rendererRunning} name=$name',
    );
    try {
      if (enabled) {
        if (state.rendererRunning) return;
        state = state.copyWith(rendererRunning: true, rendererName: name);
        final port = await _enableRenderer(name);
        state = state.copyWith(rendererPort: port);
      } else {
        if (!state.rendererRunning) return;
        await _disableRenderer();
        state = state.copyWith(rendererRunning: false, rendererPort: 0);
      }
    } catch (e) {
      AppLog.error('dlna', '渲染器启停失败: $e');
      state = state.copyWith(rendererRunning: false, rendererPort: 0);
    }
  }

  Future<void> rebuildRendererIfRunning() async {
    if (!state.rendererRunning) return;
    try {
      await _disableRenderer();
    } catch (e) {
      AppLog.debug('cast', '旧渲染器停止失败: $e');
    }
    await applyRendererSetting();
  }

  Future<int> _enableRenderer(String name) async {
    try {
      await _dlnaChannel.invokeMethod<void>('acquireMulticast');
    } catch (e) {
      AppLog.warn('cast', '加入组播失败: $e');
    }
    final udn = await _rendererUdn();
    final port = await dlnaEnableRenderer(friendlyName: name, udn: udn);
    unawaited(
      guardFuture(_dmrLoop(), tag: 'lib/src/player/cast_provider.dart:448'),
    );
    _startReportTimer();
    return port;
  }

  Future<void> _disableRenderer() async {
    _stopReportTimer();
    await dlnaDisableRenderer();
    try {
      await _dlnaChannel.invokeMethod<void>('releaseMulticast');
    } catch (e) {
      AppLog.debug('cast', '退出组播失败: $e');
    }
  }

  Future<void> _dmrLoop() async {
    if (_dmrLoopRunning) return;
    _dmrLoopRunning = true;
    AppLog.info('dlna', 'DMR 指令循环启动');
    try {
      while (state.rendererRunning) {
        String? cmdJson;
        try {
          cmdJson = await dlnaDmrNextCommand(timeoutMs: BigInt.from(15000));
        } catch (e) {
          AppLog.error('dlna', 'DMR 长轮询异常: $e');
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        if (cmdJson == null) continue;
        AppLog.info('dlna', '收到 DMR 指令: $cmdJson');
        try {
          await _handleDmrCommand(cmdJson);
        } catch (e) {
          AppLog.warn('dlna', 'DMR 指令执行失败: $e');
        }
      }
    } finally {
      _dmrLoopRunning = false;
      AppLog.warn('dlna', 'DMR 指令循环退出 (rendererRunning=false)');
    }
  }

  Future<void> _handleDmrCommand(String cmdJson) async {
    final cmd = (jsonMap(jsonDecode(cmdJson)) ?? const <String, dynamic>{});
    final type = jsonString(cmd['type']);
    switch (type) {
      case 'loadUri':
        final uri = (jsonString(cmd['uri'])).trim();
        if (!uri.startsWith('http://') && !uri.startsWith('https://')) return;
        final player = _ref.read(playerProvider.notifier);
        if (state.isCasting) await disconnect(stopTv: false);
        final meta = jsonString(cmd['metadata_xml']);
        final artMatch = RegExp(
          r'<upnp:albumArtURI[^>]*>([^<]+)</upnp:albumArtURI>',
          caseSensitive: false,
        ).firstMatch(meta);
        final coverUrl = artMatch?.group(1)?.trim() ?? '';
        // 桌面端自研扩展元素：歌词原文直传地址（本机 httpd 伺服）
        final lyricMatch = RegExp(
          r'<xianyu:lyric[^>]*>([^<]+)</xianyu:lyric>',
          caseSensitive: false,
        ).firstMatch(meta);
        final lyricUrl = lyricMatch?.group(1)?.trim() ?? '';
        await player.playExternalUri(
          uri: uri,
          title: jsonString(cmd['title']),
          artist: jsonString(cmd['artist']),
          album: jsonString(cmd['album']),
          durationMs: jsonInt(cmd['duration_ms']),
          coverUrl: coverUrl,
          lyricUrl: lyricUrl,
        );
        try {
          if (!playerOpenNotifier.value) {
            openPlayer();
          }
        } catch (e) {
          AppLog.warn('cast', '打开播放器页失败: $e');
        }
        break;
      case 'play':
      case 'pause':
      case 'stop':
      case 'seek':
      case 'setVolume':
      case 'setMute':
        final player = _ref.read(playerProvider.notifier);
        switch (type) {
          case 'play':
            await player.resumeFromSystem();
            break;
          case 'pause':
          case 'stop':
            await player.pauseFromSystem(origin: 'castCommand');
            break;
          case 'seek':
            final secs = jsonDouble(cmd['secs']);
            if (secs > 0) await player.seek(secs);
            break;
          case 'setVolume':
            final percent = jsonDouble(cmd['percent']).clamp(0, 100).toInt();
            await _ref
                .read(settingsProvider.notifier)
                .setVolume(percent / 100.0);
            break;
          case 'setMute':
            await _ref
                .read(settingsProvider.notifier)
                .setVolume((jsonBool(cmd['on'], false)) ? 0.0 : 1.0);
            break;
        }
        break;
    }
  }

  void _startReportTimer() {
    if (_reportTimer != null) return;
    _reportTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      unawaited(
        guardFuture(
          _reportPlayback(),
          tag: 'lib/src/player/cast_provider.dart:569',
        ),
      );
    });
  }

  void _stopReportTimer() {
    _reportTimer?.cancel();
    _reportTimer = null;
  }

  Future<void> _reportPlayback() async {
    final st = _ref.read(playerProvider);
    final String reportState;
    if (st.current == null) {
      reportState = 'no_media';
    } else if (st.isPlaying) {
      reportState = 'playing';
    } else {
      reportState = 'paused';
    }
    final vol = _ref.read(volumeProvider);
    try {
      await dlnaDmrReportPlayback(
        state: reportState,
        positionSecs: st.position,
        durationSecs: st.duration,
        volumePercent: (vol.clamp(0.0, 1.0) * 100).round(),
        muted: false,
      );
    } catch (e) {
      AppLog.debug('cast', '播放状态上报失败: $e');
    }
  }

  @override
  void dispose() {
    _stopPolling();
    _stopReportTimer();
    unawaited(
      guardFuture(
        _releaseCastNetwork(),
        tag: 'lib/src/player/cast_provider.dart:611',
      ),
    );
    super.dispose();
  }
}

final dlnaCastProvider = StateNotifierProvider<CastNotifier, CastState>(
  (ref) => CastNotifier(ref),
);
