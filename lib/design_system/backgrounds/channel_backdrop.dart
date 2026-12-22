import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../tokens/hako_colors.dart';
import '../tokens/hako_typography.dart';

/// 页面背后的装饰层：冷雾灰渐变、透视地面网格、双排星号分叉线、斜线列、
/// 3D 描边立体大字以及左下角微弱等宽终端字幕。不随内容滚动。
class ChannelBackdrop extends StatelessWidget {
  const ChannelBackdrop({
    super.key,
    this.word = 'HAKO',
    this.subtitle =
        'HAKO // COMMUNICATION CHANNEL\nLOCAL-FIRST ARCHIVE · READY',
  });

  final String word;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colors = channelBackgroundGradient(brightness);
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
            stops: const [0.0, 0.56, 1.0],
          ),
        ),
        child: CustomPaint(
          painter: _BackdropPainter(
            word: word,
            subtitle: subtitle,
            line: brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.13),
            subtleLine: brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.07),
            captionColor: brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.28)
                : Colors.white.withValues(alpha: 0.72),
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter({
    required this.word,
    required this.subtitle,
    required this.line,
    required this.subtleLine,
    required this.captionColor,
  });

  final String word;
  final String subtitle;
  final Color line;
  final Color subtleLine;
  final Color captionColor;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;

    final fineStroke = Paint()
      ..color = subtleLine
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    // 1. 透视地面网格：从 56% 高度的地平线向下展开。
    final horizon = size.height * 0.56;
    final vanish = Offset(size.width * 0.34, horizon);
    canvas.drawLine(
        Offset(0, horizon), Offset(size.width, horizon), fineStroke);
    for (var i = -14; i <= 16; i++) {
      final x = vanish.dx + i * size.width * 0.16;
      canvas.drawLine(vanish, Offset(x, size.height), fineStroke);
    }
    for (var i = 1; i <= 10; i++) {
      final t = math.pow(i / 10, 1.85).toDouble();
      final y = horizon + (size.height - horizon) * t;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), fineStroke);
    }

    // 2. 右上方几道平行斜线装饰。
    for (var i = 0; i < 6; i++) {
      final x = size.width * 0.58 + i * 16;
      canvas.drawLine(
        Offset(x, size.height * 0.30),
        Offset(x + 36, size.height * 0.23),
        stroke,
      );
    }

    // 3. 左侧双排星号加分叉线，贴近原图左上的符号轨道感。
    final starY = size.height * 0.22;
    void drawStars(double y, double dx) {
      final painter = TextPainter(
        text: TextSpan(
          text: '✳ ✳ ✳ ✳ ✳',
          style: TextStyle(color: line, fontSize: 15, letterSpacing: 5),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(dx, y));
    }

    drawStars(starY, 10);
    drawStars(starY + 20, 10);

    final forkX = size.width * 0.36;
    final forkY = starY + 22;
    canvas.drawLine(Offset(0, forkY), Offset(forkX, forkY), stroke);
    canvas.drawLine(
      Offset(forkX, forkY),
      Offset(forkX + 115, forkY - 46),
      stroke,
    );
    canvas.drawLine(
      Offset(forkX, forkY),
      Offset(forkX + 135, forkY + 58),
      stroke,
    );

    // 4. 双层偏移 3D 描边大字（宽屏夹紧上限防止过大失衡）。
    final wordFontSize = (size.width * 0.25).clamp(88.0, 220.0);
    TextPainter buildWord(Color strokeColor, double width) {
      return TextPainter(
        text: TextSpan(
          text: word,
          style: TextStyle(
            fontSize: wordFontSize,
            fontWeight: FontWeight.w900,
            fontStyle: FontStyle.italic,
            letterSpacing: -1.5,
            foreground: Paint()
              ..color = strokeColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = width,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    }

    final backWord = buildWord(subtleLine, 1.0);
    final frontWord = buildWord(line, 1.2);
    canvas.save();
    canvas.translate(-size.width * 0.06, size.height * 0.40);
    canvas.rotate(-0.05);
    backWord.paint(canvas, const Offset(5, 5));
    frontWord.paint(canvas, Offset.zero);
    canvas.restore();

    // 5. 左下角微弱的等宽装饰字幕，位于底部留白区域。
    final captionPainter = TextPainter(
      text: TextSpan(
        text: subtitle,
        style: TextStyle(
          fontFamily: channelMonoFamily,
          fontFamilyFallback: channelMonoFallback,
          fontSize: 9,
          height: 1.45,
          letterSpacing: 0.7,
          color: captionColor,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 24);
    captionPainter.paint(canvas, Offset(12, size.height - 134));
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      oldDelegate.word != word ||
      oldDelegate.subtitle != subtitle ||
      oldDelegate.line != line ||
      oldDelegate.subtleLine != subtleLine ||
      oldDelegate.captionColor != captionColor;
}
