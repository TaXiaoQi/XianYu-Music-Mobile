import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import '../core/application_logger.dart';
import '../core/ios_audio_session.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../download/download_provider.dart';
import '../effects/sound_effect_provider.dart';
import '../favorites/favorites_provider.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import 'player_provider.dart';
import 'noisy_watcher.dart';

extension PlayerNotifierLifecycle on PlayerNotifier {
  void subscribePlayerStreams() {
    posSub?.cancel();
    durSub?.cancel();
    stateSub?.cancel();
    procSub?.cancel();
    errSub?.cancel();
    posSub = player.positionStream.listen((p) {
      final pos = p.inMilliseconds / 1000.0;
      final anchor = replayAnchorSecs;
      if (anchor != null) {
        if (pos < anchor) return;
        replayAnchorSecs = null;
      }
      state = state.copyWith(position: pos);
      persistPositionDebounced();
      maybePrecacheNextRemote(pos);
    });
    durSub = player.durationStream.listen((d) {
      final dur = (d ?? Duration.zero).inMilliseconds / 1000.0;
      if (dur <= 0 && state.duration > 0) return;
      state = state.copyWith(duration: dur);
      syncToSystemMediaSession();
    });
    stateSub = player.playerStateStream.listen((ps) {
      final playing = ps.playing;
      if (!playing &&
          ps.processingState == ProcessingState.idle &&
          replayAnchorSecs != null) {
        return;
      }
      if (playing != state.isPlaying) {
        if (!playing) {
          AppLog.warn(
            'playgate',
            'player PAUSED proc=${ps.processingState} origin=$pauseOrigin',
          );
        } else {
          AppLog.info('playgate', 'player PLAY proc=${ps.processingState}');
        }
        state = state.copyWith(isPlaying: playing);
        syncToSystemMediaSession();
      }
    });
    procSub = player.processingStateStream.listen((ps) {
      if (ps == ProcessingState.completed) {
        onTrackEnd();
      }
    });
    errSub = player.playbackEventStream.listen(
      (_) {},
      onError: (Object e, StackTrace st) {
        onPlaybackError(e);
      },
    );
  }

