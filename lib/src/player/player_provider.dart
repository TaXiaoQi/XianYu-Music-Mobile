import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart' as as_pkg;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:audio_session/audio_session.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../auth/account_api.dart';
import '../cloud/cloud_credentials_store.dart';
import '../cloud/cloud_filename.dart';
import '../cloud/cloud_head_meta.dart';
import '../cloud/cloud_registry.dart';
import '../cloud/cloud_types.dart';
import '../cloud/direct_link_cache.dart';
import '../core/application_logger.dart';
import '../core/app_http.dart';
import '../core/diagnostics.dart';
import '../core/db_path.dart';
import '../core/ios_audio_session.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../library/library_provider.dart';
import '../download/download_provider.dart';
import '../effects/sound_effect_provider.dart';
import '../favorites/favorites_provider.dart';
import '../playlist/playlist_provider.dart';
import '../home/home_providers.dart';
import '../library/saf_channel.dart';
import '../plugin/plugin_search.dart';
import '../online/online_meta_store.dart';
import '../online/online_search_provider.dart';
import '../online/cover_proxy.dart';
import '../plugin/baka_plugin_manager.dart';
import '../plugin/plugin_backup_import.dart';
import '../plugin/plugin_catalog.dart';
import '../plugin/plugin_dispatch.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../recent/recent_provider.dart';
import '../remote/remote_library_service.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import '../widgets/app_toast.dart';
import '../widgets/cover_image.dart';
import '../navigation/routes.dart';
import 'mv_auto_sync.dart';
import 'audio_head_cache.dart';
import 'mv_provider.dart';
import 'sleep_timer.dart';
import 'usb_exclusive_service.dart';
import 'audio_proxy_server.dart';
import 'media_url.dart';
import 'cast_provider.dart';
import 'online_quality_probe.dart';
import 'online_precache.dart';
import '../i18n/i18n.dart';

part 'player_provider.cover_materializer.dart';
part 'player_provider.queue.dart';
part 'player_provider.report.dart';
part 'player_provider.session.dart';
part 'player_provider.audio_chain.dart';
part 'player_provider.quality.dart';
part 'player_provider.online.dart';
part 'player_provider.source.dart';
part 'player_provider.cast.dart';
part 'player_provider.cloud.dart';
part 'player_provider.types.dart';
part 'player_provider.media_handler.dart';

XianYuAudioHandler? audioHandler;

/// 「同时播放」期望状态：true = 不申请音频焦点，与其他应用共存。
/// 播放器实例的会话激活行为在构造期固定（handleAudioSessionActivation），
/// 开关切换后经 [playerBuiltSimultaneous] 比对，在起播/暂停等安全时机重建。
bool simultaneousPlaybackActive = false;

/// 当前播放器实例构建时的「同时播放」状态（_GatedAudioPlayer 构造时记录）
bool playerBuiltSimultaneous = false;

final Map<String, int> _qualitySizeByUrl = {};

final Set<String> _prewarmKeys = {};

PlayerNotifier? activePlayerNotifier;

const Object _noChange = Object();

typedef BeforePlayGate = Future<void> Function();

class _StartOnlineTimeoutException implements Exception {
  _StartOnlineTimeoutException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 起播请求已被更新的请求取代（快速切歌），旧请求的超时按静默放弃处理：
/// 不触发降级重试/换源，异常在上层 _playAt 的 epoch 守卫处被吞掉
class _StartOnlineSupersedException implements Exception {}

BeforePlayGate? beforePlayGate;

class _GatedAudioPlayer extends AudioPlayer {
  _GatedAudioPlayer()
    : super(
        handleInterruptions: false,
        // 「同时播放」开启时不代为激活音频会话：Android 上即不申请音频焦点，
        // 与其他应用共存（audio_session 0.1.25 无 none 焦点类型可配）
        handleAudioSessionActivation: !simultaneousPlaybackActive,
        // 鸿蒙不走 just_audio 内置本地代理：在线流的 headers/Range/206 全由
        // app 侧 AudioProxyServer（AudioHeadCache）自足代理，AVPlayer 直连它
        // 即可；内置代理层在鸿蒙上曾致在线播放静默失败（fatal/404），绕开。
        useProxyForRequestHeaders: !PlatformCaps.isOhos,
      ) {
    playerBuiltSimultaneous = simultaneousPlaybackActive;
  }

  @override
  Future<void> play() async {
    final gate = beforePlayGate;
    if (gate != null) await gate();
    return super.play();
  }

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) {
    LastAudioSource.recordUrl(url, headers);
    return super.setUrl(
      url,
      headers: headers,
      initialPosition: initialPosition,
      preload: preload,
      tag: tag,
    );
  }

