import '../widgets/ui_image_safe_dispose.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/application_logger.dart';
import '../auth/auth_provider.dart';
import '../widgets/predictive_dialog_route.dart';
import '../notifications/notification_service.dart';
import '../sync/auto_sync.dart';
import '../sync/sync_provider.dart' show syncProvider;
import '../widgets/chrome_glass_frame.dart';
import '../../pages/leaderboard/leaderboard_prefetch.dart';
import '../i18n/i18n.dart';
import 'dart:async';
import 'shell.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => AppShellState();
}

class AppShellState extends ConsumerState<AppShell> {
  DateTime? lastBackTime;

  bool _notificationsChecked = false;

  @override
  void initState() {
    super.initState();
    ref.read(autoSyncProvider).start();
    // 启动即静默预热排行榜：进个人中心点统计卡时直接命中缓存，
    // 不再先闪一屏空骨架（预热失败/未完成时页面行为与以前一致）
    unawaited(
      guardFuture(
        prefetchLeaderboard(ref),
        tag: 'lib/src/navigation/shell.app.dart:39',
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // 对齐桌面端：登录同步只在登录态发生 false→true 变化时触发。
      // 先等凭据恢复落定再挂监听——启动时恢复的旧会话不再全量对账，
      // 避免每次打开 app 都对服务端做一轮推拉（防污染 + 省流量）
      await ref.read(authProvider.notifier).whenRestored;
      if (!mounted) return;
      ref.listenManual<bool>(authProvider.select((s) => s.user != null), (
        prev,
        next,
      ) {
        if (prev == false && next == true && mounted) {
          ref.read(syncProvider.notifier).syncOnLoginSuccess(context);
        }
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_notificationsChecked) return;
      _notificationsChecked = true;
      ref.read(notificationServiceProvider).checkOnStartup(context).catchError((
        Object e,
      ) {
        AppLog.debug('async', '忽略异步异常: $e');
      });
    });
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 页签切换（首页⇄我的）不走路由转场，转场 false 沿的抓帧触发不到；
    // 而底栏/顶栏的透底内容已换页，必须刷新 chrome 缓存帧——否则在新
    // 页签推入二级页时，转场裁剪出的是旧页签的透底
    if (widget.navigationShell.currentIndex !=
        oldWidget.navigationShell.currentIndex) {
      // 旧页签的缓存帧立即失效：补抓完成前 chrome 面拿到的帧为 null，
      // 转场裁剪/adopt 落到毛玻璃兜底——宁缺勿错，绝不裁出上个页签的透底
      // didUpdateWidget 处于 build 期，同步写 ValueNotifier 会把监听该帧的
      // ValueListenableBuilder 在 build 中标脏（真机 fatal：setState() or
      // markNeedsBuild() called during build）。失效延到本帧收尾执行：当前
      // 帧照常画完，下一帧起 chrome 面拿 null 走毛玻璃兜底
      final stale = chromeGlassFrame.value;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        chromeGlassFrame.value = null;
        if (stale != null) {
          // 两帧延迟释放（与 chrome_glass_frame 刷新、路由抓帧同口径）：
          // 当前帧已提交的旧帧绘制与 GPU 背压下的光栅线程都可能还持有旧图
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => disposeImageSafe(stale.image),
          );
        }
      });
      schedule(const Duration(milliseconds: 300));
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.navigationShell.currentIndex;
    final hiddenCount = ref.watch(navBarHiddenProvider);
    final isSubPage = hiddenCount > 0 || GoRouter.of(context).canPop();

    // 会话失效弹窗挂常驻壳层：失效由任意页面的鉴权请求触发（同步/统计/
    // 榜单心跳等），此前只在账号页 build 里兜底，其余页面只会静默变未
    // 登录态，点进账号页才知道原因。根导航弹窗保证任意页面即时可见
    ref.listen<AuthState>(authProvider, (prev, next) {
      if ((prev?.sessionExpired ?? false) || !next.sessionExpired) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showSessionExpiredDialog();
      });
    });

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (PointerDownEvent e) {
        if (e.buttons == kBackMouseButton) handleBack();
      },
      child: PopScope(
        canPop: isSubPage,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          handleBack();
        },
        child: ShellScaffold(
          navigationShell: widget.navigationShell,
          index: index,
        ),
      ),
    );
  }

  // 「登录」仅在不在账号页时才 push，避免账号页上重复叠页
  Future<void> _showSessionExpiredDialog() async {
    final router = GoRouter.of(context);
    await showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(tr('登录状态已失效')),
        content: Text(tr('登录状态已失效，请重新登录。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('确认')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              if (ShellScaffoldState.routerTopPath(
                    router.routerDelegate.currentConfiguration,
                  ) !=
                  '/account') {
                router.push('/account');
              }
            },
            child: Text(tr('登录')),
          ),
        ],
      ),
    );
    if (mounted) ref.read(authProvider.notifier).consumeSessionExpired();
  }
}

class ShellScaffold extends ConsumerStatefulWidget {
  const ShellScaffold({
    super.key,
    required this.navigationShell,
    required this.index,
  });

  final StatefulNavigationShell navigationShell;
  final int index;

  @override
  ConsumerState<ShellScaffold> createState() => ShellScaffoldState();
}
