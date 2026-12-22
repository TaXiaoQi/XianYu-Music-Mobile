import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 商店内购结果。
enum StorePurchaseOutcome { success, cancelled, pending, unavailable, failed }

/// 移动端商店买断服务。
///
/// 当前为可替换骨架：正式接入时在 Android 使用 Play Billing / 国内渠道 IAP、
/// iOS 使用 StoreKit 非消耗型内购、鸿蒙使用 AppGallery IAP，购买/恢复成功后
/// 调用服务端验单并写入 `user_entitlements`，再刷新 `trialStateProvider`。
class StorePurchaseService {
  const StorePurchaseService();

  /// 商店后台配置的非消耗型商品 ID（永久解锁，不分 Pro）。
  static const String lifetimeProductId = 'xianyu_mobile_lifetime';

  Future<StorePurchaseOutcome> purchaseLifetime() async {
    return StorePurchaseOutcome.unavailable;
  }

  Future<StorePurchaseOutcome> restorePurchases() async {
    return StorePurchaseOutcome.unavailable;
  }
}

final storePurchaseServiceProvider = Provider<StorePurchaseService>(
  (ref) => const StorePurchaseService(),
);
