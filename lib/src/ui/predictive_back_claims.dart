import 'package:flutter/services.dart';

/// 预测返回认领协调（纯静态表，无路由依赖，避免循环 import）。
///
/// 背景：SDK `WidgetsBinding._handleStartBackGesture` 正序遍历 `_observers`
/// 并把所有返回 true 的 observer 全部放进 `_backGestureObservers`，之后把
/// update / commit / cancel 广播给所有人——并不是先到先得。
/// 因此各真实 owner（路由 detector / tab 切换容器）在认领时登记到 [_owners]，
/// 并预登记 start 资格闭包到 [_candidates]，供注册更早的兜底认领器在 start
/// 阶段提前让步，避免兜底与真实 owner 同时 commit 造成一次手势双重 pop。
abstract final class PredictiveBackClaims {
  static int _seq = 0;
  static final Set<Object> _owners = <Object>{};
  static final Map<Object, int> _ownerTokens = <Object, int>{};
  static final List<bool Function(PredictiveBackEvent)> _candidates =
      <bool Function(PredictiveBackEvent)>[];

  static bool get hasActiveOwner => _owners.isNotEmpty;

  /// 登记认领并返回本次代次 token：同一 owner 再次 addOwner 会签发新 token，
  /// 旧手势延迟到达的 [removeOwnerToken] 因 token 不匹配而被忽略。
  static int addOwner(Object owner) {
    final token = ++_seq;
    _owners.add(owner);
    _ownerTokens[owner] = token;
    return token;
  }

  static void removeOwner(Object owner) {
    _owners.remove(owner);
    _ownerTokens.remove(owner);
  }

  /// 仅当 [owner] 当前登记代次等于 [token] 时才移除，防旧延迟任务误删新认领。
  static void removeOwnerToken(Object owner, int token) {
    if (_ownerTokens[owner] != token) return;
    _owners.remove(owner);
    _ownerTokens.remove(owner);
  }

  static void addCandidate(bool Function(PredictiveBackEvent event) fn) {
    if (!_candidates.contains(fn)) _candidates.add(fn);
  }

  static void removeCandidate(bool Function(PredictiveBackEvent event) fn) {
    _candidates.remove(fn);
  }

  /// start 阶段是否有真实 owner 将认领本次手势（闭包内已做 mounted 守卫）。
  static bool hasClaimCandidate(PredictiveBackEvent event) {
    for (final fn in List<bool Function(PredictiveBackEvent)>.of(_candidates)) {
      try {
        if (fn(event)) return true;
      } catch (_) {
        // 单个候选判定失败（如 context 停用）视为不认领，不阻断其余候选
      }
    }
    return false;
  }
}
