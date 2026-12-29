import 'ui_image_safe_dispose.dart';
import 'package:liquid_droplet_glass/liquid_droplet_glass.dart' show GlassChromeFrameData;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../ui/blur_budget.dart';

/// chrome 液态玻璃「最后一帧」缓存。
///
/// 转场动画中 ImageFilter.shader 的 backdrop 采样在部分设备（Impeller）
/// 上失效，chrome 条（悬浮顶栏/悬浮搜索条/底部导航）被迫降级为纯 blur，
/// 液态观感整段丢失。本模块在 chrome 可见且空闲时整屏抓一帧——chrome
/// 条的液态渲染输出就在这一帧里（toImage 边界内含 backdrop 内容时
/// shader 采样正确，同 RouteStaticSnapshot 的页内玻璃）；转场中各
/// chrome 玻璃面直接画自己区域的裁剪（drawImageRect，无任何采样），
/// 转场结束再交叉淡回实时渲染，观感全程连续。
class ChromeGlassFrame implements GlassChromeFrameData {
  ChromeGlassFrame({
    required this.image,
    required this.dpr,
    required this.logicalSize,
    this.region,
  });

  @override
  final ui.Image image;

  @override
  final double dpr;

  @override
  final Size logicalSize;

  /// 滚动补帧只抓 chrome 玻璃面并集区域（逻辑屏幕坐标），把滚动中
  /// 20Hz 的整屏 toImageSync 全场景重渲染（首页等重页签的滚动分段
  /// 卡顿主源）降为小区域重渲染；null = 整屏抓帧（静置/落定帧）。
  /// 消费端源矩形 = 面静止原点 − region.topLeft 后再乘 dpr。
  @override
  final Rect? region;
}

/// 最近一帧整屏缓存；null = 尚未抓到（消费方回落原降级路径）
final ValueNotifier<ChromeGlassFrame?> chromeGlassFrame =
    ValueNotifier<ChromeGlassFrame?>(null);

/// 根层捕获边界（app.dart 根 Stack：背景+路由子树+chrome+mini 播放条，
/// 不含水滴顶层宿主/播放页 Navigator——水滴不能把自己烘进折射源）。
/// 水滴透镜的页面纹理捕获源：此前用 shell 页面子树边界，mini 播放条
/// （根层 overlay）与顶栏 chrome、二级页内容都在边界外，透镜越界采样
/// 回退实时 backdrop（本机读黑）→ 按压鼓出带折射不到 mini 条、顶栏
/// pill 无内容内折射。根层边界一并提供上述全部内容
final GlobalKey appRootCaptureKey = GlobalKey();

/// 水滴页面纹理专用纯内容捕获边界（背景+路由页面子树，不含壳层底栏/
/// 顶栏玻璃与 mini 播放条），避免抓帧重挂 chrome 玻璃 BackdropFilterLayer。
final GlobalKey dropletPageCaptureKey = GlobalKey();

const Duration kPageCaptureInterval = Duration(milliseconds: 50);

/// 水滴抓屏 50ms（20Hz）无条件节流判定：松手后 tabSwipePageFraction=-1
/// 但水滴弹簧仍在动，同样受此窗口限制。
bool shouldThrottlePageCapture(DateTime now, DateTime lastCaptureAt) {
  return now.difference(lastCaptureAt) < kPageCaptureInterval;
}

/// 按 shader 水滴折射/色散公式核算的最大向外采样伸距推导捕获余量。
/// pc = p - dsh*grad（向内收），色散采样 pc ± s*off（off=dsh*grad*k，
/// k=chroma*dispW<=chroma）。s∈[-1,1] 时相对圆周边缘 p 的位移为
/// (s*k-1)*dsh*grad：k<=1 时恒向内，k>1 时向外最大伸距=(k-1)*dshMax。
double dropletCaptureMargin({required double refract, required double chroma}) {
  final k = math.max(0.5, chroma); // LiquidDropletLens: max(0.5, chroma)
  final maxOutward = refract > 0 ? refract * math.max(0.0, k - 1.0) : 0.0;
  return (maxOutward * 1.3 + 24.0).clamp(40.0, 64.0);
}

