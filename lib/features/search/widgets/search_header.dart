import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart';
import '../../../shared/channel/channel_media_filter_bar.dart';
import '../../../shared/filters/tag_chip.dart';
import '../../../shared/glass_top_bar.dart';
import '../../discover/data/content_rules.dart' show NsfwFilter;
import '../../discover/discover_tag_query.dart';
import '../../discover/source_filter.dart' show DiscoverSourceOption;
import '../../saved/data/saved_database.dart' show CollectionSummary;
import '../search_models.dart';
import 'search_chrome.dart';

/// 筛选页顶部通用 sliver：模式切换、搜索框、标签/来源胶囊与 NSFW 横幅。
///
/// 在线 Facet 的工具栏 sliver 通过 [extraSlivers] 插在搜索框之后，保证
/// 与拆分前的 `CustomScrollView` 层级完全一致。
class SearchHeaderSlivers {
  const SearchHeaderSlivers({
    required this.mode,
    required this.keyboardVisible,
    required this.query,
    required this.activeSourceKeys,
    required this.searchController,
    required this.sourceAnchorKey,
    required this.scrollController,
    required this.collections,
    required this.tagChips,
    required this.sourceOptions,
    required this.recentQueries,
    required this.canClearHistory,
    required this.showSuggestions,
    required this.suggestionBatch,
    required this.onNextSuggestions,
    required this.onRecentSelected,
    required this.onClearRecent,
    required this.collectionFilter,
    required this.nsfwFilter,
    required this.excludeColor,
    required this.extraSlivers,
    required this.onModeChanged,
    required this.onOpenFilterSheet,
    required this.onSearchTextChanged,
    required this.onSubmit,
    required this.onClearQuery,
    required this.onCollectionChanged,
    required this.onSourceToggled,
    required this.onClearSources,
    required this.onTagTapped,
    required this.onTagLongPressed,
    required this.onRemoveIncludeTag,
    required this.onRemoveExcludeTag,
    required this.onResetFilters,
    required this.onNsfwReset,
  });

  final SearchMode mode;
  final bool keyboardVisible;
  final DiscoverTagQuery query;
  final Set<String> activeSourceKeys;
  final TextEditingController searchController;
  final GlobalKey sourceAnchorKey;
  final ScrollController scrollController;
  final List<CollectionSummary> collections;
  final List<String> tagChips;
  final List<DiscoverSourceOption> sourceOptions;
  final List<String> recentQueries;
  final bool canClearHistory;
  final bool showSuggestions;
  final int suggestionBatch;
  final VoidCallback onNextSuggestions;
  final ValueChanged<String> onRecentSelected;
  final VoidCallback onClearRecent;
  final int? collectionFilter;
  final NsfwFilter nsfwFilter;
  final Color excludeColor;
  final List<Widget> extraSlivers;

  final ValueChanged<SearchMode> onModeChanged;
  final ValueChanged<BuildContext> onOpenFilterSheet;
  final VoidCallback onSearchTextChanged;
  final VoidCallback onSubmit;
  final VoidCallback onClearQuery;
  final ValueChanged<int?> onCollectionChanged;
  final ValueChanged<DiscoverSourceOption> onSourceToggled;
  final VoidCallback onClearSources;
  final ValueChanged<String> onTagTapped;
  final ValueChanged<String> onTagLongPressed;
  final ValueChanged<String> onRemoveIncludeTag;
  final ValueChanged<String> onRemoveExcludeTag;
  final VoidCallback onResetFilters;
  final VoidCallback onNsfwReset;

