part of 'player_provider.dart';

extension PlayerNotifierLifecycle on PlayerNotifier {
  void _subscribePlayerStreams() {
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _procSub?.cancel();
    _errSub?.cancel();
    _posSub = _player.positionStream.listen((p) {
      final pos = p.inMilliseconds / 1000.0;
      final anchor = _replayAnchorSecs;
      if (anchor != null) {
        if (pos < anchor) return;
        _replayAnchorSecs = null;
      }
      state = state.copyWith(position: pos);
      _persistPositionDebounced();
      _maybePrecacheNextRemote(pos);
    });
    _durSub = _player.durationStream.listen((d) {
      final dur = (d ?? Duration.zero).inMilliseconds / 1000.0;
      if (dur <= 0 && state.duration > 0) return;
      state = state.copyWith(duration: dur);
      _syncToSystemMediaSession();
    });
    _stateSub = _player.playerStateStream.listen((ps) {
      final playing = ps.playing;
      if (!playing &&
          ps.processingState == ProcessingState.idle &&
          _replayAnchorSecs != null) {
        return;
      }
      if (playing != state.isPlaying) {
        if (!playing) {
          AppLog.warn(
            'playgate',
            'player PAUSED proc=${ps.processingState} origin=$_pauseOrigin',
          );
        } else {
          AppLog.info('playgate', 'player PLAY proc=${ps.processingState}');
        }
        state = state.copyWith(isPlaying: playing);
        _syncToSystemMediaSession();
      }
    });
    _procSub = _player.processingStateStream.listen((ps) {
      if (ps == ProcessingState.completed) {
        _onTrackEnd();
      }
    });
    _errSub = _player.playbackEventStream.listen(
      (_) {},
      onError: (Object e, StackTrace st) {
        _onPlaybackError(e);
      },
    );
  }

  /// 按设置配置音频会话。「同时播放」开启时 iOS 加 mixWithOthers 与其他
  /// 应用混音；Android 的共存由播放器跳过会话激活实现（见 _GatedAudioPlayer），
  /// 配置里无需特殊焦点类型（0.1.25 无 none 可选）。鸿蒙 configure 必抛，
  /// 由 catch 吞掉（系统托管焦点）。
  Future<void> _configureAudioSession(bool simultaneous) async {
    final session = await AudioSession.instance;
    try {
      if (simultaneous) {
        await session.configure(
          const AudioSessionConfiguration(
            avAudioSessionCategory: AVAudioSessionCategory.playback,
            avAudioSessionCategoryOptions:
                AVAudioSessionCategoryOptions.mixWithOthers,
            androidAudioAttributes: AndroidAudioAttributes(
              contentType: AndroidAudioContentType.music,
              usage: AndroidAudioUsage.media,
            ),
          ),
        );
      } else {
        await session.configure(const AudioSessionConfiguration.music());
      }
    } catch (e) {
      AppLog.warn('audio_session', 'configure failed: $e');
    }
  }

