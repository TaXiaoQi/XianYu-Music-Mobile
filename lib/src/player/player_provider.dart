import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../core/application_logger.dart';
import '../core/bounded_cache.dart';
import '../core/platform_caps.dart';
import '../core/settings.dart';
import '../home/home_providers.dart';
import '../online/cover_proxy.dart';
import '../rust/api.dart' hide normalizeMediaRequestHeaders, sanitizeMediaUrl;
import 'mv_auto_sync.dart';
import 'mv_provider.dart';
import 'sleep_timer.dart';
import 'player_provider.cover_materializer.dart';
import 'player_provider.media_handler.dart';
import 'player_provider.report.dart';
import 'player_provider.session.dart';
import 'player_provider.system.dart';
import 'player_provider.types.dart';
import 'player_provider.lifecycle.dart';
export 'player_provider.audio_chain.dart';
export 'player_provider.audio_chain.part2.dart';
export 'player_provider.cast.dart';
export 'player_provider.cloud.dart';
export 'player_provider.cover_materializer.dart';
export 'player_provider.lifecycle.dart';
export 'player_provider.media_handler.dart';
export 'player_provider.online.dart';
export 'player_provider.playback.dart';
export 'player_provider.quality.dart';
export 'player_provider.queue.dart';
export 'player_provider.report.dart';
export 'player_provider.session.dart';
export 'player_provider.source.dart';
export 'player_provider.source.part2.dart';
export 'player_provider.system.dart';
export 'player_provider.types.dart';

/// 「同时播放」期望状态：true = 不申请音频焦点，与其他应用共存。
/// 播放器实例的会话激活行为在构造期固定（handleAudioSessionActivation），
/// 开关切换后经 [playerBuiltSimultaneous] 比对，在起播/暂停等安全时机重建。
bool simultaneousPlaybackActive = false;

/// 当前播放器实例构建时的「同时播放」状态（_GatedAudioPlayer 构造时记录）
bool playerBuiltSimultaneous = false;

final BoundedCache<String, int> qualitySizeByUrl = BoundedCache(200);

final BoundedSet<String> prewarmKeys = BoundedSet(16);

const Object noChange = Object();

typedef BeforePlayGate = Future<void> Function();

class StartOnlineTimeoutException implements Exception {
  StartOnlineTimeoutException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 起播请求已被更新的请求取代（快速切歌），旧请求的超时按静默放弃处理：
/// 不触发降级重试/换源，异常在上层 _playAt 的 epoch 守卫处被吞掉
class StartOnlineSupersedException implements Exception {}

class PlayerRuntime {
  XianYuAudioHandler? audioHandler;
  PlayerNotifier? activeNotifier;
  BeforePlayGate? beforePlayGate;

  void setAudioHandler(XianYuAudioHandler? handler) {
    audioHandler = handler;
    handler?.bindNotifier(activeNotifier);
  }

  void attachNotifier(PlayerNotifier notifier) {
    activeNotifier = notifier;
    audioHandler?.bindNotifier(notifier);
  }

  void detachNotifier(PlayerNotifier notifier) {
    if (identical(activeNotifier, notifier)) activeNotifier = null;
    audioHandler?.bindNotifier(null);
  }
}

final playerRuntimeProvider = Provider<PlayerRuntime>((ref) => PlayerRuntime());

class GatedAudioPlayer extends AudioPlayer {
  GatedAudioPlayer(this._gateProvider)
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

  final BeforePlayGate? Function() _gateProvider;

