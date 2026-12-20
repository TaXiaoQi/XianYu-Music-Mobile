part of 'scan_page.dart';

class _YPlaneLuminanceSource extends LuminanceSource {
  final Int8List _data;
  final int _rowStride;

  _YPlaneLuminanceSource(
    Uint8List data,
    super.width,
    super.height,
    this._rowStride,
  ) : _data = Int8List.fromList(data);

  @override
  Int8List getRow(int y, Int8List? row) {
    final w = width;
    final result = (row != null && row.length >= w) ? row : Int8List(w);
    final start = y * _rowStride;
    for (var x = 0; x < w; x++) {
      result[x] = _data[start + x];
    }
    return result;
  }

  @override
  Int8List getMatrix() {
    final w = width;
    final h = height;
    final result = Int8List(w * h);
    for (var y = 0; y < h; y++) {
      final src = y * _rowStride;
      final dst = y * w;
      for (var x = 0; x < w; x++) {
        result[dst + x] = _data[src + x];
      }
    }
    return result;
  }
}

class _ScanMaskPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const box = 258.0;
    final centerX = size.width / 2;
    final centerY = size.height / 2 - 40;
    final rect = Rect.fromCenter(
      center: Offset(centerX, centerY),
      width: box,
      height: box,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(22));

    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(rrect),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );

    final paint = Paint()
      ..color = const Color(0xFFEC4141)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.square;
    const cornerLen = 28.0;
    final corners = [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ];
    for (final c in corners) {
      final right = c.dx >= centerX;
      final bottom = c.dy >= centerY;
      final p = Path();
      p
        ..moveTo(right ? c.dx - cornerLen : c.dx, c.dy)
        ..lineTo(right ? c.dx : c.dx + cornerLen, c.dy);
      p
        ..moveTo(c.dx, bottom ? c.dy - cornerLen : c.dy)
        ..lineTo(c.dx, bottom ? c.dy : c.dy + cornerLen);
      canvas.drawPath(p, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
