class QueueItem {
  final String path;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String? onlineSongJson;
  final String? onlineQuality;
  final String? coverUrl;
  final String? coverPath;
  final String? source;
  final String? onlineInfoJson;
  final bool fromDailyRecommend;

  /// DLNA 直传歌词地址（桌面端经 httpd 伺服的 xianyu:lyric），仅被投曲目携带
  final String? lyricUrl;

  /// 本地导入曲目内嵌歌词原文（歌单导入期提取，SAF content URI 播放期
  /// 无法按路径直读内嵌标签，随队列兜底展示）
  final String? localLyricsRaw;

  /// 网盘播放上下文（CloudPlayContext JSON），仅网盘曲目携带
  final String? cloudInfoJson;
  const QueueItem({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    this.durationMs = 0,
    this.onlineSongJson,
    this.onlineQuality,
    this.coverUrl,
    this.coverPath,
    this.source,
    this.onlineInfoJson,
    this.fromDailyRecommend = false,
    this.lyricUrl,
    this.localLyricsRaw,
    this.cloudInfoJson,
  });

  bool get isOnline =>
      path.startsWith('lx://') ||
      path.startsWith('plugin://') ||
      onlineInfoJson != null;

  /// 网盘曲目（cloud:// 播放标识 + cloudInfoJson 上下文）
  bool get isCloud => path.startsWith('cloud://') && cloudInfoJson != null;

  /// 本地优先：播链歌已下载到本地时，把播放源换成对应本地文件。
  /// 清空在线信息使 isOnline 判定走本地播放管线（不再在线解析），
  /// 保留标题/歌手/专辑/封面等展示元数据；队列里的播链原样保留，
  /// 本地文件被清理后重新播放会回退在线。
  QueueItem withLocalFile(String filePath) => QueueItem(
    path: filePath,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    coverUrl: coverUrl,
    coverPath: coverPath,
    fromDailyRecommend: fromDailyRecommend,
    lyricUrl: lyricUrl,
    cloudInfoJson: cloudInfoJson,
  );

  QueueItem copyWith({String? coverPath}) => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    onlineSongJson: onlineSongJson,
    onlineQuality: onlineQuality,
    coverUrl: coverUrl,
    coverPath: coverPath ?? this.coverPath,
    source: source,
    onlineInfoJson: onlineInfoJson,
    fromDailyRecommend: fromDailyRecommend,
    lyricUrl: lyricUrl,
    localLyricsRaw: localLyricsRaw,
    cloudInfoJson: cloudInfoJson,
  );

  /// 网盘曲目元数据补齐：回填在线封面 URL（仅播放展示，不落队列外存储）。
  QueueItem copyWithCloudCover(String coverUrl) => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    onlineSongJson: onlineSongJson,
    onlineQuality: onlineQuality,
    coverUrl: coverUrl,
    coverPath: coverPath,
    source: source,
    onlineInfoJson: onlineInfoJson,
    fromDailyRecommend: fromDailyRecommend,
    lyricUrl: lyricUrl,
    cloudInfoJson: cloudInfoJson,
  );

  QueueItem copyWithQuality(String quality) => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    onlineSongJson: onlineSongJson,
    onlineQuality: quality,
    coverUrl: coverUrl,
    coverPath: coverPath,
    source: source,
    onlineInfoJson: onlineInfoJson,
    fromDailyRecommend: fromDailyRecommend,
    lyricUrl: lyricUrl,
    cloudInfoJson: cloudInfoJson,
  );

  QueueItem copyWithOnlineSource({
    String? onlineSongJson,
    String? source,
    String? onlineInfoJson,
    String? onlineQuality,
  }) => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    onlineSongJson: onlineSongJson ?? this.onlineSongJson,
    onlineQuality: onlineQuality ?? this.onlineQuality,
    coverUrl: coverUrl,
    coverPath: coverPath,
    source: source ?? this.source,
    onlineInfoJson: onlineInfoJson ?? this.onlineInfoJson,
    fromDailyRecommend: fromDailyRecommend,
    lyricUrl: lyricUrl,
    cloudInfoJson: cloudInfoJson,
  );
}
