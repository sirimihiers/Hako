import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart'
    show
        HakoColors,
        channelAccent,
        channelCardBorder,
        channelCardColor,
        channelDanger;
import '../../design_system/tokens/hako_interaction.dart';
import '../../design_system/tokens/hako_typography.dart' show channelMono;

/// 发现页扩大热区并接入键盘激活；未迁移的调用保留原尺寸和手势。
Widget _tagButton({
  required bool expand,
  required VoidCallback onTap,
  VoidCallback? onLongPress,
  required Widget child,
}) {
  if (!expand) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: child,
    );
  }
  return InkWell(
    borderRadius: BorderRadius.circular(999),
    onTap: onTap,
    onLongPress: onLongPress,
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: HakoInteraction.minTapTarget,
        minWidth: HakoInteraction.minTapTarget,
      ),
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    ),
  );
}

/// The two existing strip treatments. Keep their original surface contrast.
enum TagChipVariant { discover, search }

/// A tag's presentation and gestures; its query state stays with the caller.
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.tag,
    required this.included,
    required this.excluded,
    required this.onTap,
    this.expandTapTarget = false,
    required this.onLongPress,
    this.variant = TagChipVariant.discover,
  });

  final String tag;
  final bool included;
  final bool excluded;
  final VoidCallback onTap;
  final bool expandTapTarget;
  final VoidCallback onLongPress;
  final TagChipVariant variant;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final discover = variant == TagChipVariant.discover;
    final excludeOpacity = discover ? (isDark ? 0.22 : 0.12) : 0.14;
    final idleOpacity = discover && isDark ? 0.85 : 0.92;

    return _tagButton(
      expand: expandTapTarget,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: included
              ? channelAccent
              : excluded
                  ? Color.alphaBlend(
                      channelDanger.withValues(alpha: excludeOpacity),
                      channelCardColor(brightness),
                    )
                  : channelCardColor(brightness).withValues(alpha: idleOpacity),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: included
                ? channelAccent
                : excluded
                    ? channelDanger.withValues(alpha: 0.75)
                    : channelCardBorder(brightness),
            width: 0.75,
          ),
        ),
        child: Text(
          excluded ? '-#$tag' : '#$tag',
          style: channelMono(
            context,
            size: 11,
            fontWeight:
                (included || excluded) ? FontWeight.w700 : FontWeight.w500,
            color: included
                ? HakoColors.onAccent
                : excluded
                    ? HakoColors.dangerText(brightness)
                    : null,
          ),
        ),
      ),
    );
  }
}

/// An applied tag, OR group or source removable through the provided action.
class ActiveFilterChip extends StatelessWidget {
  const ActiveFilterChip({
    super.key,
    required this.label,
    required this.accent,
    this.foregroundColor,
    required this.onTap,
    this.expandTapTarget = false,
  });

  final String label;
  final Color accent;
  final Color? foregroundColor;
  final VoidCallback onTap;
  final bool expandTapTarget;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final foreground = foregroundColor ??
        (accent == channelAccent
            ? HakoColors.accentText(brightness)
            : accent == channelDanger
                ? HakoColors.dangerText(brightness)
                : accent);
    final background = Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.20 : 0.12),
      channelCardColor(brightness),
    );
    final text = Text(
      label,
      maxLines: expandTapTarget ? 1 : null,
      overflow: expandTapTarget ? TextOverflow.ellipsis : null,
      style: channelMono(
        context,
        size: 10,
        fontWeight: FontWeight.w700,
        color: foreground,
      ),
    );
    return _tagButton(
      expand: expandTapTarget,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: accent.withValues(alpha: 0.55),
            width: 0.75,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (expandTapTarget) Flexible(child: text) else text,
            const SizedBox(width: 4),
            Icon(Icons.close, size: 12, color: foreground),
          ],
        ),
      ),
    );
  }
}
