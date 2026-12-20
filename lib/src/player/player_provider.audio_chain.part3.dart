part of 'player_provider.dart';

extension PlayerNotifierAudioChainPart3 on PlayerNotifier {
  /// iOS 采样率跟随：本地曲目取扫描入库的 sampleRate（曲库按路径线性查，
  /// 万首级毫秒内完成），网盘曲目取直链探测所得 cloudSourceRate。
  /// 网盘探测发生在首包之后，首轮可能拿到 0（跳过），后续起播即生效。
  Future<void> _applyIosPreferredSampleRate(String path) async {
    if (!PlatformCaps.isIOS) return;
    var rate = 0;
    if (state.current?.isOnline ?? false) {
      rate = state.cloudSourceRate;
    } else {
      final songs = _ref.read(libraryProvider).songs;
      for (final song in songs) {
        if (song.path == path) {
          rate = song.sampleRate;
          break;
        }
      }
    }
    if (rate <= 0) return;
    final out = await setIosPreferredSampleRate(rate);
    if (out > 0 && out != rate) {
      AppLog.info('ios-audio', '系统输出 $out Hz ≠ 源 $rate Hz（系统重采样，属预期）');
    }
  }

  Future<void> _updateRgGain(String? path) async {
    final s = _ref.read(settingsProvider).valueOrNull;
    if (s?.volumeBalanceEnabled != true ||
        path == null ||
        path.isEmpty ||
        path.startsWith('http')) {
      _rgGain = 1.0;
      return;
    }
    try {
      _rgGain = await loudnessPlaybackGainForFile(
        filePath: path,
        gainOffsetDb: s?.volumeBalanceGainOffsetDb ?? 0,
        preventClipping: s?.volumeBalancePreventClipping ?? true,
      );
    } catch (_) {
      _rgGain = 1.0;
    }
  }

  Future<void> _onVolumeBalanceSettingChanged() async {
    final item = state.current;
    if (item == null) return;
    if (item.isOnline) {
      _rgGain = 1.0;
    } else if (PlayerNotifier._isRemotePath(item.path)) {
      try {
        final plan = await RemoteLibraryService(_ref).playbackSource(item.path);
        await _updateRgGain(plan.isCached ? plan.cachedPath : null);
      } catch (_) {
        _rgGain = 1.0;
      }
    } else {
      await _updateRgGain(item.path);
    }
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolumeBalanceGain(gain: _effectiveBalanceGain());
      } catch (e) {
        AppLog.warn('player', '均衡增益下发失败: $e');
      }
    } else if (!item.isOnline && !state.dspActive) {
      try {
        await _player.setVolume(_effectiveVolume());
      } catch (e) {
        AppLog.warn('player', '音量设置失败: $e');
      }
    }
  }
}
