// 文件夹范围网盘搜索：只遍历指定文件夹找音频，替代全盘 searchFiles。
//
// 账号在「网盘 → 选择文件夹」里勾选了一个或多个文件夹时，在线播放
// 结果页 / 日推等调用方用本实现代替全盘搜索——完整遍历选定文件夹子
// 树（不设深度/数量/页数上限，大文件夹几千首也会全部扫到），目录间
// 并发（_dirConcurrency），文件名包含关键词（忽略大小写）即收集。
//
// 路径语义与浏览页/选择器一致：进入子目录取「条目 path 非空且异于
// 当前目录时用 path，否则用 id」（覆盖 path 型盘与 id 型盘）。

import 'dart:async';

import 'cloud_provider.dart';
import 'cloud_scan_cache_store.dart';
import 'cloud_types.dart';
import '../core/application_logger.dart';

/// 目录间并发上限：串行逐目录 listDir 在大目录树下是几十上百次网络往返，
/// 是搜索结果页慢的主因；同目录翻页仍串行（cursor 链式依赖）。上限对齐
/// 头部元数据探针并发（4），温和不触发风控。
const int _dirConcurrency = 4;

/// 日推等有预算调用方的短期关键词结果记忆（含 0 命中负结果），避免同一
/// “网盘里不存在的歌手”在一次日推或连续生成中反复触发全盘遍历。
const Duration _keywordMemoTtl = Duration(hours: 1);
const int _keywordMemoMax = 128;
final Map<String, ({List<CloudFile> files, DateTime at})> _keywordMemo = {};

/// 统一的停止判据：外部取消、deadline 到期或有效命中数达到上限。
bool cloudQueryShouldStop({
  required DateTime now,
  DateTime? deadline,
  int resultCount = 0,
  int? maxResults,
  bool Function()? shouldStop,
}) {
  if (shouldStop?.call() ?? false) return true;
  if (deadline != null && !now.isBefore(deadline)) return true;
  return maxResults != null && resultCount >= maxResults;
}

DateTime? _deadlineFromBudget(Duration? budget) =>
    budget == null ? null : DateTime.now().add(budget);

Duration? _remainingBudget(DateTime? deadline) {
  if (deadline == null) return null;
  final ms = deadline.difference(DateTime.now()).inMilliseconds;
  return Duration(milliseconds: ms > 0 ? ms : 1);
}

DateTime? _remainingDeadline(DateTime? deadline) {
  final remaining = _remainingBudget(deadline);
  return remaining == null ? null : DateTime.now().add(remaining);
}

List<CloudFile> _capResults(List<CloudFile> files, int? maxResults) =>
    maxResults != null && files.length > maxResults
    ? files.sublist(0, maxResults)
    : files;

String _memoKey(
  String providerId,
  String accountId,
  List<String> roots,
  String kw,
) => '$providerId|$accountId|${roots.join(',')}|${kw.toLowerCase()}';

List<CloudFile>? _readMemo(String key) {
  final hit = _keywordMemo[key];
  if (hit == null) return null;
  if (DateTime.now().difference(hit.at) >= _keywordMemoTtl) {
    _keywordMemo.remove(key);
    return null;
  }
  return hit.files;
}

void _writeMemo(String key, List<CloudFile> files) {
  _keywordMemo.remove(key);
  while (_keywordMemo.length >= _keywordMemoMax && _keywordMemo.isNotEmpty) {
    _keywordMemo.remove(_keywordMemo.keys.first);
  }
  _keywordMemo[key] = (files: files, at: DateTime.now());
}

/// path 是否落在任一 root 子树内（目录边界：路径前缀 + '/'）。
/// root 本身也命中（filesearch 对目录本身不返回，防御性兜住）。
bool _isUnderRoots(String path, List<String> roots) => roots.any((r) {
  final base = r.endsWith('/') ? r : '$r/';
  return path == r || path.startsWith(base);
});