  List<Widget> build(BuildContext context) {
    final compactLocal = keyboardVisible && mode == SearchMode.local;
    // 本地来源已有独立横条；输入时只折叠重复摘要，不隐藏可撤销的标签。
    final activeSources = compactLocal
        ? const <DiscoverSourceOption>[]
        : sourceOptions.where((o) => activeSourceKeys.contains(o.key)).toList();
    return [
      if (useGlassTopBar)
        LargeTitleSliver(title: '搜索', controller: scrollController),
      SliverToBoxAdapter(child: _buildModeSwitch(context)),
      SliverToBoxAdapter(child: _buildSearchField(context)),
      ...extraSlivers,
      if (!compactLocal && (query.isNotEmpty || activeSourceKeys.isNotEmpty))
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
            child: Text(
              '标签 ${query.includeTags.length + query.excludeTags.length} · 来源 ${activeSourceKeys.isEmpty ? '全部' : activeSourceKeys.length}',
              style: channelMono(context, size: 10),
            ),
          ),
        ),
      if (nsfwFilter != NsfwFilter.sfwOnly)
        SliverToBoxAdapter(
          child: ChannelNsfwBanner(
            filter: nsfwFilter,
            onReset: onNsfwReset,
          ),
        ),
      if (collections.isNotEmpty)
        SliverToBoxAdapter(
          key: const ValueKey('search-collections'),
          child: _buildCollectionBar(),
        ),
      if (mode == SearchMode.local &&
          (sourceOptions.isNotEmpty || activeSourceKeys.isNotEmpty))
        SliverToBoxAdapter(
          key: const ValueKey('search-sources'),
          child: _buildSourceBar(),
        ),
      if (showSuggestions && canClearHistory)
        SliverToBoxAdapter(child: _buildRecent(context)),
      if (showSuggestions && tagChips.isNotEmpty)
        SliverToBoxAdapter(child: _buildTagChips(context)),
      if (query.isNotEmpty || activeSources.isNotEmpty)
        SliverToBoxAdapter(
          child: _buildActiveQueryPills(context, activeSources),
        ),
    ];
  }

  Widget _buildModeSwitch(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: channelCardBorder(theme.brightness),
            width: 0.75,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: SearchModeTab(
                label: '在线搜索',
                icon: Icons.travel_explore,
                selected: mode == SearchMode.online,
                onTap: () => onModeChanged(SearchMode.online),
              ),
            ),
            const SizedBox(width: 3),
            Expanded(
              child: SearchModeTab(
                label: '收藏库',
                icon: Icons.bookmark_outline,
                selected: mode == SearchMode.local,
                onTap: () => onModeChanged(SearchMode.local),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField(BuildContext context) {
    final tagCount = query.includeTags.length + query.excludeTags.length;
    final active = query.isNotEmpty || activeSourceKeys.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: ChannelFilterField(
        controller: searchController,
        hintText: '搜索标签或关键词',
        filterIcon: Icons.tune,
        filterActive: active,
        filterButtonKey: sourceAnchorKey,
        filterTooltip: active
            ? '选择标签与来源（标签 $tagCount，来源 ${activeSourceKeys.length}）'
            : '选择标签与来源',
        onFilter: onOpenFilterSheet,
        onChanged: (_) => onSearchTextChanged(),
        onSubmitted: (_) => onSubmit(),
        onTapSearch: searchController.text.trim().isEmpty ? null : onSubmit,
        searchTooltip: mode == SearchMode.online ? '在线搜索标签' : '筛选本地库',
        clearTooltip: '清空搜索',
        onClear: onClearQuery,
      ),
    );
  }

  Widget _buildCollectionBar() {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          SearchPillChip(
            label: '全部收藏',
            selected: collectionFilter == null,
            onTap: () => onCollectionChanged(null),
          ),
          for (final summary in collections) ...[
            const SizedBox(width: 6),
            SearchPillChip(
              label: '${summary.collection.name} (${summary.itemCount})',
              selected: collectionFilter == summary.collection.id,
              onTap: () => onCollectionChanged(
                collectionFilter == summary.collection.id
                    ? null
                    : summary.collection.id,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSourceBar() {
    // 换夹后来源可能并不在新横条里，仍允许单独撤销此前选中的来源。
    final showClear = activeSourceKeys.isNotEmpty &&
        (keyboardVisible ||
            !sourceOptions.any((o) => activeSourceKeys.contains(o.key)));
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          SearchPillChip(
            label: showClear ? '清除来源 (${activeSourceKeys.length})' : '全部来源',
            selected: activeSourceKeys.isEmpty,
            onTap: onClearSources,
          ),
          for (final option in sourceOptions) ...[
            const SizedBox(width: 6),
            SearchPillChip(
              label: option.label,
              selected: activeSourceKeys.contains(option.key),
              onTap: () => onSourceToggled(option),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title,
      {String? action, VoidCallback? onPressed}) {
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(children: [
        Expanded(
            child: Text(title,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700))),
        if (action != null)
          TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 44),
              foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            child: Text(action),
          )
        else
          const SizedBox(height: 44),
      ]),
    );
  }

  Widget _buildRecent(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle(context, '最近搜索', action: '清空', onPressed: onClearRecent),
      if (recentQueries.isNotEmpty)
        SizedBox(
          height: 46,
          child: ListView.separated(
            key: ValueKey('recent-${mode.name}'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: recentQueries.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final query = recentQueries[index];
              return ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                child: Tooltip(
                    message: query,
                    child: SearchPillChip(
                      label: query,
                      selected: false,
                      onTap: () => onRecentSelected(query),
                    )),
              );
            },
          ),
        ),
    ]);
  }

  Widget _buildTagChips(BuildContext context) {
    const batchSize = 6;
    final canRotate = tagChips.length > batchSize;
    final offset = (suggestionBatch * batchSize) % tagChips.length;
    final shown =
        [...tagChips.skip(offset), ...tagChips.take(offset)].take(batchSize);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle(
        context,
        mode == SearchMode.online ? '推荐标签' : '收藏库标签',
        action: canRotate ? '换一批' : null,
        onPressed: onNextSuggestions,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(
          spacing: 6,
          children: [
            for (final tag in shown)
              TagChip(
                tag: tag,
                included: query.containsInclude(tag),
                excluded: query.containsExclude(tag),
                onTap: () => onTagTapped(tag),
                onLongPress: () => onTagLongPressed(tag),
                expandTapTarget: true,
                variant: TagChipVariant.search,
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _buildActiveQueryPills(
    BuildContext context,
    List<DiscoverSourceOption> activeSources,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final source in activeSources)
            ActiveFilterChip(
              expandTapTarget: true,
              label: '来源: ${source.selectionLabel}',
              accent: channelAccent,
              onTap: () => onSourceToggled(source),
            ),
          for (final tag in query.includeTags)
            ActiveFilterChip(
              expandTapTarget: true,
              label: '含 $tag',
              accent: channelAccent,
              onTap: () => onRemoveIncludeTag(tag),
            ),
          for (final tag in query.excludeTags)
            ActiveFilterChip(
              expandTapTarget: true,
              label: '排除 -$tag',
              accent: excludeColor,
              onTap: () => onRemoveExcludeTag(tag),
            ),
          if (activeSources.isNotEmpty && query.isEmpty)
            _pill(context, '恢复全部来源', onClearSources)
          else
            _pill(context, '清空筛选', onResetFilters),
        ],
      ),
    );
  }

  Widget _pill(BuildContext context, String label, VoidCallback onPressed) {
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        foregroundColor: Theme.of(context).colorScheme.onSurface,
      ),
      onPressed: onPressed,
      child: Text(label,
          style: channelMono(context, size: 11, fontWeight: FontWeight.w600)),
    );
  }
}
