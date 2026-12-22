import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_radius.dart';
import '../../design_system/tokens/hako_spacing.dart';
import '../../design_system/tokens/hako_motion.dart';
import '../../features/discover/model/feed_item.dart';

/// 左下角悬浮筛选气泡：
/// 还原原图的带弧形支架 2x2 立体圆球簇（3 个青绿球 + 1 个深炭气泡球），
/// 右上角叠一枚独立白色圆角胶囊显示「全部 / 图片 / 视频」。
class ChannelFilterBubble extends StatefulWidget {
  const ChannelFilterBubble({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final MediaKind? selected;
  final ValueChanged<MediaKind?> onChanged;

  @override
  State<ChannelFilterBubble> createState() => _ChannelFilterBubbleState();
}

class _ChannelFilterBubbleState extends State<ChannelFilterBubble> {
  static const _order = <MediaKind?>[null, MediaKind.image, MediaKind.video];

  bool _pressed = false;

  String get _label => switch (widget.selected) {
        null => '全部',
        MediaKind.image => '图片',
        MediaKind.video => '视频',
      };

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final next = _order[(_order.indexOf(widget.selected) + 1) % _order.length];
    final pressedScale = !reduce && _pressed ? 0.94 : 1.0;

    return Semantics(
      button: true,
      label: '筛选：$_label',
      child: GestureDetector(
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: () {
          HakoMotion.selectionClick();
          widget.onChanged(next);
        },
        behavior: HitTestBehavior.opaque,
        child: AnimatedScale(
          scale: pressedScale,
          duration: HakoMotion.resolve(context, HakoMotion.press),
          curve: HakoMotion.enterCurve,
          child: SizedBox(
            width: 96,
            height: 58,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 立体 2x2 圆球簇 + 外围双弧支架
                Positioned(
                  left: 0,
                  bottom: 0,
                  child: SizedBox(
                    width: 58,
                    height: 52,
                    child: CustomPaint(
                      painter: _BracketArcPainter(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.35)
                            : const Color(0xFF4B5056).withValues(alpha: 0.65),
                      ),
                      child: Center(
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: Stack(
                            children: [
                              Positioned(
                                left: 0,
                                top: 0,
                                child: _GlossyOrb(
                                  active: widget.selected == null ||
                                      widget.selected == MediaKind.image,
                                ),
                              ),
                              Positioned(
                                right: 0,
                                top: 0,
                                child: _GlossyOrb(
                                  active: widget.selected == null ||
                                      widget.selected == MediaKind.video,
                                ),
                              ),
                              const Positioned(
                                left: 0,
                                bottom: 0,
                                child: _GlossyOrb(active: true),
                              ),
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: _DarkBubbleOrb(isDark: isDark),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // 右上角独立白色胶囊标签
                Positioned(
                  left: 38,
                  top: 2,
                  child: AnimatedSwitcher(
                    duration: HakoMotion.resolve(
                      context,
                      HakoMotion.filterLabelSwitch,
                    ),
                    child: Container(
                      key: ValueKey(_label),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: channelCardColor(theme.brightness),
                        borderRadius: BorderRadius.circular(HakoRadius.pill),
                        border: Border.all(
                          color: channelCardBorder(theme.brightness),
                          width: HakoSpacing.hairline,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDark ? 0.45 : 0.16),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Text(
                        _label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GlossyOrb extends StatelessWidget {
  const _GlossyOrb({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = active
        ? const [HakoColors.accentLight, channelAccent, HakoColors.accentDark]
        : const [Color(0xFF9EA6AC), Color(0xFF7B8389), Color(0xFF5A6167)];
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-0.35, -0.35),
          radius: 0.9,
          colors: colors,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x38000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
    );
  }
}

class _DarkBubbleOrb extends StatelessWidget {
  const _DarkBubbleOrb({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-0.35, -0.35),
          radius: 0.9,
          colors: isDark
              ? const [Color(0xFF6B717A), Color(0xFF454A52), Color(0xFF2B2F36)]
              : const [Color(0xFF5B6168), Color(0xFF33383E), Color(0xFF1E2226)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
    );
  }
}

/// 筛选球簇左右两侧的细弧形括号，呼应原图左下角按钮的外圈弧线。
class _BracketArcPainter extends CustomPainter {
  const _BracketArcPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2 + 1),
      width: size.width - 6,
      height: size.height - 6,
    );
    // 左弧和右弧
    canvas.drawArc(rect, math.pi * 0.72, math.pi * 0.42, false, paint);
    canvas.drawArc(rect, -math.pi * 0.14, math.pi * 0.42, false, paint);
  }

  @override
  bool shouldRepaint(_BracketArcPainter oldDelegate) =>
      oldDelegate.color != color;
}
