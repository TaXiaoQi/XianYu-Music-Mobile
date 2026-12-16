import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../theme/page_wallpaper.dart' show pageWallpaperActiveProvider, themeWallpaperAnyProvider;
import '../theme/theme_tint.dart';
import 'blur_budget.dart';
import 'squircle.dart';

FrostedGlassLevel frostedGlassLevelSetting(WidgetRef ref) => ref.watch(
    settingsProvider.select((s) => s.valueOrNull?.frostedGlassLevel ??
        FrostedGlassLevel.medium));

/// 壁纸模式玻璃观感开关：全局用户壁纸或主题包页面壁纸任一生效。
/// 页面作用域内（RoutePageBackdrop/PageWallpaperScope 之下）按页精确
/// 判定；shell chrome/根层 overlay 拿不到 pageId，由 [themeWallpaperAnyProvider]
/// 回落全局口径——主题壁纸模式下顶栏/底栏/mini 条与用户壁纸模式同轨
/// 走组件色块，不再落实底白（设置二级页上下白条根因）。
///
/// 收敛为单 provider：页面壁纸态只读一次（此前每次调用各 watch 两个
/// 上游，16 个调用点=32 条依赖边），布尔语义与原实现完全一致。
/// dependencies 必须声明：上游 pageWallpaperActiveProvider 经依赖链挂在
/// 每页作用域 override 的 pageIdProvider 上（scoped），本 provider 在
/// 作用域内被读取时未声明 dependencies 会触发 Riverpod「dependencies
/// were overridden but the provider is not」断言（个人中心/首页红屏）
final wallpaperGlassActiveProvider = Provider<bool>(
  (ref) =>
      ref.watch(pageWallpaperActiveProvider) ||
      ref.watch(themeWallpaperAnyProvider),
  dependencies: [pageWallpaperActiveProvider],
);

bool wallpaperGlassActive(WidgetRef ref) =>
    ref.watch(wallpaperGlassActiveProvider);

/// 材质是否实际在渲染：毛玻璃或液态玻璃任一开启且未开性能优先。
/// 离屏缓存（路由快照/chrome 缓存帧/液态预烘焙）与渲显分离（0.01 保底
/// 绘制等玻璃管线配套技术）只在该状态下启用；实底与纯壁纸色块直接
/// 渲染，无 backdrop 采样，无需任何保底
bool glassMaterialActive(WidgetRef ref) {
  if (ref.watch(settingsProvider.select(
      (s) => performancePriority(s.valueOrNull ?? const AppSettings())))) {
    return false;
  }
  return ref.watch(settingsProvider.select(
          (s) => s.valueOrNull?.frostedGlass ?? false)) ||
      ref.watch(settingsProvider.select(
          (s) => s.valueOrNull?.liquidGlass ?? false));
}

/// 材质隐藏期间的最低透明度保底档：液态 shader 整层停绘后重显首帧
/// backdrop 采样未就绪会闪黑，需 0.01 保温；毛玻璃是普通 blur 无此
/// 问题，归零停绘——淡入首绘发生在极低 alpha（不可见），避免
/// Opacity saveLayer 内首帧重采样闪白（pop 方向闪白的修复）
double glassHiddenOpacityFloor(WidgetRef ref) {
  if (!glassMaterialActive(ref)) return 0.0;
  return ref.watch(settingsProvider.select(
          (s) => s.valueOrNull?.liquidGlass ?? false))
      ? 0.01
      : 0.0;
}

Color wallpaperBlockFill(BuildContext context, WidgetRef ref) {
  final cb =
      ref.watch(settingsProvider.select((s) => s.valueOrNull?.customBackground));
  final alpha = ((cb?.widgetAlpha ?? 30).clamp(0, 90)) / 100.0;
  if (alpha <= 0) return const Color(0x00000000);
  // 深色主题恒深色块（壁纸模式深色适配）：暗色字体（dark）是为浅色壁纸
  // 配浅色 UI 而设，深色主题下仍翻白块会整片发白与主题脱节；仅浅色
  // 主题按文字模式选底色（亮字体配深块，暗字体/默认配白块）
  final darkish = Theme.of(context).brightness == Brightness.light &&
      cb?.textMode != WallpaperTextColor.light;
  final base =
      darkish ? const Color(0xFFFFFFFF) : const Color(0xFF202020);
  return base.withValues(alpha: alpha);
}

Color wallpaperGlassFill(BuildContext context, WidgetRef ref) =>
    wallpaperBlockFill(context, ref);