/// 两矩形边缘间的最短欧氏距离（相交时为 0）。
double rectEdgeDistance(Rect a, Rect b) {
  final dx = math.max(0.0, math.max(a.left - b.right, b.left - a.right));
  final dy = math.max(0.0, math.max(a.top - b.bottom, b.top - a.bottom));
  return math.sqrt(dx * dx + dy * dy);
}

/// 精确水滴周边捕获区域：仅当 mini 条距水滴在 margin 范围内才并入。
Rect dropletCaptureRegion(
  Rect dropletRect,
  Rect rootRect, {
  Rect? miniRect,
  required double margin,
}) {
  var region = dropletRect.inflate(margin).intersect(rootRect);
  if (miniRect != null &&
      !miniRect.isEmpty &&
      rectEdgeDistance(dropletRect, miniRect) <= margin) {
    region = region.expandToInclude(miniRect.inflate(8)).intersect(rootRect);
  }
  return region;
}

/// shell 写入：液态材质 + 竖屏悬浮 chrome 可见（根页签、未被二级页压住）
/// 时为 true。抓帧只发生在可见态，保证缓存里的 chrome 区域就是有效液态帧。
final ValueNotifier<bool> chromeGlassFrameActive = ValueNotifier<bool>(false);

/// 滚动补帧额外覆盖区域登记（如 mini 播放条带）：返回逻辑屏幕坐标矩形
/// （已含 blur 采样余量外扩）。滚动补帧只抓 chrome 玻璃面并集，mini 条
/// 不在 _chromeFaceOrigins——停靠在底栏旁时靠外扩余量沾边还能刷到，
/// 自由位（屏幕中部）时与并集不相交，裁剪条全程冻结（透底内容冻结感）。
/// 宿主（MiniPlayerOverlay）挂载时登记、卸载时按回调身份移除；多实例或
/// 新旧重建乱序时旧实例 dispose 不会误清新实例登记。返回逻辑屏幕坐标
/// 矩形（已含 blur 采样余量外扩）；返回 null = 当前无额外区域
final List<Rect? Function()> _rollingExtraProviders = [];

void addChromeFrameRollingExtraRegion(Rect? Function() provider) {
  if (!_rollingExtraProviders.contains(provider)) {
    _rollingExtraProviders.add(provider);
  }
}

void removeChromeFrameRollingExtraRegion(Rect? Function() provider) {
  _rollingExtraProviders.remove(provider);
}

Rect? _rollingExtraRegion(Size screen) {
  if (_rollingExtraProviders.isEmpty) return null;
  final screenRect = Offset.zero & screen;
  Rect? out;
  // 拷贝后遍历：回调内若触发宿主重建导致登记表变化也不影响本次
  for (final provider in List.of(_rollingExtraProviders)) {
    final extra = provider();
    if (extra == null || extra.isEmpty) continue;
    final clipped = extra.intersect(screenRect);
    if (clipped.isEmpty) continue;
    out = out == null ? clipped : out.expandToInclude(clipped);
  }
  return out;
}

/// chrome 抓帧边界键（ChromeGlassFrameBoundary 自持，独立于水滴抓帧源
/// appRootCaptureKey）：mini 条不入本边界（见类注释）
final GlobalKey _boundaryKey = GlobalKey();

Timer? _debounce;

bool _capturing = false;

bool _wired = false;

// 补抓截止时刻：门控挡掉的抓帧在门控放开后自动重试，直到该时刻
DateTime _retryUntil = DateTime.fromMillisecondsSinceEpoch(0);

// 滚动中节流抓帧的下次允许时刻：帧供玻璃画裁剪（无 backdrop 采样），
// 50ms 节流（≈3 帧@60Hz）——透底内容滞后与液态波动离散化在模糊下无感
DateTime _lastScrollTickAt = DateTime.fromMillisecondsSinceEpoch(0);
DateTime _lastChromeCaptureAt = DateTime.fromMillisecondsSinceEpoch(0);