  @override
  Future<Duration?> setFilePath(
    String filePath, {
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) {
    LastAudioSource.recordFilePath(filePath);
    return super.setFilePath(
      filePath,
      initialPosition: initialPosition,
      preload: preload,
      tag: tag,
    );
  }
}

class PlayerNotifier extends StateNotifier<PlaybackState>
    with WidgetsBindingObserver {
  PlayerNotifier(this._ref) : super(const PlaybackState()) {
    WidgetsBinding.instance.addObserver(this);
    activePlayerNotifier = this;
    audioHandler?.bindNotifier(this);
    _ref.read(sleepTimerProvider.notifier).onFire = (_) =>
        _sleepFadeOutAndPause();
    _subscribePlayerStreams();
    _init();
  }

  final Ref _ref;
  AudioPlayer _player = _GatedAudioPlayer();

  // ---- 状态出口 ----
  /// StateNotifier.state 带 @protected，extension（part 文件）不是子类，
  /// 直接访问会触发 invalid_use_of_protected_member。与 riverpod
  /// StateController 同款做法：在此把 state 重新公开，part 文件统一
  /// 走此出口读写状态，替代 ignore_for_file 压制。
  @override
  PlaybackState get state => super.state;

  @override
  set state(PlaybackState next) => super.state = next;

  bool _rebuildingPlayer = false;
  bool _disposed = false;
  String? _activeProbeKey;
  final Random _rand = Random();
  StreamSubscription<Duration?>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<dynamic>? _stateSub;
  StreamSubscription<ProcessingState>? _procSub;
  StreamSubscription<dynamic>? _errSub;
  StreamSubscription<dynamic>? _interruptionSub;
  StreamSubscription<void>? _noisySub;
  VoidCallback? _iosPipelineSub;

  /// iOS 管线中断去重标志（Swift 通道与 audio_session 双路信号并存，
  /// 见 _init 里的 subscribeIosPipelineEvents 订阅）
  bool _iosPipelineInterrupted = false;
  bool _interruptedByInterruption = false;
  // 后台/关闭期间被其他应用抢占音频输出：toast 无处可弹，记下标记，
  // 回到前台补弹窗询问是否继续播放或修改自动恢复开关。
  bool _pendingInterruptionNotice = false;
  Timer? _listenTimer;
  bool _playbackErrorHandling = false;
  bool _onTrackEndBusy = false;
  Timer? _exclusiveTimer;
  Timer? _sfxSyncTimer;
  DateTime _dspFailUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool _dspSkipNextStart = false;
  // 管线轮询重入闸：Timer.periodic 不等上一轮回调跑完，低端机 CPU 被
  // 插件错误风暴拖慢时回调耗时超过 250ms，多轮回调并发飞行会各自处理
  // 同一个 active=false 事件，导致 350ms 内连跳多首（实测跳歌根源之一）
  bool _exclusivePollBusy = false;
  // 管线上一次轮询到的播放位置（秒，-1=未知）。曲终判定要参考：250ms
  // 轮询间隔内位置正常最多前进约 1s；若恢复播放瞬间 pos 从几秒跳到整曲
  // 长度（路由重建后剩余解码缓冲被一次性放行，实测 MagicOS 蓝牙耳机
  // 断连/回连触发），是管线异常而非曲终，须走重播回退而非自动切歌。
  double _exclusiveLastPos = -1;

  /// 当前管线所属的播放纪元 = 管线启动成功时的 _playEpoch。
  /// 轮询读到 active=false / 播完时先核对：若已被更新的 _playAt 接管
  /// （自动升档重播、手动切歌），说明这是旧管线的过期退出事件，必须
  /// 忽略——否则「升档换管线」被误判为「管线异常退出」，触发自动重播/
  /// 自动下一曲，与新 _playAt 互相杀管线、同一首歌重复解析音源。
  int _pipelineEpoch = -1;
  DateTime _lastPosPersist = DateTime.fromMillisecondsSinceEpoch(0);
  int _skipDepth = 0;
  Timer? _stallTimer;

  /// 媒体会话签名（见 _syncToSystemMediaSession）：元数据未变化时短路下发
  String _mediaSessionSig = '';
  double _stallLastPos = -1;
  int _stallTicks = 0;

  /// 音源失败标记：键 → 失效时刻。临时性故障（熔断/鉴权/人机验证等，
  /// 插件层熔断秒级自愈）只记短 TTL，避免一次抖动把整源歌曲毒化 10 分钟
  final Map<String, DateTime> _failedOnlineSources = {};
  final Set<String> _failedOnlineSourcesTemporary = {};

  /// 重搜换源学习映射：源键（plugin:xxx / lx:xxx）→ 上次重搜命中的插件 id。
  /// 跨平台兜底成功后，同源后续歌曲直达命中插件，免去逐首全量重搜
  final Map<String, String> _reSearchPluginForSource = {};

  int _playEpoch = 0;
  final Set<String> _failedSources = {};

  /// 起播请求代数：每次 _startOnlineUrl 递增。快速切歌时旧请求的 setUrl
  /// future 被新 load 抢占后可能永不完成，其超时不得作为当前播放器故障
  /// 依据，更不能据此 stop/rebuild 杀掉正在播的新歌
  int _onlineStartSeq = 0;

  /// 近期「URL 播放失败」的插件（id → 失败时间，10 分钟 TTL）。
  /// 兄弟换源候选排除这些插件：解析成功≠可播（如返回已 404 的直链），
  /// 不排除会导致每轮换源都选中同一失效插件形成死循环。
  final Map<String, DateTime> _urlFailedPlugins = {};

  /// 最近一次兄弟换源命中直链的插件 id；播放失败时据此标记
  String _lastSiblingHitPluginId = '';
  String? _switchCtxKey;
  DateTime? _lastAutoSwitchAt;
  String? _lastAutoSwitchPath;
  final Map<String, Map<String, dynamic>> _crossFormatHealCache = {};
  final Set<String> _onlineReSearchDone = {};
  bool _shareLinkPlayback = false;
  String? _sessionQualityOverride;

  /// 已做过自动升档尝试的在线歌曲 path（每首每次会话限一次，防循环）
  final Set<String> _autoUpgradeTried = {};
  double? _replayAnchorSecs;

  double? _restoredOnlinePending;
  double? _restoredLocalPending;

  /// 已预排给 Rust 的「下一首」下标（-1 = 未预排）；无缝拼接发生时按它推进队列。
  int _gaplessNextIndex = -1;

  /// 已预排的路径，避免对同一首重复下发预排。
  String? _gaplessNextPath;

  /// 最近一次看到的无缝拼接次数（来自 device_info 的 transitionSeq）。
  int _lastTransitionSeq = 0;

  // ---- 统计上报服务装配 ----
  late final PlayStatsReporter statsReporter = PlayStatsReporter(_ref);

  final CoverMaterializer coverMaterializer = CoverMaterializer();
  bool _notifPermissionAsked = false;

  final List<String> _shuffleHistory = [];
  final List<String> _shuffleFuture = [];

  // ---- 临时队列（对齐桌面端 tempQueue）----
  // 「下一首播放」先进临时队列，不污染主队列；下一次正常切歌（手动下一首/
  // 播完自动/独占管线曲终）时优先消费：播放瞬间才插入主队列 qi+1（索引制
  // 播放器 current 必须在队列内）。失败跳过/换源不消费，保留用户意图。
  final List<QueueItem> _tempQueue = [];

  // playQueue 防抖：行点击各页均无去重，快速双击同一首歌会并发两条
  // 解析链（日志表现为 150ms 间隔的同参 playQueue + 双 probe/双 DSP
  // 接管）。300ms 内同参调用视为抖动忽略。
  DateTime? _lastPlayQueueAt;
  List<Object>? _lastPlayQueueSig;

  // ---- 随机播放三段式（对齐桌面端 playerQueue.ts）----
  // _shuffleRemaining：本轮洗牌后的待播 path 序列；_shuffleCyclePlayed：
  // 本轮已播集合；一轮播完自动清空重洗，保证随机模式一轮不重播。
  final List<String> _shuffleRemaining = [];
  final Set<String> _shuffleCyclePlayed = {};
  Set<String> _shuffleKnownPaths = {};
  bool _shuffleInitialized = false;
  String? _lastPrecachedRemotePath;

  void _pushBounded(List<String> target, String path) {
    target.add(path);
    if (target.length > 256) {
      target.removeRange(0, target.length - 256);
    }
  }

  void _removeFromShuffleRemaining(String path) {
    final i = _shuffleRemaining.indexOf(path);
    if (i >= 0) _shuffleRemaining.removeAt(i);
  }

  List<String> _shufflePaths(List<String> paths) {
    final shuffled = [...paths];
    for (var i = shuffled.length - 1; i > 0; i -= 1) {
      final j = _rand.nextInt(i + 1);
      final tmp = shuffled[i];
      shuffled[i] = shuffled[j];
      shuffled[j] = tmp;
    }
    return shuffled;
  }

  /// 队列变化后增量同步随机待播序列：删歌剔除、加歌洗入、一轮播完重洗。
  void _syncShuffleRemaining() {
    final paths = state.queue.map((q) => q.path).toSet();
    final currentPath = state.current?.path;

    _shuffleCyclePlayed.removeWhere((p) => !paths.contains(p));

    _shuffleRemaining.removeWhere(
      (p) =>
          !paths.contains(p) ||
          p == currentPath ||
          _shuffleCyclePlayed.contains(p),
    );

    if (!_shuffleInitialized) {
      _shuffleInitialized = true;
      if (currentPath != null && paths.contains(currentPath)) {
        _shuffleCyclePlayed.add(currentPath);
      }
      _shuffleRemaining
        ..clear()
        ..addAll(
          _shufflePaths(
            paths
                .where(
                  (p) => p != currentPath && !_shuffleCyclePlayed.contains(p),
                )
                .toList(),
          ),
        );
    } else {
      final newlyAdded = paths
          .where(
            (p) =>
                !_shuffleKnownPaths.contains(p) &&
                p != currentPath &&
                !_shuffleCyclePlayed.contains(p) &&
                !_shuffleRemaining.contains(p),
          )
          .toList();
      if (newlyAdded.isNotEmpty) {
        _shuffleRemaining
          ..clear()
          ..addAll(_shufflePaths([..._shuffleRemaining, ...newlyAdded]));
      }
    }

    _shuffleKnownPaths = paths;

    // 一轮播完（或全失效）：清已播集合重新洗一轮
    if (_shuffleRemaining.isEmpty && paths.any((p) => p != currentPath)) {
      _shuffleCyclePlayed.clear();
      if (currentPath != null) _shuffleCyclePlayed.add(currentPath);
      _shuffleRemaining
        ..clear()
        ..addAll(_shufflePaths(paths.where((p) => p != currentPath).toList()));
    }
  }

  void _resetShuffleState() {
    _shuffleHistory.clear();
    _shuffleFuture.clear();
    _shuffleRemaining.clear();
    _shuffleCyclePlayed.clear();
    _shuffleKnownPaths = {};
    _shuffleInitialized = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _persistSession();
    } else if (state == AppLifecycleState.resumed) {
      // 回到前台刷新听歌时长：服务端快照可能在后台期间被桌面端上报推进
      _ref.invalidate(listenStatsProvider);
      _showPendingInterruptionDialog();
    }
  }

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
        unawaited(_switchCurrentToLocalAfterDownload());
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