List<BoxShadow> navFloatShadows(BuildContext context, WidgetRef ref) {
  // 深色不做投影（iOS 同款取舍：黑底上黑影不可见，深度线索全交给 rim）
  if (Theme.of(context).brightness == Brightness.dark) return const [];
  if (wallpaperGlassActive(ref)) return const [];
  return [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.2),
      blurRadius: 26,
      offset: const Offset(0, 8),
    ),
  ];
}

double wallpaperGlassSigma(BuildContext context) => 0.0;

double frostedBlurScaleOf(FrostedGlassLevel l) => switch (l) {
      // 档位整体上移一档（0.18 观感偏淡砍除）：原中 0.28→轻、原重
      // 0.4→中（新默认档）；新重档 0.6 为初版中档值，仅手动重档启用
      FrostedGlassLevel.strongest => 0.6,
      FrostedGlassLevel.medium => 0.4,
      FrostedGlassLevel.light => 0.28,
    };

/// 壁纸模式下导航类表面的基础 sigma，实际值随毛玻璃档位缩放
const double kNavSurfaceBlurSigma = 26.0;

/// 共享 backdrop 回读组：同 key 的 BackdropFilter 由引擎合并为单次
/// 模糊+回读（要求成员 sigma 相同且屏幕区域互不重叠）。毛玻璃下顶栏/
/// 底栏/播放条逐帧各做一次全宽 backdrop 回读是转场逐帧掉帧主源，
/// 合并后每帧 N 次回读降为 1 次
final BackdropKey navGlassKey = BackdropKey();

/// 顶栏（GlassTopBar）回读组按路由实例分组：navGlassKey 全局单例组内
/// 会同时装着 shell 的底栏/mini 条与 push 上来的二级页顶栏——跨路由
/// 同组制备时机错乱导致顶栏读实底。每路由一个组（Expando 随路由回收）
final Expando<BackdropKey> _navGroupByRoute = Expando<BackdropKey>();

BackdropKey? navGroupFor(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route == null) return null;
  return _navGroupByRoute[route] ??= BackdropKey();
}

/// 卡片级毛玻璃共享组按路由实例分组（Expando：路由销毁条目随之回收，
/// 无泄漏）。同路由内列表卡片互不重叠，共享一次回读——每帧 N 次制备
/// 降为 1 次；跨路由绝不共享：cover 覆盖路由转场中下层页
/// （maintainState）仍同屏绘制，跨路由同组时上层页卡片复用下层页卡片
/// 绘制时制备的纹理，读到下层页内容而非自己正下方的页面背景（设置页
/// 账号卡片透出「我的」页红色，Impeller 新真机暴露，时间线与三大键
/// 适配/新真机切机重合）——组内成员恒单页后，制备时机无论早晚，各
/// 成员裁自己区域的采样均正确
final Expando<BackdropKey> _cardGroupByRoute = Expando<BackdropKey>();

BackdropKey? _cardGroupFor(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route == null) return null;
  return _cardGroupByRoute[route] ??= BackdropKey();
}

/// 导航面（悬浮导航/mini 播放条/appbar 等）随档位缩放的模糊强度
double navSurfaceBlurSigma(WidgetRef ref) =>
    kNavSurfaceBlurSigma * frostedBlurScaleOf(frostedGlassLevelSetting(ref));

/// 系统三键区磨砂垫：壁纸模式原生涂透明，材质由 Flutter 侧补齐——
/// 复刻固定底栏同款玻璃（同 fill、同 sigma、共享 backdrop 回读组）。
/// 全局挂在路由最上层：二级页等 push 路由盖住 shell 后仍生效
class SystemNavGlassPad extends ConsumerWidget {
  const SystemNavGlassPad({super.key, this.fill, this.groupKey});

  /// 覆盖填充色：缺省取壁纸玻璃填充（壁纸模式磨砂垫）；非壁纸毛玻璃
  /// 条带传入底栏同源 fill，与底栏保持同一份材质
  final Color? fill;

  /// 共享回读组：壁纸磨砂垫传 navGlassKey（4498a69 起既有构成）；毛
  /// 玻璃条带垫不传——新安卓真机（Impeller）组捕获对与悬浮底栏紧邻
  /// 堆叠的新成员行为异常（底栏整条读黑），独立回读换取正确性
  final BackdropKey? groupKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sigma = navSurfaceBlurSigma(ref);
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          backdropGroupKey: groupKey,
          child: ColoredBox(color: fill ?? wallpaperGlassFill(context, ref)),
        ),
      ),
    );
  }
}