/// chrome 抓帧边界（独立 RepaintBoundary，包背景+路由子树，不含 mini
/// 播放条/水滴宿主）。抓帧源不得与 mini 条同界：captureRegionSync 的
/// updateSubtreeNeedsAddToScene 会强制边界内全部 shader backdrop 层重挂，
/// mini 条是该设备上采样最敏感的实例（历史病历：均匀发灰/投影读暗），
/// 重挂即整条读黑且静帧不恢复（70355e94/66eb6bf9 两轮真机实证）。水滴
/// 透镜折射 mini 条改走独立小区域捕获 + Dart 侧合成（见 shell.dart
/// _schedulePageCapture），本边界维持旧口径
///
/// 本 widget 承担抓帧接线（转场沿/滚动节流/落定补抓的调度器）+ 抓帧
/// 边界两层职责
class ChromeGlassFrameBoundary extends StatefulWidget {
  const ChromeGlassFrameBoundary({super.key, required this.child});

  final Widget child;

  @override
  State<ChromeGlassFrameBoundary> createState() =>
      _ChromeGlassFrameBoundaryState();
}

class _ChromeGlassFrameBoundaryState extends State<ChromeGlassFrameBoundary>
    with WidgetsBindingObserver {
  Timer? _lateCaptureTimerA;
  Timer? _lateCaptureTimerB;

  @override
  void initState() {
    super.initState();
    _wire();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      schedule();
      // 首抓落在冷启动早期：字体加载、布局、安全区插值尚未稳定时抓的
      // 帧会被长期持有，之后转场裁剪与稳定后的实时渲染出现字形/位置
      // 漂移（底栏 label 双影、两份不同字号）。启动后追加补抓，让缓存
      // 帧追上稳定后的真实渲染。
      _lateCaptureTimerA = Timer(
        const Duration(milliseconds: 2500),
        () => schedule(),
      );
      _lateCaptureTimerB = Timer(const Duration(seconds: 6), () => schedule());
    });
  }

  // 单例接线：转场结束（信号 false 沿）后安排抓帧，刷新缓存。
  // 抓帧时机 = 落定 + 350ms（chrome 淡入 240ms 完成后）
  void _wire() {
    if (_wired) return;
    _wired = true;
    globalIsTransitioning.addListener(() {
      if (!globalIsTransitioning.value) {
        schedule(const Duration(milliseconds: 350));
      }
    });
    // 转场/换页静默沿采集整屏合成帧（含玻璃外观）：页内液态实例转场期
    // 的 shader 以此为背板（见 _captureGlassTransitionSnapshot）。
    // globalIsTabSwitching 在页签落定沿也要复位触发（从 true→false 的
    // 下降沿同样会进入静默窗口边界判定，此处统一在 _syncGlassSnapshot
    // 内按静默沿判别）
    globalIsTransitioning.addListener(_syncGlassSnapshot);
    globalIsTabSwitching.addListener(_syncGlassSnapshot);
    // 优化 A（零视觉损失降载）：滚动进行中不再做 50ms 滚动抓帧——
    // 实测滚动中 chrome 面走 _paintLive 实时 backdrop，并不消费
    // chromeGlassFrame；而 50ms 一次的整树 addToScene + 离屏 toImageSync
    // 在曲库列表滚动中周期性制造 30–38ms raster 尖峰（实测 j20 14–31 帧/窗），
    // 还会触发监听 chromeGlassFrame 的顶栏水滴宿主随之重建。
    // 这里仅轻量记录最近一次滚动时刻（微秒级，供转场判脏用），停手落定后
    // 仍由下方 globalIsScrolling 归零沿的 scheduleSettledCapture(100ms)
    // 补抓一次干净整屏帧供下次转场裁剪，观感与缓存帧新鲜度均无损。
    globalScrollTick.addListener(() {
      if (!globalIsScrolling.value) return;
      _lastScrollTickAt = DateTime.now();
    });
    // 停手补抓落定帧：滚动中帧内容滞后，落定帧供下一次转场裁剪使用
    globalIsScrolling.addListener(() {
      if (!globalIsScrolling.value) {
        scheduleSettledCapture(const Duration(milliseconds: 100));
      }
    });
  }

  @override
  void didChangeMetrics() {
    // 旋转/分屏等几何变化后旧帧坐标失效，刷新
    schedule(const Duration(milliseconds: 400));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 主题等 Inherited 依赖变化后刷新（去抖 + 门控兜底）
    schedule(const Duration(milliseconds: 400));
  }

  @override
  void dispose() {
    _lateCaptureTimerA?.cancel();
    _lateCaptureTimerB?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(key: _boundaryKey, child: widget.child);
  }
}

