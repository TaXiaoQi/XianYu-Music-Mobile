// 网盘注册表：集中注册 11 盘实现，提供按 id 查找与分享链接归属识别。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cloud_credentials_store.dart';
import 'cloud_provider.dart';
import 'providers/aliyun_provider.dart';
import 'providers/baidu_provider.dart';
import 'providers/ecloud189_provider.dart';
import 'providers/lanzou_provider.dart';
import 'providers/mobile139_provider.dart';
import 'providers/pan123_provider.dart';
import 'providers/pikpak_provider.dart';
import 'providers/quark_provider.dart';
import 'providers/thunder_provider.dart';
import 'providers/uc_provider.dart';
import 'providers/weiyun_provider.dart';

/// 构建网盘 provider 实例列表（共享同一 credentials store）。
List<CloudProvider> createCloudProviders(
  CloudCredentialsStore credentialsStore,
) {
  return [
    BaiduProvider(credentialsStore: credentialsStore),
    AliyunProvider(credentialsStore: credentialsStore),
    QuarkProvider(credentialsStore: credentialsStore),
    UcProvider(credentialsStore: credentialsStore),
    Ecloud189Provider(credentialsStore: credentialsStore),
    Mobile139Provider(credentialsStore: credentialsStore),
    ThunderProvider(credentialsStore: credentialsStore),
    Pan123Provider(credentialsStore: credentialsStore),
    PikpakProvider(credentialsStore: credentialsStore),
    LanzouProvider(credentialsStore: credentialsStore),
    WeiyunProvider(credentialsStore: credentialsStore),
  ];
}

final cloudProvidersProvider = Provider<List<CloudProvider>>((ref) {
  return createCloudProviders(ref.watch(cloudCredentialsStoreProvider));
});

CloudProvider? cloudProviderByIdIn(
  Iterable<CloudProvider> providers,
  String id,
) {
  for (final p in providers) {
    if (p.id == id) return p;
  }
  return null;
}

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
