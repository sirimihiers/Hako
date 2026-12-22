import 'package:material_ui/material_ui.dart';

import '../tokens/hako_colors.dart';
import '../tokens/hako_radius.dart';
import '../tokens/hako_spacing.dart';

/// 卡片上的半透明小胶囊角标（例如「敏感」「NSFW」）。
class ChannelPillBadge extends StatelessWidget {
  const ChannelPillBadge({
    super.key,
    required this.label,
    this.highlight = false,
  });

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlight
            ? HakoColors.dangerFill.withValues(alpha: 0.92)
            : Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(HakoRadius.pill),
        border: Border.all(
          color: Colors.white.withValues(alpha: highlight ? 0.45 : 0.25),
          width: HakoSpacing.hairline,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
