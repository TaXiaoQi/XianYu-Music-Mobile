import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/cloud_registry_core.dart';

import 'cloud_credentials_store.dart';
import 'cloud_provider.dart';

export 'package:xianyu_client_shared/cloud_registry_core.dart'
    show cloudProviderByIdIn, cloudProviders, createCloudProviders;

final cloudProvidersProvider = Provider<List<CloudProvider>>((ref) {
  return createCloudProviders(ref.watch(cloudCredentialsStoreProvider));
});

/// WidgetRef 侧按 id 查找，未注册返回 null。
CloudProvider? cloudProviderById(WidgetRef ref, String id) {
  return cloudProviderByIdIn(ref.read(cloudProvidersProvider), id);
}

/// Ref（Notifier/Provider）侧按 id 查找，未注册返回 null。
CloudProvider? cloudProviderByIdRef(Ref ref, String id) {
  return cloudProviderByIdIn(ref.read(cloudProvidersProvider), id);
}

/// 「我的」网盘入口显隐、本地页「下载」tab 显隐、网盘页来源栏共用。
final boundCloudProvidersProvider = FutureProvider<List<CloudProvider>>((
  ref,
) async {
  final store = ref.watch(cloudCredentialsStoreProvider);
  void onChanged() => ref.invalidateSelf();
  store.addListener(onChanged);
  ref.onDispose(() => store.removeListener(onChanged));
  final out = <CloudProvider>[];
  for (final p in ref.watch(cloudProvidersProvider)) {
    if ((await store.accountsFor(p.id)).isNotEmpty) out.add(p);
  }
  return out;
});
