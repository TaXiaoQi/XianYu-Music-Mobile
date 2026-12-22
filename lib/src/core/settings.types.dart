import 'dart:io' show Platform;
import 'settings.dart';

enum ThemeModePreference { system, light, dark }

enum NavBarPosition { bottom, side, top }

enum SideBarExpandDirection { down, up }

enum PageTransitionStyle { cover, smooth, zoom }

enum PerformanceMode { auto, full, performance }

enum PlayerStyle { advanced, traditional }

enum LiquidGlassQuality { low, medium, high }

enum FrostedGlassLevel { strongest, medium, light }

bool performancePriority(AppSettings s) => switch (s.performanceMode) {
  PerformanceMode.full => false,
  PerformanceMode.performance => true,
  PerformanceMode.auto => (Platform.numberOfProcessors <= 4),
};

enum AppLanguage { system, zhCN, zhTW, en }

/// 列表档位：compact/medium/large 为应用固定尺寸（不随系统缩放），
/// followSystem 以「标准」档为基准乘系统字体缩放
enum ListSize { compact, medium, large, followSystem }

enum AppFontSize {
  system(1.0, followsSystem: true),
  small(0.9),
  standard(1.0),
  large(1.1),
  larger(1.25);

  const AppFontSize(this.scale, {this.followsSystem = false});

  final double scale;

  final bool followsSystem;
}

/// 整套 UI 缩放档位值（与 uiScaleIndex 对应：小/标准/大/特大）。
/// 已并入系统「显示大小」静态校正：设备默认档 density 高于设计观感
/// 基准（实机对比默认档 vs 小档 ≈0.9），原表 ×0.9 写死；小与标准
/// 同映射 0.9（用户指定，锁同一目标观感）。大/特大保持原档距
/// （+15%/+30%）。系统调档时 app 仍跟随变化，仅整体偏小一档
const kUiScaleValues = [0.9, 0.9, 1.035, 1.17];

/// 整套 UI 缩放系数：越界档位回退标准
double uiScaleOf(int index) =>
    (index >= 0 && index < kUiScaleValues.length) ? kUiScaleValues[index] : 1.0;

/// 样式大小档位取值：拆分模式下横屏走独立档；-1 表示跟随系统
///（由调用方用系统缩放因子换算，这里原样返回 -1）
int uiScaleIndexFor(AppSettings? s, bool landscape) {
  if (s == null) return 1;
  return (landscape && !s.uiScaleUnified)
      ? s.uiScaleIndexLandscape
      : s.uiScaleIndex;
}

/// 拆字段形态的档位取值：供 select 出的 record 直接消费
///（app.dart 根 builder / mini 条等零整包 watch 的调用方）
int uiScaleIndexForFields({
  required bool loaded,
  required bool unified,
  required int index,
  required int landscapeIndex,
  required bool landscape,
}) {
  if (!loaded) return 1;
  return (landscape && !unified) ? landscapeIndex : index;
}

const kSupportedScanFormats = [
  'flac',
  'mp3',
  'wav',
  'aac',
  'm4a',
  'ogg',
  'opus',
  'aiff',
  'dsf',
  'dff',
  'ape',
  'wv',
  'qmc',
];

List<String> mergeScanFormats(List<String>? saved) {
  if (saved == null) return kSupportedScanFormats;
  return {...saved, ...kSupportedScanFormats}.toList(growable: false);
}

/// 导航页签 id：底栏/悬浮导航/侧栏/横屏 rail 共用。
/// 新增页签三步：routes.dart 登记 BottomNavItem（navId/branchIndex/optIn）、
/// id 加入此表（normalizeNavOrder 会为老用户自动补尾）、注册 shell 分支；
/// 指示器/排序/预测返回/管理页均自动跟随
const kDefaultNavOrder = ['home', 'mine', 'plugin'];

