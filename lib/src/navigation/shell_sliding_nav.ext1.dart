import 'dart:math' as math;
import '../widgets/ui_image_safe_dispose.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show kDropletDeformCompY, kDropletDeformX;
import 'page_switch_tab_view.dart'
    show tabSwipePageFraction, tabSwipeReleasePage;
import '../widgets/xianyu_glass.dart';
import '../widgets/chrome_glass_frame.dart';
import 'routes.dart';
import 'shell_sliding_nav.dart';

extension SlidingNavBottomStatePart1 on SlidingNavBottomState {
  AnimationController get pressController => pressC ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
  );

  // 显示位可为 2（三页签，插件页签开启时）：AnimationController 默认
  // upperBound=1.0 会把指示器位置钳在中间页签——弹簧动画 0→2 钳停在 1，
  // 自愈赋值 2.0 也被钳回 1。必须解除上界。下界同样必须放开：
  // lowerBound=0 会把回首页（target=0）的欠阻尼过冲钳死在 0，
  // 只有首页的回弹凭空消失（去我的/插件页上界畅通各有回弹——
  // 用户实测「回首页弹跳很少」的根因）
  AnimationController get move => moveC ??= AnimationController(
    vsync: this,
    lowerBound: double.negativeInfinity,
    upperBound: double.infinity,
  );

  Ticker get springTicker => springTickerC ??= createTicker(_onSpringTick);

  void ensureTicker() {
    if (!springTicker.isActive) {
      springLast = Duration.zero;
      springTicker.start();
    }
  }

  void _onSpringTick(Duration elapsed) {
    final rawDt = (elapsed - springLast).inMicroseconds / 1e6;
    springLast = elapsed;
    final dt = (rawDt < 0 || rawDt > 0.05) ? 0.016 : rawDt;

    final dragging = navDragging || pageDrag;
    final vn = dragging ? (dragVel.abs() / 4.0).clamp(0.0, 1.0) : 0.0;
    // 形变弹簧（配方在库内 DropletDeformSpring：620/22.9，拉伸 0.40/
    // 压扁补偿 0.54）
    defX.step(dragging ? vn * kDropletDeformX : 0.0, dt);
    defY.step(dragging ? -vn * kDropletDeformX * kDropletDeformCompY : 0.0, dt);

    final settled = !navDragging && !pageDrag && defX.settled && defY.settled;
    if (settled) {
      defX.settle();
      defY.settle();
      springTicker.stop();
    }
    if (mounted) setPageState(() {});
  }

  void onPageFraction() {
    if (!mounted) return;
    final f = tabSwipePageFraction.value;
    if (f < 0) {
      if (!pageDrag) return;
      pageDrag = false;
      // 松手（fraction 归 -1，页面弹滚刚起步）即刻交还弹簧：press 顶
      // 满 1 保持液态放大（dropletOn 靠 press 续命），水滴带过冲回弹
      // 飞向目标、与页面弹滚并行收敛，落定（completed → _onMoveStatus）
      // 后统一收缩归位。页面弹滚本身无回弹，水滴必须脱钩自飞才有
      // 「弹一下」；且弹滚减速到底才交还的话，水滴会等页面停稳后才
      // 后补回弹（用户实测观感脱节）
      flight = true;
      if (!pressController.isAnimating) {
        pressController.value = 1;
      }
      // 靶心用预测落定页（PageSwitchTabView 按 PageScrollPhysics 发布）：
      // 弹滚未过半程松手时 index 还是旧页签，按它收敛会先反向飞再被
      // index 更新的 redirect 纠正（观感抽动）
      final target = dispIndexOf(
        tabSwipeReleasePage.value ?? widget.index,
      ).toDouble();
      // 水滴贴住目标或缓速松手时真实初速≈0，过冲会消失：补最小初速
      // 保证每记松手都有可见回弹（快甩按真实速度放大）。方向跟靶心：
      // 回弹落空（票回原页）时速度票不可信，反向初速会先把水滴甩离靶
      // 心再折返；靶心同位（原地 pop）才沿用拖拽速度/末段方向
      final toward = (target - move.value).sign;
      final dir = toward != 0
          ? toward
          : pageDragVel.abs() > 0.05
          ? pageDragVel.sign
          : (pageDragDir != 0 ? pageDragDir : 1.0);
      move.animateWith(
        SpringSimulation(
          flightSpringFor(target - move.value),
          move.value,
          target,
          // 方向性最小初速：保证缓速松手也有一记可见回弹；上限 1.2
          // 页签/s——贴着目标松手时过高初速会显著加深过冲（飞过头）
          dir * pageDragVel.abs().clamp(0.8, 1.2),
          tolerance: kNavDropletTolerance,
        ),
      );
      setPageState(() {});
      return;
    }
    // 分支空间分数位置 → 显示序空间插值（导航栏管理可重排，页签序
    // 与分支序不必相等）
    final from = f.floor().clamp(0, 1 << 30);
    final t = (f - from).clamp(0.0, 1.0);
    final dFrom = dispIndexOf(from).toDouble();
    final dTo = dispIndexOf(from + 1).toDouble();
    final disp = dFrom + (dTo - dFrom) * t;
    final now = DateTime.now().microsecondsSinceEpoch;
    if (pageDrag && lastPageUs > 0) {
      final dt = (now - lastPageUs) / 1e6;
      if (dt > 0.004) {
        pageDragVel = (disp - pageDragPos) / dt;
        dragVel = pageDragVel;
      }
    } else {
      pageDragVel = 0;
      dragVel = 0;
    }
    if ((disp - pageDragPos).abs() > 0.0005) {
      pageDragDir = (disp - pageDragPos).sign;
    }
    lastPageUs = now;
    // 横滑中途接管：点击换页的放大飞行态作废，改由横滑路径统一
    // 管理（液态保持由 pageDragging 驱动，松手回落见 f<0 分支）
    flight = false;
    pageDrag = true;
    pageDragPos = disp;
    move.stop();
    move.value = disp;
    ensureTicker();
    setPageState(() {});
  }

  void onCoverAnimStatus(AnimationStatus status) {
    // 转场落定/退场后强制同步一次：视差已停但栏显隐 scale 动画可能
    // 未结束，补一帧让快照收敛到真实静息几何（防终点残偏）
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      if (mounted) setPageState(() {});
    }
  }

  /// 分支索引 → 显示序下标（导航栏管理可重排，两者不必相等）
  int dispIndexOf(int branchIndex) {
    final i = widget.items.indexWhere((it) => it.branchIndex == branchIndex);
    return i < 0 ? 0 : i;
  }

  /// 启动换页弹簧（靶心取当前 index 的显示序）
  ///
  /// 点击换页弹簧（2026-11-27 用户定稿「干净利落」对齐 Xianyu
  /// LiquidIndicatorMotion.positionSpec = spring(ζ=1.0, stiffness=1000)）：
  /// 临界阻尼快滑落定、无过冲回摆——「放大→移动→缩小」一拍干净。
  /// 横滑/拖拽松手仍走 _flightSpringFor 欠阻尼回弹（用户此前定稿保留）
  void startFlightSpring(double v0) {
    const stiffness = 1000.0;
    final target = dispIndexOf(widget.index).toDouble();
    move.animateWith(
      SpringSimulation(
        SpringDescription(
          mass: 1,
          stiffness: stiffness,
          damping: 2 * math.sqrt(stiffness),
        ),
        move.value,
        target,
        v0,
        tolerance: kNavDropletTolerance,
      ),
    );
  }

  void onMoveStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !flight) return;
    // 连点 redirect 的等待拍里旧弹簧提前收敛（completed）：不终结
    // flight——并行起飞链还挂着，照常飞向新靶心；此处提前终结会让
    // 收缩抢跑（水滴半途塌回胶囊）
    if (pressController.isAnimating) return;
    flight = false;
    if (mounted && !navDragging && !pageDrag) {
      pressController.reverse();
      setPageState(() {});
    }
  }

  /// 胀大完成兜底（并行起飞专用，见 initState 注释）
  void onPressStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (!flight || move.isAnimating) return;
    if (navDragging || pageDrag) return;
    flight = false;
    pressController.reverse();
    if (mounted) setPageState(() {});
  }

  bool sameDisplayOrder(List<BottomNavItem> a, List<BottomNavItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].branchIndex != b[i].branchIndex) return false;
    }
    return true;
  }

  /// 栏内容纹理捕获（overlay 水滴存在期间低频，静息含在内）：帧末对
  /// tabRow 的 RepaintBoundary toImage。子树无 backdrop 滤镜，离屏渲染
  /// 采样不会黑帧；捕获区域同帧实测（与 DropletOverlaySnapshot.rect 同一
  /// localToGlobal 坐标系，含底栏显隐动画 paint 变换）。旧图在替换帧末
  /// 释放（shader/raster 可能仍在采样上一帧的层）
  void scheduleTabCapture({required bool liquid}) {
    if (!liquid || tabCaptureScheduled) return;
    // 按压/拖动期间跳过：此时栏内容行带 14% 压扁变换，toImage 图像
    // （边界自身图层，不含祖先变换）与 localToGlobal rect（含变换）
    // 不匹配 → UV 映射把图标压歪；这张歪纹理会被静息水滴沿用（「移动
    // 后静态水滴图标歪」）。松手后 build 重跑会以恒等变换补捕。
    // 飞行切换期间同样跳过：页签图标 pop 缩放动画进行中，toImage 抓到
    // 放大中的图标 → 巨大图标烘焙进纹理；飞行落定后无新 build 补捕，
    // 脏纹理永久留在静息水滴（用户截图：静息双胶囊+巨大红图标）。
    // 落定帧 setState 会以恒等变换补捕干净纹理
    if (pressController.value > 0.001 || navDragging || pageDrag || flight) {
      return;
    }
    if (tabTex != null &&
        DateTime.now().difference(tabTexAt).inMilliseconds < 120) {
      return;
    }
    tabCaptureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      tabCaptureScheduled = false;
      if (!mounted) return;
      _captureTabRowWhenStable();
    });
  }

  /// 帧末几何稳定探测 + 捕获：tabRow 屏幕矩形连续两帧一致才落捕——
  /// 冷启动入场动画/视图尺寸未定期间 localToGlobal rect 与 toImage
  /// 内容不一致，巨大错位图标 + 越界内容被烘焙进纹理且此后无 build
  /// 补捕，静息水滴永久显示垃圾（用户截图：巨大红图标+双胶囊弧+黑缺
  /// 口）。动画期间自续 postFrame 重探，落定帧必然触发捕获（无需额外
  /// build）；上限 40 帧 ≈ 670ms 防永不落定空旋
  void _captureTabRowWhenStable() {
    // 探针期间新按压/拖拽/飞行：变形中的栏面不捕（同 _scheduleTabCapture）
    if (pressController.value > 0.001 || navDragging || pageDrag || flight) {
      return;
    }
    // 底栏卸载重挂（二级页 push/pop 触发 _FixedChrome AnimatedSize 卸载）
    // 时继承上一次挂载的捕获纹理：dispose 不再清纹理（所有权移交本
    // 挂载），直接沿用即刻恢复静息水滴图标，跳过下方 2.5s 首捕门——
    // 否则每次切页回来图标都要等 2.5s 才出现（用户报障）。rect 稳定门
    // 保留，重挂后正常补捕会以新纹理替换
    if (tabTex == null) {
      final inherited = navDropletTabTexture.value;
      if (inherited != null) {
        tabTex = inherited;
        tabTexAt = DateTime.now();
        lastTabRect = null;
        tabRectRetries = 0;
      }
    }
    // 首捕入场动画窗口：自续 postFrame 重探，2.5s 后自然落捕
    if (tabTex == null &&
        DateTime.now().difference(bornAt).inMilliseconds < 2500) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _captureTabRowWhenStable();
      });
      return;
    }
    final ro = tabCaptureKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary ||
        !ro.attached ||
        !ro.hasSize ||
        ro.size.isEmpty) {
      return;
    }
    if (kDebugMode && ro.debugNeedsPaint) return;
    // rect 必须用变换后尺寸：app 内容在 FittedBox 缩放内，ro.size 是
    // 布局尺寸（未含缩放），而 shader 采样坐标是屏上物理像素——
    // uIconSize = rect.size × viewDpr 必须等于栏内容的屏上物理尺寸
    //（= 布局 × 缩放 dpr），用布局尺寸会让 UV 放大 1/缩放倍，折射
    // 内容随距离线性偏移
    final topLeft = ro.localToGlobal(Offset.zero);
    final bottomRight = ro.localToGlobal(Offset(ro.size.width, ro.size.height));
    final rect = Rect.fromPoints(topLeft, bottomRight);
    if (lastTabRect != rect) {
      lastTabRect = rect;
      if (tabRectRetries < 40) {
        tabRectRetries++;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _captureTabRowWhenStable();
        });
      }
      return;
    }
    tabRectRetries = 0;
    try {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      // 同步抓帧（Scene.toImageSync）：.toImage 读回型在本机静默失败
      // （占位图预热同源病），失败被 catch 吞掉后 _tabTex 恒 null →
      // requireBarTextureAtRest 门恒关，冷启动静息水滴永远不出现
      //（真机 21:54 实测）。captureRegionSync 在本机已被 chrome 缓存帧
      // 链路长期验证，且免 GPU 读回便宜一个量级
      final img = captureRegionSync(ro, dpr);
      if (img == null) return;
      final old = tabTex;
      setPageState(() {
        tabTex = NavDropletTabTexture(image: img, rect: rect);
        tabTexAt = DateTime.now();
      });
      navDropletTabTexture.value = tabTex;
      if (old != null) {
        // 两帧延迟释放（库内 DropletContentCapture 同口径）：顶层宿主
        // 次帧 build 才换新纹理，其透镜 tick 在次帧 beginFrame 更早
        // 执行，一帧释放会让 tick 采样已释放旧图崩溃丢帧（残影根因）
        WidgetsBinding.instance.addPostFrameCallback((_) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => disposeImageSafe(old.image),
          );
        });
      }
    } catch (_) {
      // 捕获失败保持上次纹理（透镜退化为纯玻璃面折射，不闪黑）
    }
  }

  void setPressed(bool down) {
    if (down) {
      // 打断保持原则：飞行/胀大/落定收缩中再按下都从当前值续胀，
      // 严禁 from:0 重启——上一次落定的 reverse 还在跑时（value≈0.9）
      // 重启会把已放大的水滴瞬间打回 0，快照写出一帧静态胶囊
      // （liquid=false），放大效果被吞、指示器肉眼可见变异
      if (!flight) pressController.forward();
    } else if (!navDragging && !flight) {
      // 点击换页飞行中不得在此收缩：落定由 _onMoveStatus 统一接管
      pressController.reverse();
    }
  }

  /// 内容组中心在 bar 坐标系下的纵向位置（bar 盒带 paint 变换时同矩阵换算）
  double anchorGroupCyLocal(RenderBox bar, {required double fallback}) {
    for (final key in anchorKeys) {
      final ro = key.currentContext?.findRenderObject();
      if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
      final globalCenter = ro.localToGlobal(ro.size.center(Offset.zero));
      return bar.globalToLocal(globalCenter).dy;
    }
    return fallback;
  }
}