/// 系统三键区条带玻璃垫样式：毛玻璃档=底栏同源 fill（fixedNavBarSurface
/// Fill 在 shell 库内，由调用方传入）+ 导航面档位 sigma；液态档（毛玻璃
/// 关）=液态底栏同款 tint，垫体由调用方换用 XianyuGlass 呈现折射
(Color fill, bool liquid) systemNavStripGlassStyle(
    BuildContext context, WidgetRef ref, Color frostedFill) {
  final frostedOn = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.frostedGlass ?? false));
  if (frostedOn) return (frostedFill, false);
  return (
    themeTint(
      ref,
      'nav.bar',
      xianyuSurfaceTint(
        context,
        ref,
        liquidGlassQualitySetting(ref),
      ),
    ),
    true,
  );
}

double frostedBlurSigma(WidgetRef ref) => 16 * frostedBlurScale(ref);

double frostedBlurScale(WidgetRef ref) =>
    frostedBlurScaleOf(frostedGlassLevelSetting(ref));

Widget frostedCardSurface({
  required BuildContext context,
  required WidgetRef ref,
  required double radius,
  required Widget child,
  String? themeSlot,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final wallpaper = wallpaperGlassActive(ref);
  final frostedOn = ref.watch(settingsProvider.select(
      (s) => s.valueOrNull?.frostedGlass ?? false));
  final wallpaperTransparent = wallpaper && !frostedOn;
  // 毛玻璃关恢复实底兜底(回归修复):非壁纸时白0.34+弱blur 读作透底;
  // 壁纸模式不 solid,恒走组件色块滑条(避免毛玻璃关时短路组件底色)
  final solid = !wallpaper && !frostedOn;
  final frostedFill = isDark
      ? Colors.white.withValues(alpha: 0.06)
      : Colors.white.withValues(alpha: 0.34);
  final baseFill = solid
      ? (isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF))
      // 壁纸模式恒走组件色块（含毛玻璃开）：此前毛玻璃开时用非壁纸的
      // frostedFill（白 0.06/0.34），浅色壁纸被 blur 后叠白 tint 整卡
      // 发白，且与 mini 条/底栏/顶栏（恒色块）口径不一致
      : (wallpaper
          ? wallpaperGlassFill(context, ref)
          : frostedFill);
  final fill =
      themeSlot == null ? baseFill : themeTint(ref, themeSlot, baseFill);
  final border = solid
      ? BorderSide.none
      : BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.40),
        );
  // 卡片圆角统一连续曲率（squircle）：普通圆角在弧线与直边交接处曲率
  // 跳变，深色下可见「拐角」，与玻璃 chrome 的 squircle 语言不一致
  final surface = Container(
    decoration: ShapeDecoration(
      color: fill,
      shape: SquircleBorder(
        radius: radius,
        side: border,
      ),
    ),
    child: child,
  );
  // 转场期间路由内容已由 RouteStaticSnapshot 冻结为快照，
  // 玻璃保持全量模糊即可呈现「最后一帧」的静止观感
  // 预算降载（仅 iOS 激活）：滚动/换页窗口 sigma 归 0 → 下方整层摘除
  // BackdropFilter，卡片退实色透 fill（矩阵降采样链在 live backdrop 上
  // 渲染异常读作变透明，故降载不走降采样，直接摘层）
  final sigma = wallpaperTransparent
      ? wallpaperGlassSigma(context)
      : surfaceBlurSigma(
          base: 8.0 * frostedBlurScale(ref),
          budget: watchBlurBudget(ref, BlurSurfaceType.generic),
          type: BlurSurfaceType.generic,
        );
  if (solid) return surface;
  if (sigma <= 0) return surface;
  // 毛玻璃 sigma 小、模糊开销∝σ²，恒用与静置一致的普通 blur 保证观感稳定
  // 静态帧：转场/动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
  // 按路由实例分组的共享回读（_cardGroupFor）：同页卡片共享一次制备
  // （性能，恢复 cardGlassKey 组的既有效果），跨路由各自独立组（正确性，
  // 修账号卡片透下层页内容）；无路由场景退独立回读
  return RepaintBoundary(
    child: ClipSquircle(
      radius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        backdropGroupKey: _cardGroupFor(context),
        child: surface,
      ),
    ),
  );
}

Color contrastSearchColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xE62A2A2E)
        : const Color(0xF0FFFFFF);

Color searchBoxFill(BuildContext context, WidgetRef ref) {
  final Color base;
  if (wallpaperGlassActive(ref)) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    base = isDark ? const Color(0x14FFFFFF) : const Color(0x14000000);
  } else {
    base = glassShouldUseSolid(ref, lowPerf: false)
        ? contrastSearchColor(context)
        : const Color(0x00000000);
  }
  return themeTint(ref, 'search.box', base);
}

