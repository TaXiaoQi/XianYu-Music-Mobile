import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/trial_service_core.dart';
import 'package:xianyu_client_shared/trial_state.dart';

import '../auth/auth_provider.dart';

export 'package:xianyu_client_shared/trial_state.dart';

/// 试用/买断状态服务：持久化与同步逻辑在共享包 TrialServiceCore，
/// 本端只负责把 authProvider 的请求能力注入进去。
class TrialService {
  TrialService(this._ref);

  final Ref _ref;

  TrialServiceCore get _core => TrialServiceCore(
    requestAction: (action, body, timeoutMs) => _ref
        .read(authProvider.notifier)
        .requestAction(action, body, fetchTimeoutMs: timeoutMs),
    currentIdentity: () async {
      final user = _ref.read(authProvider).user;
      return user?.ciyuanxiId;
    },
  );

  Future<TrialState> refresh({bool syncServer = true}) {
    return _core.refresh(syncServer: syncServer);
  }
}

final trialServiceProvider = Provider<TrialService>(TrialService.new);

/// 页面直接监听：`ref.watch(trialStateProvider)`。
final trialStateProvider = FutureProvider<TrialState>((ref) async {
  return ref.read(trialServiceProvider).refresh();
});
