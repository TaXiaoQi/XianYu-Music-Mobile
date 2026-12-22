import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../src/cloud/cloud_head_meta.dart';
import '../../src/player/player_provider.dart';
import '../../src/widgets/cover_hero.dart';
import '../../src/widgets/flying_cover.dart';
import '../../src/widgets/cover_image.dart';
import '../../src/theme/page_wallpaper.dart' show themedPageWallpaperProvider;
import '../../src/widgets/predictive_cover_return.dart';
import 'player_page.controls.cover.dart';

/// 沉浸式封面：竖屏播放页顶部大幅清晰封面。
///
/// 与桌面端一致的「大图铺满 + 向下渐变」观感：封面自身透明度沿纵向递减
/// （dstIn 遮罩），自然过渡到下方的封面模糊底图，不做二次调色以避免偏色。
/// 顶部另叠一层轻微压暗，保证顶栏图标与标题在浅色封面上依旧可读。
class ImmersiveCoverBackdrop extends ConsumerWidget {
  const ImmersiveCoverBackdrop({
    super.key,
    required this.current,
    required this.height,
  });

  final QueueItem? current;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = current;
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, cons) {
          final w = cons.maxWidth;
          final h = cons.maxHeight;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (item != null)
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0.0, 0.52, 1.0],
                  ).createShader(rect),
                  child: AnimatedPlayerCover(
                    current: item,
                    role: 'immersive',
                    builder: (context, cur) => cur == null
                        ? const SizedBox.shrink()
                        : Hero(
                            tag: 'player-cover',
                            flightShuttleBuilder:
                                (ctx, animation, direction, fromCtx, toCtx) {
                                  final scheme = Theme.of(context).colorScheme;
                                  return PlayerCoverShuttle(
                                    animation: animation,
                                    songPath: cur.path,
                                    networkUrl: cur.coverUrl,
                                    fromRadius: 23,
                                    // 沉浸式封面为全宽直角图，飞行收尾圆角 0
                                    toRadius: 0,
                                    borderColor: Colors.white.withValues(
                                      alpha: 0.14,
                                    ),
                                    shadow: BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.35,
                                      ),
                                      blurRadius: 28,
                                      offset: const Offset(0, 10),
                                    ),
                                    gradient: [
                                      scheme.primary,
                                      scheme.primary.withValues(alpha: 0.72),
                                    ],
                                  );
                                },
                            child: FlyingCoverAnchor(
                              // 沉浸式真封面即页面背景层（不可藏）：飞行
                              // 目标取锚点整块矩形，飞行期间背景保持可见
                              // （hideOnFly=false）；圆角 0 对齐全宽直角图；
                              // rectMorph 让副本飞行全程宽高形变到整块矩
                              // 形，落地即与真封面同位同形，淡出完成嵌入
                              hideOnFly: false,
                              targetRadius: 0,
                              rectMorph: true,
                              child: CoverReturnSource(
                                songPath: cur.path,
                                networkUrl: cur.coverUrl,
                                radiusHint: 0,
                                child: ValueListenableBuilder<bool>(
                                  valueListenable: ref
                                      .read(flyingCoverProvider)
                                      .targetHidden,
                                  builder: (context, hidden, _) =>
                                      AnimatedOpacity(
                                        // 正向飞行在途：封面图让位给飞行副本，
                                        // 上半屏露出页面级专辑取色底（与下半
                                        // 部分同源同色）；落地恢复淡入，与副本
                                        // 展开淡出同步——副本「嵌入」背景，全程
                                        // 单一封面。预测性返回同理由
                                        // CoverReturnSource 的 returning 隐藏
                                        // 真图，只留返回副本 + 取色底
                                        opacity: hidden ? 0 : 1,
                                        duration: hidden
                                            ? Duration.zero
                                            : const Duration(milliseconds: 300),
                                        curve: Curves.easeOut,
                                        child: CoverImage(
                                          songPath: cur.path,
                                          networkUrl: cur.coverUrl,
                                          width: w,
                                          height: h,
                                          radius: 0,
                                          highQuality: true,
                                          cacheWidth:
                                              CoverImage.fullCoverDecodePx(),
                                        ),
                                      ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x66000000), Color(0x00000000)],
                    stops: [0.0, 0.32],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class BlurredCoverBackground extends ConsumerWidget {
  const BlurredCoverBackground({super.key, required this.current});

  final QueueItem? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // 主题包定义了播放页壁纸：外层路由作用域（PageWallpaperScope）已垫
    // 不透明底 + 同图同参壁纸层，这里再垫会双层叠加（不透明度翻倍），
    // 本层退透明让外层壁纸透出即可
    final themed = ref.watch(themedPageWallpaperProvider);
    if (themed != null) {
      return const SizedBox.shrink();
    }
    final item = current;
    if (item == null) {
      return const _AmbientBackground();
    }

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: Color.lerp(scheme.surface, Colors.black, 0.6)),
          AnimatedPlayerCover(
            current: current,
            role: 'bg',
            builder: (context, cur) => _blurCoverLayer(context, cur, scheme),
          ),
          const _DecoratedGradient(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Color(0x0F000000), Color(0x00000000), Color(0x0F000000)],
            ),
          ),
          const _DecoratedGradient(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x08000000), Color(0x00000000), Color(0x38000000)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _blurCoverLayer(
    BuildContext context,
    QueueItem? item,
    ColorScheme scheme,
  ) {
    if (item == null) {
      return Container(color: Color.lerp(scheme.surface, Colors.black, 0.6));
    }
    final size = MediaQuery.sizeOf(context);
    const downscale = 8.0;
    final smallW = size.width / downscale;
    final smallH = size.height / downscale;
    const sigma = 50.0 / downscale;
    const toneMatrix = <double>[
      1.2039,
      -0.2717,
      -0.0274,
      0,
      -0.08,
      -0.0809,
      1.0131,
      -0.0274,
      0,
      -0.08,
      -0.0809,
      -0.2717,
      1.2575,
      0,
      -0.08,
      0,
      0,
      0,
      1,
      0,
    ];
    final coverChild = CoverImage(
      songPath: item.path,
      networkUrl: item.coverUrl,
      width: smallW,
      height: smallH,
      radius: 0,
      gradient: [scheme.primary, scheme.primary.withValues(alpha: 0.72)],
      placeholder: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primary.withValues(alpha: 0.55),
              Color.lerp(scheme.surface, Colors.black, 0.6)!,
            ],
          ),
        ),
      ),
    );

    final inner = ImageFiltered(
      imageFilter: ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.decal,
      ),
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix(toneMatrix),
        child: coverChild,
      ),
    );

    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(width: smallW, height: smallH, child: inner),
    );
  }
}

