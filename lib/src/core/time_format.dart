/// 时钟类时长格式化（歌曲/媒体时长统一入口，避免各页面重复实现）。
///
/// 语义：
/// - 不足 1 小时：`m:ss`（分钟不补零）
/// - 达到 1 小时：`h:mm:ss`（分钟补零）
String formatClockDuration(int totalSeconds) {
  final safe = totalSeconds < 0 ? 0 : totalSeconds;
  final h = safe ~/ 3600;
  final m = (safe % 3600) ~/ 60;
  final s = safe % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// 毫秒时长转时钟格式（四舍五入到秒）。
String formatClockDurationMs(int durationMs) =>
    formatClockDuration((durationMs / 1000).round());
