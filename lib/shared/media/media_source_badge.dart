import 'package:material_ui/material_ui.dart';

/// 来源徽标矢量几何参数（与 `assets/images/source_emblem.svg` 22×22 视图框一致）。
abstract final class MediaSourceBadgeGeometry {
  static const double viewBox = 22.0;
  static const double strokeWidth = 1.6;
  static const double topFillOpacity = 0.22;

  static const List<Offset> topDiamond = <Offset>[
    Offset(11.0, 3.2),
    Offset(18.2, 7.2),
    Offset(11.0, 11.2),
    Offset(3.8, 7.2),
  ];

  static const List<Offset> middleChevron = <Offset>[
    Offset(3.8, 11.2),
    Offset(11.0, 15.2),
    Offset(18.2, 11.2),
  ];

  static const List<Offset> bottomChevron = <Offset>[
    Offset(3.8, 15.2),
    Offset(11.0, 19.2),
    Offset(18.2, 15.2),
  ];
}

/// 卡片底栏左侧的来源徽标：原生矢量绘制，免每卡位图采样且全 DPR 保持锐利。
class MediaSourceBadge extends StatelessWidget {
  const MediaSourceBadge({
    super.key,
    this.size = 22,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final safeSize = (!size.isFinite || size <= 0) ? 0.0 : size;
    final tint = color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.square(safeSize),
          painter: _MediaSourceBadgePainter(tint),
        ),
      ),
    );
  }
}

class _MediaSourceBadgePainter extends CustomPainter {
  const _MediaSourceBadgePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / MediaSourceBadgeGeometry.viewBox;
    if (!scale.isFinite || scale <= 0) return;

    Offset pt(Offset p) => Offset(p.dx * scale, p.dy * scale);

    final diamond = Path();
    final top = MediaSourceBadgeGeometry.topDiamond;
    diamond.moveTo(pt(top[0]).dx, pt(top[0]).dy);
    for (var i = 1; i < top.length; i++) {
      final p = pt(top[i]);
      diamond.lineTo(p.dx, p.dy);
    }
    diamond.close();

    final fillPaint = Paint()
      ..color = color.withValues(
        alpha: color.a * MediaSourceBadgeGeometry.topFillOpacity,
      )
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(diamond, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = MediaSourceBadgeGeometry.strokeWidth * scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(diamond, strokePaint);

    void drawChevron(List<Offset> points) {
      final path = Path()..moveTo(pt(points[0]).dx, pt(points[0]).dy);
      for (var i = 1; i < points.length; i++) {
        final p = pt(points[i]);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, strokePaint);
    }

    drawChevron(MediaSourceBadgeGeometry.middleChevron);
    drawChevron(MediaSourceBadgeGeometry.bottomChevron);
  }

  @override
  bool shouldRepaint(_MediaSourceBadgePainter oldDelegate) =>
      oldDelegate.color != color;
}