LiquidGlassQuality liquidGlassQualitySetting(WidgetRef ref) => ref.watch(
    settingsProvider.select((s) => s.valueOrNull?.liquidGlassQuality ??
        LiquidGlassQuality.medium));

double xianyuRefractOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 24.0,
      LiquidGlassQuality.medium => 24.0,
      LiquidGlassQuality.high => 24.0,
    };

double xianyuChromaOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 0.0,
      LiquidGlassQuality.medium => 0.0,
      LiquidGlassQuality.high => 0.0,
    };

Color xianyuGlassTint(bool isDark, LiquidGlassQuality quality) {
  // 深色玻璃底=白 ~9%（iOS 取证：tab bar fill 29 vs 背景 10 ≈ 白 8%，
  // 灰底给玻璃「体感」，纯透明则材质打折）；浅色=白 0.40 提亮
  final a = switch (quality) {
    LiquidGlassQuality.low => 0.40,
    LiquidGlassQuality.medium => 0.40,
    LiquidGlassQuality.high => 0.40,
  };
  return isDark
      ? Color.fromARGB((0.09 * 255).round(), 0xFF, 0xFF, 0xFF)
      : Color.fromARGB((a * 255).round(), 0xFF, 0xFF, 0xFF);
}

Color xianyuSurfaceTint(BuildContext context, WidgetRef ref,
        LiquidGlassQuality quality) =>
    wallpaperGlassActive(ref)
        // 壁纸模式组件色块：跟随设置的组件色块强度（widgetAlpha）与文字
        // 模式底色，与其他壁纸组件口径一致；此前误用导航面固定强度，
        // 导致组件色块设置在液态组件上无效（恒为满强度）
        ? wallpaperGlassFill(context, ref)
        : xianyuGlassTint(
            Theme.of(context).brightness == Brightness.dark, quality);

double xianyuSpecularOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 0.20,
      LiquidGlassQuality.medium => 0.29,
      LiquidGlassQuality.high => 0.38,
    };

double xianyuBackdropBlurOf(LiquidGlassQuality q) => switch (q) {
      // 液态独立低模糊，不对齐毛玻璃导航面基准：对齐后最低档 4.48 观感
      // 仍糊成一团（真机实测），液态观感由「轻模糊 + 边缘折射」构成，
      // 模糊只负责柔化透底（Xianyu 中档 backdropBlurRadius 仅 4px 的
      // 等效量级），加重会埋掉折射细节
      LiquidGlassQuality.low => 1.5,
      LiquidGlassQuality.medium => 2.1,
      LiquidGlassQuality.high => 2.75,
    };

double xianyuEdgeOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 24.0,
      LiquidGlassQuality.medium => 24.0,
      LiquidGlassQuality.high => 24.0,
    };

double xianyuSaturationOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 1.5,
      LiquidGlassQuality.medium => 1.5,
      LiquidGlassQuality.high => 1.5,
    };

double xianyuIndicatorLensBoostOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 1.35,
      LiquidGlassQuality.medium => 1.18,
      LiquidGlassQuality.high => 1.0,
    };

double xianyuIndicatorEdgeBoostOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 1.40,
      LiquidGlassQuality.medium => 1.20,
      LiquidGlassQuality.high => 1.0,
    };

double xianyuIndicatorChromaOf(LiquidGlassQuality q) => switch (q) {
      LiquidGlassQuality.low => 0.0,
      LiquidGlassQuality.medium => 0.25,
      LiquidGlassQuality.high => 0.5,
    };

bool glassShouldUseSolid(WidgetRef ref, {required bool lowPerf}) {
  if (lowPerf) return true;
  // 壁纸模式下转场还原首帧的采样黑闪由 XianyuGlass 的预烘焙图续展
  // （_startTransitionResume）兜住，不再用实底热身切换材质（暗色下
  // 实底本身读作「黑一下再出玻璃」）
  return !(ref.watch(settingsProvider.select(
          (s) => s.valueOrNull?.frostedGlass)) ??
      false);
}

/// 转场中快照图是否正以 1.0 不透明度覆盖 backdrop：
/// 就绪时玻璃 shader 采样 backdrop 是安全的（内容=快照图），
/// 未就绪窗口（抓取中/失败）采样≈0.01 透明 live 层≈无内容（黑）
final ValueNotifier<bool> globalSnapshotReady = ValueNotifier<bool>(false);

