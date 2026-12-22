import 'dart:io';

/// 覆盖率门禁：读取 `flutter test --coverage` 生成的 lcov.info，
/// 在整体行覆盖率低于阈值时失败退出。
///
/// 用法：dart run tool/check_coverage.dart [--min 6.2] [--lcov coverage/lcov.info]
void main(List<String> args) {
  var minPercent = 6.2;
  var lcovPath = 'coverage/lcov.info';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--min' && i + 1 < args.length) {
      minPercent = double.parse(args[++i]);
    } else if (arg == '--lcov' && i + 1 < args.length) {
      lcovPath = args[++i];
    } else if (arg.startsWith('--min=')) {
      minPercent = double.parse(arg.substring('--min='.length));
    } else if (arg.startsWith('--lcov=')) {
      lcovPath = arg.substring('--lcov='.length);
    }
  }

  final file = File(lcovPath);
  if (!file.existsSync()) {
    stderr.writeln('coverage file not found: $lcovPath');
    exit(2);
  }

  var totalFound = 0;
  var totalHit = 0;
  final perFile = <String, ({int hit, int found})>{};
  var current = '';
  for (final line in file.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      current = line.substring(3).replaceAll('\\', '/');
    } else if (line.startsWith('LF:')) {
      totalFound += int.parse(line.substring(3).trim());
    } else if (line.startsWith('LH:')) {
      totalHit += int.parse(line.substring(3).trim());
    } else if (line == 'end_of_record' && current.isNotEmpty) {
      perFile[current] = (hit: 0, found: 0);
    }
  }

  // 二次扫描按文件汇总，便于后续按模块设置门禁。
  int? fileFound;
  int? fileHit;
  current = '';
  for (final line in file.readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      current = line.substring(3).replaceAll('\\', '/');
      fileFound = null;
      fileHit = null;
    } else if (line.startsWith('LF:')) {
      fileFound = int.parse(line.substring(3).trim());
    } else if (line.startsWith('LH:')) {
      fileHit = int.parse(line.substring(3).trim());
    } else if (line == 'end_of_record' && current.isNotEmpty) {
      final f = fileFound ?? 0;
      final h = fileHit ?? 0;
      final prev = perFile[current] ?? (hit: 0, found: 0);
      perFile[current] = (hit: prev.hit + h, found: prev.found + f);
    }
  }

  if (totalFound == 0) {
    stderr.writeln('coverage file has no line records: $lcovPath');
    exit(2);
  }

  final pct = totalHit * 100.0 / totalFound;
  stdout.writeln(
    'line coverage: ${pct.toStringAsFixed(2)}% ($totalHit/$totalFound), '
    'minimum required: ${minPercent.toStringAsFixed(2)}%',
  );

  // 关键基础模块最低覆盖要求（与整体门禁一起生效）。
  const requiredModuleMinimums = <String, double>{
    'lib/src/core/json_safe.dart': 90.0,
    'lib/src/core/bounded_cache.dart': 90.0,
    'lib/src/core/application_logger.dart': 55.0,
    'lib/src/core/time_format.dart': 90.0,
    'lib/src/core/text_norm.dart': 90.0,
    'lib/src/core/log_redaction.dart': 85.0,
    'lib/src/core/secure_store.dart': 30.0,
    'lib/src/analytics/recommend_events.dart': 90.0,
    'lib/src/auth/server_models.dart': 80.0,
    'lib/src/plugin/plugin_models.dart': 50.0,
    'lib/src/effects/sound_effect_provider.dart': 70.0,
    'lib/src/effects/sound_effect_provider.ext1.dart': 80.0,
    'lib/src/lyrics/lyric_parser.dart': 75.0,
  };
  var failed = pct + 1e-9 < minPercent;
  for (final entry in requiredModuleMinimums.entries) {
    final stat = perFile[entry.key];
    if (stat == null || stat.found == 0) {
      stderr.writeln('missing coverage for required module: ${entry.key}');
      failed = true;
      continue;
    }
    final modulePct = stat.hit * 100.0 / stat.found;
    stdout.writeln(
      '  ${entry.key}: ${modulePct.toStringAsFixed(1)}% '
      '(${stat.hit}/${stat.found}), minimum ${entry.value.toStringAsFixed(1)}%',
    );
    if (modulePct + 1e-9 < entry.value) failed = true;
  }

  if (failed) {
    stderr.writeln('coverage gate failed');
    exit(1);
  }
  stdout.writeln('coverage gate passed');
}