  Future<void> _init() async {
    AudioSession.instance.then((session) async {
      if (_disposed) return;
      await _configureAudioSession(
        _ref.read(settingsProvider).valueOrNull?.simultaneousPlaybackEnabled ??
            false,
      );
      if (_disposed) return;
      _interruptionSub = session.interruptionEventStream.listen((event) async {
        if (!event.begin) {
          if (_interruptedByInterruption) {
            _interruptedByInterruption = false;
            final auto =
                _ref
                    .read(settingsProvider)
                    .valueOrNull
                    ?.autoResumeAfterInterruption ??
                true;
            if (auto && !state.isPlaying && state.current != null) {
              // 后台期间已被自动续播，回前台无需再补弹窗
              _pendingInterruptionNotice = false;
              await _resumeAfterInterruption();
            }
          }
          return;
        }
        if (event.type == AudioInterruptionType.duck) return;
        if (event.type == AudioInterruptionType.unknown &&
            mvSuppressFocusLoss) {
          AppLog.warn('playgate', 'ignore focus loss (mv active)');
          return;
        }
        if (state.isPlaying) {
          _interruptedByInterruption = true;
          await _pauseForInterruption();
        }
      });
      // 拔出耳机/断开蓝牙音箱（ACTION_AUDIO_BECOMING_NOISY）：按惯例立即
      // 暂停，不自动恢复。事件由 audio_session 原生在焦点申请成功后注册，
      // 此前 handleInterruptions:false 禁掉了 just_audio 的内置订阅且管线
      // 模式从未申请过焦点，该事件从未生效。
      _noisySub = session.becomingNoisyEventStream.listen((_) async {
        if (!state.isPlaying) return;
        _pauseOrigin = 'becomingNoisy';
        AppLog.warn('playgate', 'becomingNoisy pause');
        await _pauseForInterruption(toast: false);
      });
    });
    // iOS DSP 管线（Rust coreaudio 后端）：Swift 侧常驻转发 AVAudioSession
    // 中断/路由事件。audio_session 的 interruption 流在 iOS 同样投递，
    // 这里做幂等去重（双路信号，任一路先到即处理，另一路空跑）。
    _iosPipelineSub = subscribeIosPipelineEvents((method, args) async {
      switch (method) {
        case 'onPipelineInterruption':
          if (args['began'] == true) {
            if (state.isPlaying && (state.dspActive || state.usbExclusive)) {
              _iosPipelineInterrupted = true;
              await _pauseForInterruption();
            }
          } else if (_iosPipelineInterrupted) {
            _iosPipelineInterrupted = false;
            final auto =
                _ref
                    .read(settingsProvider)
                    .valueOrNull
                    ?.autoResumeAfterInterruption ??
                true;
            if (auto && !state.isPlaying && state.current != null) {
              _pendingInterruptionNotice = false;
              await _resumeAfterInterruption();
            }
          }
        case 'onPipelineRouteChanged':
          // oldDeviceUnavailable = 拔耳机/断蓝牙（becomingNoisy 等价）
          if (args['oldDeviceUnavailable'] == true && state.isPlaying) {
            _pauseOrigin = 'becomingNoisy';
            AppLog.warn('playgate', 'ios route oldDeviceUnavailable pause');
            await _pauseForInterruption(toast: false);
          }
      }
    });
    _listenTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (state.isPlaying) {
        statsReporter.flush(state);
      }
    });
    _stallTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _checkStalledProgress();
    });
    _ref.listen(soundEffectProvider.select((s) => s.settings), (_, s) {
      _applyEffectSpeedPitch(s);
      _syncExclusiveEffects(s);
    });
    // 跳过静音：设置一改就下发给正在跑的 Rust 管线；管线没起来时不发，
    // 起播时会随启动请求一起带上（见 _tryStartExclusive/_tryStartDspPipeline）。
    _ref.listen(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.skipSilenceEnabled ?? false,
          s.valueOrNull?.skipSilenceThresholdDb ?? -45.0,
          s.valueOrNull?.skipSilenceKeepMs ?? 500,
        ),
      ),
      (prev, next) {
        if (prev == next) return;
        _pushSkipSilence(next.$1, next.$2, next.$3);
      },
    );
    // 曲间淡入淡出：设置一变就下发给正在跑的管线；管线没起来时不发，
    // 起播后 _startExclusivePolling 会补齐（见 _pushCrossfade）。
    _ref.listen(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.crossfadeEnabled ?? false,
          s.valueOrNull?.crossfadeSeconds ?? 5,
        ),
      ),
      (prev, next) {
        if (prev == next) return;
        _pushCrossfade(next.$1, next.$2);
      },
    );
    // 关掉「无缝播放」时要把已预排的下一首撤掉：否则槽里那一首还会被拼接，
    // 表现为「开关关了但当场不生效」（开关只影响下一次预排）。
    _ref.listen(
      settingsProvider.select((s) => s.valueOrNull?.gaplessEnabled ?? true),
      (prev, next) {
        if (prev == next || next) return;
        _gaplessNextIndex = -1;
        _gaplessNextPath = null;
        if (state.usbExclusive || state.dspActive) {
          try {
            cancelUsbExclusiveNext();
          } catch (e) {
            AppLog.warn('player', '取消无缝预排失败: $e');
          }
        }
      },
    );
    _ref.listen(favoritesProvider, (_, _) {
      _syncToSystemMediaSession();
    });
    // 下载完成联运：正在播的在线歌被下载完成 → 无缝换本地源（保进度续播）。
    // 只在 history 新增 songPath 命中当前曲目时触发，重播/删除不触发。
    _ref.listen(
      downloadProvider.select((s) => s.history.map((h) => h.songPath).toSet()),
      (prev, next) {
        if (prev == null || next.length <= prev.length) return;
        final cur = state.current;
        if (cur == null || !cur.isOnline) return;
        if (!next.contains(cur.path) || prev.contains(cur.path)) return;
        unawaited(
          guardFuture(
            _switchCurrentToLocalAfterDownload(),
            tag: 'lib/src/player/player_provider.lifecycle.dart:238',
          ),
        );
      },
    );
    _ref.listen(volumeProvider, (_, v) {
      try {
        _player.setVolume(_effectiveVolume());
      } catch (e) {
        AppLog.warn('player', '音量设置失败: $e');
      }
      if (state.usbExclusive || state.dspActive) {
        try {
          setUsbExclusiveVolume(volume: _mvAudioOverride ? 0.0 : v);
        } catch (e) {
          AppLog.warn('player', '独占音量下发失败: $e');
        }
      }
    });
    _ref.listen(
      settingsProvider.select(
        (s) => s.valueOrNull?.usbExclusiveOutput ?? false,
      ),
      (prev, next) {
        if (prev != next) _onExclusiveSettingChanged(next);
      },
    );
    _ref.listen(
      settingsProvider.select((s) => s.valueOrNull?.dspEngineEnabled ?? true),
      (prev, next) {
        if (prev != next) _onDspEngineSettingChanged(next);
      },
    );
    _ref.listen(
      settingsProvider.select((s) => s.valueOrNull?.usbExclusiveDeviceId ?? -1),
      (prev, next) {
        if (prev != next) _onOutputDeviceChanged();
      },
    );
    _ref.listen(
      settingsProvider.select(
        (s) => s.valueOrNull?.simultaneousPlaybackEnabled ?? false,
      ),
      (prev, next) {
        if (prev != next) _onSimultaneousPlaybackChanged(next);
      },
    );
    _ref.listen(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.volumeBalanceEnabled ?? false,
          s.valueOrNull?.volumeBalanceGainOffsetDb ?? 0,
          s.valueOrNull?.volumeBalancePreventClipping ?? true,
        ),
      ),
      (prev, next) {
        if (prev != next) _onVolumeBalanceSettingChanged();
      },
    );
    await _restoreSession();
  }
}
