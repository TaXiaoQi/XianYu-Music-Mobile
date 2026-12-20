import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/application_logger.dart';
import 'player_provider.dart';

/// iOS Spotlight 索引 + Handoff NSUserActivity 推送器。
///
/// 每次切歌把当前曲目写进 Spotlight 索引（歌名/歌手可搜）并发布
/// `cc.xymusic.mobile.playback` activity（Siri 建议 + 跨设备 Handoff）。
/// 点击回流由原生 SceneDelegate 转成 xianyu://song?path= 深链，
/// deep_link_handler.dart 播放对应曲目。
class IosSpotlightController {
  IosSpotlightController(this._container);

  final ProviderContainer _container;

  static const MethodChannel _channel = MethodChannel('xianyu/spotlight');

  ProviderSubscription<PlaybackState>? _playerSub;
  bool _disposed = false;
  String? _prevPath;

  void init() {
    _playerSub = _container.listen(
      playerProvider,
      (_, next) => _onPlayback(next),
    );
  }

  void dispose() {
    _disposed = true;
    _playerSub?.close();
    _channel.setMethodCallHandler(null);
  }

  void _onPlayback(PlaybackState s) {
    if (_disposed) return;
    final item = s.current;
    if (item == null || item.path == _prevPath) return;
    _prevPath = item.path;
    _channel
        .invokeMethod('index', {
          'path': item.path,
          'title': item.title,
          'artist': item.artist,
          'duration': s.duration,
        })
        .catchError((Object e) {
          AppLog.debug('spotlight', '写入 Spotlight 索引失败: $e');
          return null;
        });
  }
}

final iosSpotlightControllerProvider = Provider<IosSpotlightController>((ref) {
  final controller = IosSpotlightController(ref.container);
  ref.onDispose(controller.dispose);
  return controller;
});
