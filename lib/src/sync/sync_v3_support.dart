/// Sync V3 移动端共享状态持久化：统一设备 ID、cursor/rev/outbox JSON 与快照。
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_client_shared/sync_v3.dart';
import 'package:xianyu_client_shared/sync_v3_engine.dart';

import '../auth/auth_provider.dart';
import '../core/application_logger.dart';
import 'sync_v3_rules.dart';

const syncV3StateKey = 'sync_v3_state_v1';
const syncV3DeviceKey = 'sync_v3_device_id';
const _syncV3ClockKey = 'sync_v3_record_clock_v1';

class SyncV3Support {
  SyncV3Support({
    required this.prefs,
    required this.deviceId,
    required this.state,
    required this.lastRemoteMs,
  });

  final SharedPreferences prefs;
  final String deviceId;
  SyncV3LocalState state;

  /// `domain\u001frecordId` → 最近一次拉到或推送成功确认的本地时刻。
  final Map<String, int> lastRemoteMs;

  static Future<SyncV3Support> load() async {
    final prefs = await SharedPreferences.getInstance();
    final deviceId = await _ensureDeviceId(prefs);
    SyncV3LocalState state;
    Map<String, int> clock;
    try {
      state = SyncV3LocalState.fromJson(
        tryDecodeJson(prefs.getString(syncV3StateKey)),
      );
      clock = intMapFromJson(tryDecodeJson(prefs.getString(_syncV3ClockKey)));
    } catch (e) {
      AppLog.warn('sync', 'v3 本地状态解析失败，已按空状态继续: $e');
      state = SyncV3LocalState();
      clock = <String, int>{};
    }
    return SyncV3Support(
      prefs: prefs,
      deviceId: deviceId,
      state: state,
      lastRemoteMs: clock,
    );
  }

  static Future<String> _ensureDeviceId(SharedPreferences prefs) async {
    final existing = prefs.getString(syncV3DeviceKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final rand = Random.secure();
    final raw = List<int>.generate(16, (_) => rand.nextInt(256));
    final hash = md5
        .convert(utf8.encode(base64Encode(raw)))
        .toString()
        .substring(0, 24);
    final id = 'mob_$hash';
    await prefs.setString(syncV3DeviceKey, id);
    return id;
  }

  String clockKey(String domain, String recordId) =>
      SyncV3LocalState.revKey(domain, recordId);

  int lastRemoteOf(String domain, String recordId) =>
      lastRemoteMs[clockKey(domain, recordId)] ?? 0;

  void touchRemote(String domain, String recordId, [int? at]) {
    final now = at ?? DateTime.now().millisecondsSinceEpoch;
    final key = clockKey(domain, recordId);
    if (now > (lastRemoteMs[key] ?? 0)) lastRemoteMs[key] = now;
  }

  SyncV3Engine createEngine(Ref ref, String userId) => SyncV3Engine(
    state: state,
    request: (action, body) async {
      final merged = <String, Object?>{'user_id': userId, ...body};
      return ref
          .read(authProvider.notifier)
          .requestAction(action, merged, fetchTimeoutMs: 15000);
    },
  );

  Future<void> save() async {
    await prefs.setString(syncV3StateKey, jsonEncode(state.toJson()));
    await prefs.setString(_syncV3ClockKey, jsonEncode(lastRemoteMs));
  }

  /// 替换 outbox（冲突放弃本地旧 mutation 用），保留 cursors/rev。
  void replaceOutbox(Iterable<SyncV3Mutation> keep) {
    final box = SyncV3Outbox();
    for (final m in keep) {
      box.enqueue(m);
    }
    state = SyncV3LocalState(
      cursors: Map<String, int>.from(state.cursors),
      recordRevs: Map<String, int>.from(state.recordRevs),
      outbox: box,
    );
  }

  String snapshotKey(String domain) => domain == SyncV3Domain.favorites
      ? 'sync_v3_favorites_snapshot_v1'
      : 'sync_v3_${domain}_snapshot_v1';

  Future<Map<String, String>> readSnapshot(String domain) async {
    try {
      final decoded = tryDecodeJson(prefs.getString(snapshotKey(domain)));
      return stringMapFromJson(decoded);
    } catch (e) {
      AppLog.warn('sync', '读取 v3 快照失败($domain): $e');
      return <String, String>{};
    }
  }

  Future<void> writeSnapshot(
    String domain,
    Map<String, String> snapshot,
  ) async {
    try {
      await prefs.setString(snapshotKey(domain), jsonEncode(snapshot));
    } catch (e) {
      AppLog.warn('sync', '保存 v3 快照失败($domain): $e');
    }
  }
}
