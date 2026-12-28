import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show
        DropletOverlaySnapshot,
        DropletDeformSpring,
        bottomBarDropletChannel,
        dropletBand,
        dropletHoleActive,
        dropletRefractBase,
        dropletVelocityMf,
        kDropletBulge,
        kDropletPressCap,
        kDropletPressGain,
        kDropletRefractBoost,
        kDropletVelocityGain;
import '../core/settings.dart';
import '../ui/glass_settings.dart';
import 'page_switch_tab_view.dart' show tabSwipePageFraction;
import '../widgets/mini_player_bar.dart' show LiveLiquidSurface;
import '../widgets/liquid_glass_tab_indicator.dart' show DropletEdgePainter;
import '../widgets/xianyu_glass.dart';
import 'routes.dart';
import 'shell_sliding_nav.ext1.dart';
import 'shell_sliding_nav.ext2.dart';
import 'shell_sliding_nav.widgets.dart';

/// 顶层水滴快照（旧名兼容）：实现已下沉液态水滴效果库
/// liquid_droplet_glass 的 DropletOverlaySnapshot——底栏/顶栏 tab 水
/// 滴共用库内快照+通道+顶层宿主（droplet_overlay.dart），按压放大
/// 鼓出栏缘的机制不再是底栏私有实现
typedef NavDropletSnapshot = DropletOverlaySnapshot;

/// 旧名兼容：底栏顶层水滴快照通道（_SlidingNavBottom 每帧写入，应用
/// 顶层 DropletOverlayHost 消费渲染）
final navDropletSnapshot = bottomBarDropletChannel.snapshot;

/// 水滴换页弹簧按飞行距离自适应（见 _flightSpringFor）；stiffness 统一
/// 460（ζ≈0.5-0.78 对应 damping 21.5-33.4）
const double kNavDropletStiffness = 460;

/// 距离自适应阻尼：把过冲钉成固定 ~0.06 页签（≈9px）的绝对距离，
/// 而非随飞行距离等比放大的百分比——欠阻尼弹簧过冲百分比只跟 ζ 有
/// 关，2 页签（首页↔插件 ~280px）7.5% 是 21px、1 页签只有 ~10px，
/// 长飞「冲过头」观感远猛于短飞（用户实测）。按距离反解 ζ：
/// f=exp(-πζ/√(1-ζ²)) → ζ=ln(1/f)/√(π²+ln²(1/f))；钳在 [0.5, 0.78]
/// ——0.5 保短程仍有明显回弹，0.78 保证长程不变成纯平移
SpringDescription flightSpringFor(double dist) {
  final f = (0.06 / dist.abs()).clamp(0.026, 0.7);
  final lnf = -math.log(f);
  final zeta = (lnf / math.sqrt(math.pi * math.pi + lnf * lnf)).clamp(
    0.5,
    0.78,
  );
  return SpringDescription(
    mass: 1,
    stiffness: kNavDropletStiffness,
    damping: 2 * zeta * math.sqrt(kNavDropletStiffness),
  );
}

/// 落定判定容差（用于 SpringSimulation.tolerance）：默认 0.001 页签
/// ≈0.2px 太苛刻，欠阻尼弹簧的亚像素尾摆会拖住 completed 2-3 帧，
/// 回弹明明已结束水滴还停在大尺寸等才缩——肉眼不可见的 2px/12px/s
/// 即视为落定
const Tolerance kNavDropletTolerance = Tolerance(
  distance: 0.01,
  velocity: 0.06,
);

/// 底栏内容高度：iOS 上 70pt 相对原生 Liquid Glass 标签栏（约 83pt）
/// 明显扁窄（用户反馈 iOS 26 观感），抬到 80pt；安卓维持 70pt 不变。
/// 固定底栏与悬浮液态底栏共用，水滴尺寸随高度比例推导
double get navBarContentHeight =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS ? 80.0 : 70.0;

class SlidingNavBottom extends StatefulWidget {
  const SlidingNavBottom({
    super.key,
    required this.index,
    required this.items,
    required this.onSelect,
    this.lens = false,
    this.glassBuilder,
    this.lensBoost = 1.0,
    this.edgeBoost = 1.0,
    this.dropletChroma = 0.5,
  });