class _DecoratedGradient extends StatelessWidget {
  const _DecoratedGradient({required this.gradient});

  final Gradient gradient;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(decoration: BoxDecoration(gradient: gradient));
  }
}

class _AmbientBackground extends StatelessWidget {
  const _AmbientBackground();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: scheme.surface),
        Positioned(
          top: -120,
          left: -80,
          child: _blob(primary.withValues(alpha: 0.28), 340),
        ),
        Positioned(
          bottom: -100,
          right: -90,
          child: _blob(primary.withValues(alpha: 0.16), 300),
        ),
        Positioned(
          top: 240,
          right: -120,
          child: _blob(scheme.tertiary.withValues(alpha: 0.12), 260),
        ),
      ],
    );
  }

  Widget _blob(Color color, double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
    ),
  );
}

class BigCover extends StatelessWidget {
  const BigCover({super.key, required this.current, this.size});

  final QueueItem? current;

  final double? size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedPlayerCover(
      current: current,
      builder: (context, cur) {
        final coverSize = size ?? MediaQuery.sizeOf(context).width * 0.68;
        return Container(
          width: coverSize,
          height: coverSize,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.18),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: scheme.primary.withValues(alpha: 0.28),
                blurRadius: 36,
                spreadRadius: 2,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(31),
            clipBehavior: Clip.antiAlias,
            child: cur == null
                ? _placeholder(scheme, coverSize)
                : Consumer(
                    builder: (context, ref, _) => CoverImage(
                      songPath: cur.path,
                      networkUrl: cur.coverUrl,
                      // 云盘曲目：预探命中的内嵌封面优先（响应式，探测完成即刷新）
                      thumbPath: cur.path.startsWith('cloud://')
                          ? (ref.watch(
                                  cloudHeadMetaProvider.select(
                                    (m) => m[cur.path]?.coverPath,
                                  ),
                                ) ??
                                cur.coverPath)
                          : cur.coverPath,
                      width: coverSize,
                      height: coverSize,
                      radius: 31,
                      highQuality: true,
                      cacheWidth: CoverImage.fullCoverDecodePx(),
                      gradient: [
                        scheme.primary,
                        scheme.primary.withValues(alpha: 0.72),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _placeholder(ColorScheme scheme, double coverSize) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.primary.withValues(alpha: 0.72)],
        ),
      ),
      child: Icon(
        Icons.music_note,
        size: coverSize * 0.34,
        color: Colors.white.withValues(alpha: 0.92),
      ),
    );
  }
}