  /// 按设置配置音频会话。「同时播放」开启时 iOS 加 mixWithOthers 与其他
  /// 应用混音；Android 的共存由播放器跳过会话激活实现（见 _GatedAudioPlayer），
  /// 配置里无需特殊焦点类型（0.1.25 无 none 可选）。鸿蒙 configure 必抛，
  /// 由 catch 吞掉（系统托管焦点）。
  Future<void> configureAudioSession(bool simultaneous) async {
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

  Future<void> init() async {
    AudioSession.instance.then((session) async {
      if (disposed) return;
      await configureAudioSession(
        stateRef
                .read(settingsProvider)
                .valueOrNull
                ?.simultaneousPlaybackEnabled ??
            false,
      );
      if (disposed) return;
      interruptionSub = session.interruptionEventStream.listen((event) async {
        if (event.type == AudioInterruptionType.duck) {
          if (event.begin) {
            if (!state.isPlaying || duckedByInterruption) return;
            duckedByInterruption = true;
            volumeBeforeDuck = effectiveVolume();
            try {
              await applyInterruptionVolume(0.25);
            } catch (e) {
              AppLog.warn('player', '打断压低音量失败: $e');
            }
          } else if (duckedByInterruption) {
            duckedByInterruption = false;
            volumeBeforeDuck = null;
            try {
              await applyInterruptionVolume(1.0);
            } catch (e) {
              AppLog.warn('player', '打断恢复音量失败: $e');
            }
          }
          return;
        }
        if (!event.begin) {
          if (interruptedByInterruption) {
            interruptedByInterruption = false;
            final auto =
                stateRef
                    .read(settingsProvider)
                    .valueOrNull
                    ?.autoResumeAfterInterruption ??
                true;
            if (auto && !state.isPlaying && state.current != null) {
              // 后台期间已被自动续播，回前台无需再补弹窗
              pendingInterruptionNotice = false;
              await resumeAfterInterruption();
            }
          }
          return;
        }
        // 非 duck 打断开始时清掉残留 duck 态，避免暂停恢复后音量卡在 0.25
        if (duckedByInterruption) {
          duckedByInterruption = false;
          volumeBeforeDuck = null;
          try {
            await applyInterruptionVolume(1.0);
          } catch (e) {
            AppLog.warn('player', '退出压低音量失败: $e');
          }
        }
        if (event.type == AudioInterruptionType.unknown &&
            mvSuppressFocusLoss) {
          AppLog.warn('playgate', 'ignore focus loss (mv active)');
          return;
        }
        if (state.isPlaying) {
          // audio_session 0.1.25：unknown 对应 Android AUDIOFOCUS_LOSS（永久丢失）
          // 及 iOS began；pause 对应 LOSS_TRANSIENT（来电/语音等临时丢失）。
          // 永久丢失只暂停不置自动恢复标记，用户回来手动点播更合理。
          if (event.type == AudioInterruptionType.pause) {
            interruptedByInterruption = true;
          } else {
            interruptedByInterruption = false;
            pendingInterruptionNotice = false;
          }
          await pauseForInterruption(
            allowPendingNotice: event.type == AudioInterruptionType.pause,
          );
        }
      });
      // 拔出耳机/断开蓝牙音箱（ACTION_AUDIO_BECOMING_NOISY）：按惯例立即
      // 暂停，不自动恢复。Android 走原生独立广播通道 xianyu/noisy_events，
      // 「同时播放」未持有焦点时也能收到；其它平台沿用 audio_session 事件。
      noisySub =
          (PlatformCaps.isAndroid
                  ? androidBecomingNoisyStream()
                  : session.becomingNoisyEventStream)
              .listen((_) async {
                if (!state.isPlaying) return;
                AppLog.warn('playgate', 'becomingNoisy pause');
                await pauseForInterruption(
                  toast: false,
                  origin: 'becomingNoisy',
                );
              });
    });
    // iOS DSP 管线（Rust coreaudio 后端）：Swift 侧常驻转发 AVAudioSession
    // 中断/路由事件。audio_session 的 interruption 流在 iOS 同样投递，
    // 这里做幂等去重（双路信号，任一路先到即处理，另一路空跑）。
    iosPipelineSub = subscribeIosPipelineEvents((method, args) async {
      switch (method) {
        case 'onPipelineInterruption':
          if (args['began'] == true) {
            if (state.isPlaying && (state.dspActive || state.usbExclusive)) {
              iosPipelineInterrupted = true;
              await pauseForInterruption();
            }
          } else if (iosPipelineInterrupted) {
            iosPipelineInterrupted = false;
            final auto =
                stateRef
                    .read(settingsProvider)
                    .valueOrNull
                    ?.autoResumeAfterInterruption ??
                true;
            if (auto && !state.isPlaying && state.current != null) {
              pendingInterruptionNotice = false;
              await resumeAfterInterruption();
            }
          }
        case 'onPipelineRouteChanged':
          // oldDeviceUnavailable = 拔耳机/断蓝牙（becomingNoisy 等价）
          if (args['oldDeviceUnavailable'] == true && state.isPlaying) {
            AppLog.warn('playgate', 'ios route oldDeviceUnavailable pause');
            await pauseForInterruption(toast: false, origin: 'becomingNoisy');
          }
      }
    });
    listenTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (state.isPlaying) {
        statsReporter.flush(state);
      }
    });
    stallTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      checkStalledProgress();
    });
    stateRef.listen(soundEffectProvider.select((s) => s.settings), (_, s) {
      applyEffectSpeedPitch(s);
      syncExclusiveEffects(s);
    });
    // 跳过静音：设置一改就下发给正在跑的 Rust 管线；管线没起来时不发，
    // 起播时会随启动请求一起带上（见 _tryStartExclusive/_tryStartDspPipeline）。
    stateRef.listen(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.skipSilenceEnabled ?? false,
          s.valueOrNull?.skipSilenceThresholdDb ?? -45.0,
          s.valueOrNull?.skipSilenceKeepMs ?? 500,
        ),
      ),
      (prev, next) {
        if (prev == next) return;
        pushSkipSilence(next.$1, next.$2, next.$3);
      },
    );
    // 曲间淡入淡出：设置一变就下发给正在跑的管线；管线没起来时不发，
    // 起播后 _startExclusivePolling 会补齐（见 _pushCrossfade）。
    stateRef.listen(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.crossfadeEnabled ?? false,
          s.valueOrNull?.crossfadeSeconds ?? 5,
        ),
      ),
      (prev, next) {
        if (prev == next) return;
        pushCrossfade(next.$1, next.$2);
      },
    );
    // 关掉「无缝播放」时要把已预排的下一首撤掉：否则槽里那一首还会被拼接，
    // 表现为「开关关了但当场不生效」（开关只影响下一次预排）。
    stateRef.listen(
      settingsProvider.select((s) => s.valueOrNull?.gaplessEnabled ?? true),
      (prev, next) {
        if (prev == next || next) return;
        gaplessNextIndex = -1;
        gaplessNextPath = null;
        if (state.usbExclusive || state.dspActive) {
          try {
            cancelUsbExclusiveNext();
          } catch (e) {
            AppLog.warn('player', '取消无缝预排失败: $e');
          }
        }
      },
    );
    stateRef.listen(favoritesProvider, (_, _) {
      syncToSystemMediaSession();
    });
    // 下载完成联运：正在播的在线歌被下载完成 → 无缝换本地源（保进度续播）。
    // 只在 history 新增 songPath 命中当前曲目时触发，重播/删除不触发。
    stateRef.listen(
      downloadProvider.select((s) => s.history.map((h) => h.songPath).toSet()),
      (prev, next) {
        if (prev == null || next.length <= prev.length) return;
        final cur = state.current;
        if (cur == null || !cur.isOnline) return;
        if (!next.contains(cur.path) || prev.contains(cur.path)) return;
        unawaited(
          guardFuture(
            switchCurrentToLocalAfterDownload(),
            tag: 'lib/src/player/player_provider.lifecycle.dart:299',
          ),
        );
      },
    );
    stateRef.listen(volumeProvider, (_, v) {
      final duckFactor = duckedByInterruption ? 0.25 : 1.0;
      try {
        player.setVolume(effectiveVolume() * duckFactor);
      } catch (e) {
        AppLog.warn('player', '音量设置失败: $e');
      }
      if (state.usbExclusive || state.dspActive) {
        try {
          setUsbExclusiveVolume(
            volume: (mvAudioOverride ? 0.0 : v) * duckFactor,
          );
        } catch (e) {
          AppLog.warn('player', '独占音量下发失败: $e');
        }
      }
    });
    stateRef.listen(
      settingsProvider.select(
        (s) => s.valueOrNull?.usbExclusiveOutput ?? false,
      ),
      (prev, next) {
        if (prev != next) onExclusiveSettingChanged(next);
      },
    );
    stateRef.listen(
      settingsProvider.select((s) => s.valueOrNull?.dspEngineEnabled ?? true),
      (prev, next) {
        if (prev != next) onDspEngineSettingChanged(next);
      },
    );
    stateRef.listen(
      settingsProvider.select((s) => s.valueOrNull?.usbExclusiveDeviceId ?? -1),
      (prev, next) {
        if (prev != next) onOutputDeviceChanged();
      },
    );
    stateRef.listen(
      settingsProvider.select(
        (s) => s.valueOrNull?.simultaneousPlaybackEnabled ?? false,
      ),
      (prev, next) {
        if (prev != next) onSimultaneousPlaybackChanged(next);
      },
    );
    stateRef.listen(
      settingsProvider.select(
        (s) => (
          s.valueOrNull?.volumeBalanceEnabled ?? false,
          s.valueOrNull?.volumeBalanceGainOffsetDb ?? 0,
          s.valueOrNull?.volumeBalancePreventClipping ?? true,
        ),
      ),
      (prev, next) {
        if (prev != next) onVolumeBalanceSettingChanged();
      },
    );
    await restoreSession();
  }
}
