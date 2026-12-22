import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_provider.dart';
import '../core/secure_store.dart';

/// 30 天全功能试用 + 一次性买断（不分 Pro）的客户端状态服务。
///
/// - 本地状态存 [SecureStore]（Android Keystore / iOS Keychain / 鸿蒙安全存储）
/// - 在线时调用服务端 `trial_status` 合并最早开始时间与最大时间，防重装/回拨
/// - 已登录时调用 `get_my_entitlements` 刷新买断/赞助权益
class TrialState {
  const TrialState({
    required this.trialStartMs,
    required this.maxSeenMs,
    required this.effectiveNowMs,
    required this.expiresAtMs,
    required this.remainingMs,
    required this.expired,
    required this.clockRollbackSuspected,
    required this.unlocked,
    required this.allPlatform,
  });

  final int trialStartMs;
  final int maxSeenMs;
  final int effectiveNowMs;
  final int expiresAtMs;
  final int remainingMs;
  final bool expired;
  final bool clockRollbackSuspected;
  final bool unlocked;
  final bool allPlatform;

  int get remainingDays {
    if (unlocked || expired || remainingMs <= 0) return 0;
    return (remainingMs + kTrialDayMs - 1) ~/ kTrialDayMs;
  }

  /// 是否允许继续使用客户端：已买断/赞助，或仍在 30 天试用期内。
  bool get usable => unlocked || !expired;
}

const int kTrialDayMs = 24 * 60 * 60 * 1000;
const int kTrialDays = 30;
const int kTrialDurationMs = kTrialDays * kTrialDayMs;
const int kTrialClockRollbackToleranceMs = 5 * 60 * 1000;

TrialState evaluateTrialState({
  required int trialStartMs,
  required int maxSeenMs,
  required int nowMs,
  bool unlocked = false,
  bool allPlatform = false,
}) {
  final safeMaxSeen = max(maxSeenMs, trialStartMs);
  final rollback = nowMs + kTrialClockRollbackToleranceMs < safeMaxSeen;
  final effectiveNow = max(nowMs, safeMaxSeen);
  final expiresAt = trialStartMs + kTrialDurationMs;
  final expired = effectiveNow >= expiresAt;
  final remaining = expired ? 0 : expiresAt - effectiveNow;
  return TrialState(
    trialStartMs: trialStartMs,
    maxSeenMs: safeMaxSeen,
    effectiveNowMs: effectiveNow,
    expiresAtMs: expiresAt,
    remainingMs: remaining,
    expired: expired,
    clockRollbackSuspected: rollback,
    unlocked: unlocked,
    allPlatform: allPlatform,
  );
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

class TrialService {
  TrialService(this._ref);

  final Ref _ref;

  static const _kDeviceId = 'xy_trial_device_id_v1';
  static const _kStartMs = 'xy_trial_start_ms_v1';
  static const _kMaxSeenMs = 'xy_trial_max_seen_ms_v1';
  static const _kUnlocked = 'xy_trial_unlocked_v1';
  static const _kAllPlatform = 'xy_trial_all_platform_v1';

  Future<String> _deviceId() async {
    var id = await SecureStore.read(_kDeviceId);
    if (id != null && id.trim().isNotEmpty) return id.trim();
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    id = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await SecureStore.write(_kDeviceId, id);
    return id;
  }

  Future<int?> _readInt(String key) async {
    final raw = await SecureStore.read(key);
    return raw == null ? null : int.tryParse(raw.trim());
  }

  Future<TrialState> refresh({bool syncServer = true}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    var start = await _readInt(_kStartMs) ?? 0;
    var maxSeen = await _readInt(_kMaxSeenMs) ?? 0;
    if (start <= 0) start = now;
    if (maxSeen < start) maxSeen = start;
    var effectiveNow = now;

    if (syncServer) {
      try {
        final deviceId = await _deviceId();
        final deviceHash = sha256.convert(utf8.encode(deviceId)).toString();
        final data = await _ref.read(authProvider.notifier).requestAction(
          'trial_status',
          {'device_hash': deviceHash},
          fetchTimeoutMs: 10000,
        );
        final sStart = _asInt(data['trial_start_ms']);
        final sMax = _asInt(data['max_seen_ms']);
        final sTime = _asInt(data['server_time_ms']);
        if (sStart != null && sStart > 0) start = min(start, sStart);
        if (sMax != null && sMax > 0) maxSeen = max(maxSeen, sMax);
        if (sTime != null && sTime > 0) effectiveNow = max(sTime, maxSeen);
      } catch (_) {
        // 离线或未配置服务器：使用本地状态兜底
      }
    }

    maxSeen = max(maxSeen, effectiveNow);
    await SecureStore.write(_kStartMs, '$start');
    await SecureStore.write(_kMaxSeenMs, '$maxSeen');

    var unlocked = (await SecureStore.read(_kUnlocked)) == '1';
    var allPlatform = (await SecureStore.read(_kAllPlatform)) == '1';
    if (syncServer) {
      final user = _ref.read(authProvider).user;
      final identity = (user?.ciyuanxiId ?? '').trim();
      if (identity.isNotEmpty) {
        try {
          final data = await _ref.read(authProvider.notifier).requestAction(
            'get_my_entitlements',
            {'ciyuanxi_id': identity},
            fetchTimeoutMs: 10000,
          );
          unlocked = data['unlocked'] == true;
          allPlatform = data['all_platform'] == true;
          await SecureStore.write(_kUnlocked, unlocked ? '1' : '0');
          await SecureStore.write(_kAllPlatform, allPlatform ? '1' : '0');
        } catch (_) {
          // 离线保留上次缓存的权益状态
        }
      }
    }

    return evaluateTrialState(
      trialStartMs: start,
      maxSeenMs: maxSeen,
      nowMs: effectiveNow,
      unlocked: unlocked,
      allPlatform: allPlatform,
    );
  }
}

final trialServiceProvider = Provider<TrialService>(TrialService.new);

/// 页面可直接监听：`ref.watch(trialStateProvider)`。
final trialStateProvider = FutureProvider<TrialState>((ref) async {
  return ref.read(trialServiceProvider).refresh();
});
