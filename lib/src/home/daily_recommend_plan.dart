/// 日推搜索任务规划与预算判断（纯 Dart，便于脱离插件/网络单测）。
library;

class DailyPlatformTaskPlan {
  final String query;
  final List<String> platforms;

  const DailyPlatformTaskPlan(this.query, this.platforms);
}

/// 将关键词按轮转方式各绑定 1~platformsPerTask 个平台：
/// - 跨关键词均匀覆盖所有平台，不再每个关键词串行扫全部 sourceKeys；
/// - 同一任务内平台不重复，且按 `(platform, query)` 去重；
/// - 最多产出 [maxTasks] 个关键词任务。
List<DailyPlatformTaskPlan> planDailyPlatformTasks({
  required List<String> queries,
  required List<String> platforms,
  int maxTasks = 11,
  int platformsPerTask = 2,
}) {
  final uniqueQueries = <String>[];
  final seenQueries = <String>{};
  for (final raw in queries) {
    final q = raw.trim();
    if (q.isNotEmpty && seenQueries.add(q)) uniqueQueries.add(q);
  }
  final uniquePlatforms = <String>[];
  final seenPlatforms = <String>{};
  for (final raw in platforms) {
    final p = raw.trim();
    if (p.isNotEmpty && seenPlatforms.add(p)) uniquePlatforms.add(p);
  }
  if (maxTasks <= 0 || uniqueQueries.isEmpty) return const [];

  final plans = <DailyPlatformTaskPlan>[];
  final seenPairs = <String>{};
  var cursor = 0;
  final wantPerTask = platformsPerTask.clamp(1, 2);
  final stride = uniquePlatforms.length < 2
      ? 1
      : (uniquePlatforms.length ~/ 2).clamp(1, uniquePlatforms.length - 1);

  for (final q in uniqueQueries.take(maxTasks)) {
    if (uniquePlatforms.isEmpty) {
      plans.add(DailyPlatformTaskPlan(q, const []));
      continue;
    }
    final chosen = <String>[];
    for (
      var k = 0;
      k < wantPerTask && chosen.length < uniquePlatforms.length;
      k++
    ) {
      final index = k == 0
          ? cursor % uniquePlatforms.length
          : (cursor + stride) % uniquePlatforms.length;
      final p = uniquePlatforms[index];
      if (!chosen.contains(p) && seenPairs.add('$p\u0000$q')) {
        chosen.add(p);
      }
    }
    cursor++;
    plans.add(DailyPlatformTaskPlan(q, chosen));
  }
  return plans;
}

DateTime dailyBudgetDeadline(Duration budget, [DateTime? now]) =>
    (now ?? DateTime.now()).add(budget);

bool dailyBudgetExpired(DateTime deadline, [DateTime? now]) =>
    !(now ?? DateTime.now()).isBefore(deadline);

/// 日推候选收集阶段预算常量（纯 Dart，便于单测断言）。
///
/// 候选收集不再做阻塞式插件探活：插件搜索成功即视为可用；网盘收集与
/// 插件搜索并行启动（网盘约 3s），整段收集再套一层 10s 硬兜底，到点用
/// 已收到的候选继续打分（0 条返回空列表，不回退本地算法）。
const Duration dailySearchSoftBudget = Duration(seconds: 8);
const Duration dailySingleSourceSearchTimeout = Duration(seconds: 5);
const Duration dailyMfSearchTimeout = Duration(seconds: 6);
const Duration dailyCloudTotalBudget = Duration(seconds: 3);
const Duration dailyCloudKeywordBudget = Duration(seconds: 3);
const Duration dailyCollectionHardBudget = Duration(seconds: 10);
const int dailySearchConcurrency = 8;

/// 限流 worker 池 + 全局软截止：到期停止领新任务并立即返回已完成结果快照，
/// 在飞任务晚到也不会再写入返回列表，异常任务不影响其他已完成结果。
Future<List<T>> runDailySoftBudgetPool<T>({
  required int taskCount,
  required Future<T?> Function(int index) runTask,
  required int concurrency,
  required Duration budget,
}) async {
  if (taskCount <= 0 || concurrency <= 0) return const [];
  final results = <T>[];
  var cursor = 0;
  var accepting = true;
  final deadline = dailyBudgetDeadline(budget);
  Future<void> worker() async {
    while (accepting && cursor < taskCount) {
      if (dailyBudgetExpired(deadline)) break;
      final index = cursor++;
      try {
        final value = await runTask(index);
        if (accepting && value != null) results.add(value);
      } catch (_) {
        // 单任务失败不拖垮软截止汇总。
      }
    }
  }

  final workerCount = concurrency < taskCount ? concurrency : taskCount;
  final workersDone = Future.wait([
    for (var i = 0; i < workerCount; i++) worker(),
  ]);
  final leftMs = deadline.difference(DateTime.now()).inMilliseconds;
  await Future.any([
    workersDone,
    Future<void>.delayed(Duration(milliseconds: leftMs > 0 ? leftMs : 0)),
  ]);
  accepting = false;
  return List<T>.unmodifiable(results);
}

int _releaseNumToSeconds(int n) {
  if (n <= 0) return 0;
  if (n > 100000000000) return n ~/ 1000;
  if (n >= 1900 && n <= 2100) {
    return DateTime.utc(n).millisecondsSinceEpoch ~/ 1000;
  }
  if (n >= 946684800) return n;
  return 0;
}

int _parseReleaseString(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return 0;
  final n = int.tryParse(s);
  if (n != null) return _releaseNumToSeconds(n);
  final m = RegExp(r'(\d{4})[年\-/.](\d{1,2})[月\-/.](\d{1,2})').firstMatch(s);
  if (m == null) return 0;
  final y = int.tryParse(m.group(1) ?? '') ?? 0;
  final mo = int.tryParse(m.group(2) ?? '') ?? 0;
  final d = int.tryParse(m.group(3) ?? '') ?? 0;
  if (y < 1900 || y > 2100 || mo < 1 || mo > 12 || d < 1 || d > 31) return 0;
  return DateTime.utc(y, mo, d).millisecondsSinceEpoch ~/ 1000;
}

/// 从插件候选原始条目提取发行时间（UTC epoch 秒），字段兼容 MusicFree / LX 等来源；
/// 纯 Dart 无依赖（不使用裸 JSON 强转），拿不到返回 0，由服务端回退目录时间。
int extractReleaseTimestampSeconds(Iterable<Object?> sources) {
  const keys = <String>[
    'publishTime',
    'publish_time',
    'releaseDate',
    'release_date',
    'releaseTime',
    'release_time',
    'release_ts',
    'date',
    'year',
  ];
  for (final src in sources) {
    if (src is! Map) {
      continue;
    }
    for (final k in keys) {
      final v = src[k];
      final ts = v is num
          ? _releaseNumToSeconds(v.toInt())
          : (v is String ? _parseReleaseString(v) : 0);
      if (ts > 0) return ts;
    }
  }
  return 0;
}
