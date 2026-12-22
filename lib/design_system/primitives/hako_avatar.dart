import 'package:material_ui/material_ui.dart';

import '../tokens/hako_colors.dart';

/// 圆形作者头像，无图时显示作者名首字。
class HakoAvatar extends StatelessWidget {
  const HakoAvatar({
    super.key,
    required this.name,
    this.imageProvider,
    this.size = 28,
    this.bordered = false,
  });

  final String name;
  final ImageProvider<Object>? imageProvider;
  final double size;
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    final placeholder = Text(
      initial,
      style: TextStyle(
        color: HakoColors.onAccent,
        fontSize: size * 0.45,
        fontWeight: FontWeight.w800,
        height: 1,
      ),
    );
    final provider = imageProvider;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            HakoColors.accentLight,
            channelAccent,
            HakoColors.accentDark
          ],
        ),
        shape: BoxShape.circle,
        border: bordered
            ? Border.all(
                color: Colors.white.withValues(alpha: 0.85),
                width: 1.5,
              )
            : null,
        boxShadow: bordered
            ? const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: provider == null
          ? placeholder
          : ClipOval(
              child: Image(
                image: provider,
                width: size,
                height: size,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                frameBuilder: (context, child, frame, _) =>
                    frame == null ? placeholder : child,
                errorBuilder: (context, error, stackTrace) => placeholder,
              ),
            ),
    );
  }
}