/// 去抖安排一次抓帧；抓不抓由门控决定（转场/滚动/拖拽中、chrome 不可见
/// 时跳过并自动补抓，见 _capture/_retry）
void schedule([Duration delay = const Duration(milliseconds: 300)]) {
  _debounce?.cancel();
  // 每次显式安排都重置补抓截止。没有补抓的话：页签切换后 300ms 的
  // 抓帧会被 PageView 滑动（320ms）的 scrolling 门控吞掉，帧永远停留
  // 在上个页签——之后进二级页再返回，转场裁剪+adopt 淡回裁出的都是
  // 上个页签的透底（错页叠加复发）
  _retryUntil = DateTime.now().add(const Duration(seconds: 3));
  _debounce = Timer(delay, _capture);
}

Timer? _settleDebounce;

/// 落定补抓去重入口：与 100ms 停手补抓共用同一个可取消 Timer；触发时
/// 若用户已再次滑动/切换/转场则顺延，不在下一次滑动中插入整屏补抓。
void scheduleSettledCapture([
  Duration delay = const Duration(milliseconds: 100),
]) {
  _settleDebounce?.cancel();
  _retryUntil = DateTime.now().add(const Duration(seconds: 3));
  _settleDebounce = Timer(delay, _runSettledCapture);
}

void _runSettledCapture() {
  if (globalIsScrolling.value ||
      globalIsTabSwitching.value ||
      globalIsTransitioning.value ||
      globalIsDragging.value) {
    if (DateTime.now().isBefore(_retryUntil)) {
      _settleDebounce = Timer(
        const Duration(milliseconds: 150),
        _runSettledCapture,
      );
    }
    return;
  }
  schedule(Duration.zero);
}

// 门控挡掉后的补抓：短间隔重试直到门控放开或截止
void _retry() {
  if (DateTime.now().isAfter(_retryUntil)) return;
  _debounce?.cancel();
  _debounce = Timer(const Duration(milliseconds: 250), _capture);
}

/// chrome 玻璃面静止原点登记表。
///
/// 抓帧只发生在静止屏，此时 localToGlobal 是准确的（无动画在飞），
/// 顺手登记各玻璃面的布局原点；转场裁剪时直接查表，彻底绕开转场中
/// 祖先变换（底栏 hidden 动画 AnimatedScale 0.92⇄1.0）对 localToGlobal
/// 的污染——转场中污染值会把源矩形算偏，裁剪内容与实时渲染错位成
/// 「两个页面叠一起」的双影。此前用沿布局链累计 parentData offset 的
/// walk 规避，但 Scaffold 的 CustomMultiChildLayout 给 body 挂的
/// MultiChildLayoutParentData 不是 BoxParentData，walk 必断链回退
/// （悬浮底栏整树在 Scaffold body 里），双影复发——查表方案对树形
/// 零假设。value 为 null 表示尚未随抓帧登记，调用方回退 localToGlobal
/// （静止时才可能发生，此时 localToGlobal 本就准确）。
final Map<RenderBox, Offset?> _chromeFaceOrigins = {};

void registerChromeFace(RenderBox face) {
  _chromeFaceOrigins[face] = null;
}

void unregisterChromeFace(RenderBox face) {
  _chromeFaceOrigins.remove(face);
}