/// 范围搜索结果：[authoritative] 表示结果已等价于全盘权威搜索（百度
/// filesearch 服务端一次拉全，含按 roots 过滤后的空结果）——调用方据此
/// 跳过后续重复的全盘 searchFiles 请求。[walkedFiles] 为回落 BFS 遍历时
/// 的无关键词全量收集结果（遍历网络成本与关键词过滤完全相同，过滤发生
/// 在本地）——调用方在无既有索引时把它 save 进扫描索引，慢路径一次即
/// 建立索引。
class ScopedSearchOutcome {
  ScopedSearchOutcome(this.files, this.authoritative, [this.walkedFiles]);

  final List<CloudFile> files;
  final bool authoritative;
  final List<CloudFile>? walkedFiles;
}

/// 百度特化：filesearch 服务端全盘检索一次返回（含 path），1 次 API 替代
/// 逐目录 listDir 遍历——几十个目录的树即使并发也要多轮往返，是百度范围
/// 搜索慢的主因。命中按 roots 路径前缀过滤 + 文件名 contains 复核
/// （filesearch 是服务端分词匹配，可能宽于本地 contains）。
/// 失败（OAuth 轨无搜索接口等）返回 null，调用方回落通用遍历。
/// 注意：服务端索引对新建文件有短暂延迟，极新文件可能搜不到（通用遍历无
/// 此差异）。filesearch 无翻页（nextCursor 恒空），一次拉全。
Future<ScopedSearchOutcome?> _scopedSearchAudioBaidu({
  required CloudProvider provider,
  required Map<String, String> cred,
  required List<String> roots,
  required String keyword,
}) async {
  try {
    final all = await provider.searchFiles(cred, keyword.trim());
    final kw = keyword.trim().toLowerCase();
    return ScopedSearchOutcome(
      all.files
          .where(
            (f) =>
                !f.isDir &&
                f.isAudio &&
                f.name.toLowerCase().contains(kw) &&
                f.path != null &&
                _isUnderRoots(f.path!, roots),
          )
          .toList(),
      true,
    );
  } catch (e) {
    final msg = e.toString();
    // 网络类失败（频控/断网）不回落 BFS：几十次 listDir 连击会加重百度
    // 风控（实测连播同域名播放直链一起打到 403/连接重置），风控期返回
    // 空结果；仅业务不支持（OAuth 轨无搜索接口）回落通用遍历。
    if (!msg.contains('OAuth') && !msg.contains('不支持')) {
      AppLog.warn(
        'cloud',
        '[scopedSearch] ${provider.id} filesearch 失败(网络/风控?)，返回空: $msg',
      );
      return ScopedSearchOutcome(const [], true);
    }
    AppLog.debug(
      'cloud',
      '[scopedSearch] ${provider.id} filesearch 不支持，回落遍历: $msg',
    );
    return null;
  }
}

/// 缓存索引条目的本地关键词过滤（与搜索链路判据一致：非目录、音频、
/// 文件名 contains 忽略大小写）。供搜索 cache-first 与慢路径回填后过滤。
List<CloudFile> filterCachedAudio(List<CloudFile> files, String keyword) {
  final kw = keyword.trim().toLowerCase();
  if (kw.isEmpty) return const [];
  return files
      .where((f) => !f.isDir && f.isAudio && f.name.toLowerCase().contains(kw))
      .toList();
}