  /// 正在播的在线歌/网盘歌刚下载完成：保进度换本地源。
  /// 走 _playAt 重分派（会命中本地优先总闸）；暂停中切源后维持暂停。
  Future<void> _switchCurrentToLocalAfterDownload() async {
    final cur = state.current;
    if (cur == null) return;
    if (!cur.isOnline && !cur.path.startsWith('cloud://')) return;
    final local = await _ref
        .read(downloadProvider.notifier)
        .localFileFor(cur.path);
    if (local == null) return;
    final pos = state.position;
    final playing = state.isPlaying;
    final idx = state.queueIndex;
    AppLog.info(
      'play',
      '[download-switch] ${cur.title} 下载完成，切本地源 $local @${pos.toStringAsFixed(1)}s',
    );
    if (idx < 0 || idx >= state.queue.length) return;
    await _playAt(idx, startAtSecs: pos, continueStatsSession: true);
    if (!playing && state.isPlaying) {
      try {
        // 这只是「下载完成后保进度切本地源」，不是音频被打断；
        // 走 pauseFromSystem 避免误报“音频输出被其他应用占用”
        await pauseFromSystem(origin: 'downloadSwitch');
      } catch (e) {
        AppLog.warn('player', '切本地源后暂停失败: $e');
      }
    }
  }

