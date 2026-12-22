// 桌面互联状态模型（从 desktop_link_provider.dart 拆出的独立 library，
// 保持 provider 主文件在单文件 800 行硬上限以内）。

enum DesktopLinkPhase { idle, connecting, pairing, connected, reconnecting }

/// SSDP 扫描发现的桌面端候选。
class DesktopCandidate {
  const DesktopCandidate({
    required this.host,
    required this.port,
    required this.name,
  });

  final String host;
  final int port;
  final String name;
}

class DesktopLinkState {
  const DesktopLinkState({
    this.phase = DesktopLinkPhase.idle,
    this.scanning = false,
    this.scanResults = const [],
    this.desktopName = '',
    this.host = '',
    this.port = 0,
    this.hasSavedTarget = false,
    this.message = '',
    this.remotePlaying = false,
    this.remoteVolume = 0,
    this.remoteTitle = '',
    this.remoteArtist = '',
    this.remotePosition = 0,
    this.remoteDuration = 0,
  });

  final DesktopLinkPhase phase;
  final bool scanning;
  final List<DesktopCandidate> scanResults;
  final String desktopName;
  final String host;
  final int port;
  final bool hasSavedTarget;

  /// 用户可读的最近一次错误/提示（已 tr 本地化）。
  final String message;

  // 远端（桌面端）播放状态，由 state/nowPlaying/position 帧驱动。
  final bool remotePlaying;
  final double remoteVolume;
  final String remoteTitle;
  final String remoteArtist;
  final double remotePosition;
  final double remoteDuration;

  DesktopLinkState copyWith({
    DesktopLinkPhase? phase,
    bool? scanning,
    List<DesktopCandidate>? scanResults,
    String? desktopName,
    String? host,
    int? port,
    bool? hasSavedTarget,
    String? message,
    bool? remotePlaying,
    double? remoteVolume,
    String? remoteTitle,
    String? remoteArtist,
    double? remotePosition,
    double? remoteDuration,
  }) => DesktopLinkState(
    phase: phase ?? this.phase,
    scanning: scanning ?? this.scanning,
    scanResults: scanResults ?? this.scanResults,
    desktopName: desktopName ?? this.desktopName,
    host: host ?? this.host,
    port: port ?? this.port,
    hasSavedTarget: hasSavedTarget ?? this.hasSavedTarget,
    message: message ?? this.message,
    remotePlaying: remotePlaying ?? this.remotePlaying,
    remoteVolume: remoteVolume ?? this.remoteVolume,
    remoteTitle: remoteTitle ?? this.remoteTitle,
    remoteArtist: remoteArtist ?? this.remoteArtist,
    remotePosition: remotePosition ?? this.remotePosition,
    remoteDuration: remoteDuration ?? this.remoteDuration,
  );
}
