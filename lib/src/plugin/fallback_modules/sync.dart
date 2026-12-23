import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/fallback_modules_sync.dart';

import '../../auth/account_api.dart';
import '../../core/async_guard.dart';
import 'registry.dart';

export 'package:xianyu_client_shared/fallback_modules_sync.dart'
    show normalizeServerFallbackConfig, syncFallbackModulesFrom;

Timer? _timer;

Future<bool> syncFallbackModules(AccountApi api) =>
    syncFallbackModulesFrom(api.fetchFallbackModules);

void initFallbackModuleSync(ProviderContainer container) {
  if (_timer != null) return;
  configureFallbackModules(
    reportEvent: (eventType, detail) {
      try {
        unawaited(
          guardFuture(
            container
                .read(accountApiProvider)
                .reportError(
                  errorType: eventType,
                  errorMessage: detail,
                  page: 'fallback_module',
                ),
            tag: 'lib/src/plugin/fallback_modules/sync.dart:67',
          ),
        );
      } catch (_) {}
    },
  );
  unawaited(
    guardFuture(() async {
      await cleanupLegacyFallbackModuleCache();
      await sanitizeFallbackConfigCache();
      unawaited(
        guardFuture(
          syncFallbackModules(container.read(accountApiProvider)),
          tag: 'lib/src/plugin/fallback_modules/sync.dart:88',
        ),
      );
    }(), tag: 'lib/src/plugin/fallback_modules/sync.dart:88'),
  );
  _timer = Timer.periodic(fallbackSyncInterval, (_) {
    unawaited(
      guardFuture(
        syncFallbackModules(container.read(accountApiProvider)),
        tag: 'lib/src/plugin/fallback_modules/sync.dart:97',
      ),
    );
  });
}
