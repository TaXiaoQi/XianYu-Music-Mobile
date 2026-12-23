// 鉴权失效熔断 / 失败负缓存（part 拆分自 plugin_engine.dart）。
// 策略实现统一在共享包 plugin_engine_core.dart（PluginEngineCircuit），
// 本文件保留原有顶层常量/函数/Map 名称作薄兼容层。
part of 'plugin_engine.dart';

List<String>? _mobileErrorPatterns(String kind) {
  switch (kind) {
    case 'auth_fail':
      return _coreErrorPatterns('authFail', () => frb.authFailPatterns());
    case 'capability':
      return _coreErrorPatterns('capability', () => frb.capabilityPatterns());
    case 'platform_banned':
      return _coreErrorPatterns(
        'platformBanned',
        () => frb.platformBannedPatterns(),
      );
    case 'deterministic_failure':
      return _coreErrorPatterns(
        'deterministicFailure',
        () => frb.deterministicFailurePatterns(),
      );
    case 'quality_unsupported':
      return _coreErrorPatterns(
        'qualityUnsupported',
        () => frb.qualityUnsupportedPatterns(),
      );
    default:
      return null;
  }
}

final PluginEngineCircuit pluginEngineCircuit = PluginEngineCircuit(
  patternProvider: _mobileErrorPatterns,
);

// Map 为可变单例：PluginEngine 类内 _authBannedUntil/_authFailStreak 别名引用同一对象。
final Map<String, DateTime> pluginAuthBannedUntil =
    pluginEngineCircuit.authBannedUntil;
final Map<String, int> pluginAuthFailStreak =
    pluginEngineCircuit.authFailStreak;

// ==================== TTL 口径单点：Core plugins::failure_ledger ====================
const int pluginFailureLedgerAuthBanThreshold = pluginFailureAuthBanThreshold;
const Duration pluginFailureLedgerAuthBanTtlBase = pluginFailureAuthBanTtlBase;
const Duration pluginFailureLedgerAuthBanTtlMax = pluginFailureAuthBanTtlMax;
const Duration pluginFailureLedgerDeterministicBanTtl =
    pluginFailureDeterministicBanTtl;
const Duration pluginFailureLedgerCapabilityBanTtl =
    pluginFailureCapabilityBanTtl;

Duration pluginFailureAuthBanTtlFor(int streak) =>
    pluginFailureAuthBanTtlForStreak(streak);

String _pluginBanWaitLabel(DateTime until) =>
    pluginEngineCircuit.banWaitLabel(until);

bool _pluginIsAuthFailureMessage(String msg) =>
    pluginEngineCircuit.isAuthFailureMessage(msg);

bool _pluginIsAuthBanned(String pluginId) =>
    pluginEngineCircuit.isAuthBanned(pluginId);

void _pluginMarkAuthFailure(String pluginId, String msg) =>
    pluginEngineCircuit.markAuthFailure(pluginId, msg);

// ==================== 确定性失败 / 能力缺失负缓存 ====================
final Map<String, DateTime> pluginDeterministicBannedUntil =
    pluginEngineCircuit.deterministicBannedUntil;

final Map<String, DateTime> pluginCapabilityBannedUntil =
    pluginEngineCircuit.capabilityBannedUntil;