/// 在 [roots] 指定的文件夹范围内搜索文件名含 [keyword] 的音频。
/// 同 id 只留一条（目录间并发遍历，结果顺序不定）；网络异常的子文件夹跳过。
Future<ScopedSearchOutcome> scopedSearchAudioDetailed({
  required CloudProvider provider,
  required Map<String, String> cred,
  required List<String> roots,
  required String keyword,
  Duration? totalBudget,
  bool Function()? shouldStop,
  int? maxResults,
}) async {
  if (keyword.trim().isEmpty) {
    return ScopedSearchOutcome(const [], false);
  }
  if (provider.id == 'baidu') {
    final viaApi = await _scopedSearchAudioBaidu(
      provider: provider,
      cred: cred,
      roots: roots,
      keyword: keyword,
    );
    if (viaApi != null) return viaApi;
    // 回落通用遍历
  }
  // 回落 BFS 无关键词全量收集（遍历网络成本与关键词过滤相同），本地
  // 过滤出命中；全量结果经 walkedFiles 带回给调用方建立扫描索引。
  final outcome = await _walkAudioDirs(
    provider: provider,
    cred: cred,
    roots: roots,
    keyword: null,
    deadline: _deadlineFromBudget(totalBudget),
    shouldStop: shouldStop,
    maxResults: null,
  );
  return ScopedSearchOutcome(
    _capResults(filterCachedAudio(outcome.files, keyword), maxResults),
    false,
    outcome.files,
  );
}

/// scopedSearchAudioDetailed 的薄包装（日推等只需结果列表的调用方）。
Future<List<CloudFile>> scopedSearchAudio({
  required CloudProvider provider,
  required Map<String, String> cred,
  required List<String> roots,
  required String keyword,
  Duration? totalBudget,
  bool Function()? shouldStop,
  int? maxResults,
}) async => (await scopedSearchAudioDetailed(
  provider: provider,
  cred: cred,
  roots: roots,
  keyword: keyword,
  totalBudget: totalBudget,
  shouldStop: shouldStop,
  maxResults: maxResults,
)).files;

/// 网盘页全量音频列举：遍历 [selectedRoots]（空 = 从全盘根目录起）收集
/// 全部音频文件，无关键词过滤；BFS/并发/容错语义与 scopedSearchAudio 一致。
/// 一个文件都没拿到且有目录失败时抛错（带末次错误），避免「静默 0 首」。
Future<List<CloudFile>> cloudListAllAudio({
  required CloudProvider provider,
  required Map<String, String> cred,
  required List<String> selectedRoots,
  Duration? totalBudget,
  bool Function()? shouldStop,
  int? maxResults,
}) async {
  final deadline = _deadlineFromBudget(totalBudget);
  final outcome = await _walkAudioDirs(
    provider: provider,
    cred: cred,
    roots: selectedRoots.isNotEmpty ? selectedRoots : [provider.rootPath],
    keyword: null,
    deadline: deadline,
    shouldStop: shouldStop,
    maxResults: maxResults,
  );
  final stoppedEarly = cloudQueryShouldStop(
    now: DateTime.now(),
    deadline: deadline,
    resultCount: outcome.files.length,
    maxResults: maxResults,
    shouldStop: shouldStop,
  );
  if (!stoppedEarly && outcome.files.isEmpty && outcome.failedDirs > 0) {
    throw StateError('遍历目录失败 ${outcome.failedDirs} 个：${outcome.lastError}');
  }
  return outcome.files;
}

/// 目录树 BFS 遍历收集音频：[keyword] 为空时全量收集（网盘页），
/// 否则按文件名 contains 过滤（忽略大小写，scope 搜索）。
/// 返回收集结果与失败目录统计：全量场景「一个文件都没有且有目录失败」
/// 时上层据此抛错给出可见提示，而不是静默展示 0 首。
class WalkOutcome {
  WalkOutcome(this.files, this.failedDirs, this.lastError);

  final List<CloudFile> files;
  final int failedDirs;
  final String lastError;
}