  Future<void> _playAt(
    int index, {
    double startAtSecs = 0,
    bool continueStatsSession = false,
    bool skipOnFailure = true,
    bool shuffleAdvance = true,
    // 手动切歌（下一首/上一首按钮与媒体会话）标记：失败时无论
    // onlineFailureBehavior 为何都自动跳下一首——用户明确表达了
    // 「切过去」的意图，失败死在原地（+DNS 故障下分钟级静默解析）
    // 即反馈的「切歌卡住」。
    bool manualNav = false,
    // 用户点播标记（点歌/播放全部/队列点歌）：跳过「已失败音源」快速
    // 拦截，真实尝试播放。失败标记只代表「当时的源」失败过（可能只是
    // 一次秒级熔断），用户明确点了这首歌就不该被静默跳到别的歌
    // ——beta7 反馈的「明明点的是这个歌，却跳到另一首歌」。
    bool userPicked = false,
  }) async {
    if (index < 0 || index >= state.queue.length) return;
    // 「同时播放」切换后的首次起播：播放器的会话激活行为构造期固定，
    // 模式不匹配先重建（源随后全量重载，用户无感）
    if (playerBuiltSimultaneous != simultaneousPlaybackActive) {
      await _rebuildPlayer('simultaneous-playback-apply');
    }
    _playEpoch++;
    final epoch = _playEpoch;
    final wasPlaying = state.isPlaying;
    _replayAnchorSecs = (continueStatsSession && startAtSecs > 0)
        ? startAtSecs
        : null;

    AppLog.info('play', '_playAt index=$index path=${state.queue[index].path}');
    unawaited(_ensureNotificationPermission());
    statsReporter.flush(state);
    if (!continueStatsSession) {
      statsReporter.resetCounters();
    }

    _restoredOnlinePending = null;
    _restoredLocalPending = null;
    var item = state.queue[index];
    // 本地优先总闸（对齐桌面端下载联运）：在线歌/网盘歌已下载且本地文件
    // 仍在 → 直接换本地源，不再走在线/直链解析；未下载的歌零磁盘 IO。
    // 队列里的播链不动，本地文件被清理后自然回退在线。
    // 在线歌精确播链键未命中时再走跨源模糊匹配（同一首歌其他源的本地文件）；
    // 网盘歌无可靠时长只做精确匹配，避免网盘版本被同名在线版本顶替。
    if (item.isOnline || item.path.startsWith('cloud://')) {
      final dl = _ref.read(downloadProvider.notifier);
      var local = await dl.localFileFor(item.path);
      if (item.isOnline) {
        local ??= await dl.localFileFuzzyFor(
          title: item.title,
          artist: item.artist,
          durationMs: item.durationMs,
          excludeSongPath: item.path,
        );
      }
      if (local != null && local != item.path) {
        AppLog.info('play', '[local-first] ${item.title} -> $local');
        item = item.withLocalFile(local);
      }
    }
    if (item.isOnline &&
        !userPicked &&
        _skipDepth < state.queue.length &&
        _isOnlineSourceFailed(item)) {
      // 「自动换源」模式下失败标记不拦截：标记只代表「当时的源」失败过，
      // 插件更新/换装后必须重新尝试解析与换源，否则整源歌曲被盲目跳过，
      // 自动换源永远没有出场机会
      final failBehavior =
          _ref.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
          'stop';
      if (failBehavior != 'autoswitch') {
        AppLog.info('play', '[playAt] 快速跳过已失败音源歌曲 path=${item.path}');
        _skipDepth++;
        final next = _pickNextIndex();
        if (next >= 0 && next != index) {
          await _playAt(next, manualNav: manualNav);
          return;
        }
        _skipDepth = 0;
        state = state.copyWith(
          queueIndex: index,
          current: item,
          isPlaying: false,
          resolving: false,
          error: tr('该音源的歌曲在当前设备上无法播放，请更换音源或重新搜索添加'),
        );
        _syncToSystemMediaSession();
        _showPlaybackToast(tr('该音源的歌曲均无法播放，已停止'));
        _replayAnchorSecs = null;
        return;
      }
      AppLog.info('play', '[playAt] 自动换源模式重试已失败音源歌曲 path=${item.path}');
    }
    final prev = state.current;
    // 随机模式换歌记账（对齐桌面端 handleBeforePlay）：离开的歌入本轮已播
    // 集合与 history，进入的歌记已播并从待播序列剔除。后退（随机上一首）
    // 不压 history 不清 future，前进时才可原路返回。
    if (state.playMode == 2 && prev != null && prev.path != item.path) {
      _shuffleCyclePlayed.add(prev.path);
      _shuffleCyclePlayed.add(item.path);
      _removeFromShuffleRemaining(item.path);
      if (shuffleAdvance) {
        _pushBounded(_shuffleHistory, prev.path);
        _shuffleFuture.clear();
      }
    }
    if (_activeProbeKey != null && (prev == null || prev.path != item.path)) {
      onlineQualityProbeRegistry.invalidate(_activeProbeKey!);
      _activeProbeKey = null;
    }
    if (!item.isOnline && item.coverUrl?.isNotEmpty != true) {
      try {
        await _resolveNotificationCover(item);
      } catch (e) {
        AppLog.debug('player', '通知封面解析失败: $e');
      }
      if (epoch != _playEpoch) return;
    }
    final sameSongReplay = continueStatsSession;
    state = state.copyWith(
      queueIndex: index,
      current: item,
      isPlaying: sameSongReplay ? state.isPlaying : false,
      position: sameSongReplay && startAtSecs > 0 ? startAtSecs : 0,
      duration: item.durationMs > 0
          ? item.durationMs / 1000.0
          : (sameSongReplay ? null : 0),
      resolving: item.isOnline,
      error: null,
    );
    _syncToSystemMediaSession();
    _precacheNextCover();
    try {
      if (_ref.read(dlnaCastProvider).isCasting) {
        await _stopExclusive();
        if (epoch != _playEpoch) return;
        await _castFollowPlay(item, epoch, startAtSecs: startAtSecs);
        if (epoch != _playEpoch) return;
      } else if (item.isOnline) {
        await _stopExclusive();
        if (epoch != _playEpoch) return;
        if (sameSongReplay && startAtSecs > 0) {
          _replayAnchorSecs = startAtSecs;
        }
        try {
          await _player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        if (epoch != _playEpoch) return;
        await _playOnline(
          item,
          startAtSecs: startAtSecs,
          startPlayback: !continueStatsSession || wasPlaying,
        );
        if (epoch != _playEpoch) return;
      } else if (item.path.startsWith('cloud://')) {
        // 网盘曲目：解析直链后复用在线 URL 管线（代理/DSP/ExoPlayer 全复用）
        await _stopExclusive();
        if (epoch != _playEpoch) return;
        try {
          await _player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        if (epoch != _playEpoch) return;
        state = state.copyWith(resolving: true);
        await _playCloud(
          item,
          startAtSecs: startAtSecs,
          startPlayback: !continueStatsSession || wasPlaying,
        );
        if (epoch != _playEpoch) return;
      } else if (_isRemotePath(item.path)) {
        await _stopExclusive();
        if (epoch != _playEpoch) return;
        try {
          await _player.stop();
        } catch (e) {
          AppLog.warn('player', '播放器停止失败: $e');
        }
        if (epoch != _playEpoch) return;
        _rgGain = 1.0;
        await _playRemote(item);
        if (epoch != _playEpoch) return;
      } else {
        var target = item.path;
        if (target.startsWith('http://') || target.startsWith('https://')) {
          await _stopExclusive();
          if (epoch != _playEpoch) return;
          try {
            await _player.stop();
          } catch (e) {
            AppLog.warn('player', '播放器停止失败: $e');
          }
          await _startOnlineUrl(target, item: item, startAtSecs: startAtSecs);
        } else if (SafChannel.isSafPath(target)) {
          final tmp = await getTemporaryDirectory();
          target = await SafChannel.ensureLocalPlaybackCopy(
            target,
            p.join(tmp.path, 'saf_playback'),
          );
        }
        await _updateRgGain(target);
        final s = _ref.read(settingsProvider).valueOrNull;
        final isDsd = _isDsdPath(target);
        final exclusiveCapable =
            !_isTranscodePath(target) || _isNativeExclusiveFormat(target);
        final useExclusive =
            exclusiveCapable &&
            ((s?.usbExclusiveOutput ?? false) ||
                (isDsd && (s?.dsdNativePassthrough ?? false)));
        var started = false;
        if (useExclusive) {
          await _stopExclusive();
          if (epoch != _playEpoch) return;
          started = await _tryStartExclusive(
            target,
            startAtSecs: startAtSecs,
            isPlaying: true,
          );
          if (epoch != _playEpoch) {
            await _stopExclusive();
            return;
          }
        }
        if (!started) {
          await _stopExclusive();
          if (epoch != _playEpoch) return;
          try {
            await _player.stop();
          } catch (e) {
            AppLog.warn('player', '播放器停止失败: $e');
          }
          if (_isTranscodePath(target)) {
            final result = await RemoteLibraryService(
              _ref,
            ).transcodeToWav(target);
            target = result.path;
            await _updateRgGain(target);
          }
          started = await _tryStartDspPipeline(
            target,
            startAtSecs: startAtSecs,
            isPlaying: true,
          );
          if (epoch != _playEpoch) {
            await _stopExclusive();
            return;
          }
        }
        if (!started) {
          await _setLocalSource(target);
          if (startAtSecs > 0) {
            try {
              await seek(startAtSecs);
            } catch (e) {
              AppLog.warn('player', '恢复播放进度失败: $e');
            }
          }
          await _player.setVolume(_effectiveVolume());
          if (epoch != _playEpoch) return;
          await _player.play();
        }
      }
      _skipDepth = 0;
      if (epoch != _playEpoch) return;
      state = state.copyWith(resolving: false, error: null);
      if (!continueStatsSession) {
        statsReporter.reportBehavior(item, 'play', 0);
        statsReporter.recordRecentPlay(item);
        statsReporter.recordHistory(item);
      }
      statsReporter.noteTrackStart();
      _replayAnchorSecs = null;
      _syncToSystemMediaSession();
      unawaited(Future(() => _preloadQueueCovers()));
    } catch (e) {
      if (epoch != _playEpoch) {
        _shareLinkPlayback = false;
        return;
      }
      _replayAnchorSecs = null;
      state = state.copyWith(isPlaying: false, resolving: false);
      try {
        await _stopExclusive();
      } catch (err) {
        AppLog.warn('player', '退出独占输出失败: $err');
      }
      try {
        await _player.stop();
      } catch (err) {
        AppLog.warn('player', '播放器停止失败: $err');
      }
      if (!skipOnFailure) {
        final msg = e is PluginEngineException
            ? e.message
            : tr('播放失败：{e}', {'e': e.toString()});
        state = state.copyWith(error: msg);
        _syncToSystemMediaSession();
        rethrow;
      }
      if (item.isOnline &&
          !_shareLinkPlayback &&
          _skipDepth < state.queue.length) {
        final recovered = await _reSearchOnlineSource(item);
        if (recovered) {
          _shareLinkPlayback = false;
          return;
        }
      }
      if (item.isOnline && _skipDepth < state.queue.length) {
        final allowSwitch = !_shareLinkPlayback
            ? true
            : (_ref
                          .read(settingsProvider)
                          .valueOrNull
                          ?.sharePlaybackFailureBehavior ??
                      'pause') ==
                  'replace';
        if (allowSwitch) {
          final switched = await _autoSwitchSource(
            item,
            force: _shareLinkPlayback,
          );
          if (switched) {
            _shareLinkPlayback = false;
            return;
          }
        }
      }
      if (item.isOnline && _skipDepth < state.queue.length) {
        final behavior =
            _ref.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
            'stop';
        if (behavior == 'skip' || manualNav) {
          _markOnlineSourceFailed(item, error: e);
          _skipDepth++;
          final next = _pickNextIndex();
          if (next >= 0 && next != index) {
            if (manualNav && behavior != 'skip') {
              _showPlaybackToast(tr('已跳过无法播放的歌曲'));
            }
            await _playAt(next, manualNav: manualNav);
            return;
          }
        }
      }
      if (item.isOnline) {
        final msg = e is PluginEngineException
            ? e.message
            : tr('播放失败：{e}', {'e': e.toString()});
        state = state.copyWith(error: msg);
        _showPlaybackToast(tr('在线播放失败：{e}', {'e': e.toString()}));
      } else {
        AppLog.error('play', '本地播放失败 path=${item.path} error=$e');
        state = state.copyWith(
          error: e is PluginEngineException
              ? e.message
              : tr('本地播放失败：{e}', {'e': e.toString()}),
        );
      }
      _syncToSystemMediaSession();
    }
    _shareLinkPlayback = false;
    if (!item.isOnline) _persistSession();
  }

  Future<void> _playOnline(
    QueueItem item, {
    double startAtSecs = 0,
    bool startPlayback = true,
  }) async {
    final json = item.onlineSongJson;
    AppLog.info(
      'play',
      '[playOnline] ${item.title} path=${item.path} '
          'onlineSongJson=${json?.isNotEmpty ?? false}',
    );
    if (json != null && json.isNotEmpty) {
      final songJson = jsonDecode(json) as Map<String, dynamic>;
      // 设置若仍在加载（冷启动首播），valueOrNull 为 null 会静默回退到
      // 快照/320k，导致「默认音质=母带」首播却落在 HQ——先等设置就绪
      AppSettings? s0;
      try {
        s0 = await _ref.read(settingsProvider.future);
      } catch (e) {
        AppLog.warn('play', '设置读取失败，回退缓存值: $e');
        s0 = _ref.read(settingsProvider).valueOrNull;
      }
      final fb0 = s0?.onlineQualityFallbackBehavior ?? 'lower';
      final preferred =
          _sessionQualityOverride ??
          s0?.onlineDefaultQuality ??
          item.onlineQuality ??
          '320k';
      final candidates = _qualityCandidates(preferred, fb0);
      AppLog.info(
        'play',
        '[playOnline] pluginId=${songJson['pluginId']} '
            'source=${songJson['source']} format=${songJson['format']} '
            'preferred=$preferred candidates=$candidates',
      );

      final key = _songProbeKey(songJson, item);
      final probe = onlineQualityProbeRegistry.ensure(
        key,
        _buildResolveCallback(songJson, item),
      );
      _activeProbeKey = key;
      // 切歌中止（桌面端 qualitySharedProbe abort 同款）：废弃其它在途
      // 探针——快速连续切歌时不堆积无用的插件解析请求；当前探针与
      // done 缓存保留，预缓存目标随下次 schedule 重建
      onlineQualityProbeRegistry.abortOthers(key);

      final start = await probe
          .startBest(preferred, candidates)
          .timeout(const Duration(seconds: 45), onTimeout: () => null);
      AppLog.info(
        'play',
        '[playOnline] probe startBest result=${start == null ? 'NULL' : 'url=${start.url} q=${start.quality}'} '
            'available=${probe.availableQualities} probing=${probe.probing}',
      );
      if (start != null) {
        state = state.copyWith(resolving: false);
        try {
          await _startOnlineUrl(
            start.url,
            headers: start.headers,
            item: item,
            ekey: start.ekey,
            cek: start.cek,
            startAtSecs: startAtSecs,
            isPlaying: startPlayback,
          );
          state = state.copyWith(currentQuality: start.quality);
          // 音质落盘：在线曲目无其他全量持久化触发点，不写则重启恢复后
          // 徽标/音质菜单拿不到上次实际音质（session 恢复依赖此字段）。
          unawaited(_persistSession());
        } on _StartOnlineTimeoutException {
          final lowerChain = _lowerQualityChain(start.quality, candidates);
          if (lowerChain.isEmpty) rethrow;
          AppLog.warn(
            'play',
            '[playOnline] 起播超时，降级音质重试 '
                'q=${start.quality} -> $lowerChain',
          );
          final retry = await probe
              .startBest(lowerChain.first, lowerChain)
              .timeout(const Duration(seconds: 45), onTimeout: () => null);
          if (retry == null) rethrow;
          AppLog.info(
            'play',
            '[playOnline] 降级重试 q=${retry.quality} url=${retry.url}',
          );
          await _startOnlineUrl(
            retry.url,
            headers: retry.headers,
            item: item,
            ekey: retry.ekey,
            cek: retry.cek,
            startAtSecs: startAtSecs,
            isPlaying: startPlayback,
          );
          state = state.copyWith(currentQuality: retry.quality);
          unawaited(_persistSession());
        }
        _refreshQualityMenuState(probe);
        unawaited(_prewarmOnlineSizes(item));
        unawaited(_maybeAutoUpgradeQuality(item, preferred, fb0));
        _probeMvsAround(item);
        return;
      }
      final reason = probe.lastFailureReason;
      // PluginEngineException 的 toString 即 message 本体：toast 直接展示
      // 文案，不像 StateError 会带「Bad state: 」内部前缀
      throw PluginEngineException(
        reason == null ? tr('无法获取播放链接') : _shortResolveReason(reason),
      );
    }
    final url = await _resolveOnlineUrl(item);
    if (url == null) throw PluginEngineException(tr('无法获取播放链接'));
    final infoJson = item.onlineInfoJson;
    if (infoJson != null && infoJson.isNotEmpty) {
      try {
        final infoMap = jsonDecode(infoJson) as Map<String, dynamic>;
        final seedKey = _songProbeKey(infoMap, item);
        onlineQualityProbeRegistry.seed(
          seedKey,
          url.quality ?? '320k',
          url.url,
          headers: url.headers,
          ekey: url.ekey,
          cek: url.cek,
        );
      } catch (_) {
        // 解析失败按默认值处理
      }
    }
    state = state.copyWith(resolving: false, currentQuality: url.quality);
    await _startOnlineUrl(
      url.url,
      headers: url.headers,
      item: item,
      ekey: url.ekey,
      cek: url.cek,
      startAtSecs: startAtSecs,
      isPlaying: startPlayback,
    );
    unawaited(_prewarmOnlineSizes(item));
    _probeMvsAround(item);
  }

  void _probeMvsAround(QueueItem item) {
    try {
      final notifier = _ref.read(mvProvider.notifier);
      final idx = state.queueIndex;
      final upcoming = <QueueItem>[item];
      if (idx >= 0 && state.playMode != 1) {
        final n = state.queue.length;
        for (var k = 1; k <= 4 && n > 0; k++) {
          final it = state.queue[(idx + k) % n];
          if (it.isOnline && it.onlineSongJson != null) upcoming.add(it);
        }
      }
      unawaited(notifier.probeQueueMvs(upcoming));
    } catch (e) {
      AppLog.debug('player', 'MV 预探测调度失败: $e');
    }
  }

  static int? _parseQualitySize(dynamic size) {
    if (size is num) return size > 0 ? size.toInt() : null;
    if (size is! String) return null;
    final s = size.trim().toLowerCase();
    if (s.isEmpty ||
        s == '0' ||
        s == '未知' ||
        s == 'unknown' ||
        s == '--' ||
        s == '-') {
      return null;
    }
    final m = RegExp(r'^([\d.]+)\s*([kmgt]?b?)$').firstMatch(s);
    if (m == null) return null;
    final v = double.tryParse(m.group(1)!);
    if (v == null || v <= 0) return null;
    final unit = m.group(2)!;
    final mult = switch (unit) {
      'k' || 'kb' => 1024.0,
      'm' || 'mb' => 1024.0 * 1024,
      'g' || 'gb' => 1024.0 * 1024 * 1024,
      't' || 'tb' => 1024.0 * 1024 * 1024 * 1024,
      _ => 1.0,
    };
    return (v * mult).round();
  }

  static const List<String> _qualityLadder = [
    'mgg',
    '128k',
    '192k',
    '320k',
    'flac',
    'flac24bit',
    'hires',
    'vinyl',
    'dolby',
    'dts',
    'atmos',
    'atmos_plus',
    'atmos_pro',
    'master',
  ];

  static List<String> _qualityCandidates(
    String preferred, [
    String fallback = 'lower',
  ]) {
    final avail = _qualityLadder;
    final result = <String>[];
    if (avail.contains(preferred)) result.add(preferred);
    final idx = avail.indexOf(preferred);
    if (idx != -1) {
      if (fallback == 'higher') {
        for (var i = idx + 1; i < avail.length; i++) {
          result.add(avail[i]);
        }
      } else if (fallback == 'lower') {
        for (var i = idx - 1; i >= 0; i--) {
          result.add(avail[i]);
        }
      }
    }
    if (fallback == 'pause') return result.isNotEmpty ? result : [preferred];
    if (result.isEmpty && avail.isNotEmpty) result.add(avail.first);
    return result;
  }

  static String _normSongText(String input) {
    // Core 优先（music/match_norm::strong_norm，7202283）；桥异常回退 Dart 原实现
    try {
      return strongNorm(text: input);
    } catch (e) {
      AppLog.debug('app', 'player_provider 忽略异常: $e');
    }
    var s = input.toLowerCase();
    s = s.replaceAll(RegExp(r'[（(【\[][^）)】\]]*[）)】\]]'), '');
    s = s.replaceAll(RegExp(r"[\s'’`·・~～!！?？.。,，、]"), '');
    return s.trim();
  }

  static String _firstArtistOf(String artist) {
    // Core 优先（music/match_norm::first_artist）
    try {
      return firstArtist(artist: artist);
    } catch (e) {
      AppLog.debug('app', 'player_provider 忽略异常: $e');
    }
    final parts = artist.split(RegExp(r'[/、,&]'));
    return parts.isEmpty ? '' : parts.first.trim();
  }

  static int _intervalStrToMs(String interval) {
    final m = RegExp(r'^(\d+):(\d+)$').firstMatch(interval.trim());
    if (m == null) return 0;
    return (int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 1000;
  }

  static List<String> _lowerQualityChain(
    String current,
    List<String> candidates,
  ) {
    final curRank = _qualityLadder.indexOf(current);
    if (curRank < 0) return const [];
    return candidates
        .where((q) => _qualityLadder.indexOf(q) < curRank)
        .toList(growable: false);
  }

  static bool _isPlayableUrl(String? url) =>
      url != null && RegExp(r'^https?://').hasMatch(url);

  static bool _isRemotePath(String path) => path.startsWith('remote://');

  static bool _isTranscodePath(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.ape') ||
        lower.endsWith('.wv') ||
        lower.endsWith('.aif') ||
        lower.endsWith('.aiff')) {
      return true;
    }
    return const [
      '.mgg',
      '.mgg0',
      '.mggl',
      '.mflac',
      '.mflac0',
      '.qmc0',
      '.qmc2',
      '.qmc3',
      '.qmcflac',
      '.qmcogg',
    ].any(lower.endsWith);
  }

  static bool _isNativeExclusiveFormat(String path) {
    final lower = path.toLowerCase();
    if (_isDsdPath(lower)) return true;
    if (lower.endsWith('.aif') || lower.endsWith('.aiff')) return true;
    return const [
      '.mgg',
      '.mgg0',
      '.mggl',
      '.mflac',
      '.mflac0',
      '.qmc0',
      '.qmc2',
      '.qmc3',
      '.qmcflac',
      '.qmcogg',
    ].any(lower.endsWith);
  }

  static bool _isDsdPath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.dsf') ||
        lower.endsWith('.dff') ||
        lower.endsWith('.dsd');
  }

  // ==================== 音量平衡 ====================

  double _rgGain = 1.0;

  bool _mvAudioOverride = false;

  double _mvSongGain = 1.0;

  static const int _decryptCacheMax = 48;
  final Map<String, String> _decryptPathCache = {};

  static bool _matchOnlineTitle(String a, String b) {
    // Core 优先（music/match_norm::loose_contains；空串语义更严：归一后为空 → false）
    try {
      return looseContains(a: a, b: b);
    } catch (e) {
      AppLog.debug('app', 'player_provider 忽略异常: $e');
    }
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[\s\-_（）()【】\[\].、，,·/\\+&]'), '');
    final na = norm(a);
    final nb = norm(b);
    if (na == nb) return true;
    if (na.length >= 3 && nb.length >= 3) {
      return na.contains(nb) || nb.contains(na);
    }
    return false;
  }

  Future<void> toggleFavoriteFromSystem() async {
    final item = state.current;
    if (item == null) return;
    await _ref.read(favoritesProvider.notifier).toggle(item);
    _syncToSystemMediaSession();
  }

  Future<void> resumeFromSystem() async {
    if (state.isPlaying) return;
    await toggle();
  }

  /// 睡眠定时淡出因子（1.0 = 不淡出），睡眠定时到点时在约 1.2s 内降到 0。
  ///
  /// 乘进 [_effectiveVolume] 而不去写裸音量：这套栈里音量是**算出来的**
  /// （用户音量 × 均衡/RG 增益），裸写会被别处多次 `setVolume(_effectiveVolume())`
  /// 重算覆盖、也会冲掉均衡增益；作为因子进入计算则处处自动生效。
  double _sleepFade = 1.0;
  bool _sleepFadeBusy = false;

  Future<void> _sleepFadeOutAndPause() async {
    if (_sleepFadeBusy) return;
    _sleepFadeBusy = true;
    try {
      // Keep the user's effective volume and all DSP/RG gains intact; only
      // multiply a temporary fade factor into _effectiveVolume().
      for (var step = 20; step >= 0; step--) {
        _sleepFade = step / 20;
        await _applySleepFadeVolume();
        if (step != 0) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        }
      }
      await pauseFromSystem(origin: 'sleepTimer');
    } finally {
      _sleepFade = 1.0;
      try {
        await _applySleepFadeVolume();
      } catch (e) {
        AppLog.warn('player', '音量恢复失败: $e');
      }
      _sleepFadeBusy = false;
    }
  }

