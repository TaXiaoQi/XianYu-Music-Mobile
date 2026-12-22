import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import 'theme_package.dart';
import 'theme_store.dart';

export 'theme_package.dart' show PageWallpaper;
export 'theme_store.dart' show themeLibraryProvider;

/// 当前页面 id：由每页作用域（PageWallpaperScope / RoutePageBackdrop）向下
/// 注入，作用域之外为 null（即全局壁纸语义）。页面内的脚手架底色、组件
/// 色块等壁纸相关解析据此按页生效。
final pageIdProvider = Provider<String?>((ref) => null);

/// 覆盖路由的路径 → 页面 id；未映射路径返回 null（回落全局壁纸）。
/// 竖屏/横屏各自成页：home 与 ls-home 是包内两个独立槽位。
String? pageIdForLocation(String? location, {required bool landscape}) {
  if (location == null || location.isEmpty) return null;
  // 设置域页面（一级页 /settings + 各分类二级页 /settings/:category、
  // /settings/account）共用同一个壁纸槽位，二级页与一级页观感一致。
  if (location == '/settings' || location.startsWith('/settings/')) {
    return landscape ? 'ls-settings' : 'settings';
  }
  if (landscape) {
    return switch (location) {
      '/player' => 'ls-player',
      '/settings' => 'ls-settings',
      '/effects' => 'ls-effects',
      _ => null,
    };
  }
  return switch (location) {
    '/player' => 'player',
    '/settings' => 'settings',
    '/effects' => 'effects',
    '/recognize' => 'recognize',
    '/search' => 'search',
    '/search/result' => 'search_result',
    _ => null,
  };
}

/// 主题包页面壁纸 → 客户端 CustomBackground：0~100 整数语义与全局壁纸设置
/// 完全一致（blur 渲染 ×0.6、scale/100、位移按页面宽高百分比），缺省参数
/// 取 CustomBackground 既有默认；横屏参数未设置时回落竖屏值。
/// ref 已由导入层归一化为本地文件路径。
CustomBackground pageWallpaperToCustomBackground(PageWallpaper wp) {
  return CustomBackground(
    enabled: true,
    imagePath: wp.ref,
    mediaType: WallpaperMediaType.image,
    blur: wp.blur ?? 20,
    opacity: wp.opacity ?? 100,
    maskAlpha: wp.maskAlpha ?? 40,
    scale: wp.scale ?? 100,
    translateX: wp.translateX ?? 0,
    translateY: wp.translateY ?? 0,
    landscapeScale: wp.landscapeScale ?? wp.scale ?? 100,
    landscapeTranslateX: wp.landscapeTranslateX ?? wp.translateX ?? 0,
    landscapeTranslateY: wp.landscapeTranslateY ?? wp.translateY ?? 0,
  );
}

/// 当前页的主题包壁纸：仅包内定义了该页时非空，不回落全局。
/// 依赖链上的 provider 必须声明 dependencies（pageIdProvider 会被每页
/// 作用域 override，Riverpod 据此在作用域内重建本 provider）。
final themedPageWallpaperProvider = Provider<CustomBackground?>((ref) {
  final pageId = ref.watch(pageIdProvider);
  if (pageId == null) return null;
  final wp = ref.watch(
    themeLibraryProvider.select((s) => s.active?.wallpapers[pageId]),
  );
  if (wp == null) return null;
  return pageWallpaperToCustomBackground(wp);
}, dependencies: [pageIdProvider]);

/// 当前页生效壁纸：包页面壁纸优先，未覆盖回落全局用户壁纸（可能为 null）。
final pageWallpaperProvider = Provider<CustomBackground?>((ref) {
  final themed = ref.watch(themedPageWallpaperProvider);
  if (themed != null) return themed;
  final cb = ref.watch(
    settingsProvider.select((s) => s.valueOrNull?.customBackground),
  );
  return (cb != null && cb.active) ? cb : null;
}, dependencies: [themedPageWallpaperProvider]);

/// 当前页是否有壁纸背景（包页面壁纸或全局壁纸）。
final pageWallpaperActiveProvider = Provider<bool>((ref) {
  return ref.watch(pageWallpaperProvider) != null;
}, dependencies: [pageWallpaperProvider]);

/// 主题包是否处于「壁纸模式」：已启用主题包且包内定义了任意页面壁纸。
/// shell 顶栏/底栏、mini 条等 chrome 在 PageWallpaperScope 之外拿不到
/// pageId，据此回落全局口径跟随壁纸玻璃观感（色块半透明），不再在
/// 主题壁纸页上落实底白；主题包壁纸通常整包配置，误差仅出现在
/// 「只配部分页」的包在未配壁纸页 chrome 变半透明，观感仍成立。
final themeWallpaperAnyProvider = Provider<bool>((ref) {
  return ref.watch(
    themeLibraryProvider.select(
      (s) => s.active?.wallpapers.isNotEmpty ?? false,
    ),
  );
});

/// 壁纸/磨砂模式下的卡片底色（按自定义背景透明度与明暗主题取值）。
Color wallpaperBlockFill(BuildContext context, WidgetRef ref) {
  final cb = ref.watch(
    settingsProvider.select((s) => s.valueOrNull?.customBackground),
  );
  final alpha = ((cb?.widgetAlpha ?? 30).clamp(0, 90)) / 100.0;
  if (alpha <= 0) return const Color(0x00000000);
  // 深色主题恒深色块（壁纸模式深色适配）：暗色字体（dark）是为浅色壁纸
  // 配浅色 UI 而设，深色主题下仍翻白块会整片发白与主题脱节；仅浅色
  // 主题按文字模式选底色（亮字体配深块，暗字体/默认配白块）
  final darkish =
      Theme.of(context).brightness == Brightness.light &&
      cb?.textMode != WallpaperTextColor.light;
  final base = darkish ? const Color(0xFFFFFFFF) : const Color(0xFF202020);
  return base.withValues(alpha: alpha);
}
