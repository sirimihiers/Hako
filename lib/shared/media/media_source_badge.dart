import 'package:material_ui/material_ui.dart';

/// 来源徽标矢量几何参数（与 `assets/images/source_emblem.svg` 24×24 视图框一致）。
abstract final class MediaSourceBadgeGeometry {
  static const double viewBox = 24.0;
  static const Offset ringCenter = Offset(12.0, 12.0);
  static const double ringRadius = 10.2;
  static const double ringStrokeWidth = 1.65;
  static const Offset dotCenter = Offset(16.5, 7.1);
  static const double dotRadius = 1.15;

  /// 构建中心环结字形路径（外轮廓 + 内水滴镂空，`evenOdd` 填充），与 SVG `<path>` 逐点对应。
  static Path buildRibbonPath(double scale) {
    double s(double v) => v * scale;

    return Path()
      ..fillType = PathFillType.evenOdd
      // 外轮廓
      ..moveTo(s(11.45), s(7.15))
      ..cubicTo(s(13.75), s(7.15), s(15.15), s(8.75), s(15.15), s(10.95))
      ..cubicTo(s(15.15), s(11.65), s(14.92), s(12.22), s(14.55), s(12.68))
      ..lineTo(s(15.95), s(12.58))
      ..lineTo(s(16.38), s(14.68))
      ..cubicTo(s(16.05), s(14.95), s(15.65), s(15.05), s(15.10), s(15.08))
      ..lineTo(s(12.55), s(15.22))
      ..cubicTo(s(11.45), s(16.25), s(10.20), s(17.15), s(8.85), s(17.75))
      ..lineTo(s(7.48), s(16.10))
      ..cubicTo(s(8.35), s(15.60), s(9.25), s(14.95), s(10.02), s(14.28))
      ..cubicTo(s(8.82), s(13.55), s(8.05), s(12.35), s(8.05), s(10.95))
      ..cubicTo(s(8.05), s(8.75), s(9.38), s(7.15), s(11.45), s(7.15))
      ..close()
      // 内水滴镂空
      ..moveTo(s(11.55), s(9.55))
      ..cubicTo(s(10.55), s(9.55), s(10.02), s(10.18), s(10.02), s(11.08))
      ..cubicTo(s(10.02), s(11.88), s(10.48), s(12.45), s(11.22), s(12.88))
      ..lineTo(s(10.82), s(13.52))
      ..cubicTo(s(11.98), s(13.05), s(13.15), s(12.15), s(13.15), s(11.05))
      ..cubicTo(s(13.15), s(10.15), s(12.52), s(9.55), s(11.55), s(9.55))
      ..close();
  }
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
    if (!scale.isFinite || scale <= 0 || color.a == 0) return;

    final ringPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = MediaSourceBadgeGeometry.ringStrokeWidth * scale
      ..isAntiAlias = true;
    canvas.drawCircle(
      MediaSourceBadgeGeometry.ringCenter * scale,
      MediaSourceBadgeGeometry.ringRadius * scale,
      ringPaint,
    );

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawCircle(
      MediaSourceBadgeGeometry.dotCenter * scale,
      MediaSourceBadgeGeometry.dotRadius * scale,
      fillPaint,
    );
    canvas.drawPath(MediaSourceBadgeGeometry.buildRibbonPath(scale), fillPaint);
  }

  @override
  bool shouldRepaint(_MediaSourceBadgePainter oldDelegate) =>
      oldDelegate.color != color;
}
