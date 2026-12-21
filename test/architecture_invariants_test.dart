import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// 架构不变量：日志/异步 I/O/边界类型/渲染同步捕获/权限/拆分规模。
///
/// 这些规则用于在 CI 中拦截回归，不依赖具体业务实现。
List<File> _dartFiles(String root) {
  final dir = Directory(root);
  if (!dir.existsSync()) return const [];
  return dir
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
}

void main() {
  final repoRoot = Directory.current.path;
  final libRoot = p.join(repoRoot, 'lib');
  final sourceFiles = _dartFiles(libRoot)
      .where((f) => !p.posix.joinAll(p.split(f.path)).contains('/src/rust/'))
      .toList();

  test('lib 中不存在同步文件 I/O 调用（全部改用异步 API）', () {
    final syncIo = RegExp(
      r'\.(existsSync|readAsStringSync|readAsBytesSync|writeAsStringSync|'
      r'writeAsBytesSync|listSync|deleteSync|createSync|lengthSync|statSync|'
      r'renameSync|copySync)\(',
    );
    final hits = <String>[];
    for (final f in sourceFiles) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (syncIo.hasMatch(lines[i])) {
          hits.add('${p.relative(f.path, from: repoRoot)}:${i + 1}');
        }
      }
    }
    expect(hits, isEmpty, reason: '同步文件 I/O 会阻塞 UI 线程，请使用异步 API');
  });

  test('lib 非生成代码不存在裸 as 基础类型强转或 .cast< 边界转换', () {
    final castPattern = RegExp(
      r'\bas (String|int|double|num|bool|List|Map)\b|\.cast<(String|int|double|num|bool|Map)\b',
    );
    final hits = <String>[];
    for (final f in sourceFiles) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('import ')) continue;
        if (castPattern.hasMatch(lines[i])) {
          hits.add('${p.relative(f.path, from: repoRoot)}:${i + 1}: $line');
        }
      }
    }
    expect(hits, isEmpty, reason: '模块边界请统一走 json_safe.dart 的容错解析');
  });

  test('同步 GPU 抓帧仅保留白名单内的性能关键渲染路径', () {
    final allowlist = <String>{
      'lib/src/widgets/xianyu_glass.dart',
      'lib/src/widgets/chrome_glass_frame.dart',
      'lib/src/widgets/mini_player_bar.ext1.dart',
      'lib/src/widgets/liquid_wave.dart',
      'lib/src/navigation/shell.ext1.dart',
      'lib/src/navigation/shell_sliding_nav.ext1.dart',
    };
    final syncCapture = RegExp(r'\b(toImageSync|captureRegionSync)\s*\(');
    final offenders = <String>[];
    for (final f in sourceFiles) {
      final rel = p.relative(f.path, from: repoRoot).replaceAll('\\', '/');
      if (!syncCapture.hasMatch(f.readAsStringSync())) continue;
      if (!allowlist.contains(rel)) offenders.add(rel);
    }
    expect(offenders, isEmpty, reason: '新增同步 GPU 抓帧需评估异步化或加入白名单');
  });

  test('Android 清单已移除高风险权限，仅保留功能必需权限', () {
    final manifest = File(
      p.join(repoRoot, 'android/app/src/main/AndroidManifest.xml'),
    ).readAsStringSync();
    final permissions = RegExp(
      r'<uses-permission[^>]*android:name="([^"]+)"',
    ).allMatches(manifest).map((m) => m.group(1)!).toSet();
    expect(
      permissions.where((x) => x.contains('MANAGE_EXTERNAL_STORAGE')),
      isEmpty,
    );
    expect(
      permissions.where(
        (x) => x.contains('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS'),
      ),
      isEmpty,
    );
    expect(permissions.where((x) => x.contains('REORDER_TASKS')), isEmpty);
    expect(
      permissions.where((x) => x.contains('POST_PROMOTED_NOTIFICATIONS')),
      isEmpty,
    );
    // 悬浮歌词与媒体通知属于用户显式启用的功能能力，保留运行时/特殊授权。
    expect(
      permissions.contains('android.permission.SYSTEM_ALERT_WINDOW'),
      isTrue,
    );
    expect(
      permissions.contains('android.permission.POST_NOTIFICATIONS'),
      isTrue,
    );
  });

  test('非生成源码单文件不超过 800 行且无空壳 part 文件', () {
    final oversized = <String>[];
    final emptyParts = <String>[];
    final sizeChecked = sourceFiles
        .where(
          (f) => !p
              .relative(f.path, from: repoRoot)
              .replaceAll('\\', '/')
              .contains('/src/i18n/'),
        )
        .toList();
    for (final f in sizeChecked) {
      final lines = f.readAsLinesSync();
      if (lines.length > 800) {
        oversized.add(
          '${p.relative(f.path, from: repoRoot)} (${lines.length})',
        );
      }
      final nonComment = lines
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('//'))
          .toList();
      if (nonComment.length == 1 && nonComment.single.startsWith('part of ')) {
        emptyParts.add(p.relative(f.path, from: repoRoot));
      }
    }
    expect(oversized, isEmpty);
    expect(emptyParts, isEmpty);
  });

  test('所有 unawaited 调用均经 guardFuture 包装异常', () {
    final bad = <String>[];
    final re = RegExp(r'unawaited\(\s*([^)]*)', dotAll: true);
    for (final f in sourceFiles) {
      final rel = p.relative(f.path, from: repoRoot).replaceAll('\\', '/');
      final s = f.readAsStringSync();
      for (final m in re.allMatches(s)) {
        final head = m.group(1)!.trimLeft();
        if (!head.startsWith('guardFuture(')) {
          final line = s.substring(0, m.start).split('\n').length;
          bad.add('$rel:$line');
        }
      }
    }
    expect(
      bad,
      isEmpty,
      reason: '请使用 guardFuture 包装 intentionally ignored Future',
    );
  });

  test('iOS ATS 不再放行全局任意 HTTP，Android 默认禁止明文', () {
    final plist = File(
      p.join(repoRoot, 'ios/Runner/Info.plist'),
    ).readAsStringSync();
    expect(plist, isNot(contains('NSAllowsArbitraryLoadsInWebContent')));
    expect(plist, isNot(contains('NSAllowsArbitraryLoadsForMedia')));
    expect(plist, contains('NSExceptionDomains'));

    final android = File(
      p.join(
        repoRoot,
        'android/app/src/main/res/xml/network_security_config.xml',
      ),
    ).readAsStringSync();
    expect(android, contains('cleartextTrafficPermitted="false"'));
    expect(
      android,
      isNot(contains('base-config cleartextTrafficPermitted="true"')),
    );
  });
}