  /// 睡眠定时渐弱要作用到「当前真正在出声」的输出上：
  /// 管线/独占在播时 `_player.setVolume` 不会生效，需要显式下发到管线
  Future<void> _applySleepFadeVolume() async {
    final vol = _effectiveVolume();
    if (state.usbExclusive || state.dspActive) {
      try {
        await setUsbExclusiveVolume(
          volume: _ref.read(volumeProvider) * _mvSongGain * _sleepFade,
        );
        return;
      } catch (e) {
        AppLog.warn('player', '睡眠定时音量下发失败: $e');
      }
    }
    await _player.setVolume(vol);
  }

  /// 暂停来源标签：release（AOT）下 StackTrace.current 的前几行是崩溃横幅
  /// （`*** ***` / pid-tid / os 行），取前 3~4 行拿不到任何真实调用帧，
  /// 诊断形同虚设。改为显式传递来源，日志里直接可读。
  String _pauseOrigin = 'unknown';

  /// 最近一次暂停的来源标签，供 MV 等外部逻辑判断是否为系统打断
  String get lastPauseOrigin => _pauseOrigin;

  Future<void> pauseFromSystem({String origin = 'unknown'}) async {
    if (!state.isPlaying) return;
    _pauseOrigin = origin;
    final st = StackTrace.current.toString().split('\n').take(3).join(' <- ');
    AppLog.warn('playgate', 'pauseFromSystem[$origin] $st');
    await toggle();
  }

