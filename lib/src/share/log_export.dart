import '../core/application_logger.dart';
import '../i18n/i18n.dart';

/// 把应用日志格式化为可分享/提交反馈的文本。
///
/// 原先定义在 core/application_logger.dart 内，因需要面向用户的本地化文案
/// 而让 core 反向依赖 i18n；现上移到分享层，日志核心保持无 UI/本地化依赖。
String formatAppLogExport(
  Iterable<AppLogEntry> logs, {
  required bool onlyErrors,
}) {
  final all = logs.toList();
  final selected = onlyErrors
      ? all.where((e) => e.level.index >= LogLevel.error.index).toList()
      : all;
  final counts = <LogLevel, int>{for (final l in LogLevel.values) l: 0};
  for (final e in all) {
    counts[e.level] = (counts[e.level] ?? 0) + 1;
  }
  final fatalCount = counts[LogLevel.fatal]!;
  final errorCount = counts[LogLevel.error]!;
  final headline = fatalCount > 0
      ? '检测到 $fatalCount 条致命崩溃'
            '${errorCount > 0 ? '、$errorCount 条错误日志' : ''}'
      : errorCount > 0
      ? '检测到 $errorCount 条错误日志'
      : counts[LogLevel.warn]! > 0
      ? '检测到 ${counts[LogLevel.warn]} 条警告日志'
      : tr('未发现明显异常');
  final buffer = StringBuffer()
    ..writeln(tr('弦予音乐调试日志'))
    ..writeln('导出范围：${onlyErrors ? '错误日志' : '全部日志'}')
    ..writeln('导出时间：${DateTime.now().toIso8601String()}')
    ..writeln('日志数量：${selected.length}')
    ..writeln('自动分析：$headline')
    ..writeln(
      '日志级别：debug=${counts[LogLevel.debug]} info=${counts[LogLevel.info]} '
      'warn=${counts[LogLevel.warn]} error=$errorCount fatal=$fatalCount',
    )
    ..writeln('');
  for (final e in selected) {
    buffer.writeln(
      // 本地时间（与导出时间一致）；带 isUtc 会输出 UTC 并带 Z 后缀，
      // 看起来像晚 8 小时，排查问题时易误判时段
      '[${DateTime.fromMillisecondsSinceEpoch(e.timestamp).toIso8601String()}] '
      '[${e.level.value.toUpperCase()}] [${e.category}] ${e.message}',
    );
  }
  return buffer.toString().trimRight();
}