/// 横屏 rail 导航项 id：导航页签与音乐库项合并为一组（参考桌面端侧栏），
/// 顺序可拖动；竖屏底栏仍用 [kDefaultNavOrder]，两套配置互相独立
const kDefaultNavOrderLandscape = [
  'home',
  'mine',
  'plugin',
  'lib-local',
  'lib-cloud',
  'lib-favorites',
  'lib-recent',
  'lib-playlists',
];

/// 恢复持久化的页签顺序：过滤未知 id，缺失 id 按默认序补尾
List<String> normalizeNavOrder(List<String>? saved) {
  if (saved == null) return kDefaultNavOrder;
  final known = kDefaultNavOrder.toSet();
  final out = saved.where(known.contains).toSet().toList();
  for (final id in kDefaultNavOrder) {
    if (!out.contains(id)) out.add(id);
  }
  return out;
}

/// 横屏 rail 顺序恢复：音乐库项与导航页签同属一张表（老用户旧序只含
/// home/mine/plugin，缺失的音乐库项按默认序自动补尾）
List<String> normalizeNavOrderLandscape(List<String>? saved) {
  if (saved == null) return kDefaultNavOrderLandscape;
  final known = kDefaultNavOrderLandscape.toSet();
  final out = saved.where(known.contains).toSet().toList();
  for (final id in kDefaultNavOrderLandscape) {
    if (!out.contains(id)) out.add(id);
  }
  return out;
}

enum WallpaperTextColor { follow, light, dark }

enum WallpaperMediaType { image, video }

class CustomBackground {
  final bool enabled;
  final String imagePath;
  final WallpaperMediaType mediaType;

  /// 动态图片（实况照）内嵌提取出的视频：非空时 imagePath 为静帧、
  /// mediaType 在 image/video 间切换展示形态（编辑器提供切换 UI）
  final String motionVideoPath;
  final int blur;
  final int opacity;
  final int maskAlpha;
  final int scale;
  final int translateX;
  final int translateY;
  final int landscapeScale;
  final int landscapeTranslateX;
  final int landscapeTranslateY;
  final WallpaperTextColor textMode;
  final int widgetAlpha;

  const CustomBackground({
    this.enabled = false,
    this.imagePath = '',
    this.mediaType = WallpaperMediaType.image,
    this.motionVideoPath = '',
    this.blur = 20,
    this.opacity = 100,
    this.maskAlpha = 40,
    this.scale = 100,
    this.translateX = 0,
    this.translateY = 0,
    this.landscapeScale = 100,
    this.landscapeTranslateX = 0,
    this.landscapeTranslateY = 0,
    this.textMode = WallpaperTextColor.follow,
    this.widgetAlpha = 30,
  });

  static const none = CustomBackground();

  bool get active => enabled && imagePath.isNotEmpty;

  CustomBackground copyWith({
    bool? enabled,
    String? imagePath,
    WallpaperMediaType? mediaType,
    String? motionVideoPath,
    int? blur,
    int? opacity,
    int? maskAlpha,
    int? scale,
    int? translateX,
    int? translateY,
    int? landscapeScale,
    int? landscapeTranslateX,
    int? landscapeTranslateY,
    WallpaperTextColor? textMode,
    int? widgetAlpha,
  }) {
    return CustomBackground(
      enabled: enabled ?? this.enabled,
      imagePath: imagePath ?? this.imagePath,
      mediaType: mediaType ?? this.mediaType,
      motionVideoPath: motionVideoPath ?? this.motionVideoPath,
      blur: blur ?? this.blur,
      opacity: opacity ?? this.opacity,
      maskAlpha: maskAlpha ?? this.maskAlpha,
      scale: scale ?? this.scale,
      translateX: translateX ?? this.translateX,
      translateY: translateY ?? this.translateY,
      landscapeScale: landscapeScale ?? this.landscapeScale,
      landscapeTranslateX: landscapeTranslateX ?? this.landscapeTranslateX,
      landscapeTranslateY: landscapeTranslateY ?? this.landscapeTranslateY,
      textMode: textMode ?? this.textMode,
      widgetAlpha: widgetAlpha ?? this.widgetAlpha,
    );
  }
}