final Map<String, ImageFilter> _cheapBlurCache = <String, ImageFilter>{};

int _resolveBlurDownscale(double sigma) {
  if (sigma >= 20) return 4;
  if (sigma >= 10) return 2;
  return 1;
}

ImageFilter cheapBackdropBlur(double sigma, {int? downscale}) {
  final d = downscale ?? _resolveBlurDownscale(sigma);
  final key = '$sigma/$d';
  final hit = _cheapBlurCache[key];
  if (hit != null) return hit;
  if (_cheapBlurCache.length > 64) _cheapBlurCache.clear();
  return _cheapBlurCache[key] = _composeCheapBlur(sigma, d);
}

ImageFilter cheapBackdropBlurFresh(double sigma, {int? downscale}) =>
    _composeCheapBlur(sigma, downscale ?? _resolveBlurDownscale(sigma));

ImageFilter _composeCheapBlur(double sigma, int downscale) {
  final d = downscale.toDouble();
  return ImageFilter.compose(
    outer: ImageFilter.matrix(Matrix4.diagonal3Values(d, d, 1).storage),
    inner: ImageFilter.compose(
      outer: ImageFilter.blur(sigmaX: sigma / d, sigmaY: sigma / d),
      inner: ImageFilter.matrix(Matrix4.diagonal3Values(1 / d, 1 / d, 1).storage),
    ),
  );
}

Widget pseudoLiquidSurface({
  required BuildContext context,
  required WidgetRef ref,
  required double radius,
  required Widget child,
  BlurSurfaceType surfaceType = BlurSurfaceType.generic,
  BlurBudget? budget,
  double? frostedScale,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final wallpaper = wallpaperGlassActive(ref);
  final frostedOn = ref.watch(settingsProvider.select(
      (s) => s.valueOrNull?.frostedGlass ?? false));
  final wallTransparent = wallpaper && !frostedOn;
  final navSurface = surfaceType == BlurSurfaceType.header ||
      surfaceType == BlurSurfaceType.bottomBar;
  final wallpaperNav = wallpaper && navSurface;
  // 毛玻璃关恢复实底兜底(回归修复):白0.34+弱blur 在浅色页面上读作透底;
  // 壁纸模式不 solid,恒走组件色块滑条(widgetAlpha 驱动),导航面差异只在
  // blur(navSurfaceBlurSigma 档位缩放)
  final solid = !wallpaper && !frostedOn;
  final bg = solid
      ? (isDark ? const Color(0xE62A2A2E) : const Color(0xF0FFFFFF))
      // 壁纸模式恒走组件色块（含毛玻璃开），同 frostedCardSurface：
      // 浅色壁纸 blur 后叠非壁纸白 tint 会整片发白
      : (wallpaper
          ? wallpaperGlassFill(context, ref)
          : (isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.white.withValues(alpha: 0.34)));
  final borderColor = isDark
      ? Colors.white.withValues(alpha: 0.18)
      : Colors.white.withValues(alpha: 0.5);
  final fill = (budget == null || solid || wallpaper) ? bg : surfaceFillWithBudget(bg, budget);
  final scale = frostedScale ?? frostedBlurScaleOf(FrostedGlassLevel.light);
  // 性能优先档：壁纸毛玻璃导航面此前绕过 lowPerf 口径（唯一漏网），
  // 顶/底栏仍全 sigma backdrop 采样——性能档契约本就是重特效退色块，
  // 补齐判定（标准/自动档不进此分支，观感零变化）
  final lowPerf = ref.watch(settingsProvider.select(
      (s) => performancePriority(s.valueOrNull ?? const AppSettings())));
  // 转场期间路由内容已由 RouteStaticSnapshot 冻结为快照，
  // 玻璃保持全量模糊即可呈现「最后一帧」的静止观感
  final sigma = lowPerf
      ? 0.0
      : wallpaperNav
          ? navSurfaceBlurSigma(ref)
          : wallTransparent
              ? wallpaperGlassSigma(context)
              : (budget == null
                  ? 8.0 * scale
                  : surfaceBlurSigma(
                      base: 8 * scale, budget: budget, type: surfaceType));
  final surface = Container(
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      border: solid ? null : Border.all(color: borderColor),
      boxShadow: surfaceType == BlurSurfaceType.header
          ? const []
          : navFloatShadows(context, ref),
    ),
    child: child,
  );
  if (solid) return surface;
  if (sigma <= 0) return surface;
  // 静态帧：转场/动画帧不重绘玻璃层，防 saveLayer 内重采样闪黑
  return RepaintBoundary(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: surface,
      ),
    ),
  );
}