Offset? chromeFaceStaticOrigin(RenderBox face) => _chromeFaceOrigins[face];

// ── 转场期液态玻璃快照背板 ─────────────────────────────────────────────
// 静默窗口（转场/换页）内 ImageFilter.shader 的 backdrop 采样在部分
// Impeller 设备上失效（整段色块），页内液态实例此前降级为纯 tint 平涂
// =「转场掉玻璃效果」。BiliPai 的做法（SettingsContainerTransition）：
// 转场期被覆盖页走量化快照模糊、前景容器纯 clip 展开——转场中不存在
// 任何「对移动中 backdrop 的实时采样」。本快照即同构物：静默沿同步抓
// 整屏合成帧（含上一稳态的玻璃外观与模糊背板），实例 shader 加
// uSnapOn 分支改采该纹理——液态折射照常输出（内容定格在切页前），
// 合成期零 backdrop 依赖，性能与观感同时保住。

ui.Image? _glassTransitionSnapshot;
double _glassTransitionSnapshotDpr = 0;
bool _glassSnapshotLastSilent = false;
bool _glassSnapshotCapturing = false;

/// 转场静默窗口的整屏合成帧（null = 尚未采集，实例回退 tint 平涂）
ui.Image? get globalGlassSnapshot => _glassTransitionSnapshot;
double get globalGlassSnapshotDpr => _glassTransitionSnapshotDpr;

void _syncGlassSnapshot() {
  final silent = globalIsTransitioning.value || globalIsTabSwitching.value;
  final wasSilent = _glassSnapshotLastSilent;
  _glassSnapshotLastSilent = silent;
  if (!silent || wasSilent) return;
  // 若转场发生在最近一次滚动尚未落定补抓之前（如滑动途中直接点卡片 push），
  // chromeGlassFrame 内容落后于当前滚动位置：主动置空（_chromeFrameUsable
  // 为 false，chrome 面自动回退 _paintLive 实时液态），宁可转场期用实时
  // 液态也不画错位旧帧；转场结束 +350ms 会按原逻辑重新抓干净帧。
  if (_lastScrollTickAt.isAfter(_lastChromeCaptureAt)) {
    final stale = chromeGlassFrame.value;
    if (stale != null) {
      chromeGlassFrame.value = null;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          disposeImageSafe(stale.image);
        });
      });
    }
  }
  _captureGlassTransitionSnapshot();
}

void _captureGlassTransitionSnapshot() {
  if (_glassSnapshotCapturing) return;
  final ctx = _boundaryKey.currentContext;
  final box = ctx?.findRenderObject();
  if (ctx == null || box is! RenderRepaintBoundary || !box.attached) return;
  final dpr = View.of(ctx).devicePixelRatio;
  // 层树在静默沿仍是上一稳态的绘制结果：idle 相位同步抓（捕获的是
  // 降级前内容）；帧内相位（程序式导航在 build 中触发）无法安全光栅，
  // 延到本帧 postFrame——产物为第一降级帧（tint 面），shader 采它
  // 观感不劣于纯 tint 平涂，仅无折射细节
  void capture() {
    if (_glassSnapshotCapturing) return;
    _glassSnapshotCapturing = true;
    try {
      final img = captureRegionSync(box, dpr);
      if (img == null) return;
      final old = _glassTransitionSnapshot;
      _glassTransitionSnapshot = img;
      _glassTransitionSnapshotDpr = dpr;
      if (old != null) {
        // 两帧延迟释放（消费端 paint 可能仍持有引用，口径同 chrome 帧链）
        SchedulerBinding.instance.addPostFrameCallback((_) {
          SchedulerBinding.instance.addPostFrameCallback((_) {
            disposeImageSafe(old);
          });
        });
      }
    } finally {
      _glassSnapshotCapturing = false;
    }
  }

  final phase = SchedulerBinding.instance.schedulerPhase;
  if (phase == SchedulerPhase.idle ||
      phase == SchedulerPhase.postFrameCallbacks) {
    capture();
  } else {
    SchedulerBinding.instance.addPostFrameCallback((_) => capture());
  }
}

