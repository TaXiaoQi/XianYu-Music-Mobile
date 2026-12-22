import '../core/queue_item.dart';
export '../core/queue_item.dart';

const Object noChange = Object();

class PlaybackState {
  final QueueItem? current;
  final List<QueueItem> queue;
  final int queueIndex;
  final bool isPlaying;
  final double position;
  final double duration;
  final int playMode;
  final bool resolving;
  final String? error;
  final bool usbExclusive;
  final bool dspActive;
  final String? currentQuality;
  final List<String> availableQualities;
  final bool qualityMenuProbing;

  /// 当前 Rust 管线的**输出**采样率/声道数（0=未知）；来自 AAudio 流实际参数。
  final int outSampleRate;
  final int outChannels;

  /// 管线内**源文件**声道数（0=未知/非管线播放）：>2 即多声道源（5.1/7.1），
  /// 无论输出是直出还是下混，供播放页声道徽标展示。
  final int sourceChannels;

  /// 当前是否 bit-perfect 直出（输出与源一致、未经响度/EQ/音效/音量）。
  final bool outBitPerfect;

  /// 网盘曲目的**源**流格式（0=未知）：起播后探测直链响应头所得，
  /// 语义对齐本地曲库的 sampleRate/bitDepth，用于格式徽标完整显示。
  final int cloudSourceRate;
  final int cloudSourceBits;

  /// 网盘有损流（MP3 等）码率 kbps（0=未知），本地无损流为 0。
  final int cloudSourceKbps;
  const PlaybackState({
    this.current,
    this.queue = const [],
    this.queueIndex = -1,
    this.isPlaying = false,
    this.position = 0,
    this.duration = 0,
    this.playMode = 0,
    this.resolving = false,
    this.error,
    this.usbExclusive = false,
    this.dspActive = false,
    this.currentQuality,
    this.availableQualities = const [],
    this.qualityMenuProbing = false,
    this.outSampleRate = 0,
    this.outChannels = 0,
    this.sourceChannels = 0,
    this.outBitPerfect = false,
    this.cloudSourceRate = 0,
    this.cloudSourceBits = 0,
    this.cloudSourceKbps = 0,
  });

  PlaybackState copyWith({
    QueueItem? current,
    List<QueueItem>? queue,
    int? queueIndex,
    bool? isPlaying,
    double? position,
    double? duration,
    int? playMode,
    bool? resolving,
    Object? error = noChange,
    bool? usbExclusive,
    bool? dspActive,
    String? currentQuality,
    List<String>? availableQualities,
    bool? qualityMenuProbing,
    int? outSampleRate,
    int? outChannels,
    int? sourceChannels,
    bool? outBitPerfect,
    int? cloudSourceRate,
    int? cloudSourceBits,
    int? cloudSourceKbps,
  }) {
    return PlaybackState(
      current: current ?? this.current,
      queue: queue ?? this.queue,
      queueIndex: queueIndex ?? this.queueIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      playMode: playMode ?? this.playMode,
      resolving: resolving ?? this.resolving,
      error: error == noChange ? this.error : (error is String ? error : null),
      usbExclusive: usbExclusive ?? this.usbExclusive,
      dspActive: dspActive ?? this.dspActive,
      currentQuality: currentQuality ?? this.currentQuality,
      availableQualities: availableQualities ?? this.availableQualities,
      qualityMenuProbing: qualityMenuProbing ?? this.qualityMenuProbing,
      outSampleRate: outSampleRate ?? this.outSampleRate,
      outChannels: outChannels ?? this.outChannels,
      sourceChannels: sourceChannels ?? this.sourceChannels,
      outBitPerfect: outBitPerfect ?? this.outBitPerfect,
      cloudSourceRate: cloudSourceRate ?? this.cloudSourceRate,
      cloudSourceBits: cloudSourceBits ?? this.cloudSourceBits,
      cloudSourceKbps: cloudSourceKbps ?? this.cloudSourceKbps,
    );
  }
}