  final int index;
  final ValueChanged<int> onSelect;

  /// 页签列表（含按需出现的插件伪页签），由 shell 侧按设置传入
  final List<BottomNavItem> items;

  final bool lens;

  final double lensBoost;
  final double edgeBoost;
  final double dropletChroma;

  final Widget Function(Widget content)? glassBuilder;

  @override
  State<SlidingNavBottom> createState() => SlidingNavBottomState();
}

class SlidingNavBottomState extends State<SlidingNavBottom>
    with TickerProviderStateMixin {
  void setPageState(VoidCallback fn) => setState(fn);

  AnimationController? pressC;

  AnimationController? moveC;

  Ticker? springTickerC;

  Duration springLast = Duration.zero;

  bool navDragging = false;

  double dragPos = 0;

  double dragVel = 0;

  // 横向拉伸/纵向压扁形变弹簧（库内配方）
  final DropletDeformSpring defX = DropletDeformSpring();

  final DropletDeformSpring defY = DropletDeformSpring();

  Duration? lastDragTime;

  // ---- 手动拖拽换页的水滴跟手（消费 PageSwitchTabView.tabSwipePageFraction）----
  // 页面横拖时水滴在相邻页签间等比插值+保持液态胀大，随页面实时移动；
  // 松手（弹滚边界，fraction 归 -1）即刻脱钩交还弹簧动画，收敛到预测
  // 落定页签（tabSwipeReleasePage）
  bool pageDrag = false;

  double pageDragPos = 0;

  double pageDragVel = 0;

  /// 拖拽末段运动方向（缓速松手时回弹方向兜底用）
  double pageDragDir = 1;

  int lastPageUs = 0;

  /// 底栏玻璃胶囊定位键：顶层水滴快照在帧末用它实测栏的屏幕位置
  final GlobalKey barKey = GlobalKey();

  /// 页签内容组锚点（每 tab 一把，包住「图标+文字」竖排整组）：水滴
  /// 垂直中心跟随实测组中心——视觉居中要以整组为准，锚图标中心会把
  /// 文字压在圆的下缘（观感偏上），锚 bar 算术中心与组中心等价但经
  /// 组锚点实测免受内容布局变化影响
  List<GlobalKey> anchorKeys = const [];

  /// 树内水滴（降级路径）用的内容组中心纵坐标缓存（NaN=未量到，回退 bar 中心）
  double _anchorCyLocal = double.nan;

  /// 栏内容捕获键：包住 tabRow（图标+文字）的 RepaintBoundary。液态
  /// 期间低频 toImage 成纹理喂底栏玻璃 shader 采样器 1（Xianyu
  /// tabsBackdrop 等价物），水滴圆内折射出整个底部栏图标
  final GlobalKey tabCaptureKey = GlobalKey();

  /// 最近一次栏内容捕获（null=尚未捕获，shader uIconOn=0 仅折射玻璃面）
  NavDropletTabTexture? tabTex;

  /// 上次捕获时刻（120ms 节流：图标 accent 变色/布局微动重捕获）
  DateTime tabTexAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool tabCaptureScheduled = false;

  /// 上一帧帧末实测的 tabRow 屏幕矩形（几何稳定门）：与当前帧不同 =
  /// 入场动画/视图尺寸未定，localToGlobal rect 与 toImage 内容不一致
  Rect? lastTabRect;

  /// 几何稳定探测续帧计数（上限 40 帧 ≈ 670ms，防动画永不落定时空旋）
  int tabRectRetries = 0;

  /// State 装载时刻：冷启动入场动画（栏内容 stagger/pop，图标内容级
  /// 放大，rect 稳定门探不到）结束前的首捕会把放大帧烘焙进纹理并被静
  /// 息水滴永久沿用（用户截图：巨大红图标+双胶囊弧+黑缺口）——首捕
  /// 推迟到装载 2.5s 后
  final DateTime bornAt = DateTime.now();

  /// 本页被覆盖路由的转场动画。壳层视差平移（_SmoothFadeForwards 的
  /// -25% 平移）由它驱动：转场每帧 tick 重建底栏 → _syncSnapshot 帧末
  /// 量到实时几何 → 顶层水滴全程跟随，不会把转场中间几何烙进快照。
  /// 没有它，pop 首帧 rebuild 时几何尚未变化（与冻结值相同）→ 追帧链
  /// 不续 → 转场全程盲区，快照停在错误位置，直到下一次交互才飞回。
  Animation<double>? coverAnim;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anim = ModalRoute.of(context)?.secondaryAnimation;
    if (!identical(anim, coverAnim)) {
      coverAnim?.removeStatusListener(onCoverAnimStatus);
      coverAnim = anim;
      anim?.addStatusListener(onCoverAnimStatus);
    }
  }

  @override
  void initState() {
    super.initState();
    move.value = dispIndexOf(widget.index).toDouble();
    move.addStatusListener(onMoveStatus);
    // 并行起飞的收缩兜底：点击换页胀大与位置弹簧同帧并行（对齐 Xianyu
    // animateToValue），弹簧先落定时 _onMoveStatus 会被 _press.isAnimating
    // 守卫放过——胀大 completed 在此补触发收缩；反之（胀大 150ms 先完成）
    // 仍由 _onMoveStatus 常规路径收缩
    pressController.addStatusListener(onPressStatus);
    tabSwipePageFraction.addListener(onPageFraction);
  }

  /// 点击换页的「放大飞行」态：true=水滴应保持液态放大，直到换页
  /// 弹簧自然落定（completed）再收缩归位——与横滑换页同语言
  bool flight = false;

  @override
  void didUpdateWidget(covariant SlidingNavBottom oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 导航栏管理改排序后 items 顺序变了但 index（分支索引）可能不变，
    // 水珠必须跟随新显示位，否则停在上一个顺序的旧位置
    final orderChanged = !sameDisplayOrder(widget.items, oldWidget.items);
    // 页面横拖中：水滴由 tabSwipePageFraction 逐帧驱动，index 半程变更
    // 的弹簧不得抢写 _move（拖拽落定的收敛由 _onPageFraction 统一接管）
    if (!navDragging && !pageDrag) {
      if (orderChanged) {
        flight = false;
        move.stop();
        move.value = dispIndexOf(widget.index).toDouble();
        pressController.reverse();
      } else if (widget.index != oldWidget.index) {
        // 点击换页对齐 Xianyu DampedDragAnimation.animateToValue（2026-11-27
        // 用户对照源码定稿）：胀大（pressSpec）与位置弹簧「同帧并行」——
        // 边飞边胀，落定统一收缩；旧「原地胀满→链式起飞」的原地干等一拍
        // 已撤。半胀连点改靶同语言：直接换靶、带旧弹簧当前速度接力（上游
        // mutatorMutex cancel + animateTo(initialVelocity) 同构）；收缩由
        // _onMoveStatus / _onPressStatus 双兜底触发（谁后完成谁触发）
        flight = true;
        startFlightSpring(move.isAnimating ? move.velocity : 0);
        // 点击换页 bloom 对齐 BiliPai LiquidIndicatorMotion
        // pagerPressProgress：绽放跟随 sin(π·frac(position))——中途绽放
        // 一次、两端点回归（不全程满按压，用户对照 BiliPai 反馈）。此
        // 处回撤 tap-down 已起的按压量，飞行中由 build 的 flightBloom
        // 接管；旧「press 顶满 1 全程飞行」观感即「完全体从静态放大到
        // 按压大小才移动」
        pressController.reverse();
      }
    }
  }

  @override
  void dispose() {
    // 栏内容纹理不清不释放：底栏卸载重挂（二级页 push/pop）时后继挂载
    // 在 _captureTabRowWhenStable 开头继承该纹理，静息水滴图标即时恢复；
    // 若此后永久不再挂载（横屏侧栏模式），仅滞留一张 ui.Image 至进程
    // 结束（可接受）。旧图统一在替换路径帧末释放（_captureTabRowWhenStable）
    // 底栏卸载（横屏侧栏/固定底栏切换等）时清顶层水滴快照，防残影。
    // 帧末清理由库内通道统一提供（clearSnapshotDeferred，顶栏 dispose 同
    // 口径）：dispose 可能发生在 finalizeTree 的锁定窗口（chrome 整树
    // 卸载帧），同步写 ValueNotifier 会通知顶层水滴宿主在锁定树中
    // setState 抛「widget tree was locked」异常
    bottomBarDropletChannel.clearSnapshotDeferred();
    tabSwipePageFraction.removeListener(onPageFraction);
    coverAnim?.removeStatusListener(onCoverAnimStatus);
    moveC?.dispose();
    springTickerC?.dispose();
    pressC?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    return AnimatedBuilder(
      // _coverAnim（被覆盖路由转场）参与驱动：转场期间每帧重建并实测
      // 栏几何，快照水滴跟随壳层视差全程移动，不再冻结在转场中间值
      animation: Listenable.merge([move, pressController, coverAnim]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final overlayDroplet = widget.lens && widget.glassBuilder != null;
          final maxW = constraints.maxWidth;
          final maxH = overlayDroplet
              ? navBarContentHeight
              : (constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : navBarContentHeight);
          final tabW = (maxW - 20) / items.length;
          // 水滴直径：0.95 倍内容高（用户要求加大——0.8 倍圈住图标+文字
          // 太紧，Xianyu 水滴几乎占满栏内容高）。按压胀大走 overlay 不受
          // 此限；树内降级路径的 k 钳（maxH/dropH）仅兜底防溢出
          final dropH = (maxH * 0.95).clamp(56.0, 72.0);
          final pos = navDragging
              ? dragPos
              : pageDrag
              ? pageDragPos
              : move.value;

          // 自愈兜底：水珠静息位必须等于选中页签的显示位。didUpdateWidget
          // 的弹簧动画可能被转场锁帧/外部 stop 等打断而停在半途，这里检测
          // 到非拖拽、非动画下的偏离时修正。
          // 不能在本回调（LayoutBuilder 布局期嵌套 buildScope）里直接赋
          // _move.value：赋值会 notifyListeners → AnimatedBuilder.setState，
          // 给布局回调的祖先标脏被框架禁止（「setState() or markNeedsBuild()
          // called during build」），异常还会中止当帧子树更新——指示器冻结
          // 在旧帧、修正永不落地（debug logcat 反复复现）。改为帧末执行：
          // 帧回调里标脏合法，下一帧按修正值落位收敛，不会循环
          // 放大飞行窗口（_flight，弹簧未启动）同样豁免：此时
          // !_move.isAnimating 成立，兜底会把水滴瞬移到目标页签，
          // 「先放大再移动」的分相就被打穿成直接平移
          if (!navDragging && !pageDrag && !flight && !move.isAnimating) {
            final target = dispIndexOf(widget.index).toDouble();
            if ((move.value - target).abs() > 0.001) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    navDragging ||
                    pageDrag ||
                    flight ||
                    move.isAnimating) {
                  return;
                }
                final now = dispIndexOf(widget.index).toDouble();
                if ((move.value - now).abs() > 0.001) {
                  move.value = now;
                }
              });
            }
          }

          final pageDragging = navDragging || pageDrag;
          // 速度接力：拖拽中用触点速度；松手后弹簧飞行速度接管，水滴
          // 随减速自然收缩，避免落定瞬间形态突变
          final velTab = pageDragging
              ? dragVel.abs()
              : (move.isAnimating ? move.velocity.abs() : 0.0);
          final velPx = velTab * tabW;
          final dragMf = pageDragging
              ? math.max(0.18, (velPx / 2600).clamp(0.0, 1.0))
              : dropletVelocityMf(velPx);
          final pressG = Curves.easeOut.transform(pressController.value);
          // 点击换页飞行 bloom（BiliPai LiquidIndicatorMotion
          // .pagerPressProgress 同构）：sin(π·frac(position))——源/靶两
          // 端点 0、相邻页签之间绽放一次峰值 1。配 _startFlightSpring 的
          // press 回撤，「静态→完全体→移动」的旧分相改为「边移边绽」
          final flightBloom = (flight && !navDragging && !pageDrag)
              ? math
                    .sin(math.pi * (move.value - move.value.floorToDouble()))
                    .clamp(0.0, 1.0)
              : 0.0;
          // 页面横拖没有 _press 按压量（那是页签自身的按下动画），水滴
          // 只有速度分量、胀大和高光都弱于点击态。补等效按压分量 1.0，
          // 让滑动水滴与点击水滴观感一致（速度分量继续叠加，甩动更胀）
          final effPress = math.max(
            math.max(pressG, flightBloom),
            pageDrag ? 1.0 : 0.0,
          );
          final mf = math.max(effPress, dragMf);

          if (pageDragging && !springTicker.isActive) ensureTicker();

          // 按压胀大系数：恢复原档（2026-11-26 用户定稿「水滴大小也恢复」）
          // ——按压/速度增益与上限在库内配方（kDropletPressGain 0.39、
          // kDropletVelocityGain 0.22、上限 1.39 = LiquidIndicator 56dp→78dp
          // bloom），纵向鼓出 ×kDropletBulge 不变
          double k =
              1 + dragMf * kDropletVelocityGain + effPress * kDropletPressGain;
          if (!overlayDroplet) {
            // 树内水滴（玻璃引擎降级路径）嵌入玻璃内部，按住胀大被玻璃裁剪，
            // 上限钳到栏高防硬切边。overlay 顶层水滴不钳——它画在 mini 播放条
            // 之上，鼓出栏缘覆盖折射上方内容正是设计意图。
            k = math.min(k, maxH / dropH);
          } else {
            k = math.min(k, kDropletPressCap);
          }
          final stretchX = pageDragging ? defX.x : 0.0;
          final stretchY = pageDragging ? defY.x : 0.0;
          // 红色胶囊（非液态）样式：滑动选择时长度收一点，松手回到原长。
          // 用 _press 驱动，收和放都是 150ms 平滑过渡，不会在松手瞬间硬跳；
          // 横向也不再跟着 k 变长，否则快速拖动时反而比静止时更长。
          final squeeze = widget.lens ? 1.0 : 1 - pressG * 0.15;
          final sx = widget.lens
              ? k * (1 + stretchX)
              : (1 + stretchX) * squeeze;
          final sy = k * (1 + stretchY);

          final d = dropH;
          final bool scaledIndicator = overlayDroplet;
          // 静息态 = 深色底座胶囊（对齐 Xianyu：静息是深色玻璃底片，
          // 不做折射）；按下/拖动放大时才切液态透镜（通透折射整个背景）
          final dropletOn =
              pageDragging ||
              pressG > 0.005 ||
              dragMf > 0.005 ||
              flightBloom > 0.005;
          Widget indicator;
          if (widget.lens && dropletOn) {
            // 折射参数对齐 Xianyu LiquidGlassTuning：refractionHeight 10dp、
            // refractionAmount 14dp（按 56dp 水滴比例换算）——band 16/amount 18
            // 的旧配方边带近参考 2 倍厚，色散被摊薄成宽白边。
            // band 随按压 10→30dp（配方在库内 dropletBand）：Xianyu 按压
            // 态 refractionHeight 放大到接近水滴半径，底栏边缘穿过水滴
            // 中部也在折射带内被大幅弯折（「底栏弯曲」的核心）；固定
            // 10dp 只弯贴边细环，栏缘穿过内部 1:1 区纹丝不动（用户对比
            // 截图否决）
            final band = dropletBand(d, mf, edgeBoost: widget.edgeBoost);
            final amount =
                dropletRefractBase(d, lensBoost: widget.lensBoost) * mf;
            final press = pressG.clamp(0.0, 1.0);
            indicator = ClipOval(
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  LiveLiquidSurface(
                    radius: scaledIndicator ? d * sy / 2 : d / 2,
                    droplet: true,
                    dropletDepth: press,
                    dropletBand: band,
                    dropletRefract: amount,
                    dropletChroma: widget.dropletChroma,
                    refract: amount,
                    chroma: widget.dropletChroma,
                    blurSigma: 0,
                    // 栏面同款玻璃底色仅作 shader 不可用时的兜底 tint；
                    // 启用后按折射内容亮度动态反色（同顶层静息水滴，
                    // 浅色内容上深色环/白水滴隐形一并修复）
                    backgroundColor: xianyuGlassTint(
                      Theme.of(context).brightness == Brightness.dark,
                      LiquidGlassQuality.medium,
                    ),
                    tintInvert: true,
                    iconAccent: Theme.of(context).colorScheme.primary,
                    specular: 0.12,
                    edgeAmount: band,
                    saturation: 1.4,
                    depthEffect: 1.0,
                    child: const SizedBox.expand(),
                  ),
                  // 放大态同为通透透镜：阴影只属于静息深色底座
                  CustomPaint(
                    painter: DropletEdgePainter(
                      press,
                      Theme.of(context).brightness == Brightness.dark,
                      thicknessShadow: false,
                    ),
                  ),
                ],
              ),
            );
          } else {
            if (widget.lens) {
              // 静息液态水滴已并入顶层 overlay，与按压水滴同一渲染管线
              // （用户要求「和放大的水滴对齐」）：树内不再渲染。原因——
              // 树内嵌套采样拿不到玻璃引擎的磨砂 backdrop，shader 玻璃面
              // 回退成不透明灰块且盖住图标（用户截图否决）；overlay 的
              // backdrop = 页面+栏面完整渲染结果，白玻璃面/捕获图标纹理/
              // 边带折射与按压态完全一致，静息仅 depth=0（零放大）
              indicator = const SizedBox.shrink();
            } else {
              // 非液态：红色胶囊
              indicator = DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(d / 2),
                ),
                child: const SizedBox.expand(),
              );
            }
          }

          // 液态指示器横向 1.3 倍纵轴：按压水滴成宽 stadium（Xianyu
          // LiquidIndicator 同构，用户实测认可），静息底座同宽但形状是
          // 连续曲率圆角矩形（「和底栏一样的长方形圆」，纯椭圆已否决）
          final indicatorW = widget.lens ? d * 1.30 : (tabW - 8);

          if (anchorKeys.length != items.length) {
            anchorKeys = List.generate(items.length, (_) => GlobalKey());
          }

          final tabRow = Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: NavTab(
                        item: items[i],
                        // 液态模式基础行全灰（Xianyu glass 模式同构："In
                        // glass mode the moving capture owns the accent"，
                        // 基础行不保留路由选中色）——高亮由透镜内图标
                        // accent 重着色承担（槽 43-45）：水滴扫过时罩住的
                        // 部分即时上色、露出的部分即时去色（像素级边界）。
                        // 此前的 coverage 渐变/边界二值方案均被用户否决。
                        // solidGray：半透明灰会冲淡透镜 accent（见 _NavTab）
                        // 非液态保持静态选中色
                        selection: widget.lens
                            ? 0.0
                            : (items[i].branchIndex == widget.index
                                  ? 1.0
                                  : 0.0),
                        solidGray: widget.lens,
                        anchorKey: anchorKeys.length == items.length
                            ? anchorKeys[i]
                            : null,
                        // 图标恒自然尺寸（2026-11-27 用户定稿「按压水滴内
                        // 图标与真实图标同尺寸，类似 xianyu」）：旧树内水
                        // 滴时代的选中 1.38× 弹跳（28bfa9c1「真图标缩放
                        // 1.38x 滑出水滴边界」——小胶囊在图标后面、图标弹
                        // 大滑出边界）在现行 1:1 overlay 管线里成了遗留：
                        // Transform.scale 是绘制期放大（22px 字形栅格后拉
                        // 1.38 倍），捕获纹理把弹大图标拍进去、compositeIcon
                        // 1:1 贴回 = 水滴内图标比自然图标大一圈且发糊（用户
                        // 11-27 截图「图标明显大一圈、清晰度不高」）。改恒
                        // 1.0 后真实图标/捕获纹理/水滴合成三方同为自然尺寸，
                        // 静息与按压一致；孔/水滴几何/合成机制均不动
                        iconScale: 1.0,
                        onTap: () => widget.onSelect(items[i].branchIndex),
                        suppressSplash: widget.lens,
                      ),
                    ),
                ],
              ),
            ),
          );

          // 液态路径：真实图标在水滴圆内让位 shader 重画的 1:1 捕获图标
          //（反圆裁剪，仅栏顶以下——越过栏顶的 badge 不裁，overlay 折射
          // 层不含栏内容，裁掉会凭空消失）；RepaintBoundary 在裁剪内侧，
          // 捕获的纹理不裁（完整图标行）。非液态/降级路径不裁不包。裁剪
          // 必须只作用于绘制（_PaintOnlyHoleClip）——静息水滴也由 overlay
          // 重画图标后孔恒存在，ClipPath 连命中一起裁会让图标区域的点击/
          // 长按穿透底栏落到页面内容（误开歌单/来源弹层、长按无水滴的
          // 根因）。
          //
          // 孔恒开（Xianyu 现行同构，2026-11-26 用户定稿「他图标不会有
          // 变化」）：tabRow 图标画在透镜之上，永不随透镜弯折/放大——
          // 玻璃面折射的是无图标栏面（按压亦然），捕获图标 1:1 原位合成。
          // 旧「液态关孔、实图标留在 backdrop 里随透镜弯折」作废
          final tabRowVisible = overlayDroplet
              ? PaintOnlyHoleClip(
                  clipper: DropletHoleClipper(
                    contentKey: tabCaptureKey,
                    barKey: barKey,
                    // 开孔门控=库内 dropletHoleActive（顶栏 pill 同语义）：
                    // 液态恒开孔（真实图标让位折射图标）；冷启动首捕窗口
                    // （_tabTex 未到货）且非液态时不裁孔——此刻静息 overlay
                    // 水滴不渲染（顶层宿主静息等纹理门控），孔开着会把真
                    // 图标裁没 = 灰色空泡
                    active: dropletHoleActive(
                      liquid: dropletOn,
                      textureReady: tabTex != null,
                    ),
                  ),
                  child: RepaintBoundary(key: tabCaptureKey, child: tabRow),
                )
              : tabRow;

          final gestures = Listener(
            onPointerDown: widget.lens
                ? (e) => onPointerDown(e, tabW, items.length)
                : null,
            onPointerUp: widget.lens ? (_) => setPressed(false) : null,
            onPointerCancel: widget.lens ? (_) => onPressCancel() : null,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: (d) => onDragStart(d, tabW, items.length),
              onHorizontalDragUpdate: (d) =>
                  onDragUpdate(d, tabW, items.length),
              onHorizontalDragEnd: (d) => onDragEnd(d, tabW, items.length - 1),
              onHorizontalDragCancel: () => onDragCancel(items.length - 1),
              child: Stack(
                children: [
                  // 树内水滴渲染在 tabRow 之下（Xianyu 同构：indicator 在
                  // icon 层下层，折射只作用栏后内容，图标始终清晰在最上）。
                  // 玻璃引擎可用时静息也走树内（!dropletOn），按压胀大才
                  // 交给顶层 overlay（!dropletOn 时 overlay 静息不画）
                  if (!overlayDroplet || !dropletOn)
                    Builder(
                      builder: (context) {
                        // 树内水滴（降级路径）同样锚定实测内容组中心：
                        // build 期布局未定，先用量到的上一帧值，帧末校准
                        final cy = _anchorCyLocal.isFinite
                            ? _anchorCyLocal
                            : maxH / 2;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          final b =
                              barKey.currentContext?.findRenderObject()
                                  as RenderBox?;
                          if (b == null || !b.attached || !b.hasSize) return;
                          final measured = anchorGroupCyLocal(
                            b,
                            fallback: maxH / 2,
                          );
                          if ((_anchorCyLocal - measured).abs() > 0.1) {
                            _anchorCyLocal = measured;
                            setState(() {});
                          }
                        });
                        return Positioned(
                          left: 10 + pos * tabW + (tabW - indicatorW) / 2,
                          top: cy - dropH / 2,
                          height: dropH,
                          width: indicatorW,
                          child: IgnorePointer(
                            child: Transform(
                              alignment: Alignment.center,
                              transform: Matrix4.diagonal3Values(sx, sy, 1)
                                ..setEntry(0, 1, dragVel.sign * defX.x * 0.15),
                              child: indicator,
                            ),
                          ),
                        );
                      },
                    ),
                  // 行压扁已撤（几何自洽优先）：按压时压扁变换会让
                  // 水滴圆心/孔洞（跟行实测，含变换）与图标纹理（恒
                  // 等变换的捕获 rect）三方错位——真实图标被孔盖住、
                  // 图标副本偏位（用户截图）。底栏缩小感由透镜边带
                  // 折射弯折内容表达
                  tabRowVisible,
                ],
              ),
            ),
          );

          if (overlayDroplet) {
            // 按压放大水滴：原样式原大小（k 上限 1.39、纵向
            // ×kDropletBulge 鼓出栏缘）
            final w = indicatorW * sx;
            final h = dropH * (1 + (sy - 1) * kDropletBulge);
            var cx = 10 + pos * tabW + tabW / 2;
            // 栏缘墙：放大水滴的渲染落点钳在栏内容区内。只钳快照 cx、
            // 不钳 pos 本体——弹簧回弹与拖拽插值不受影响，撞墙段由
            // 尺寸脉冲继续表达回弹。墙深 16 = 8 基础余量 + 6 外扩余量
            // + 2 贴壁微露。
            // 钳制前校验区间：转场/首帧布局 maxW 可能极小（push 期间
            // 0 宽过场），此时 16+w/2 > maxW-16-w/2，clamp 直接抛
            // ArgumentError 且每帧 fatal——底栏整树不渲染（真机日志
            // Invalid argument(s): 59.225 定位）。退化时跳过钳制
            final wallLo = 16 + w / 2;
            final wallHi = maxW - 16 - w / 2;
            if (wallHi >= wallLo) {
              cx = cx.clamp(wallLo, wallHi);
            }
            // 顶层水滴快照：水滴不再渲染在底栏树内，而是逐帧把几何/参数写进
            // navDropletSnapshot（库内通用通道），由 app.dart 顶层
            // DropletOverlayHost（位于 mini 播放条之上）绘制——长按放大鼓出
            // 栏缘、覆盖并折射上方内容，不再被顶层播放条盖住上缘。
            // rect 在帧末实测（此时布局已定，localToGlobal 含显隐动画变换）。
            final isDark = Theme.of(context).brightness == Brightness.dark;
            syncSnapshot(
              cx: cx,
              w: w,
              h: h,
              maxH: maxH,
              liquid: dropletOn,
              radius: d * sy / 2,
              // 边带折射恒定全强度（用户否决随按压缩放：静息水滴在内容
              // 丰富背景上没有折射定义就糊成一团看不见）。方向静息与按压
              // 一致（镜缘内容向外推开，Xianyu 折弯同构）。
              // ×kDropletRefractBoost 基础强化恢复（「折射大小调回去」
              // 2026-11-26 用户定稿）
              refract:
                  dropletRefractBase(d, lensBoost: widget.lensBoost) *
                  kDropletRefractBoost,
              // band 随按压 10→30dp（同树内按压路径，配方 dropletBand）：
              // Xianyu 按压态 refractionHeight 接近水滴半径，底栏边缘穿过
              // 水滴中部也被大幅弯折；固定 10dp 栏缘在内部 1:1 区不动
              //（用户否决）
              band: dropletBand(d, mf, edgeBoost: widget.edgeBoost),
              chroma: widget.dropletChroma,
              shear: dragVel.sign * defX.x * 0.12,
              depth: 1.0 * mf,
              press: pressG.clamp(0.0, 1.0),
              isDark: isDark,
            );
            // 捕获 tabRow 纹理（shader 采样器 1）：水滴圆内合成图标。
            // 静息也捕获——静息水滴已并入 overlay 同一管线（图标来自
            // 纹理，实图标被孔裁剪让位），只在液态捕获会让静息玻璃面
            // 空白无图标（用户截图否决）
            scheduleTabCapture(liquid: overlayDroplet);
            return widget.glassBuilder!(
              SizedBox(key: barKey, height: maxH, child: gestures),
            );
          }
          if (navDropletSnapshot.value != null) {
            // 降级为树内水滴（玻璃引擎不可用）时清掉顶层快照，避免残影
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) navDropletSnapshot.value = null;
            });
          }
          return gestures;
        },
      ),
    );
  }
}
