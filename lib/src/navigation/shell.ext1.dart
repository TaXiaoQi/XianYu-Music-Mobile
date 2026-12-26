import 'dart:math' as math;
import '../widgets/ui_image_safe_dispose.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show topTabDropletChannel;
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/xianyu_glass.dart';
import '../widgets/chrome_glass_frame.dart';
import 'mini_player_overlay.dart'
    show miniBarMeasureKey, miniBarVisibleForCapture;
import 'dart:async';
import 'shell.dart';

extension ShellScaffoldStatePart1 on ShellScaffoldState {
  void pageSetState(VoidCallback fn) => setPageState(fn);

  void scheduleRailWidthPersist() {
    railWidthPersistTimer?.cancel();
    railWidthPersistTimer = Timer(const Duration(milliseconds: 300), () {
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setDouble(ShellScaffoldState.railWidthKey, railWidth),
      );
    });
  }

  Future<void> restoreRailWidth() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(ShellScaffoldState.railWidthKey);
    if (saved == null || !mounted) return;
    final restored = saved
        .clamp(
          kLandscapeRailIconWidth,
          math.max(MediaQuery.sizeOf(context).width * 0.5, kLandscapeRailWidth),
        )
        .toDouble();
    if (restored != railWidth) {
      setPageState(() => railWidth = restored);
    }
  }

  /// 液态水滴按压期间逐帧捕获原始页面内容：toImageSync 同步直产 GPU
  /// 纹理（无 await，逐帧无延迟）。由 navDropletSnapshot 驱动——按压/
  /// 拖拽中快照逐帧更新触发监听，帧末捕获下一帧纹理；液态结束停止，
  /// 最后一张保留供松手收缩动画采样
  void schedulePageCapture() {
    if (pageCaptureScheduled) return;
    // 双通道驱动（底栏 + 顶栏 pill）：任一液态水滴存在期间捕获，
    // 顶栏 pill 按压/拖拽液态同样需要页面原始纹理喂透镜采样器 2
    final b = navDropletSnapshot.value;
    final t = topTabDropletChannel.snapshot.value;
    final s = (b != null && b.liquid) ? b : (t != null && t.liquid ? t : null);
    // 仅液态水滴存在期间捕获；静息水滴走玻璃面分支不需要原始纹理
    if (s == null || !s.liquid) {
      return;
    }
    // chrome 隐藏（显隐动画）底栏水滴不渲染快照；顶栏 pill 不受此门
    // 限（二级页也存在），不能整门拦截——底栏隐藏时顶栏 pill 液态仍
    // 需要页面纹理。捕获源已是根层边界（appRootCaptureKey，含二级页
    // 内容），此前「仅根路径」限制一并撤：顶栏 pill 在二级页才有内容
    // 内折射（用户实测缺失）
    if (identical(s, b) && ref.read(navBarHiddenProvider) > 0) {
      return;
    }
    // 50ms（20Hz）无条件节流：松手后 tabSwipePageFraction=-1 而水滴弹簧
    // 仍在动，旧条件导致松手阶段满帧抓屏。50ms 滞后对折射输入不可感
    final now = DateTime.now();
    if (shouldThrottlePageCapture(now, pageCaptureAt)) {
      return;
    }
    pageCaptureAt = now;
    pageCaptureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      pageCaptureScheduled = false;
      if (!mounted) return;
      final b2 = navDropletSnapshot.value;
      final t2 = topTabDropletChannel.snapshot.value;
      final cur = (b2 != null && b2.liquid)
          ? b2
          : (t2 != null && t2.liquid ? t2 : null);
      if (cur == null || !cur.liquid) {
        return;
      }
      // 纯背景+页面内容边界（不含底栏/顶栏玻璃与 mini 玻璃），抓帧重挂
      // 不再扫到壳层 chrome 的 BackdropFilterLayer
      final ro = dropletPageCaptureKey.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary ||
          !ro.attached ||
          !ro.hasSize ||
          ro.size.isEmpty) {
        return;
      }
      if (kDebugMode && ro.debugNeedsPaint) {
        return;
      }
      // rect 用 localToGlobal（含 FittedBox 样式缩放等祖先变换），与
      // shader 的屏幕物理像素采样坐标系一致（同 tabRow 捕获管线）
      final rootOrigin = ro.localToGlobal(Offset.zero);
      final rootRect = rootOrigin & ro.size;
      try {
        // 用真实视图 dpr：与 LiveLiquidSurface 的 uniform 坐标换算同源
        //（MediaQuery dpr 会被 UI 缩放覆盖，两者必须一致否则 UV 错位）
        final dpr = View.of(context).devicePixelRatio;
        // 只抓水滴圆周边带区域，不再整页 toImageSync——首页拖拽换页
        // 期间此捕获逐帧执行，整页 GPU 纹理是横移掉帧主源
        //（2026-12-04 用户定稿：透镜/玻璃面一律区域采样，不采样全屏）。
        final margin = dropletCaptureMargin(
          refract: cur.refract,
          chroma: cur.chroma,
        );
        final miniMeasure = miniBarVisibleForCapture
            ? miniBarMeasureKey.currentContext?.findRenderObject()
            : null;
        Rect? miniRect;
        if (miniMeasure is RenderBox &&
            miniMeasure.attached &&
            miniMeasure.hasSize &&
            !miniMeasure.size.isEmpty) {
          miniRect = miniMeasure.localToGlobal(Offset.zero) & miniMeasure.size;
        }
        final region = dropletCaptureRegion(
          cur.rect,
          rootRect,
          miniRect: miniRect,
          margin: margin,
        );
        if (region.isEmpty) {
          return;
        }
        // 区域抓不到时保留上一张有效纹理，绝不兜底整屏同步光栅
        final img = captureRegionSync(ro, dpr, region: region);
        if (img == null) {
          return;
        }
        final texRect = region;
        final old = pageTexture;
        pageTexture = NavDropletTabTexture(image: img, rect: texRect);
        navDropletPageTexture.value = pageTexture;
        // 顶栏 pill 通道同纹理：顶栏水滴透镜采样器 2 与底栏同源，否则
        // uPageOn=0 走玻璃面分支——按压放大只折射 pill 白玻璃，
        // 「内容内折射」在顶栏无对应效果（根因修复）
        topTabDropletChannel.pageTexture.value = pageTexture;
        // 采样排查：页面纹理 rect / 水滴 rect / 抓帧方式
        if (old != null) {
          // 两帧延迟释放（库内 DropletContentCapture 同口径）：顶层宿主
          // 次帧 build 才换新纹理，其透镜 tick 在次帧 beginFrame 更早
          // 执行，一帧释放会让 tick 采样已释放旧图崩溃丢帧（残影根因）
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => WidgetsBinding.instance.addPostFrameCallback(
              (_) => disposeImageSafe(old.image),
            ),
          );
        }
      } catch (_) {
        // 捕获失败保持上次纹理（uPageOn 维持旧值）；从未成功则 shader
        // 走玻璃面分支，不闪黑
      }
    });
  }

  /// hidden 变化时调度悬浮 chrome 的整树卸载/挂回：淡出动画（240ms）结束后
  /// 停绘，恢复时先挂回并按隐藏目标渲染一帧再翻回真实目标，保住淡入/缩放
  /// 隐式动画。与 mini 播放条 _syncBarGone 同构。
  void syncChromeHidden() {
    if (!mounted) return;
    syncChromeGone(
      ref.read(navBarHiddenProvider) > 0 || !ref.read(navOnRootPathProvider),
    );
  }

  void syncChromeGone(bool hidden) {
    if (lastChromeHidden == hidden) return;
    lastChromeHidden = hidden;
    if (hidden) {
      chromeGoneTimer?.cancel();
      chromeGoneTimer = Timer(const Duration(milliseconds: 320), () {
        if (mounted) setPageState(() => chromeGone = true);
        // 缓存帧失效推迟到整树卸载此刻：root→sub push 的退出动画（240ms
        // 淡出+缩放）与路由转场重叠，此间 useChromeFrame 玻璃面靠缓存帧
        // 裁剪（无 backdrop 采样）呈现——立即失效会让整个退出窗口回落到
        // 实时 blur backdrop 逐帧采样（root→sub 转场卡顿主源）。卸载后
        // 无消费方面（useChromeFrame 面全部随树卸载），此刻失效无残影
        final stale = chromeGlassFrame.value;
        if (stale != null) {
          chromeGlassFrame.value = null;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => disposeImageSafe(stale.image),
          );
        }
      });
    } else {
      chromeGoneTimer?.cancel();
      if (chromeGone) {
        chromeGone = false;
        chromeRecovering = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setPageState(() => chromeRecovering = false);
        });
        chromeFadeTimer?.cancel();
        chromeFading = true;
        chromeFadeTimer = Timer(const Duration(milliseconds: 280), () {
          if (mounted) setPageState(() => chromeFading = false);
        });
      }
    }
  }

  void onRotationEvent(Object? e) {
    if (!mounted) return;
    final v = e is num ? e.toInt() : null;
    if (v == null) return;
    if (v == 1) {
      ref.read(isLandscapeProvider.notifier).state = false;
    } else if (v == 2) {
      ref.read(isLandscapeProvider.notifier).state = true;
    }
  }

  void onRouteChanged() {
    if (!mounted) return;
    // 不能用 currentConfiguration.uri.path：push 二级页（ImperativeRouteMatch）
    // 后 uri.path 仍停留在 shell 分支的路径（/home 或 /mine），不会变成
    // /settings——根因是它只反映 shell 分支 location。取 matches.last 的
    // 实际位置（_routerTopPath），与底栏/横屏逻辑的判定保持同源
    final top = ShellScaffoldState.routerTopPath(
      shellRouter.routerDelegate.currentConfiguration,
    );
    final rootNow = ShellScaffoldState.isRootPathOf(top);
    if (rootNow != isRootPath) {
      setPageState(() => isRootPath = rootNow);
      ref.read(navOnRootPathProvider.notifier).state = rootNow;
    }
    if (rootNow) {
      final notifier = ref.read(navBarHiddenProvider.notifier);
      if (notifier.state > 0) notifier.state = 0;
    }
  }
}
