import 'package:flutter/widgets.dart';

/// 全局导航 key 与播放器全屏页开合状态（下沉到 core，避免业务域反向依赖 navigation/routes）。
final appNavigatorKey = GlobalKey<NavigatorState>();
final playerOpenNotifier = ValueNotifier<bool>(false);
final playerNavigatorKey = GlobalKey<NavigatorState>();

/// 打开播放器全屏页（置位开合信号，由 PlayerNavigatorHost 监听渲染）。
void openPlayer() {
  if (playerOpenNotifier.value) return;
  playerOpenNotifier.value = true;
}