Future<WalkOutcome> _walkAudioDirs({
  required CloudProvider provider,
  required Map<String, String> cred,
  required List<String> roots,
  String? keyword,
  DateTime? deadline,
  bool Function()? shouldStop,
  int? maxResults,
}) async {
  final kw = keyword?.trim().toLowerCase() ?? '';
  final seen = <String>{};
  // 目录去重：同一目录可能以不同父目录/别名/镜像路径出现，避免重复扫描
  // 或（极端情况下）父子路径环导致 BFS 无法收敛
  final seenDirs = <String>{...roots};
  final out = <CloudFile>[];
  final queue = <String>[...roots];
  var active = 0;
  var failedDirs = 0;
  var lastError = '';
  // 并发上限：百度（网页 API 高频触发风控，连带播放直链 403）、
  // 阿里（v2/file/list 对并发连击限流）收紧到 2，其余 4。
  final dirConcurrency = (provider.id == 'baidu' || provider.id == 'aliyun')
      ? 2
      : _dirConcurrency;
  // 自适应并发：起步 1（与文件夹浏览串行同节奏——串行从未被拦），
  // 连续 4 个目录成功才 +1 档提速；任一目录失败立即退回 1 并退避重试。
  var currentLimit = 1;
  var successStreak = 0;
  bool isStopped() => cloudQueryShouldStop(
    now: DateTime.now(),
    deadline: deadline,
    resultCount: out.length,
    maxResults: maxResults,
    shouldStop: shouldStop,
  );

  // 单个目录：整页拉完（翻页串行），发现的子目录入共享队列；返回是否成功
  Future<bool> scanDir(String cur) async {
    String? cursor; // 首页为 null，有 nextCursor 才翻页
    while (true) {
      if (isStopped()) return false;
      CloudListResult r;
      try {
        r = await provider.listDir(cred, cur, cursor: cursor);
      } catch (e) {
        if (isStopped()) return false;
        // 退避切片检查预算/取消，临近截止或 shouldStop 时立即退出不死睡 900ms
        final retryAt = DateTime.now().add(const Duration(milliseconds: 900));
        while (DateTime.now().isBefore(retryAt)) {
          if (isStopped()) return false;
          final left = retryAt.difference(DateTime.now()).inMilliseconds;
          await Future<void>.delayed(
            Duration(milliseconds: left > 60 ? 60 : (left > 0 ? left : 1)),
          );
        }
        if (isStopped()) return false;
        try {
          r = await provider.listDir(cred, cur, cursor: cursor);
        } catch (e2) {
          if (isStopped()) return false;
          // 与桌面端 walkAudio 日志对齐：失败目录留痕便于诊断遍历断链
          failedDirs += 1;
          lastError = '$e2';
          AppLog.warn(
            'cloud',
            '[walkAudio] ${provider.id} 列目录失败 dir=$cur cursor=$cursor: $e2',
          );
          return false;
        }
      }
      var hits = 0;
      for (final f in r.files) {
        if (isStopped()) break;
        if (f.isDir) {
          final next = (f.path != null && f.path!.isNotEmpty && f.path != cur)
              ? f.path!
              : f.id;
          if (seenDirs.add(next)) queue.add(next);
        } else if (f.isAudio &&
            (kw.isEmpty || f.name.toLowerCase().contains(kw)) &&
            seen.add(f.id)) {
          out.add(f);
          hits++;
        }
      }
      AppLog.debug(
        'cloud',
        '[walkAudio] ${provider.id} dir=$cur cursor=$cursor files=${r.files.length} hits=$hits next=${r.nextCursor}',
      );
      cursor = r.nextCursor;
      if (cursor == null || cursor.isEmpty) break;
    }
    return true;
  }

  final done = Completer<void>();
  void pump() {
    final stop = isStopped();
    if (stop) queue.clear();
    if (active == 0 && (stop || queue.isEmpty)) {
      if (!done.isCompleted) done.complete();
      return;
    }
    while (!stop && active < currentLimit && queue.isNotEmpty) {
      final dir = queue.removeAt(0);
      active++;
      scanDir(dir)
          .then((ok) {
            if (ok) {
              successStreak++;
              // 连续成功 4 个目录提一档并发，直到该盘上限
              if (successStreak >= 4 && currentLimit < dirConcurrency) {
                successStreak = 0;
                currentLimit += 1;
              }
            } else {
              // 一失败立即退回串行节奏（文件夹浏览同款），成功后再逐步恢复
              successStreak = 0;
              currentLimit = 1;
            }
          })
          .whenComplete(() {
            active--;
            pump();
          });
    }
  }

  pump();
  await done.future;
  return WalkOutcome(out, failedDirs, lastError);
}

