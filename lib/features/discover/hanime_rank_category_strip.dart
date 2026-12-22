import 'package:material_ui/material_ui.dart';

import '../../shared/channel_style.dart';
import 'data/hanime_browse_options.dart';

/// Site rankings are separate for each genre; this strip switches streams
/// rather than presenting an artificial combined ranking.
class HanimeRankCategoryStrip extends StatelessWidget {
  const HanimeRankCategoryStrip({
    super.key,
    required this.options,
    required this.active,
    required this.onSelect,
    this.showSourceName = false,
  });

  final bool showSourceName;
  final HanimeBrowseOptions options;
  final HanimeGenre active;
  final ValueChanged<HanimeGenre> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chipForeground = theme.colorScheme.onSurface;
    final chipLabelStyle = (theme.chipTheme.labelStyle ??
            const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))
        .copyWith(color: chipForeground);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${showSourceName ? 'Hanime1 · ' : ''}分类${options.sort.label}',
              style: channelMono(context, fontWeight: FontWeight.w700)),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final genre in options.genres)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text(genre.label),
                      labelStyle: chipLabelStyle,
                      selected: active == genre,
                      selectedColor: channelAccent.withValues(alpha: 0.14),
                      checkmarkColor: channelAccent,
                      onSelected: (selected) {
                        if (selected && active != genre) onSelect(genre);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A composite may have some results even when a category couldn't be read.
class HanimeUnionIncompleteNotice extends StatelessWidget {
  const HanimeUnionIncompleteNotice({
    super.key,
    required this.onRefresh,
    this.isUnion = true,
  });
  final VoidCallback? onRefresh;
  final bool isUnion;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                isUnion ? '部分类型暂未加载，已显示可核验结果。' : '部分作品详情暂未加载，已显示可核验结果。',
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
              onPressed: onRefresh,
              child: const Text('刷新'),
            ),
          ],
        ),
      );
}
