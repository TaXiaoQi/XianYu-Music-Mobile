import 'dart:async';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/application_logger.dart';
import '../core/settings.dart';
import 'account_api.dart';

// ==================== 设置分节时间戳账本（对齐桌面端 sectionChangeTracker） ====================
//
// 设置分节 LWW 账本（对齐桌面端 sectionChangeTracker），三层模型：
//   - 公共层 settings_common.json：kCommonSettingKeys 逐字段 LWW（账本
//     xianyu_common_ts_v1，键为 canonical 字段名）；
//   - 平台层 settings_mobile.json：移动端特有分节（扁平字段 + audio +
//     mobileExtras，账本 xianyu_settings_section_ts_v1）；
//   - 设备本地字段不参与同步。
//
// 设置按分节做 LWW（新者优先）：本端 patch 过的
// 分节记为「本地较新」，上传时账本以 __sectionTs__ 随载荷带到云端；下载时逐分节
// 对比时间戳，云端较新的分节才落地本地，避免旧端全量上传反向覆盖他端新改的设置。
// 云端下载合并与整机恢复走 SettingsStore.save（不经 [markSettingsSectionsChanged]），
// 不会把云端值误标成本地变更。

const String _settingsSectionTsKey = 'xianyu_settings_section_ts_v1';

const String _commonSectionTsKey = 'xianyu_common_ts_v1';

/// 云端快照里的分节时间戳账本（宽松清洗，非法条目丢弃）
Map<String, int>? sanitizeSectionTs(Object? candidate) {
  if (candidate is! Map) return null;
  final table = <String, int>{};
  candidate.forEach((key, value) {
    if (key is String && key.isNotEmpty && value is num && value > 0) {
      table[key] = value.toInt();
    }
  });
  return table.isEmpty ? null : table;
}

Future<Map<String, int>> readSettingsSectionTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_settingsSectionTsKey);
  // 必须返回可变 map：writeSettingsSectionTs / markSettingsSectionsChanged
  // 会原地写入，const {} 会让首次写账本抛
  // "Unsupported operation: Cannot modify unmodifiable map"（移动端设置
  // 上传因此永久失败，用户反馈 bin283543：PC 上传设置后移动端卡上传）
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeSectionTs(jsonDecode(raw)) ?? <String, int>{};
  } catch (_) {
    return <String, int>{};
  }
}

/// 分节打点防抖：每次设置变更都会打点（SettingsStore.update），高频变更
/// （拖滑条/批量恢复）下逐次「读表-改-写表」×2 造成大量 prefs IO 且并发
/// 调用存在读改写竞态。改为 pending 集合合并 + 250ms 尾随落账；同步流程
/// 读账本前须先 [flushPendingSectionMarks]。
final Map<String, int> _pendingCommonSectionMarks = {};

final Map<String, int> _pendingPlatformSectionMarks = {};

Timer? _sectionMarkFlushTimer;

/// 记录分节本地变更（同一批 keys 共用同一时间戳）；keys 为空时不动账本。
/// 公共字段（canonical 键）路由到公共层账本，其余写平台层账本。
/// 实际落账由 [flushPendingSectionMarks] 合并执行（250ms 尾随防抖）。
void markSettingsSectionsChanged(Iterable<String> keys, {int? at}) {
  final ts = at ?? DateTime.now().millisecondsSinceEpoch;
  var scheduled = false;
  for (final k in keys) {
    if (k.isEmpty) continue;
    if (isCommonSettingKey(k)) {
      _pendingCommonSectionMarks[k] = ts;
    } else {
      _pendingPlatformSectionMarks[k] = ts;
    }
    scheduled = true;
  }
  if (!scheduled) return;
  _sectionMarkFlushTimer ??= Timer(const Duration(milliseconds: 250), () {
    unawaited(
      guardFuture(
        flushPendingSectionMarks(),
        tag: 'lib/src/auth/account_api.settings_sync.sections.dart:82',
      ),
    );
  });
}

/// 把 pending 打点合并落账（同步流程读账本前调用；返回完成即账本最新）。
Future<void> flushPendingSectionMarks() async {
  _sectionMarkFlushTimer?.cancel();
  _sectionMarkFlushTimer = null;
  if (_pendingCommonSectionMarks.isEmpty &&
      _pendingPlatformSectionMarks.isEmpty) {
    return;
  }
  final common = Map<String, int>.from(_pendingCommonSectionMarks);
  final platform = Map<String, int>.from(_pendingPlatformSectionMarks);
  _pendingCommonSectionMarks.clear();
  _pendingPlatformSectionMarks.clear();
  if (common.isNotEmpty) {
    final commonTable = Map<String, int>.from(await readCommonSectionTs());
    commonTable.addAll(common);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_commonSectionTsKey, jsonEncode(commonTable));
  }
  if (platform.isEmpty) return;
  final table = Map<String, int>.from(await readSettingsSectionTs());
  table.addAll(platform);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_settingsSectionTsKey, jsonEncode(table));
}

/// 公共层账本（canonical 字段 → 最近一次本端变更/采纳时刻）
Future<Map<String, int>> readCommonSectionTs() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_commonSectionTsKey);
  if (raw == null || raw.isEmpty) return <String, int>{};
  try {
    return sanitizeSectionTs(jsonDecode(raw)) ?? <String, int>{};
  } catch (_) {
    return <String, int>{};
  }
}

Future<void> writeCommonSectionTs(Map<String, int> table) async {
  if (table.isEmpty) return;
  final merged = Map<String, int>.from(await readCommonSectionTs());
  table.forEach((key, value) {
    if (key.isNotEmpty && value >= 0) merged[key] = value;
  });
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_commonSectionTsKey, jsonEncode(merged));
}

/// 按映射写入分节时间戳（合并语义，用于同步后对齐账本）；非法值忽略
Future<void> writeSettingsSectionTs(Map<String, int> table) async {
  if (table.isEmpty) return;
  final merged = Map<String, int>.from(await readSettingsSectionTs());
  table.forEach((key, value) {
    if (key.isNotEmpty && value >= 0) merged[key] = value;
  });
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_settingsSectionTsKey, jsonEncode(merged));
}

/// 全分节时间戳（本端时刻），用于「保留本地」整体上传前对齐账本
Future<Map<String, int>> buildFullSettingsSectionTs(
  AppSettings settings, {
  int? at,
}) async {
  final ts = at ?? DateTime.now().millisecondsSinceEpoch;
  return {for (final key in settingsToSyncMap(settings).keys) key: ts};
}

/// 对比两次设置快照，返回实际变更的同步分节（供本地变更打点）。
/// 嵌套 map 分节（audio）按内容深比较，避免 Dart map 引用相等导致误打点。
List<String> changedSyncableSettingKeys(AppSettings prev, AppSettings next) {
  final a = settingsToSyncMap(prev);
  final b = settingsToSyncMap(next);
  bool sameValue(Object? x, Object? y) =>
      x is Map && y is Map ? jsonEncode(x) == jsonEncode(y) : x == y;
  return [
    for (final entry in a.entries)
      if (!sameValue(b[entry.key], entry.value)) entry.key,
  ];
}
