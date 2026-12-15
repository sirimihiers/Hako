import 'package:material_ui/material_ui.dart';

/// 来源图标的共享几何参数。
///
/// 与 `assets/images/source_emblem.svg` 保持同一设计：修改任一侧时需同步更新，
/// 并运行 `test/shared/media/media_source_badge_test.dart` 校验一致性。
abstract final class MediaSourceBadgeGeometry {
  static const double size = 22;
  static const double strokeWidth = 1.6;
  static const double fillOpacity = 0.22;

  static const double centerX = 11;
  static const double leftX = 3.8;
  static const double rightX = 18.2;
  static const double topY = 3.2;
  static const double upperY = 7.2;
  static const double middleY = 11.2;
  static const double lowerY = 15.2;
  static const double bottomY = 19.2;

  static String get topPathData =>
      'M${_format(centerX)} ${_format(topY)} '
      'L${_format(rightX)} ${_format(upperY)} '
      'L${_format(centerX)} ${_format(middleY)} '
      'L${_format(leftX)} ${_format(upperY)} Z';

  static String get middlePathData =>
      'M${_format(leftX)} ${_format(middleY)} '
      'L${_format(centerX)} ${_format(lowerY)} '
      'L${_format(rightX)} ${_format(middleY)}';

  static String get bottomPathData =>
      'M${_format(leftX)} ${_format(lowerY)} '
      'L${_format(centerX)} ${_format(bottomY)} '
      'L${_format(rightX)} ${_format(lowerY)}';
}

String _format(double value) =>
    value == value.roundToDouble() ? value.toInt().toString() : value.toString();

/// 卡片底栏左侧的来源标识：原生绘制的抽象叠层图形。
class MediaSourceBadge extends StatelessWidget {
  const MediaSourceBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return ExcludeSemantics(
      child: SizedBox(
        width: MediaSourceBadgeGeometry.size,
        height: MediaSourceBadgeGeometry.size,
        child: CustomPaint(painter: _SourceLayersPainter(color)),
      ),
    );
  }
}

class _SourceLayersPainter extends CustomPainter {
  const _SourceLayersPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = MediaSourceBadgeGeometry.strokeWidth
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final fill = Paint()
      ..color = color.withValues(alpha: MediaSourceBadgeGeometry.fillOpacity)
      ..style = PaintingStyle.fill;

    final top = Path()
      ..moveTo(MediaSourceBadgeGeometry.centerX, MediaSourceBadgeGeometry.topY)
      ..lineTo(MediaSourceBadgeGeometry.rightX, MediaSourceBadgeGeometry.upperY)
      ..lineTo(
          MediaSourceBadgeGeometry.centerX, MediaSourceBadgeGeometry.middleY)
      ..lineTo(MediaSourceBadgeGeometry.leftX, MediaSourceBadgeGeometry.upperY)
      ..close();
    canvas.drawPath(top, fill);
    canvas.drawPath(top, stroke);

    final middle = Path()
      ..moveTo(MediaSourceBadgeGeometry.leftX, MediaSourceBadgeGeometry.middleY)
      ..lineTo(
          MediaSourceBadgeGeometry.centerX, MediaSourceBadgeGeometry.lowerY)
      ..lineTo(MediaSourceBadgeGeometry.rightX, MediaSourceBadgeGeometry.middleY);
    canvas.drawPath(middle, stroke);

    final bottom = Path()
      ..moveTo(MediaSourceBadgeGeometry.leftX, MediaSourceBadgeGeometry.lowerY)
      ..lineTo(
          MediaSourceBadgeGeometry.centerX, MediaSourceBadgeGeometry.bottomY)
      ..lineTo(MediaSourceBadgeGeometry.rightX, MediaSourceBadgeGeometry.lowerY);
    canvas.drawPath(bottom, stroke);
  }

  @override
  bool shouldRepaint(covariant _SourceLayersPainter oldDelegate) =>
      oldDelegate.color != color;
}