  DateTime _lastUserPauseAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime get lastUserPauseAt => _lastUserPauseAt;

  Future<void> resumeAfterMvPause() async {
    AppLog.warn('playgate', 'resume after mv focus-fight pause');
    await _player.play();
  }

  bool mvSuppressFocusLoss = false;

  Future<void> _pauseForInterruption({bool toast = true}) async {
    if (_ref.read(dlnaCastProvider).isCasting) return;
    // 走 _player.pause() 不经 toggle，必须在这里自己标注来源：日志里
    // 「player PAUSED origin=interruption」即可与其它暂停路径区分
    _pauseOrigin = 'audioInterruption';
    AppLog.warn('playgate', 'interruption pause origin=$_pauseOrigin');
    try {
      if (state.usbExclusive || state.dspActive) {
        await pauseUsbExclusive();
      } else {
        await _player.pause();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption pause failed: $e');
    }
    state = state.copyWith(isPlaying: false);
    _syncToSystemMediaSession();
    _persistSession();
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      if (toast) _showPlaybackToast(tr('音频输出被其他应用占用，已暂停'));
    } else if (toast) {
      // 关闭/后台期间被抢占输出：toast 无处展示，记标记回前台补弹窗
      _pendingInterruptionNotice = true;
    }
  }

  Future<void> _resumeAfterInterruption() async {
    if (_ref.read(dlnaCastProvider).isCasting) return;
    try {
      statsReporter.noteTrackStart();
      if (state.usbExclusive || state.dspActive) {
        // 永久性焦点丢失后原生侧已自动 abandon，恢复前必须重新申请
        if (!await _ensurePipelineAudioFocus()) return;
        await resumeUsbExclusive();
      } else {
        await _player.play();
      }
    } catch (e) {
      AppLog.warn('playgate', 'interruption resume failed: $e');
      return;
    }
    state = state.copyWith(isPlaying: true);
    _syncToSystemMediaSession();
    _persistSession();
  }

