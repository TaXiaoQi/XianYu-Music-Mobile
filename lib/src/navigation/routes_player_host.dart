import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/application_logger.dart';
import '../core/settings.dart';
import '../ui/predictive_back_claims.dart';
import '../widgets/flying_cover.dart';
import '../widgets/predictive_cover_return.dart';
import '../../pages/player/player_page.dart';
import 'routes.dart';

/// 播放页开合状态（五级模型第二级：顶层播放 Navigator）。
/// 播放页不经过 go_router（appRouter），独立在播放条之上，
/// 转场时物理盖过播放条；本通知供条显隐/深链接/投屏判断。
export '../core/navigation_keys.dart';

/// 播放页独立 Navigator 宿主：挂在 MaterialApp.builder 的 Stack 中，
/// 层级在 MiniPlayerOverlay（播放条）之上、飞行封面 Overlay 之下。
class PlayerNavigatorHost extends ConsumerStatefulWidget {
  const PlayerNavigatorHost({super.key});

  @override
  ConsumerState<PlayerNavigatorHost> createState() =>
      _PlayerNavigatorHostState();
}

class _PlayerNavigatorHostState extends ConsumerState<PlayerNavigatorHost>
    with WidgetsBindingObserver {
  bool _pageOpen = false;

  /// 开合单一同步点：任何入口翻转 playerOpenNotifier 后，
  /// 在这里统一插页/拔页（含构建期触发的帧末推迟保护）。
  void _onPlayerOpenChanged() {
    final open = playerOpenNotifier.value;
    if (!mounted || open == _pageOpen) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && playerOpenNotifier.value != _pageOpen) {
          setState(() => _pageOpen = playerOpenNotifier.value);
        }
      });
      return;
    }
    setState(() => _pageOpen = open);
  }

  void _syncClosed() {
    if (!_pageOpen) return;
    playerOpenNotifier.value = false; // 统一经监听器回调拔页
  }

  // 新版引擎把 Android back 映射为 escape KeyDown：
  // 用全局键盘监听（焦点无关），播放页内任何组件抢焦点都不影响拦截
  bool _onKey(KeyEvent event) {
    if (_pageOpen &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      playerNavigatorKey.currentState?.maybePop();
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    ref.read(predictiveBackOffFallbackProvider).ensureRegistered();
    _pageOpen = playerOpenNotifier.value; // 通知早于挂载时的兜底对齐
    playerOpenNotifier.addListener(_onPlayerOpenChanged);
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    playerOpenNotifier.removeListener(_onPlayerOpenChanged);
    super.dispose();
  }

  // Android 系统返回兜底：播放页不在 go_router 栈上，
  // go_router.popRoute() 返回 false 后会轮到本 observer 关闭播放页
  @override
  Future<bool> didPopRoute() async {
    if (_pageOpen) {
      playerNavigatorKey.currentState?.maybePop();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final predictiveBack =
        ref.watch(
          settingsProvider.select((s) => s.valueOrNull?.enablePredictiveBack),
        ) ??
        false;
    return Navigator(
      key: playerNavigatorKey,
      // pages API 不允许空列表：常驻一个透明待机页兜底，
      // 播放页在其上插入/拔出（拔出后回到透明待机态）
      pages: [
        const _PlayerIdlePage(),
        if (_pageOpen)
          PlayerCoverPage(
            key: const ValueKey('player-page'),
            predictiveBack: predictiveBack,
            flyingCover: ref.read(flyingCoverProvider),
            predictiveCoverReturn: ref.read(predictiveCoverReturnProvider),
            builder: (_) => const PlayerPage(),
          ),
      ],
      onDidRemovePage: (page) {
        // 播放页被移除（pop 完成）：同步开合状态，条按返回节奏淡入
        if (page.key == const ValueKey('player-page')) {
          _syncClosed();
        }
      },
    );
  }
}

/// 播放 Navigator 的常驻待机页：满足 pages API 非空要求。
/// 故意不用 PageRouteBuilder——ModalRoute 的 barrier 会吸走其下
/// 所有触摸；裸 Route 无 barrier，纯透明占位不拦截任何事件。
class _PlayerIdlePage extends Page<void> {
  const _PlayerIdlePage();

  @override
  Route<void> createRoute(BuildContext context) =>
      _PlayerIdleRoute(settings: this);
}

class _PlayerIdleRoute extends Route<void> {
  _PlayerIdleRoute({super.settings});

  final OverlayEntry _entry = OverlayEntry(
    builder: (_) => const SizedBox.shrink(),
  );

  @override
  List<OverlayEntry> get overlayEntries => <OverlayEntry>[_entry];
}

/// 预测返回手势的兜底认领者。
///
/// 引擎只在有认领者时才派发 commit：各路由 detector 因预测关闭、根部
/// （无可弹路由）或任何 popGestureEnabled=false 而 decline 时，若无人
/// 认领，commit 不进 Dart，系统按默认行为直接 finish 退出应用。
/// 这里无条件兜底认领（observer 逆序遍历中 detector 先被问，认领时
/// 轮不到这里），commit 时按经典返回处理（播放页优先，其余走 go_router
/// 栈：pop 二级页 / 切回主 tab / 再按一次退出）。
/// 通过 [predictiveBackOffFallbackProvider] 按容器注入，避免静态单例。
final predictiveBackOffFallbackProvider = Provider<PredictiveBackOffFallback>(
  (ref) => PredictiveBackOffFallback(),
);

class PredictiveBackOffFallback with WidgetsBindingObserver {
  PredictiveBackOffFallback();

  bool _registered = false;

  void ensureRegistered() {
    if (_registered) return;
    _registered = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    // 按键返回走经典链路（escape KeyDown / popRoute），不认领
    if (backEvent.isButtonEvent) return false;
    // SDK _handleStartBackGesture 正序遍历并收集所有返回 true 的 observer
    // 广播 commit/cancel（并非逆序先到先得）；本兜底器在 main() 中注册，
    // 早于一切路由 detector，排在 _backGestureObservers 最前。若无条件
    // 认领，会与路由 detector 同时进入名单：commit 时这里 maybePop 一次、
    // detector 再 pop 一次（一次手势弹两层）；手势途中路由被提前 pop/覆盖
    // 导致 isCurrent 翻转，SDK cancel 又跳过 forward() 回弹，控制器永久
    // 冻结在半路值（整页右移卡死、水滴与挖孔错位）。有真实 detector 或
    // tab 切换容器能认领时一律让步；全部 decline（预测关、根部、或
    // popGestureEnabled=false 的页面）时才由本兜底器认领，保住 commit
    // 派发（避免 frameworkHandlesBack=true 下系统直接 finish 退出应用）。
    if (PredictiveBackClaims.hasClaimCandidate(backEvent)) return false;
    return true;
  }

  @override
  void handleCommitBackGesture() {
    // 双保险：若本次手势已有真实 owner 认领（即使被意外同时列入名单），
    // 兜底不再补一次 maybePop。
    if (PredictiveBackClaims.hasActiveOwner) return;
    // 与 didPopRoute 同序：播放页优先，其余交给根栈
    // （shell 的 PopScope 决定 pop 二级页 / 切回主 tab / 再按一次退出）
    if (playerOpenNotifier.value) {
      playerNavigatorKey.currentState?.maybePop();
      return;
    }
    // 根页直接对 appNavigatorKey（GoRouter 根 Navigator）maybePop 在
    // 首路由 popDisposition=bubble 时直接返回 false，绕过 Shell 的 PopScope
    // 二次退出确认/切主 tab；改走与系统三键 BACK 相同的 GoRouter
    // routerDelegate.popRoute()（内部 _findCurrentNavigator().maybePop()
    // 命中分支路由的 doNotPop → PopScope.onPopInvoked → Shell.handleBack）。
    // 这里只发起这一次 popRoute，不再叠加 maybePop，避免双重 pop。
    unawaited(
      guardFuture(
        appRouter.routerDelegate.popRoute(),
        tag: 'lib/src/navigation/routes_player_host.dart:210',
      ),
    );
  }

  // 按键返回（引擎 popRoute）链路：handlePopRoute 按注册顺序遍历，
  // 本 observer 在 app initState 注册、先于 Router——播放页开着时
  // 先关播放页，防止根栈二级页被 go_router 抢先 pop（返回手势
  // 走 handleCommitBackGesture 已天然播放页优先，无此问题）
  @override
  Future<bool> didPopRoute() async {
    if (playerOpenNotifier.value) {
      playerNavigatorKey.currentState?.maybePop();
      return true;
    }
    return false;
  }
}
