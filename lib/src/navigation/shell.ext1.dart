import 'dart:math' as math;
import '../widgets/ui_image_safe_dispose.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show topTabDropletChannel;
import 'package:shared_preferences/shared_preferences.dart';
import 'page_switch_tab_view.dart' show tabSwipePageFraction;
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
    // 拖拽换页中 33ms 节流（≈30Hz）：快照逐帧变化逐帧触发 toImageSync
    //（场景重组+区域光栅）是横移掉帧源之一；透镜折射输入在快速横移下
    // 单帧滞后不可感（对齐滚动补帧 50ms 节流口径）。仅拖拽窗口生效，
    // 静态按压态快照停止变化后捕获自然停止，不受影响
    final now = DateTime.now();
    if (tabSwipePageFraction.value >= 0 &&
        now.difference(pageCaptureAt) < const Duration(milliseconds: 33)) {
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
      final ro = appRootCaptureKey.currentContext?.findRenderObject();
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
        // 外扩余量必须覆盖「放大+折射」采样的最大伸距：shader tapPage
        // 在矩形外回落实时 backdrop（tapPage 注释的「水滴永不越出页面
        // 矩形」假设只在整页纹理下成立），margin=radius+32 的旧余量在
        // depth=1 时被放大采样越界 → 透镜上下缘黑斑（真机实测）。放大
        // 采样把源点向圆心收 0.5、边带折射向内压 ~refract，理论最大外伸
        // ≈ 半径×2，但色散偏移 off=(p-pc)×chroma 在 chroma×dispW>1 时
        // 越出采样点向外伸，2.5 倍实测仍偏紧（12-05 用户反馈采不到周边
        // ——根因另有 captureRegionSync 场景锚定 bug，此处一并加余量），
        // 取 3.5 倍 + 96；区域宽高仍远小于整页捕获
        final margin = cur.radius * 3.5 + 96;
        var region = cur.rect.inflate(margin).intersect(rootRect);
        // 并集覆盖 mini 播放条带：mini 条在根层捕获边界内（其玻璃
        // backdrop 走 chrome 帧裁剪条快照，免疫抓帧重挂读黑），透镜鼓出
        // 带折射须含贴着栏缘的它本体；外扩 24 保住边带折射的采样余量
        final miniMeasure = miniBarVisibleForCapture
            ? miniBarMeasureKey.currentContext?.findRenderObject()
            : null;
        if (miniMeasure is RenderBox &&
            miniMeasure.attached &&
            miniMeasure.hasSize &&
            !miniMeasure.size.isEmpty) {
          final miniRect =
              miniMeasure.localToGlobal(Offset.zero) & miniMeasure.size;
          if (!miniRect.isEmpty) {
            region = region
                .expandToInclude(miniRect.inflate(24))
                .intersect(rootRect);
          }
        }
        // 区域抓帧不可用（层未就绪等）时整页读回型兜底，rect 与实际
        // 抓取范围一致保证 UV 映射正确
        final regionImg = region.isEmpty
            ? null
            : captureRegionSync(ro, dpr, region: region);
        final img = regionImg ?? ro.toImageSync(pixelRatio: dpr);
        final texRect = regionImg != null ? region : rootRect;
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