  /// 自动续播类来源（启动自动播放/蓝牙自动续播）：出声中或已有自动续播在
  /// 途中时直接忽略——冷启动时蓝牙事件与自动播放可能几乎同时到达，
  /// 无守卫会让后到者把刚续上的播放又暂停掉。
  static const _autoResumeOrigins = {'autoPlayOnLaunch', 'btAutoResume'};
  bool _autoResuming = false;

  Future<void> toggle({String origin = 'unknown'}) async {
    if (_autoResumeOrigins.contains(origin)) {
      if (state.isPlaying || _autoResuming) return;
      _autoResuming = true;
      try {
        await _toggle(origin: origin);
      } finally {
        _autoResuming = false;
      }
      return;
    }
    await _toggle(origin: origin);
  }

  Future<void> _toggle({String origin = 'unknown'}) async {
    if (state.current == null) return;
    if (origin != 'unknown') _pauseOrigin = origin;
    AppLog.info(
      'playgate',
      'toggle cur=${state.isPlaying ? "play->pause" : "pause->play"} '
          'origin=$_pauseOrigin',
    );
    _pauseOrigin = 'unknown';
    if (_ref.read(dlnaCastProvider).isCasting) {
      final cast = _ref.read(dlnaCastProvider.notifier);
      if (state.isPlaying) {
        statsReporter.flush(state);
        await cast.castPause();
        state = state.copyWith(isPlaying: false);
      } else {
        statsReporter.noteTrackStart();
        await cast.castResume();
        state = state.copyWith(isPlaying: true);
      }
      _syncToSystemMediaSession();
      return;
    }
    if (state.usbExclusive || state.dspActive) {
      if (state.isPlaying) {
        statsReporter.flush(state);
        _lastUserPauseAt = DateTime.now();
        await pauseUsbExclusive();
        state = state.copyWith(isPlaying: false);
      } else {
        if (!await _ensurePipelineAudioFocus()) return;
        statsReporter.noteTrackStart();
        await resumeUsbExclusive();
        state = state.copyWith(isPlaying: true);
      }
      _syncToSystemMediaSession();
      _persistSession();
      return;
    }
    if (state.isPlaying) {
      statsReporter.flush(state);
      _lastUserPauseAt = DateTime.now();
      await _player.pause();
    } else {
      statsReporter.noteTrackStart();
      final pendingPos = _restoredOnlinePending;
      if (pendingPos != null) {
        _restoredOnlinePending = null;
        final idx = state.queueIndex;
        if (idx >= 0 && idx < state.queue.length) {
          try {
            await _playAt(idx, startAtSecs: pendingPos, skipOnFailure: false);
          } catch (e) {
            AppLog.warn('player', '恢复上次播放失败: $e');
          }
          _persistSession();
          return;
        }
      }
      final pendingLocalPos = _restoredLocalPending;
      if (pendingLocalPos != null) {
        _restoredLocalPending = null;
        final idx = state.queueIndex;
        if (idx >= 0 && idx < state.queue.length) {
          await _playAt(idx, startAtSecs: pendingLocalPos);
          _persistSession();
          return;
        }
      }
      await _player.play();
    }
    _syncToSystemMediaSession();
    _persistSession();
  }

  Future<void> seek(double secs) async {
    final st = StackTrace.current.toString().split('\n').take(4).join(' <- ');
    AppLog.info('play', '[seek] t=$secs $st');
    if (_ref.read(dlnaCastProvider).isCasting) {
      await _ref.read(dlnaCastProvider.notifier).castSeek(secs);
      state = state.copyWith(position: secs);
      _syncToSystemMediaSession(force: true);
      return;
    }
    if (_restoredOnlinePending != null) {
      _restoredOnlinePending = secs;
      state = state.copyWith(position: secs);
      _syncToSystemMediaSession(force: true);
      return;
    }
    if (state.usbExclusive || state.dspActive) {
      await seekUsbExclusive(timeSecs: secs, isPlaying: state.isPlaying);
      _exclusiveLastPos = secs;
      state = state.copyWith(position: secs);
      _syncToSystemMediaSession(force: true);
      return;
    }
    await _player.seek(Duration(milliseconds: (secs * 1000).round()));
    _syncToSystemMediaSession(force: true);
  }

  Future<void> next() async {
    if (await _playFromTempQueue()) return;
    final i = _pickNextIndex();
    if (i >= 0) await _playAt(i, manualNav: true);
  }

  Future<void> previous() async {
    if (state.position > 3) {
      await seek(0);
      return;
    }
    final n = state.queue.length;
    if (n == 0) return;
    if (state.playMode == 2) {
      final i = _randomPrevIndex();
      // 后退不压 history 不清 future（future 已在 _randomPrevIndex 中记下
      // 返程），否则前进时无法原路返回
      if (i >= 0) await _playAt(i, shuffleAdvance: false, manualNav: true);
      return;
    }
    final i = state.queueIndex <= 0 ? n - 1 : state.queueIndex - 1;
    await _playAt(i, manualNav: true);
  }

