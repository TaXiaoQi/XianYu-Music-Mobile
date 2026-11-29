import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// 苹果式连续曲率（超椭圆）圆角：普通圆角在圆弧与直边交接
/// 处曲率从 0 跳到 1/r，有可见「拐点」；超椭圆在轴点处曲率归零，与
/// 直边连续过渡（iOS 原生圆角语言）。角部象限参数采样（每角 20 段）。
///
/// radiusScale<1 用于贴合仍是圆角 SDF 的玻璃填充边缘（rim 侧 0.92），
/// 内容裁剪默认 1.0。
Path appSquirclePath(
  Rect rect,
  double radius, {
  double radiusScale = 1.0,
}) {
  final shortest = rect.shortestSide;
  final rawR = radius * radiusScale;
  // 指数恒 2.2（胶囊例外）。关键约束：内接于 r 角盒的超椭圆，对角线
  // 曲率 κ45(n) 随 n 陡增（n=2: 1/r、2.2: 1.16/r、4.3: 2.74/r、5: 3.25/r），
  // 视觉角半径 = 1/κ45 —— 旧自适应公式（最高 n=5）把 radius 30 的角收成
  // 0.3r≈9px，圆角读作方角（底栏实测角部 ≈16px）。n=2.2 时视觉半径
  // 0.86r、轴点曲率 1.2/r 与圆角的 1/r 几乎一致：保留连续曲率语言又不
  // 缩角。胶囊（radius≥半短边，如 999）：n=2 退化为精确圆弧端帽，与旧
  // RRect 自动钳制的胶囊完全一致（钳制后若仍按高指数取值，端帽鼓成近方）
  //
  // 胶囊判定用【未缩放】半径（意图判定）：0.92 缩放是给非退化角的 SDF
  // 填充边贴合补偿；对 radius==半短边的正圆，缩放后 18.4<19.5 会误判成
  // 非胶囊 → n=2.2 超椭圆，圆形玻璃被裁成方圆角（顶栏圆形玻璃按钮
  // 实测「直接偏四方形」，2026-11-27 用户否决）。shader SDF（backing
  // squircleN）与 rim 均按未缩放意图判定，三方必须同口径。退化圆/胶囊
  // 的裁剪半径也不缩（直接取半短边）——0.92 缩出的 1.6px 内缩会把
  // shader 圆形填充连同 rim 一起裁掉一圈
  final isCapsule = radius >= shortest / 2 - 0.5;
  final n = isCapsule ? 2.0 : 2.2;
  final r = isCapsule ? shortest / 2 : rawR.clamp(0.0, shortest / 2);
  const segs = 36;
  final path = Path();
  if (r <= 0.5) {
    path.addRect(rect);
    return path;
  }
  final l = rect.left, t = rect.top, rt = rect.right, b = rect.bottom;
  double sp(double v) => math.pow(v, 2 / n).toDouble();

  path.moveTo(l, t + r);
  // 左缘上行 → 左上角（左轴点 → 顶轴点）
  for (var i = 1; i <= segs; i++) {
    final u = math.pi / 2 * i / segs;
    path.lineTo(l + r - r * sp(math.cos(u)), t + r - r * sp(math.sin(u)));
  }
  // 顶缘 → 右上角（顶轴点 → 右轴点）
  path.lineTo(rt - r, t);
  for (var i = 1; i <= segs; i++) {
    final u = math.pi / 2 * i / segs;
    path.lineTo(rt - r + r * sp(math.sin(u)), t + r - r * sp(math.cos(u)));
  }
  // 右缘下行 → 右下角（右轴点 → 底轴点）
  path.lineTo(rt, b - r);
  for (var i = 1; i <= segs; i++) {
    final u = math.pi / 2 * i / segs;
    path.lineTo(rt - r + r * sp(math.cos(u)), b - r + r * sp(math.sin(u)));
  }
  // 底缘 → 左下角（底轴点 → 左轴点）
  path.lineTo(l + r, b);
  for (var i = 1; i <= segs; i++) {
    final u = math.pi / 2 * i / segs;
    path.lineTo(l + r - r * sp(math.sin(u)), b - r + r * sp(math.cos(u)));
  }
  path.close();
  return path;
}

/// 连续曲率裁剪（替代 ClipRRect）。
class ClipSquircle extends StatelessWidget {
  const ClipSquircle({super.key, required this.radius, required this.child});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipPath(
      clipper: _SquircleClipper(radius),
      child: child,
    );
  }
}

class _SquircleClipper extends CustomClipper<Path> {
  _SquircleClipper(this.radius);

  final double radius;

  @override
  Path getClip(Size size) =>
      appSquirclePath(Offset.zero & size, radius);

  @override
  bool shouldReclip(_SquircleClipper old) => old.radius != radius;
}

/// 连续曲率形状（替代 RoundedRectangleBorder / BoxDecoration 的
/// borderRadius），用于 ShapeDecoration。
class SquircleBorder extends ShapeBorder {
  const SquircleBorder({this.radius = 0, this.side = BorderSide.none});

  final double radius;
  final BorderSide side;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  ShapeBorder scale(double t) => SquircleBorder(
        radius: radius * t,
        side: side.scale(t),
      );

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      appSquirclePath(rect.deflate(side.width), radius);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      appSquirclePath(rect, radius);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width <= 0) return;
    canvas.drawPath(
      appSquirclePath(rect.deflate(side.width / 2), radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = side.width
        ..color = side.color,
    );
  }

  @override
  ShapeBorder lerpFrom(ShapeBorder? a, double t) {
    if (a is SquircleBorder) {
      return SquircleBorder(
        radius: lerpDouble(a.radius, radius, t)!,
        side: BorderSide.lerp(a.side, side, t),
      );
    }
    return super.lerpFrom(a, t) ?? this;
  }

  @override
  ShapeBorder lerpTo(ShapeBorder? b, double t) {
    if (b is SquircleBorder) {
      return b.lerpFrom(this, t);
    }
    return super.lerpTo(b, t) ?? this;
  }
}