  @override
  Future<void> play() async {
    final gate = _gateProvider();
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
  PlayerNotifier(Ref ref)
    : stateRef = ref,
      coverMaterializer = CoverMaterializer(ref.read(coverProxyProvider)),
      super(const PlaybackState()) {
    WidgetsBinding.instance.addObserver(this);
    player = GatedAudioPlayer(
      () => stateRef.read(playerRuntimeProvider).beforePlayGate,
    );
    stateRef.read(playerRuntimeProvider).attachNotifier(this);
    stateRef.read(sleepTimerProvider.notifier).onFire = (_) =>
        sleepFadeOutAndPause();
    subscribePlayerStreams();
    init();
  }

  final Ref stateRef;
  late AudioPlayer player;

  // ---- 状态出口 ----
  /// StateNotifier.state 带 @protected，extension（part 文件）不是子类，
  /// 直接访问会触发 invalid_use_of_protected_member。与 riverpod
  /// StateController 同款做法：在此把 state 重新公开，part 文件统一
  /// 走此出口读写状态，替代 ignore_for_file 压制。
  @override
  PlaybackState get state => super.state;

  @override
  set state(PlaybackState next) => super.state = next;

  bool rebuildingPlayer = false;
  bool disposed = false;
  String? activeProbeKey;
  final Random rand = Random();
  StreamSubscription<Duration?>? posSub;
  StreamSubscription<Duration?>? durSub;
  StreamSubscription<dynamic>? stateSub;
  StreamSubscription<ProcessingState>? procSub;
  StreamSubscription<dynamic>? errSub;
  StreamSubscription<dynamic>? interruptionSub;
  StreamSubscription<void>? noisySub;
  VoidCallback? iosPipelineSub;

  /// iOS 管线中断去重标志（Swift 通道与 audio_session 双路信号并存，
  /// 见 _init 里的 subscribeIosPipelineEvents 订阅）
  bool iosPipelineInterrupted = false;
  bool interruptedByInterruption = false;
  // 后台/关闭期间被其他应用抢占音频输出：toast 无处可弹，记下标记，
  // 回到前台补弹窗询问是否继续播放或修改自动恢复开关。
  bool pendingInterruptionNotice = false;
  Timer? listenTimer;
  bool playbackErrorHandling = false;
  bool onTrackEndBusy = false;
  Timer? exclusiveTimer;
  Timer? sfxSyncTimer;
  DateTime dspFailUntil = DateTime.fromMillisecondsSinceEpoch(0);
  bool dspSkipNextStart = false;
  // 管线轮询重入闸：Timer.periodic 不等上一轮回调跑完，低端机 CPU 被
  // 插件错误风暴拖慢时回调耗时超过 250ms，多轮回调并发飞行会各自处理
  // 同一个 active=false 事件，导致 350ms 内连跳多首（实测跳歌根源之一）
  bool exclusivePollBusy = false;
  // 管线上一次轮询到的播放位置（秒，-1=未知）。曲终判定要参考：250ms
  // 轮询间隔内位置正常最多前进约 1s；若恢复播放瞬间 pos 从几秒跳到整曲
  // 长度（路由重建后剩余解码缓冲被一次性放行，实测 MagicOS 蓝牙耳机
  // 断连/回连触发），是管线异常而非曲终，须走重播回退而非自动切歌。
  double exclusiveLastPos = -1;

  /// 当前管线所属的播放纪元 = 管线启动成功时的 _playEpoch。
  /// 轮询读到 active=false / 播完时先核对：若已被更新的 _playAt 接管
  /// （自动升档重播、手动切歌），说明这是旧管线的过期退出事件，必须
  /// 忽略——否则「升档换管线」被误判为「管线异常退出」，触发自动重播/
  /// 自动下一曲，与新 _playAt 互相杀管线、同一首歌重复解析音源。
  int pipelineEpoch = -1;
  DateTime lastPosPersist = DateTime.fromMillisecondsSinceEpoch(0);
  int skipDepth = 0;
  Timer? stallTimer;

  /// 媒体会话签名（见 _syncToSystemMediaSession）：元数据未变化时短路下发
  String mediaSessionSig = '';
  int mediaSyncToken = 0;
  double stallLastPos = -1;
  int stallTicks = 0;

  /// 音源失败标记：键 → 失效时刻。临时性故障（熔断/鉴权/人机验证等，
  /// 插件层熔断秒级自愈）只记短 TTL，避免一次抖动把整源歌曲毒化 10 分钟
  final Map<String, DateTime> failedOnlineSources = {};
  final Set<String> failedOnlineSourcesTemporary = {};

  /// 重搜换源学习映射：源键（plugin:xxx / lx:xxx）→ 上次重搜命中的插件 id。
  /// 跨平台兜底成功后，同源后续歌曲直达命中插件，免去逐首全量重搜
  final Map<String, String> reSearchPluginForSource = {};

  int playEpoch = 0;
  final Set<String> failedSources = {};

  /// 起播请求代数：每次 _startOnlineUrl 递增。快速切歌时旧请求的 setUrl
  /// future 被新 load 抢占后可能永不完成，其超时不得作为当前播放器故障
  /// 依据，更不能据此 stop/rebuild 杀掉正在播的新歌
  int onlineStartSeq = 0;

  /// 近期「URL 播放失败」的插件（id → 失败时间，10 分钟 TTL）。
  /// 兄弟换源候选排除这些插件：解析成功≠可播（如返回已 404 的直链），
  /// 不排除会导致每轮换源都选中同一失效插件形成死循环。
  final Map<String, DateTime> urlFailedPlugins = {};

  /// 最近一次兄弟换源命中直链的插件 id；播放失败时据此标记
  String lastSiblingHitPluginId = '';
  String? switchCtxKey;
  DateTime? lastAutoSwitchAt;
  String? lastAutoSwitchPath;
  final Map<String, Map<String, dynamic>> crossFormatHealCache = {};
  final Set<String> onlineReSearchDone = {};
  bool isShareLinkPlayback = false;
  String? sessionQualityOverride;

  /// 已做过自动升档尝试的在线歌曲 path（每首每次会话限一次，防循环）
  final Set<String> autoUpgradeTried = {};
  double? replayAnchorSecs;

  double? restoredOnlinePending;
  double? restoredLocalPending;

  /// 已预排给 Rust 的「下一首」下标（-1 = 未预排）；无缝拼接发生时按它推进队列。
  int gaplessNextIndex = -1;

  /// 已预排的路径，避免对同一首重复下发预排。
  String? gaplessNextPath;

  /// 最近一次看到的无缝拼接次数（来自 device_info 的 transitionSeq）。
  int lastTransitionSeq = 0;

  // ---- 统计上报服务装配 ----
  late final PlayStatsReporter statsReporter = PlayStatsReporter(stateRef);

  final CoverMaterializer coverMaterializer;
  bool notifPermissionAsked = false;

  final List<String> shuffleHistory = [];
  final List<String> shuffleFuture = [];

  // ---- 临时队列（对齐桌面端 tempQueue）----
  // 「下一首播放」先进临时队列，不污染主队列；下一次正常切歌（手动下一首/
  // 播完自动/独占管线曲终）时优先消费：播放瞬间才插入主队列 qi+1（索引制
  // 播放器 current 必须在队列内）。失败跳过/换源不消费，保留用户意图。
  final List<QueueItem> tempQueue = [];

  // playQueue 防抖：行点击各页均无去重，快速双击同一首歌会并发两条
  // 解析链（日志表现为 150ms 间隔的同参 playQueue + 双 probe/双 DSP
  // 接管）。300ms 内同参调用视为抖动忽略。
  DateTime? lastPlayQueueAt;
  List<Object>? lastPlayQueueSig;

  // ---- 随机播放三段式（对齐桌面端 playerQueue.ts）----
  // _shuffleRemaining：本轮洗牌后的待播 path 序列；_shuffleCyclePlayed：
  // 本轮已播集合；一轮播完自动清空重洗，保证随机模式一轮不重播。
  final List<String> shuffleRemaining = [];
  final Set<String> shuffleCyclePlayed = {};
  Set<String> shuffleKnownPaths = {};
  bool shuffleInitialized = false;
  String? lastPrecachedRemotePath;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      persistSession();
    } else if (state == AppLifecycleState.resumed) {
      // 回到前台刷新听歌时长：服务端快照可能在后台期间被桌面端上报推进
      stateRef.invalidate(listenStatsProvider);
      showPendingInterruptionDialog();
    }
  }

