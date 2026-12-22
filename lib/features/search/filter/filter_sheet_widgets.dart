import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart';
import '../../discover/discover_tag_query.dart';

/// 「包含 + / 排除 -」点按模式开关。
class TapModeToggle extends StatelessWidget {
  const TapModeToggle({
    super.key,
    required this.excludeMode,
    required this.onChanged,
  });

  final bool excludeMode;
  final ValueChanged<bool> onChanged;

  static const _excludeColor = HakoColors.dangerFill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: theme.brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF1F3F5),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: channelCardBorder(theme.brightness),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TapModePill(
            label: '包含 +',
            selected: !excludeMode,
            color: channelAccent,
            selectedForeground: HakoColors.onAccent,
            onTap: () => onChanged(false),
          ),
          TapModePill(
            label: '排除 -',
            selected: excludeMode,
            color: _excludeColor,
            selectedForeground: Colors.white,
            onTap: () => onChanged(true),
          ),
        ],
      ),
    );
  }
}

/// 点按模式开关里的单枚胶囊。
class TapModePill extends StatelessWidget {
  const TapModePill({
    super.key,
    required this.label,
    required this.selected,
    required this.color,
    this.selectedForeground = HakoColors.onAccent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final Color selectedForeground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '点按标签模式：$label',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: HakoInteraction.minTapTarget,
            minWidth: HakoInteraction.minTapTarget,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: selected ? color : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                label,
                style: channelMono(
                  context,
                  size: 10,
                  fontWeight: FontWeight.w700,
                  color: selected ? selectedForeground : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 筛选面板里的「已选 / 最近 / 本地已有 / 推荐」标签分组。
class TagGroupSection extends StatelessWidget {
  const TagGroupSection({
    super.key,
    required this.title,
    required this.tags,
    required this.query,
    required this.onTapTag,
    required this.onLongPressTag,
  });

  final String title;
  final List<String> tags;
  final DiscoverTagQuery query;
  final ValueChanged<String> onTapTag;
  final ValueChanged<String> onLongPressTag;

  static const _excludeColor = Color(0xFFD93B58);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: channelMono(
            context,
            size: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in tags)
              Builder(
                builder: (context) {
                  final included = query.containsInclude(tag);
                  final excluded = query.containsExclude(tag);
                  final semanticsLabel = excluded
                      ? '排除标签 $tag'
                      : included
                          ? '包含标签 $tag'
                          : '标签 $tag';
                  return Semantics(
                    button: true,
                    selected: included || excluded,
                    label: semanticsLabel,
                    child: Material(
                      color: included
                          ? channelAccent
                          : excluded
                              ? _excludeColor.withValues(
                                  alpha: isDark ? 0.22 : 0.14)
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.05)
                                  : const Color(0xFFF4F6F7)),
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        onTap: () => onTapTag(tag),
                        onLongPress: () => onLongPressTag(tag),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          constraints:
                              const BoxConstraints(minHeight: 44, minWidth: 44),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: included
                                  ? channelAccent
                                  : excluded
                                      ? _excludeColor.withValues(alpha: 0.75)
                                      : channelCardBorder(theme.brightness),
                              width: 0.75,
                            ),
                          ),
                          child: Center(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Text(
                              excluded ? '-#$tag' : '#$tag',
                              style: channelMono(
                                context,
                                size: 12,
                                fontWeight: (included || excluded)
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: included
                                    ? HakoColors.onAccent
                                    : excluded
                                        ? HakoColors.dangerText(
                                            theme.brightness)
                                        : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// 规格/收藏夹等单选胶囊。
class FilterSheetOptionChip extends StatelessWidget {
  const FilterSheetOptionChip({
    super.key,
    required this.label,
    required this.semanticsLabel,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String semanticsLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Semantics(
      checked: selected,
      label: semanticsLabel,
      child: Material(
        color: selected
            ? channelAccent
            : (isDark
                ? Colors.white.withValues(alpha: 0.05)
                : const Color(0xFFF4F6F7)),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? channelAccent
                    : channelCardBorder(theme.brightness),
                width: 0.75,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const Icon(Icons.check_rounded,
                      size: 15, color: HakoColors.onAccent),
                  const SizedBox(width: 4),
                ],
                Flexible(
                    child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: selected ? HakoColors.onAccent : null,
                  ),
                )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