/// 网盘关键词搜索统一入口（搜索结果页 / 日推共用）：
/// 先查 24h 全量扫描索引缓存（网盘页与搜索慢路径共用）——命中 ≥1 条直接
/// 本地过滤返回（毫秒级）；0 命中照旧走网络（0 命中可能是缓存没收录新
/// 上传的文件，不能只信缓存）。
/// 已选文件夹 → 优先只遍历选定范围（快）；范围内无命中则自动扩大到
/// 全盘（搜索是全局动作，勾选范围只是加速——勾选的文件夹未必包含
/// 目标文件）。未选目录 → 先盘侧搜索（快且支持翻页），接口变更/限流
/// ——如迅雷「无效的文件过滤器」——则回退根目录全盘遍历；该慢路径改
/// 无关键词全量收集并把结果 save 进扫描索引，之后搜索全部走 cache-first。
/// [allowWalkFallback] 为 false 时（日推等有严格预算的调用方）只走盘侧
/// 搜索/选定范围，失败或无命中直接返回空，不发起全盘遍历。
Future<List<CloudFile>> cloudKeywordSearchAudio({
  required CloudProvider provider,
  required Map<String, String> cred,
  required String accountId,
  required List<String> selectedRoots,
  required String keyword,
  required CloudScanCacheStore scanCacheStore,
  Duration? totalBudget,
  bool Function()? shouldStop,
  int? maxResults,
  bool allowWalkFallback = true,
}) async {
  final kw = keyword.trim();
  if (kw.isEmpty) return const [];
  final budgeted =
      totalBudget != null || shouldStop != null || maxResults != null;
  final deadline = _deadlineFromBudget(totalBudget);
  final memoKey = _memoKey(provider.id, accountId, selectedRoots, kw);
  bool stopped() => cloudQueryShouldStop(
    now: DateTime.now(),
    deadline: deadline,
    shouldStop: shouldStop,
  );
  AppLog.debug(
    'cloud',
    '[scopedSearch] ${provider.id} kw=$kw selectedRoots=$selectedRoots',
  );
  // cache-first：索引命中 ≥1 条直接返回
  final cached = await scanCacheStore.loadFresh(provider.id, accountId);
  if (cached != null) {
    final hits = filterCachedAudio(cached.files, kw);
    if (hits.isNotEmpty) return _capResults(hits, maxResults);
    // 有明确预算的调用方信任新鲜 24h 索引的 0 命中：不再为“盘里没有的歌手”
    // 扩大全盘重扫，并写入短期负缓存（默认无预算调用方行为不变）。
    if (budgeted && !stopped()) {
      const empty = <CloudFile>[];
      _writeMemo(memoKey, empty);
      return empty;
    }
  }
  if (budgeted) {
    final memo = _readMemo(memoKey);
    if (memo != null) return _capResults(memo, maxResults);
  }
  var authoritative = false;
  if (selectedRoots.isNotEmpty) {
    if (stopped()) return const [];
    var scopedFuture = scopedSearchAudioDetailed(
      provider: provider,
      cred: cred,
      roots: selectedRoots,
      keyword: kw,
      totalBudget: _remainingBudget(deadline),
      shouldStop: shouldStop,
      maxResults: maxResults,
    );
    final scopedBudget = _remainingBudget(deadline);
    if (scopedBudget != null) {
      scopedFuture = scopedFuture.timeout(
        scopedBudget,
        onTimeout: () => ScopedSearchOutcome(const [], false),
      );
    }
    final scoped = await scopedFuture;
    authoritative = scoped.authoritative;
    // 范围 BFS 遍历（authoritative=false 即发生了遍历）：无既有索引时把
    // 全量收集结果 save 进扫描索引——本次遍历的网络成本已经花掉，存下
    // 来之后 24h 内搜索全部毫秒级。已有索引时 0 命中才会走到这，此时不
    // 强刷（0 命中是关键词没命中，索引本身有效）。
    final walked = scoped.walkedFiles;
    if (!authoritative &&
        cached == null &&
        walked != null &&
        walked.isNotEmpty &&
        !stopped()) {
      await scanCacheStore.save(provider.id, accountId, walked);
    }
    if (scoped.files.isNotEmpty) {
      final out = _capResults(scoped.files, maxResults);
      if (budgeted) _writeMemo(memoKey, out);
      return out;
    }
    if (allowWalkFallback) {
      AppLog.debug('cloud', '[scopedSearch] ${provider.id} 范围内无命中，扩大到全盘遍历');
    }
  }
  // 预算/取消后不再发起盘侧 searchFiles 或全盘 BFS。
  if (stopped()) {
    if (budgeted) _writeMemo(memoKey, const []);
    return const [];
  }
  // authoritative（百度 filesearch 已一次拉全）0 命中时全盘结果同样为
  // 空，跳过重复的盘侧搜索请求。
  if (!authoritative || selectedRoots.isEmpty) {
    try {
      var searchFuture = provider.searchFiles(cred, kw);
      final remaining = _remainingBudget(deadline);
      if (remaining != null) {
        searchFuture = searchFuture.timeout(remaining);
      }
      final res = await searchFuture;
      final hits = res.files.where((f) => !f.isDir && f.isAudio).toList();
      if (hits.isNotEmpty) {
        final out = _capResults(hits, maxResults);
        if (budgeted) _writeMemo(memoKey, out);
        return out;
      }
    } catch (e) {
      AppLog.warn(
        'cloud',
        allowWalkFallback
            ? '${provider.id} 盘侧搜索失败，回退全盘遍历: $e'
            : '${provider.id} 盘侧搜索失败，跳过全盘遍历: $e',
      );
    }
  }
  if (!allowWalkFallback) {
    if (budgeted) _writeMemo(memoKey, const []);
    return const [];
  }
  if (stopped()) {
    if (budgeted) _writeMemo(memoKey, const []);
    return const [];
  }
  // 带 maxResults 的预算调用直接按关键词计数触发命中即停 BFS（非匹配音频
  // 不消耗额度）；默认 maxResults=null 保持原无关键词全量收集并回填索引。
  List<CloudFile> filtered;
  var canSaveFullIndex = false;
  List<CloudFile> full = const [];
  if (maxResults != null) {
    try {
      final walk = await _walkAudioDirs(
        provider: provider,
        cred: cred,
        roots: [provider.rootPath],
        keyword: kw,
        deadline: _remainingDeadline(deadline),
        shouldStop: shouldStop,
        maxResults: maxResults,
      );
      filtered = walk.files;
    } catch (e) {
      AppLog.debug('cloud', '[scopedSearch] 受限遍历提前结束: $e');
      filtered = const [];
    }
  } else {
    full = await cloudListAllAudio(
      provider: provider,
      cred: cred,
      selectedRoots: const [],
      totalBudget: _remainingBudget(deadline),
      shouldStop: shouldStop,
    );
    canSaveFullIndex = !stopped();
    filtered = _capResults(filterCachedAudio(full, kw), maxResults);
  }
  // 只有完整走完目录树才回填 24h 全量索引，避免半截遍历被当成全量缓存。
  if (canSaveFullIndex) {
    await scanCacheStore.save(provider.id, accountId, full);
  }
  if (budgeted) _writeMemo(memoKey, filtered);
  return filtered;
}