  void probeMvsAround(QueueItem item) {
    try {
      final notifier = stateRef.read(mvProvider.notifier);
      final idx = state.queueIndex;
      final upcoming = <QueueItem>[item];
      if (idx >= 0 && state.playMode != 1) {
        final n = state.queue.length;
        for (var k = 1; k <= 4 && n > 0; k++) {
          final it = state.queue[(idx + k) % n];
          if (it.isOnline && it.onlineSongJson != null) upcoming.add(it);
        }
      }
      unawaited(
        guardFuture(
          notifier.probeQueueMvs(upcoming),
          tag: 'lib/src/player/player_provider.dart:341',
        ),
      );
    } catch (e) {
      AppLog.debug('player', 'MV 预探测调度失败: $e');
    }
  }

  static int? parseQualitySize(dynamic size) {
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

  static List<String> qualityCandidates(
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

  static String normSongText(String input) {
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

  static String firstArtistOf(String artist) {
    // Core 优先（music/match_norm::first_artist）
    try {
      return firstArtist(artist: artist);
    } catch (e) {
      AppLog.debug('app', 'player_provider 忽略异常: $e');
    }
    final parts = artist.split(RegExp(r'[/、,&]'));
    return parts.isEmpty ? '' : parts.first.trim();
  }

  static int intervalStrToMs(String interval) {
    final m = RegExp(r'^(\d+):(\d+)$').firstMatch(interval.trim());
    if (m == null) return 0;
    return (int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!)) * 1000;
  }

  static List<String> lowerQualityChain(
    String current,
    List<String> candidates,
  ) {
    final curRank = _qualityLadder.indexOf(current);
    if (curRank < 0) return const [];
    return candidates
        .where((q) => _qualityLadder.indexOf(q) < curRank)
        .toList(growable: false);
  }

  static bool isPlayableUrl(String? url) =>
      url != null && RegExp(r'^https?://').hasMatch(url);

  static bool isRemotePath(String path) => path.startsWith('remote://');

  static bool isTranscodePath(String path) {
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

  static bool isNativeExclusiveFormat(String path) {
    final lower = path.toLowerCase();
    if (isDsdPath(lower)) return true;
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

  static bool isDsdPath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.dsf') ||
        lower.endsWith('.dff') ||
        lower.endsWith('.dsd');
  }

  // ==================== 音量平衡 ====================

  double rgGain = 1.0;

  bool mvAudioOverride = false;

  double mvSongGain = 1.0;

  static const int decryptCacheMax = 48;
  final Map<String, String> decryptPathCache = {};

  static bool matchOnlineTitle(String a, String b) {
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

  /// 睡眠定时淡出因子（1.0 = 不淡出），睡眠定时到点时在约 1.2s 内降到 0。
  ///
  /// 乘进 [_effectiveVolume] 而不去写裸音量：这套栈里音量是**算出来的**
  /// （用户音量 × 均衡/RG 增益），裸写会被别处多次 `setVolume(_effectiveVolume())`
  /// 重算覆盖、也会冲掉均衡增益；作为因子进入计算则处处自动生效。
  double sleepFade = 1.0;
  bool sleepFadeBusy = false;

  /// 暂停来源标签：release（AOT）下 StackTrace.current 的前几行是崩溃横幅
  /// （`*** ***` / pid-tid / os 行），取前 3~4 行拿不到任何真实调用帧，
  /// 诊断形同虚设。改为显式传递来源，日志里直接可读。
  String pauseOrigin = 'unknown';

  DateTime lastPauseAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool mvSuppressFocusLoss = false;

  /// 自动续播类来源（启动自动播放/蓝牙自动续播）：出声中或已有自动续播在
  /// 途中时直接忽略——冷启动时蓝牙事件与自动播放可能几乎同时到达，
  /// 无守卫会让后到者把刚续上的播放又暂停掉。
  static const autoResumeOrigins = {'autoPlayOnLaunch', 'btAutoResume'};
  bool autoResuming = false;

  /// 临时性故障特征：插件层熔断（鉴权失效临时熔断）、人机验证、限流、
  /// 超时等会自愈的错误。这些不该按「源已废」处理——熔断通常十几秒即恢复，
  /// 而 _isOnlineSourceFailed 的标记会长达 10 分钟，导致用户点该源的任何歌
  /// 都被「快速跳过」到别的歌（beta7 用户反馈的主因）。
  static final RegExp temporarySourceFailurePattern = RegExp(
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

  @override
  void dispose() {
    disposed = true;
    stateRef.read(sleepTimerProvider.notifier).onFire = null;
    listenTimer?.cancel();
    stallTimer?.cancel();
    exclusiveTimer?.cancel();
    sfxSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    posSub?.cancel();
    durSub?.cancel();
    stateSub?.cancel();
    procSub?.cancel();
    errSub?.cancel();
    interruptionSub?.cancel();
    noisySub?.cancel();
    iosPipelineSub?.call();
    try {
      stopUsbExclusivePlayback();
    } catch (e) {
      AppLog.warn('player', '独占播放停止失败: $e');
    }
    stateRef.read(playerRuntimeProvider).detachNotifier(this);
    player.dispose();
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
