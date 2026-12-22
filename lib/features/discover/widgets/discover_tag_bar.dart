import 'package:material_ui/material_ui.dart';

import '../../../shared/channel/channel_media_filter_bar.dart';
import '../../../shared/channel_style.dart';
import '../../../shared/filters/tag_chip.dart';
import '../discover_tag_query.dart';
import '../source_filter.dart';

/// 随列表滚走的标签输入与筛选条件；来源和类型由上方浮动条控制。
class DiscoverTagBar extends StatelessWidget {
  const DiscoverTagBar({
    super.key,
    required this.controller,
    required this.activeQuery,
    required this.selectedSources,
    required this.onRemoveSource,
    this.filterActive = false,
    this.allowLocalSort = true,
    required this.popularTags,
    required this.onFilter,
    required this.onClearSource,
    required this.onSubmit,
    required this.onTapChip,
    required this.onLongPressChip,
    required this.onRemoveInclude,
    required this.onRemoveExclude,
    required this.onClear,
  });

  final TextEditingController controller;
  final DiscoverTagQuery activeQuery;
  final Set<DiscoverSourceOption> selectedSources;
  final ValueChanged<DiscoverSourceOption> onRemoveSource;
  final bool filterActive;
  final bool allowLocalSort;
  final List<String> popularTags;
  final ValueChanged<BuildContext> onFilter;
  final VoidCallback onClearSource;
  final ValueChanged<String> onSubmit;
  final ValueChanged<String> onTapChip;
  final ValueChanged<String> onLongPressChip;
  final ValueChanged<String> onRemoveInclude;
  final ValueChanged<String> onRemoveExclude;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final hasActivePills = activeQuery.isNotEmpty || selectedSources.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: ChannelFilterField(
            controller: controller,
            hintText: '在当前频道筛选标签',
            filterIcon: Icons.filter_list_rounded,
            filterButtonKey: const ValueKey('discover-filter'),
            filterTooltip: allowLocalSort ? '画幅与排序' : '画幅',
            filterActive: filterActive,
            onFilter: onFilter,
            searchTooltip: '按标签筛选',
            onTapSearch: () => onSubmit(controller.text),
            onSubmitted: onSubmit,
            clearTooltip: '清空标签',
            onClear: onClear,
          ),
        ),
        if (hasActivePills)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
            child: Wrap(
              spacing: 6,
              runSpacing: 0,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final source in selectedSources)
                  ActiveFilterChip(
                    expandTapTarget: true,
                    label: '来源: ${source.selectionLabel}',
                    accent: channelAccent,
                    onTap: () => onRemoveSource(source),
                  ),
                for (final tag in activeQuery.includeTags)
                  ActiveFilterChip(
                    expandTapTarget: true,
                    label: '含 $tag',
                    accent: channelAccent,
                    onTap: () => onRemoveInclude(tag),
                  ),
                for (final group in activeQuery.orGroups)
                  ActiveFilterChip(
                    expandTapTarget: true,
                    label: '含 ${group.join(' OR ')}',
                    accent: channelAccent,
                    onTap: () {
                      final remaining = activeQuery.orGroups
                          .where((g) => g != group)
                          .toList();
                      onSubmit(
                        DiscoverTagQuery(
                          includeTags: activeQuery.includeTags,
                          excludeTags: activeQuery.excludeTags,
                          orGroups: remaining,
                        ).normalized,
                      );
                    },
                  ),
                for (final tag in activeQuery.excludeTags)
                  ActiveFilterChip(
                    expandTapTarget: true,
                    label: '排除 -$tag',
                    accent: channelDanger,
                    onTap: () => onRemoveExclude(tag),
                  ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize:
                        const Size.square(HakoInteraction.minTapTarget),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                  ),
                  onPressed: selectedSources.isEmpty ? onClear : onClearSource,
                  child: Text(activeQuery.isNotEmpty ? '清除全部' : '全部来源'),
                ),
              ],
            ),
          ),
        if (popularTags.isNotEmpty)
          SizedBox(
            height: HakoInteraction.minTapTarget,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: popularTags.length,
              separatorBuilder: (context, index) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final tag = popularTags[index];
                final included = activeQuery.containsInclude(tag);
                final excluded = activeQuery.containsExclude(tag);
                return TagChip(
                  expandTapTarget: true,
                  tag: tag,
                  included: included,
                  excluded: excluded,
                  onTap: () => onTapChip(tag),
                  onLongPress: () => onLongPressChip(tag),
                );
              },
            ),
          ),
      ],
    );
  }
}