/// 已登记 chrome 玻璃面的屏幕并集区域（逻辑坐标，裁到屏幕内）。
/// 滚动补帧只重渲染该区域——各面在滚动中位置固定，localToGlobal 准确；
/// 无已登记面时返回 null 回退整屏抓帧
Rect? _chromeUnionRegion(Size screen) {
  _chromeFaceOrigins.removeWhere((face, _) => !face.attached);
  Rect? union;
  for (final face in _chromeFaceOrigins.keys) {
    final rect = face.localToGlobal(Offset.zero) & face.size;
    union = union == null ? rect : union.expandToInclude(rect);
  }
  // mini 条带等依赖缓存帧的区域并入：保证其裁剪条滚动中同步刷新
  final extra = _rollingExtraRegion(screen);
  if (extra != null) {
    union = union == null ? extra : union.expandToInclude(extra);
  }
  if (union == null || union.isEmpty) return null;
  final clipped = union.intersect(Offset.zero & screen);
  return clipped.isEmpty ? null : clipped;
}

/// 各玻璃面独立矩形（裁到屏内，按 y 排序）。多面分离（顶栏+底栏）时
/// 并集≈全屏，逐面抓取的净光栅面积远小于全屏并集——区域化兑现。
List<Rect> _chromeFaceRects(Size screen) {
  _chromeFaceOrigins.removeWhere((face, _) => !face.attached);
  final screenRect = Offset.zero & screen;
  final rects = <Rect>[];
  for (final face in _chromeFaceOrigins.keys) {
    final rect = (face.localToGlobal(Offset.zero) & face.size).intersect(
      screenRect,
    );
    if (rect.isEmpty || rect.width < 8 || rect.height < 8) continue;
    rects.add(rect);
  }
  // mini 条带等额外区域作为独立面参与逐面抓取（内容 = 边界内页面内容，
  // 正是其 backdrop 所需）；面数增加只影响 _facesSeparated 的路径选择，
  // 两条路径的产物都含本区域
  final extra = _rollingExtraRegion(screen);
  if (extra != null && extra.width >= 8 && extra.height >= 8) {
    rects.add(extra);
  }
  rects.sort((a, b) => a.top.compareTo(b.top));
  return rects;
}

/// 多面分离判定：面数 ≥2 且相邻面间纵向间隙显著（>两面高较小值）——
/// 此时并集≈全屏而逐面净面积小，逐面抓取才划算；面贴连退回并集路径
bool _facesSeparated(List<Rect> rects) {
  if (rects.length < 2) return false;
  for (var i = 1; i < rects.length; i++) {
    final gap = rects[i].top - rects[i - 1].bottom;
    final minH = math.min(rects[i].height, rects[i - 1].height);
    if (gap <= minH) return false;
  }
  return true;
}

/// 逐面抓取并合成到并集尺寸图：各面 scene 光栅化只覆盖本面小区域
/// （区域化兑现），合成仅 N 次 drawImageRect（GPU 近似零成本）。
/// 产物契约与并集抓取一致：image 尺寸 = union×dpr，内容锚定 union
/// 左上角。任一面抓取失败返回 null（调用方回退并集路径）
ui.Image? _compositeFaceCaptures(
  RenderRepaintBoundary box,
  double dpr,
  List<Rect> rects,
) {
  Rect? union;
  for (final r in rects) {
    union = union == null ? r : union.expandToInclude(r);
  }
  if (union == null || union.isEmpty) return null;
  final captures = <ui.Image, Rect>{};
  try {
    for (final rect in rects) {
      final img = captureRegionSync(box, dpr, region: rect);
      if (img == null) return null;
      captures[img] = rect;
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final entry in captures.entries) {
      final src = Rect.fromLTWH(
        0,
        0,
        entry.key.width.toDouble(),
        entry.key.height.toDouble(),
      );
      final dst = Rect.fromLTWH(
        (entry.value.left - union.left) * dpr,
        (entry.value.top - union.top) * dpr,
        entry.value.width * dpr,
        entry.value.height * dpr,
      );
      canvas.drawImageRect(entry.key, src, dst, Paint());
    }
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(
        (union.width * dpr).round(),
        (union.height * dpr).round(),
      );
    } finally {
      picture.dispose();
    }
  } finally {
    for (final img in captures.keys) {
      img.dispose();
    }
  }
}