  void _showPlaybackToast(String message) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    showXianYuToastByOverlay(overlay, message);
  }

  /// 后台/关闭期间被其他应用占用输出的补弹窗：当时 toast 无处展示，回到
  /// 前台后询问是否继续播放，或跳转修改「被打断后自动恢复播放」开关。
  Future<void> _showPendingInterruptionDialog() async {
    if (!_pendingInterruptionNotice) return;
    _pendingInterruptionNotice = false;
    if (state.current == null || state.isPlaying) return;
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await showDialog<void>(
      context: ctx,
      builder: (dctx) => AlertDialog(
        title: Text(tr('播放被打断')),
        content: Text(
          tr('上次播放被其他应用占用音频输出，已暂停。是否继续播放？'),
          style: const TextStyle(fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dctx);
              GoRouter.of(ctx).push('/settings/playback');
            },
            child: Text(tr('修改开关')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dctx);
              unawaited(_resumeAfterInterruption());
            },
            child: Text(tr('继续播放')),
          ),
        ],
      ),
    );
  }

  Future<void> _onPlaybackError(Object e) async {
    if (_playbackErrorHandling) return;
    final item = state.current;
    if (item == null) return;
    AppLog.error('play', '播放器错误 path=${item.path} error=$e');
    _playbackErrorHandling = true;
    try {
      state = state.copyWith(isPlaying: false);
      _syncToSystemMediaSession();
      if (item.isOnline) {
        final behavior =
            _ref.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
            'stop';
        final switched = await _autoSwitchSource(item);
        if (switched) return;
        if (state.current?.path != item.path) return;
        if (behavior == 'skip') {
          _markOnlineSourceFailed(item, error: e);
          _skipDepth++;
          final next = _pickNextIndex();
          if (next >= 0 && next != state.queueIndex) {
            await _playAt(next);
            return;
          }
        }
        state = state.copyWith(
          error: tr('播放失败：{e}', {'e': e.toString()}),
          isPlaying: false,
        );
        _showPlaybackToast(
          behavior == 'autoswitch'
              ? tr('在线播放失败，已自动换源无果，请重试或更换音源')
              : tr('在线播放失败：{e}', {'e': e.toString()}),
        );
        _syncToSystemMediaSession();
      } else {
        if (state.current?.path != item.path) return;
        state = state.copyWith(
          error: tr('本地播放失败：{e}', {'e': e.toString()}),
          isPlaying: false,
        );
        _syncToSystemMediaSession();
      }
    } finally {
      _playbackErrorHandling = false;
    }
  }

  Future<void> _handleBrokenOnlineStream(QueueItem item) async {
    if (_playbackErrorHandling) return;
    _playbackErrorHandling = true;
    try {
      state = state.copyWith(isPlaying: false, resolving: true);
      final behavior =
          _ref.read(settingsProvider).valueOrNull?.onlineFailureBehavior ??
          'skip';
      final switched = await _autoSwitchSource(item);
      if (switched) return;
      if (state.current?.path != item.path) return;
      if (behavior == 'skip') {
        _markOnlineSourceFailed(item);
        _skipDepth++;
        final next = _pickNextIndex();
        if (next >= 0 && next != state.queueIndex) {
          await _playAt(next);
          return;
        }
      }
      final msg = behavior == 'autoswitch'
          ? tr('在线音源已失效，未能自动换源')
          : tr('在线音源已失效');
      state = state.copyWith(error: msg, isPlaying: false, resolving: false);
      _showPlaybackToast(msg);
      _syncToSystemMediaSession();
    } finally {
      _playbackErrorHandling = false;
    }
  }

  void _checkStalledProgress() {
    if (state.usbExclusive || state.dspActive) return;
    if (!state.isPlaying ||
        _playbackErrorHandling ||
        _onTrackEndBusy ||
        state.resolving ||
        _ref.read(dlnaCastProvider).isCasting) {
      _resetStallTracking();
      return;
    }
    final item = state.current;
    if (item == null) return;
    final pos = state.position;
    if (pos <= 0 || _stallLastPos < 0 || (pos - _stallLastPos).abs() >= 0.05) {
      _stallLastPos = pos;
      _stallTicks = 0;
    } else {
      _stallTicks++;
    }
    final dur = state.duration;
    if (dur > 0 && pos >= dur - 0.3) {
      _resetStallTracking();
      AppLog.warn('play', '[stall] 进度到达末尾未收到 completed，兜底切歌 pos=$pos dur=$dur');
      unawaited(_onTrackEnd());
      return;
    }
    final unknownDur = dur <= 0;
    final nearEnd = dur > 0 && pos >= dur - 3;
    final required = item.isOnline ? 12 : 4;
    if (_stallTicks >= required && (unknownDur || nearEnd)) {
      _resetStallTracking();
      AppLog.warn(
        'play',
        '[stall] 进度停滞判定为播放结束 pos=$pos dur=$dur '
            'online=${item.isOnline} ticks=$required',
      );
      unawaited(_onTrackEnd());
    }
  }

  void _resetStallTracking() {
    _stallLastPos = -1;
    _stallTicks = 0;
  }

  String? _onlineSourceKey(QueueItem item) {
    final json = item.onlineSongJson ?? item.onlineInfoJson;
    if (json != null && json.isNotEmpty) {
      try {
        final m = jsonDecode(json) as Map<String, dynamic>;
        final pid = m['pluginId'];
        if (pid is String && pid.isNotEmpty) return 'plugin:$pid';
        final src = m['source'];
        if (src is String && src.isNotEmpty) return 'lx:$src';
      } catch (_) {
        // 解析失败按默认值处理
      }
    }
    final src = item.source;
    if (src != null && src.isNotEmpty) return 'lx:$src';
    return null;
  }

  /// 临时性故障特征：插件层熔断（鉴权失效临时熔断）、人机验证、限流、
  /// 超时等会自愈的错误。这些不该按「源已废」处理——熔断通常十几秒即恢复，
  /// 而 _isOnlineSourceFailed 的标记会长达 10 分钟，导致用户点该源的任何歌
  /// 都被「快速跳过」到别的歌（beta7 用户反馈的主因）。
  static final RegExp _temporarySourceFailurePattern = RegExp(
    r'熔断|鉴权失效|人机验证|请求过于频繁|访问过于频繁|频率限制|rate.?limit|'
    r'too many requests|频繁|超时|timeout|timed out',
    caseSensitive: false,
  );

  // ==================== 源级失败负缓存（口径单点：Core failure_ledger） ====================
  // 临时档 30s 对齐 Core Transient 类；持久档 600s 对齐 Core Auth 递增上限
  // （fixture: failure_ledger_policy.json，test/core_fixture_sync_test.dart
  // 防漂移锁定）。
  static const Duration onlineSourceTemporaryFailureTtl = Duration(seconds: 30);
  static const Duration onlineSourcePersistentFailureTtl = Duration(
    seconds: 600,
  );

  void _markOnlineSourceFailed(QueueItem item, {Object? error}) {
    final key = _onlineSourceKey(item);
    if (key == null) return;
    final temporary =
        error != null &&
        _temporarySourceFailurePattern.hasMatch(error.toString());
    _failedOnlineSources[key] = DateTime.now();
    if (temporary) {
      _failedOnlineSourcesTemporary.add(key);
    } else {
      _failedOnlineSourcesTemporary.remove(key);
    }
    if (_failedOnlineSources.length > 32) {
      final evict = _failedOnlineSources.keys.first;
      _failedOnlineSources.remove(evict);
      _failedOnlineSourcesTemporary.remove(evict);
    }
  }

  bool _isOnlineSourceFailed(QueueItem item) {
    final key = _onlineSourceKey(item);
    if (key == null) return false;
    final t = _failedOnlineSources[key];
    if (t == null) return false;
    // 临时性故障 30 秒即过期（对齐插件熔断量级），持久性故障 600 秒
    final ttl = _failedOnlineSourcesTemporary.contains(key)
        ? onlineSourceTemporaryFailureTtl
        : onlineSourcePersistentFailureTtl;
    if (DateTime.now().difference(t) > ttl) {
      _failedOnlineSources.remove(key);
      _failedOnlineSourcesTemporary.remove(key);
      return false;
    }
    return true;
  }

  Future<void> _onTrackEnd() async {
    if (_onTrackEndBusy) return;
    _onTrackEndBusy = true;
    try {
      await _onTrackEndInner();
    } finally {
      _onTrackEndBusy = false;
    }
  }

  Future<void> _onTrackEndInner() async {
    final ended = state.current;
    if (ended != null &&
        ended.isOnline &&
        !_playbackErrorHandling &&
        _skipDepth < state.queue.length) {
      final declaredMs = ended.durationMs;
      final actualMs = state.duration * 1000.0;
      if (declaredMs >= 30000 &&
          actualMs > 0 &&
          actualMs < declaredMs * 0.5 &&
          actualMs < 15000) {
        AppLog.warn(
          'play',
          '[onTrackEnd] 在线流异常完成 '
              'declared=${declaredMs}ms actual=${actualMs}ms path=${ended.path}',
        );
        await _handleBrokenOnlineStream(ended);
        return;
      }
    }
    if (ended != null) statsReporter.reportBehavior(ended, 'complete', 0);
    statsReporter.flush(state);
    if (state.playMode == 1) {
      await seek(0);
      await _player.play();
      statsReporter.noteTrackStart();
      return;
    }
    if (await _playFromTempQueue()) return;
    final next = _pickNextIndex();
    if (next < 0) {
      // 队列播完自动停：不经 toggle，自行标注来源
      _pauseOrigin = 'queueEnded';
      await _player.pause();
      if (state.current != null) await seek(0);
      return;
    }
    await _playAt(next);
  }

  @override
  void dispose() {
    _disposed = true;
    _ref.read(sleepTimerProvider.notifier).onFire = null;
    _listenTimer?.cancel();
    _stallTimer?.cancel();
    _exclusiveTimer?.cancel();
    _sfxSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _procSub?.cancel();
    _errSub?.cancel();
    _interruptionSub?.cancel();
    _noisySub?.cancel();
    _iosPipelineSub?.call();
    try {
      stopUsbExclusivePlayback();
    } catch (e) {
      AppLog.warn('player', '独占播放停止失败: $e');
    }
    if (identical(activePlayerNotifier, this)) activePlayerNotifier = null;
    audioHandler?.bindNotifier(null);
    _player.dispose();
    super.dispose();
  }
}

final volumeProvider = Provider<double>((ref) {
  return ref.watch(settingsProvider.select((s) => s.valueOrNull?.volume)) ??
      1.0;
});

final playerProvider = StateNotifierProvider<PlayerNotifier, PlaybackState>(
  (ref) => PlayerNotifier(ref),
);
