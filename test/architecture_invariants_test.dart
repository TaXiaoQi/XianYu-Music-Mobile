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

final RegExp _importDirectiveRe = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

String? _resolveLocalImport(String fromRel, String spec) {
  if (spec.startsWith('package:xianyu_music_mobile/')) {
    return 'lib/${spec.substring('package:xianyu_music_mobile/'.length)}';
  }
  if (!spec.startsWith('.')) return null;
  return p.posix.normalize(p.posix.join(p.posix.dirname(fromRel), spec));
}

List<({String from, String to})> _localImportEdges(
  String repoRoot,
  List<File> files,
) {
  final edges = <({String from, String to})>[];
  for (final f in files) {
    final from = p.relative(f.path, from: repoRoot).replaceAll('\\', '/');
    final text = f.readAsStringSync();
    for (final m in _importDirectiveRe.allMatches(text)) {
      final to = _resolveLocalImport(from, m.group(1)!);
      if (to == null) continue;
      edges.add((from: from, to: to));
    }
  }
  return edges;
}

void main() {
  final repoRoot = Directory.current.path;
  final libRoot = p.join(repoRoot, 'lib');
  final sourceFiles = _dartFiles(libRoot)
      .where((f) => !p.posix.joinAll(p.split(f.path)).contains('/src/rust/'))
      .toList();
  final importEdges = _localImportEdges(repoRoot, sourceFiles);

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

  test('明文 HTTP 仅放行纯 CDN 根域与精确接口主机，Android/iOS 白名单一致', () {
    // 只承载媒体/封面/视频分片的根域：CDN 主机名前缀随机，允许子域。
    const cdnRoots = <String>{
      'kgimg.com',
      'qpic.cn',
      'gtimg.cn',
      '126.net',
      'hdslb.com',
      'bilivideo.com',
      'stream.qqmusic.qq.com',
      'sycdn.kuwo.cn',
      'kwcdn.kuwo.cn',
      'nf.migu.cn',
    };
    // 代码中仍以 http:// 访问的接口/歌词/图片主机：逐个精确放行。
    const exactHosts = <String>{
      'localhost',
      '127.0.0.1',
      'www.kuwo.cn',
      'wapi.kuwo.cn',
      'search.kuwo.cn',
      'mobileinterfaces.kuwo.cn',
      'kbangserver.kuwo.cn',
      'artistpicserver.kuwo.cn',
      'nplserver.kuwo.cn',
      'newlyric.kuwo.cn',
      'img4.kuwo.cn',
      'mobilecdn.kugou.com',
      'www2.kugou.kugou.com',
      'lyrics.kugou.com',
      'gateway.kugou.com',
      'www.kugou.com',
      'everydayrec.service.kugou.com',
      'fsn.kugou.com',
      't.kugou.com',
      'media.store.kugou.com',
      'imge.kugou.com',
      'd.musicapp.migu.cn',
    };
    // 含账号/登录/API 的混合根域：禁止整域放行明文。
    const mixedRoots = <String>[
      '163.com',
      'bilibili.com',
      'kuwo.cn',
      'kugou.com',
      'migu.cn',
      'qqmusic.qq.com',
      'music.qq.com',
      'weiyun.com',
      'uc.cn',
      'quark.cn',
      '139.com',
    ];

    final android = File(
      p.join(
        repoRoot,
        'android/app/src/main/res/xml/network_security_config.xml',
      ),
    ).readAsStringSync();
    final androidEntries = RegExp(
      r'<domain includeSubdomains="(true|false)">([^<]+)</domain>',
    ).allMatches(android);
    final androidSub = <String>{};
    final androidExact = <String>{};
    for (final m in androidEntries) {
      final host = m.group(2)!.trim();
      (m.group(1) == 'true' ? androidSub : androidExact).add(host);
    }
    expect(androidSub, cdnRoots);
    expect(androidExact, exactHosts);

    final plist = File(
      p.join(repoRoot, 'ios/Runner/Info.plist'),
    ).readAsStringSync();
    final iosEntries = <String, bool>{};
    final iosRe = RegExp(
      r'<key>([a-z0-9.\-]+)</key>\s*<dict>\s*'
      r'<key>NSIncludesSubdomains</key>\s*<(true|false)/>',
    );
    for (final m in iosRe.allMatches(plist)) {
      iosEntries[m.group(1)!] = m.group(2) == 'true';
    }
    expect(iosEntries.keys.toSet(), {...cdnRoots, ...exactHosts});
    expect(
      iosEntries.entries.where((e) => e.value).map((e) => e.key).toSet(),
      cdnRoots,
    );

    for (final mixed in mixedRoots) {
      expect(
        androidSub.contains(mixed),
        isFalse,
        reason: 'Android 整域放行 $mixed',
      );
      expect(iosEntries[mixed], isNot(isTrue), reason: 'iOS 整域放行 $mixed');
    }
  });

  test('guardFuture 的 tag 行号指向实际 guardFuture( 调用行', () {
    final bad = <String>[];
    final tagRe = RegExp(r"tag:\s*'((?:lib|test)/[^':]+\.dart):(\d+)'");
    for (final f in sourceFiles) {
      final rel = p.relative(f.path, from: repoRoot).replaceAll('\\', '/');
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in tagRe.allMatches(lines[i])) {
          if (m.group(1) != rel) continue;
          final ln = int.parse(m.group(2)!);
          if (ln < 1 ||
              ln > lines.length ||
              !lines[ln - 1].contains('guardFuture(')) {
            bad.add('$rel:${i + 1} -> ${m.group(1)}:${m.group(2)}');
          }
        }
      }
    }
    expect(
      bad,
      isEmpty,
      reason: 'guardFuture 的 tag 行号已漂移，请改为 guardFuture( 实际所在行',
    );
  });

  test('弹窗 TextEditingController 不得在 show*Dialog 的 finally 中提前释放', () {
    final bad = <String>[];
    final finallyRe = RegExp(r'finally\s*\{([^}]*)\}', dotAll: true);
    for (final f in sourceFiles) {
      final rel = p.relative(f.path, from: repoRoot).replaceAll('\\', '/');
      final s = f.readAsStringSync();
      if (!s.contains('showDialog') && !s.contains('showPredictiveDialog')) {
        continue;
      }
      for (final m in finallyRe.allMatches(s)) {
        final body = m.group(1)!;
        if (!body.contains('.dispose()')) continue;
        if (!body.contains('controller') && !body.contains('ctrl')) continue;
        final line = s.substring(0, m.start).split('\n').length;
        bad.add('$rel:$line');
      }
    }
    expect(
      bad,
      isEmpty,
      reason:
          '路由 Future 早于退场动画完成，finally 里 dispose controller 会让退场帧访问已释放对象；'
          '请改为 StatefulWidget 弹窗，在 State.dispose 中释放',
    );
  });

  test('library 总行数（主文件 + 全部 part）只减不增，存量预算冻结', () {
    // 存量较大 library 的当前规模预算（行数 = 主文件 + 全部 part）。
    // 只允许继续拆分使其变小；确需增长时必须在评审中说明并同步下调其他部分。
    const budgets = <String, int>{
      'lib/src/widgets/xianyu_glass.dart': 1938,
      'lib/src/watch_link/watch_link_provider.dart': 1894,
      'lib/pages/playlist/playlists_page.dart': 1877,
      'lib/pages/library/library_folder_page.dart': 1876,
      'lib/src/plugin/plugin_engine.dart': 1853,
      'lib/src/download/download_provider.dart': 1742,
      'lib/pages/account/account_page.dart': 1740,
      'lib/pages/cloud/cloud_disk_page.dart': 1693,
      'lib/pages/favorites/favorites_page.dart': 1667,
      'lib/pages/playlist/playlist_import_page.dart': 1622,
      'lib/pages/player/player_page.traditional.dart': 1594,
    };
    // 不在预算表内的 library 硬上限：新增代码不得再造巨型 library。
    const hardCap = 2000;
    final partOfRe = RegExp(
      r'''^\s*part\s+of\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    final totals = <String, int>{};
    for (final f in sourceFiles) {
      final rel = p.relative(f.path, from: repoRoot).replaceAll('\\', '/');
      if (rel.contains('/src/i18n/')) continue;
      final lines = f.readAsLinesSync().length;
      final m = partOfRe.firstMatch(f.readAsStringSync());
      final main = m == null
          ? rel
          : p.posix.normalize(p.posix.join(p.posix.dirname(rel), m.group(1)!));
      totals[main] = (totals[main] ?? 0) + lines;
    }
    final over = <String>[];
    for (final e in totals.entries) {
      final limit = budgets[e.key] ?? hardCap;
      if (e.value > limit) over.add('${e.key} (${e.value} > $limit)');
    }
    expect(
      over,
      isEmpty,
      reason: 'library 规模超预算：请拆成独立 library / 私有 Widget，不要继续加 part',
    );
  });

  test('分层依赖：src/core 仅允许依赖 core 与 rust 桥接，不得反向依赖业务/UI 层', () {
    final bad = <String>[];
    for (final e in importEdges) {
      if (!e.from.startsWith('lib/src/core/')) continue;
      final allowed =
          e.to.startsWith('lib/src/core/') || e.to.startsWith('lib/src/rust/');
      if (!allowed) bad.add('${e.from} -> ${e.to}');
    }
    expect(
      bad,
      isEmpty,
      reason: 'core 是基础层（仅可依赖 core/rust）；本地化、主题、业务能力应由上层注入或上移',
    );
  });

  test('分层依赖：业务域不得反向依赖表现层（pages/widgets/navigation/overlay）', () {
    const presentation = <String>[
      'lib/pages/',
      'lib/src/widgets/',
      'lib/src/navigation/',
      'lib/src/overlay/',
    ];
    bool isPresentation(String rel) => presentation.any(rel.startsWith);
    final bad = <String>[];
    for (final e in importEdges) {
      if (!e.from.startsWith('lib/src/')) continue;
      if (isPresentation(e.from)) continue;
      if (isPresentation(e.to)) bad.add('${e.from} -> ${e.to}');
    }
    expect(
      bad,
      isEmpty,
      reason: 'src 业务域/基础层不得 import 页面、共享组件、导航或浮层；共享状态请下沉到 core/领域层',
    );
  });

  test('分层依赖：src/ui 为纯组件层，仅依赖 core/theme/i18n/rust/ui', () {
    const allowed = <String>[
      'lib/src/ui/',
      'lib/src/core/',
      'lib/src/theme/',
      'lib/src/i18n/',
      'lib/src/rust/',
    ];
    final bad = <String>[];
    for (final e in importEdges) {
      if (!e.from.startsWith('lib/src/ui/')) continue;
      if (!allowed.any(e.to.startsWith)) bad.add('${e.from} -> ${e.to}');
    }
    expect(bad, isEmpty, reason: 'ui 组件层必须保持无业务依赖，业务组件放 src/widgets 或对应页面特性域');
  });

  test('分层依赖：业务域依赖图无环（按 src/<domain> 分组，忽略同组内部引用）', () {
    const presentationGroups = <String>{
      'src/navigation',
      'src/widgets',
      'src/overlay',
    };
    String groupOf(String rel) {
      final parts = rel.split('/');
      return parts.length >= 3 ? '${parts[1]}/${parts[2]}' : 'src';
    }

    final graph = <String, Set<String>>{};
    for (final e in importEdges) {
      if (!e.from.startsWith('lib/src/') || !e.to.startsWith('lib/src/')) {
        continue;
      }
      final from = groupOf(e.from);
      final to = groupOf(e.to);
      if (presentationGroups.contains(from) ||
          presentationGroups.contains(to) ||
          from == to) {
        continue;
      }
      graph.putIfAbsent(from, () => <String>{}).add(to);
    }
    final visiting = <String>{};
    final visited = <String>{};
    final stack = <String>[];
    String? cycle;
    void dfs(String node) {
      if (cycle != null || visited.contains(node)) return;
      if (!visiting.add(node)) {
        cycle = [...stack, node].join(' -> ');
        return;
      }
      stack.add(node);
      for (final next in graph[node] ?? const <String>{}) {
        dfs(next);
        if (cycle != null) break;
      }
      stack.removeLast();
      visiting.remove(node);
      visited.add(node);
    }

    for (final node in graph.keys) {
      dfs(node);
      if (cycle != null) break;
    }
    expect(cycle, isNull, reason: '检测到业务域循环依赖: $cycle');
  });

  test('分层依赖：home 特性域不被其他 src 模块反向依赖', () {
    final bad = <String>[];
    for (final e in importEdges) {
      if (!e.from.startsWith('lib/src/')) continue;
      if (e.from.startsWith('lib/src/home/')) continue;
      if (e.to.startsWith('lib/src/home/')) bad.add('${e.from} -> ${e.to}');
    }
    expect(bad, isEmpty, reason: 'home 是页面特性域，通用能力请放在 analytics/core 等领域模块');
  });

  test('分层依赖：plugin 与 cloud 不反向依赖 player', () {
    final bad = <String>[];
    for (final e in importEdges) {
      final producer =
          e.from.startsWith('lib/src/plugin/') ||
          e.from.startsWith('lib/src/cloud/');
      if (producer && e.to.startsWith('lib/src/player/')) {
        bad.add('${e.from} -> ${e.to}');
      }
    }
    expect(
      bad,
      isEmpty,
      reason: '模型/URL 工具应位于 core，避免 plugin/cloud 与 player 形成循环依赖',
    );
  });

  test('分层依赖：src 模块不得依赖应用入口 root 文件', () {
    const roots = <String>{
      'lib/app.dart',
      'lib/app.ext1.dart',
      'lib/app.ext2.dart',
      'lib/app.widgets.dart',
      'lib/main.dart',
    };
    final bad = <String>[];
    for (final e in importEdges) {
      if (e.from.startsWith('lib/src/') && roots.contains(e.to)) {
        bad.add('${e.from} -> ${e.to}');
      }
    }
    expect(bad, isEmpty, reason: '应用入口/组合根只能单向依赖 src，不得被 src 反向引用');
  });

  test('分层依赖：页面不得直连 Rust API（全部经领域 service/provider）', () {
    final bad = <String>[];
    for (final e in importEdges) {
      if (!e.from.startsWith('lib/pages/')) continue;
      if (e.to.startsWith('lib/src/rust/')) bad.add('${e.from} -> ${e.to}');
    }
    expect(
      bad,
      isEmpty,
      reason: '页面不得直连 src/rust/api.dart，请走对应 service/provider',
    );
  });
}