Rect? _boundingOf(List<Rect> rects) {
  Rect? u;
  for (final r in rects) {
    u = u == null ? r : u.expandToInclude(r);
  }
  return u;
}

/// 无读回抓帧：layer 树直接进 SceneBuilder，scene.toImageSync 产出
/// GPU 常驻纹理（不发生 GPU→CPU 读回），比 RenderRepaintBoundary
/// .toImage（读回型）便宜一个数量级——滚动中 50ms 节流刷新才可负担。
/// dpr 缩放由 pushTransform 承担（Scene.toImageSync 不支持 pixelRatio）；
/// region 非空时额外 pushClipRect 只光栅化该区域（chrome 面并集），
/// toImageSync 尺寸随之收窄——滚动补帧不再全场景重渲染
///
/// 公开供 shell.dart 水滴页面纹理复用：拖拽换页期间透镜页面纹理此前
/// 每帧整页 toImageSync，是首页横移掉帧主源（2026-12-04 用户定稿：
/// 玻璃面/透镜一律区域采样，不采样全屏）
ui.Image? captureRegionSync(
  RenderRepaintBoundary box,
  double dpr, {
  Rect? region,
}) {
  // 必须用 layer 而非 debugLayer：debugLayer 只在 assert 内赋值，
  // release/profile 恒 null（框架 object.dart debugLayer 实现），同步
  // 抓帧在正式包恒 null → 全部跌进 toImage 读回回退 → Impeller 上
  // 抛「Null check operator」被吞 → 首烘永不完成、玻璃永久降级
  // （2026/12/25 release 排查实证）
  // ignore: invalid_use_of_protected_member
  final layer = box.layer;
  if (layer is! OffsetLayer || !box.attached) return null;
  final w = ((region?.width ?? box.size.width) * dpr).round();
  final h = ((region?.height ?? box.size.height) * dpr).round();
  if (w <= 0 || h <= 0) return null;
  layer.updateSubtreeNeedsAddToScene();
  final builder = ui.SceneBuilder();
  try {
    builder.pushTransform(Matrix4.diagonal3Values(dpr, dpr, 1).storage);
    if (region != null) {
      // 场景光栅锚定 (0,0)：Scene.toImageSync 从场景原点开始光栅化，
      // 必须把 region.topLeft 平移回原点，否则图像内容是「屏幕左上角
      // (0,0)-(region宽,region高) ∩ region」而非 region 本身——region
      // 离原点远时（底栏水滴页面纹理在屏幕下部）交集为空，抓到全透明
      // 图，透镜采不到周边真实内容（12-05 真机定位）。顶栏 chrome 面
      // region 贴 (0,0) 起步所以此前未暴露错位
      builder.pushOffset(-region.left, -region.top);
      builder.pushClipRect(region);
    }
    // addToScene 必须无条件执行：region==null 的整屏帧也要入场景，
    // 空场景 toImageSync 会产出全黑帧，静息态 chrome 面裁剪整面失效
    // （12-06 真机定位：顶栏/底栏液态玻璃观感丢失即此）
    layer.addToScene(builder);
    if (region != null) {
      builder.pop();
      builder.pop();
    }
    builder.pop();
    final scene = builder.build();
    try {
      return scene.toImageSync(w, h);
    } finally {
      scene.dispose();
    }
  } catch (_) {
    return null;
  }
}

