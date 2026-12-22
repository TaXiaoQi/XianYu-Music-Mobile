import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PipelineOwner, RenderProxyBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/theme_icon.dart';
import '../widgets/press_scale.dart';
import 'routes.dart';
import 'shell_sliding_nav.dart';

class NavTab extends ConsumerWidget {
  const NavTab({
    super.key,
    required this.item,
    required this.selection,
    required this.onTap,
    this.iconScale = 1.0,
    this.suppressSplash = false,
    this.anchorKey,
    this.solidGray = false,
  });

  final BottomNavItem item;

  /// 选中强度 0..1（Xianyu resolveBottomBarItemCoverage 同构）：
  /// 1 = 主题色、0 = 未选中灰。液态模式传实时 coverage =
  /// 1 - |页签位 - 水滴位|——选中色跟随水滴移动（拖动/飞行中水滴压到
  /// 谁谁亮）；非液态传 0/1 静态值行为同旧 selected 布尔
  final double selection;

  /// 液态模式全实心灰：透镜 accent 重着色的 alpha 取自图标像素自身
  /// （uIconAccent * ic.a），半透明灰会把 accent 冲淡成粉色——见 build
  final bool solidGray;

  final VoidCallback onTap;
  final double iconScale;

  final bool suppressSplash;

  /// 内容组锚点：供水滴几何实测（见 _anchorKeys）
  final GlobalKey? anchorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;
    // solidGray（液态模式）：全实心灰——透镜 accent 重着色强度取自纹理
    // 像素 alpha（uIconAccent * ic.a），半透明灰（0.6）会把 accent 冲淡
    // 成粉色（40% 白玻璃面透底，用户截图）；实心后 ic.a≈笔画覆盖率，
    // accent 显色纯正。基础行观感=实心灰（Xianyu secondaryText 同档）
    final base = solidGray
        ? scheme.onSurfaceVariant
        : scheme.onSurfaceVariant.withValues(alpha: 0.6);
    final color = Color.lerp(base, primary, selection.clamp(0.0, 1.0)) ?? base;
    final tab = Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 4),
      // 锚点包整组（图标+文字竖排）：水滴视觉居中于组中心而非图标
      // 中心——锚图标会把文字压在圆的下缘，观感整体偏上
      child: KeyedSubtree(
        key: anchorKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.scale(
              scale: iconScale,
              child: themeSlotIcon(
                ref,
                item.themeSlot,
                fallback: item.icon,
                size: 22,
                color: color,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              navTitle(context, item),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
    if (suppressSplash) {
      return PressableScale(
        pressScale: 0.92,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: tab,
        ),
      );
    }
    return PressableScale(
      pressScale: 0.92,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: tab,
      ),
    );
  }
}

/// 水滴圆孔裁剪：液态期间真实 tabRow 在水滴圆内让位 shader 折射图标
///（圆内 shader 已用捕获纹理重画折射图标，实图标不裁会以原样叠在折射
/// 图上方成双影）；圆外照常显示。仅裁栏顶以下——overlay 折射层只含
/// 页面内容（不含栏子树），越过栏顶的 badge 若被裁会凭空消失
class DropletHoleClipper extends CustomClipper<Path> {
  const DropletHoleClipper({
    required this.contentKey,
    required this.barKey,
    this.active = true,
  });

  /// tabRow 的 RepaintBoundary 键（兼作坐标换算盒：Center 撑满 bar 盒）
  final GlobalKey contentKey;

  /// 底栏盒键（栏顶全局 y 换算）
  final GlobalKey barKey;

  /// false = 孔关闭（返回整面矩形，不裁任何像素）：现恒传 true（Xianyu
  /// 现行同构——图标画在透镜之上永不弯折，孔全程开启让位 1:1 捕获图标）
  final bool active;

  @override
  Path getClip(Size size) {
    final base = Path()..addRect(Offset.zero & size);
    if (!active) return base;
    final snap = navDropletSnapshot.value;
    // 静息也裁：静息水滴同样由 overlay 用捕获纹理重画图标（与按压态
    // 同一管线），实图标不裁会在玻璃面内叠成双影
    if (snap == null) return base;
    final ro = contentKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return base;
    // 快照几何为全局逻辑坐标（与 _syncSnapshot 同帧实测、含 paint 变换），
    // 换算到裁剪盒本地。胶囊孔与 overlay 的 ClipRRect 同形（横向半长 =
    // rect 宽/2、圆角 = rect 高/2），真实图标在整颗胶囊内让位折射图标
    final center = ro.globalToLocal(snap.rect.center);
    final capsuleRect = Rect.fromCenter(
      center: center,
      width: snap.rect.width,
      height: snap.rect.height,
    );
    final capsule = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          capsuleRect,
          Radius.circular(snap.rect.height / 2),
        ),
      );
    final barRo = barKey.currentContext?.findRenderObject();
    var barTopLocal = 0.0;
    if (barRo is RenderBox && barRo.attached && barRo.hasSize) {
      barTopLocal = ro.globalToLocal(Offset(0, snap.barTop)).dy;
    }
    // 孔 = 胶囊 ∩ 栏顶以下条带
    final strip = Path()
      ..addRect(
        Rect.fromLTRB(
          -size.width,
          barTopLocal,
          size.width * 2,
          size.height * 2,
        ),
      );
    final hole = Path.combine(PathOperation.intersect, capsule, strip);
    return Path.combine(PathOperation.difference, base, hole);
  }

  @override
  bool shouldReclip(DropletHoleClipper oldClipper) => true;
}

/// 仅裁剪绘制、不裁剪命中的胶囊孔裁剪容器：真实 tabRow 在水滴胶囊内
/// 让位 overlay 重画图标（paint 裁剪），但命中测试保持完整——若用
/// ClipPath，孔连命中一起裁掉，图标区域的点击/长按会穿透底栏落到
/// 页面内容上（误触页面元素）
class PaintOnlyHoleClip extends SingleChildRenderObjectWidget {
  const PaintOnlyHoleClip({super.key, required this.clipper, super.child});

  final CustomClipper<Path> clipper;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderPaintOnlyHoleClip(clipper);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderPaintOnlyHoleClip renderObject,
  ) {
    renderObject.clipper = clipper;
  }
}

class RenderPaintOnlyHoleClip extends RenderProxyBox {
  RenderPaintOnlyHoleClip(this._clipper);

  CustomClipper<Path> _clipper;

  set clipper(CustomClipper<Path> value) {
    if (identical(_clipper, value)) return;
    if (attached) _clipper.removeListener(_markNeedsPaint);
    _clipper = value;
    if (attached) _clipper.addListener(_markNeedsPaint);
    _markNeedsPaint();
  }

  void _markNeedsPaint() {
    if (attached) markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _clipper.addListener(_markNeedsPaint);
  }

  @override
  void detach() {
    _clipper.removeListener(_markNeedsPaint);
    super.detach();
  }

  // 命中测试沿用 RenderProxyBox 默认（子树原样命中、不被孔裁）——
  // 裁剪只发生在 paint
  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    context.pushClipPath(
      needsCompositing,
      offset,
      Offset.zero & size,
      _clipper.getClip(size),
      super.paint,
      clipBehavior: Clip.antiAlias,
    );
  }
}