Future<void> _capture() async {
  if (_capturing) return;
  if (globalIsScrolling.value) {
    // 滚动进行中零抓帧：转交自带顺延保护的停手落定补抓
    scheduleSettledCapture(const Duration(milliseconds: 150));
    return;
  }
  // 滚动中放行（由 scrollTick 的 50ms 节流控制频率）：帧刷新供玻璃画
  // 裁剪，滚动中玻璃不再实时采样 backdrop。转场/换页/拖拽中仍挡——
  // 转场要保护静态帧，换页段玻璃面已静默不需要追帧，拖拽中面在动会
  // 污染 origin 登记表
  if (globalIsTransitioning.value ||
      globalIsTabSwitching.value ||
      globalIsDragging.value ||
      // 弹窗/scrim 会烘进缓存帧，关闭弹窗时裁到脏帧 → 重影
      globalModalOpen.value) {
    _retry();
    return;
  }
  if (!chromeGlassFrameActive.value) {
    _retry();
    return;
  }
  if (!ui.ImageFilter.isShaderFilterSupported) return;
  final ctx = _boundaryKey.currentContext;
  final box = ctx?.findRenderObject();
  if (ctx == null || box is! RenderRepaintBoundary) return;
  if (box.size.isEmpty || !box.attached) return;
  // 用真实视图 dpr：UI 缩放（FittedBox）会覆写内层 MediaQuery 的 dpr，
  // 而帧的消费端采样坐标在真实物理空间——两侧必须同基准
  final dpr = View.of(ctx).devicePixelRatio;
  _capturing = true;
  try {
    // 滚动补帧只抓 chrome 玻璃面并集区域：整屏 toImageSync 全场景重渲染
    // 在重页签（首页）上以 20Hz 插进滚动帧 = 滚动分段卡顿（2026-10-08）。
    // 静置/落定帧保持整屏（转场 adopt 裁剪契约不变）
    // 多面分离时逐面抓小区域再合成（净光栅面积 << 全屏并集）；
    // 单面/贴连面沿用并集路径；任一面失败回退并集整抓
    final faceRects = globalIsScrolling.value
        ? _chromeFaceRects(box.size)
        : const <Rect>[];
    final useFaces = _facesSeparated(faceRects);
    final region = globalIsScrolling.value && !useFaces
        ? _chromeUnionRegion(box.size)
        : _boundingOf(faceRects);
    // 无读回抓帧优先：GPU 常驻纹理，比读回型便宜一个数量级；层未就绪
    // 等异常回退读回型兜底（仅整屏帧——区域帧的图像范围与读回型不符，
    // 回退会产生 region 错位的缓存帧，直接跳过等下个节流窗口重试）
    final img =
        (useFaces
            ? _compositeFaceCaptures(box, dpr, faceRects) ??
                  captureRegionSync(box, dpr, region: region)
            : captureRegionSync(box, dpr, region: region)) ??
        (region == null ? await box.toImage(pixelRatio: dpr) : null);
    if (img == null) return;
    if (!box.attached) {
      img.dispose();
      return;
    }
    // 静止屏上 localToGlobal 准确：刷新各玻璃面登记原点，供转场裁剪查表
    _chromeFaceOrigins.removeWhere((face, _) => !face.attached);
    for (final face in _chromeFaceOrigins.keys.toList()) {
      _chromeFaceOrigins[face] = face.localToGlobal(Offset.zero);
    }
    final old = chromeGlassFrame.value;
    _lastChromeCaptureAt = DateTime.now();
    chromeGlassFrame.value = ChromeGlassFrame(
      image: img,
      dpr: dpr,
      logicalSize: box.size,
      region: region,
    );
    // 延迟两帧释放旧帧：消费方 paint 可能还持有引用读取，且光栅线程在
    // GPU 背压时可落后 UI 线程 1-2 帧——单帧余量在重滚动时不够
    // （反馈实例：滚动中「Image has been disposed」以帧率连续打点）
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          disposeImageSafe(old.image);
        });
      });
    }
  } catch (_) {
    // 首帧图层未就绪等场景 toImage 可能抛错；安排补抓即可
    _retry();
  } finally {
    _capturing = false;
  }
}
