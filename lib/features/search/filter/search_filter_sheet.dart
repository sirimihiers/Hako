import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_filter_popup.dart';
import '../../../shared/channel_style.dart';
import '../../discover/channel_source_menu.dart';
import '../../discover/data/danbooru_source.dart';
import '../../discover/data/hanime_browse_options.dart';
import '../../discover/discover_tag_query.dart';
import '../../discover/model/feed_item.dart';
import '../../discover/source_filter.dart';
import '../../saved/data/saved_database.dart';
import '../search_models.dart';
import 'filter_sheet_widgets.dart';

/// 筛选面板的三个分区。
enum FilterSection { sources, tags, specs }

/// 筛选页的标签 / 来源 / 规格筛选面板。
class SearchFilterSheet extends StatefulWidget {
  const SearchFilterSheet({
    super.key,
    required this.isOnline,
    required this.initialQuery,
    required this.recommendedTags,
    required this.recentTags,
    required this.localTags,
    required this.availableSources,
    required this.initialSelectedSources,
    required this.initialMedia,
    required this.initialAspect,
    required this.initialSort,
    required this.initialDanbooruSort,
    required this.initialShowDanbooruRank,
    required this.initialHanime,
    required this.collections,
    required this.initialCollectionId,
  });

  final bool isOnline;
  final DiscoverTagQuery initialQuery;
  final List<String> Function(Set<String>) recommendedTags;
  final List<String> recentTags;
  final List<String> localTags;
  final List<DiscoverSourceOption> availableSources;
  final Set<String> initialSelectedSources;
  final MediaKind? initialMedia;
  final AspectRatioFilter initialAspect;
  final FeedSortOrder initialSort;
  final DanbooruTagSort? initialDanbooruSort;
  final bool initialShowDanbooruRank;
  final HanimeBrowseOptions initialHanime;
  final List<CollectionSummary> collections;
  final int? initialCollectionId;

  @override
  State<SearchFilterSheet> createState() => _SearchFilterSheetState();
}

class _SearchFilterSheetState extends State<SearchFilterSheet> {
  late List<String> _includes;
  late List<String> _excludes;
  late Set<String> _selectedSources;
  late MediaKind? _media;
  late AspectRatioFilter _aspect;
  late FeedSortOrder _sort;
  DanbooruTagSort? _danbooruSort;
  bool _showDanbooruRank = false;
  late HanimeBrowseOptions _hanime;
  late int? _collectionId;
  late List<List<String>> _orGroups;
  final _tagInput = TextEditingController();
  FilterSection _section = FilterSection.sources;
  bool _excludeTapMode = false;

  @override
  void initState() {
    super.initState();
    _includes = List<String>.of(widget.initialQuery.includeTags);
    _excludes = List<String>.of(widget.initialQuery.excludeTags);
    _selectedSources = Set<String>.of(widget.initialSelectedSources);
    _media = widget.initialMedia;
    _aspect = widget.initialAspect;
    _sort = widget.initialSort;
    _danbooruSort = widget.initialDanbooruSort;
    _showDanbooruRank = widget.initialShowDanbooruRank;
    _hanime = widget.initialHanime;
    _collectionId = widget.initialCollectionId;
    _orGroups = widget.initialQuery.orGroups;
  }

  @override
  void dispose() {
    _tagInput.dispose();
    super.dispose();
  }

  DiscoverTagQuery get _draftQuery => DiscoverTagQuery(
        includeTags: _includes,
        excludeTags: _excludes,
        orGroups: _orGroups,
      );

  void _toggleInclude(String tag) {
    final lower = tag.toLowerCase();
    setState(() {
      if (_includes.any((t) => t.toLowerCase() == lower)) {
        _includes.removeWhere((t) => t.toLowerCase() == lower);
      } else {
        _excludes.removeWhere((t) => t.toLowerCase() == lower);
        _includes.add(tag);
      }
    });
  }

  void _toggleExclude(String tag) {
    final lower = tag.toLowerCase();
    setState(() {
      _includes.removeWhere((t) => t.toLowerCase() == lower);
      if (_excludes.any((t) => t.toLowerCase() == lower)) {
        _excludes.removeWhere((t) => t.toLowerCase() == lower);
      } else {
        _excludes.add(tag);
      }
    });
  }

  void _onTapTag(String tag) {
    if (_excludeTapMode) {
      _toggleExclude(tag);
    } else {
      _toggleInclude(tag);
    }
  }

  void _toggleSource(String key) {
    setState(() {
      if (!_selectedSources.remove(key)) {
        _selectedSources.add(key);
      }
    });
  }

  void _clearAll() {
    setState(() {
      _includes.clear();
      _excludes.clear();
      _selectedSources.clear();
      _orGroups = const [];
      _media = null;
      _aspect = AspectRatioFilter.all;
      _sort = FeedSortOrder.newest;
      _danbooruSort = null;
      _showDanbooruRank = false;
      _hanime = defaultHanimeBrowseOptions;
      _collectionId = null;
      _tagInput.clear();
    });
  }

  List<String> _dedupeGroup(Iterable<String> raw, Set<String> seen) {
    final result = <String>[];
    for (final tag in raw) {
      final trimmed = tag.trim();
      if (trimmed.isEmpty) continue;
      if (seen.add(trimmed.toLowerCase())) {
        result.add(trimmed);
      }
    }
    return result;
  }

  Widget _sourceOptions(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.isOnline && widget.collections.isNotEmpty) ...[
          _choices<int?>(
            '收藏夹',
            {
              null: '全部收藏夹',
              for (final entry in widget.collections)
                entry.collection.id: entry.collection.name
            },
            _collectionId,
            (value) => setState(() => _collectionId = value),
          ),
          const SizedBox(height: 8),
        ],
        ChannelSourceMenu(
          options: widget.availableSources,
          selectedKeys: _selectedSources,
          hanimeOptions: _hanime,
          hanimeHasKeyword: _draftQuery.includeQuery.isNotEmpty,
          onHanimeChanged: widget.isOnline
              ? (value) => setState(() => _hanime = value)
              : null,
          onToggle: (option) => _toggleSource(option.key),
          onClear: () => setState(() => _selectedSources.clear()),
        ),
      ],
    );
  }

  Widget _tagOptions(DiscoverTagQuery query) {
    final seen = <String>{};
    final needle = _tagInput.text.trim();
    final groups = {
      '已选': [..._includes, ..._excludes],
      '最近': widget.recentTags,
      '本地已有': widget.localTags,
      '推荐': widget.recommendedTags(_selectedSources),
    };
    final visible = {
      for (final entry in groups.entries)
        entry.key: _dedupeGroup(entry.value, seen)
            .where((tag) => tag.toLowerCase().contains(needle.toLowerCase()))
            .toList(),
    };
    final canAdd = widget.isOnline &&
        needle.isNotEmpty &&
        !seen.contains(needle.toLowerCase());
    void addTag() {
      if (!canAdd) return;
      _onTapTag(needle);
      setState(_tagInput.clear);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _tagInput,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => addTag(),
          decoration: const InputDecoration(
            isDense: true,
            hintText: '查找标签',
            prefixIcon: Icon(Icons.search_rounded, size: 18),
          ),
        ),
        const SizedBox(height: 8),
        TapModeToggle(
          excludeMode: _excludeTapMode,
          onChanged: (value) => setState(() => _excludeTapMode = value),
        ),
        for (final entry in visible.entries)
          if (entry.value.isNotEmpty) ...[
            const SizedBox(height: 8),
            TagGroupSection(
              title: entry.key,
              tags: entry.value,
              query: query,
              onTapTag: _onTapTag,
              onLongPressTag: _toggleExclude,
            ),
          ],
        if (canAdd)
          TextButton(
            onPressed: addTag,
            child: Text('添加 $needle'),
          ),
        if (!canAdd && visible.values.every((tags) => tags.isEmpty))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('暂无匹配标签'),
          ),
      ],
    );
  }

  Widget _choices<T>(
    String title,
    Map<T, String> options,
    T selected,
    ValueChanged<T> onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in options.entries)
              FilterSheetOptionChip(
                label: option.value,
                semanticsLabel: '$title：${option.value}',
                selected: selected == option.key,
                onTap: () => onChanged(option.key),
              ),
          ],
        ),
      ],
    );
  }

  bool get _canUseNativeDanbooruSort =>
      widget.isOnline &&
      widget.availableSources.any((o) => o.key == SourceId.danbooru.name) &&
      canUseDanbooruSort(_selectedSources, _draftQuery);

  Widget _specOptions() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _choices<MediaKind?>(
            '媒体类型',
            const {null: '全部', MediaKind.image: '图片', MediaKind.video: '视频'},
            _media,
            (value) => setState(() => _media = value),
          ),
          const SizedBox(height: 12),
          _choices(
            '画幅',
            {for (final value in AspectRatioFilter.values) value: value.label},
            _aspect,
            (value) => setState(() => _aspect = value),
          ),
          if (!widget.isOnline ||
              _selectedSources.length != 1 ||
              !_selectedSources.contains(SourceId.hanime.name)) ...[
            const SizedBox(height: 12),
            _choices<Object>(
              '排序',
              {
                if (_canUseNativeDanbooruSort)
                  for (final value in DanbooruTagSort.values)
                    value: value.label,
                if (_canUseNativeDanbooruSort && _danbooruSort != null)
                  SearchSortReset.resetDanbooru: 'Danbooru 恢复默认',
                for (final value in FeedSortOrder.values)
                  value: widget.isOnline ? '${value.label}（已加载）' : value.label,
              },
              _canUseNativeDanbooruSort && _showDanbooruRank
                  ? _danbooruSort ?? _sort
                  : _sort,
              (value) => setState(() {
                if (value == SearchSortReset.resetDanbooru) {
                  _danbooruSort = null;
                  _showDanbooruRank = false;
                } else if (value is DanbooruTagSort) {
                  _danbooruSort = value;
                  _showDanbooruRank = true;
                } else if (value is FeedSortOrder) {
                  _sort = value;
                  _showDanbooruRank = false;
                  if (_selectedSources.length == 1) _danbooruSort = null;
                }
              }),
            ),
            if (widget.isOnline &&
                (_selectedSources.isEmpty ||
                    _selectedSources.contains(SourceId.danbooru.name)) &&
                widget.availableSources
                    .any((o) => o.key == SourceId.danbooru.name) &&
                _draftQuery.includeQuery.isNotEmpty &&
                !_canUseNativeDanbooruSort)
              const Padding(
                padding: EdgeInsets.fromLTRB(0, 4, 0, 0),
                child: Text(
                    'Danbooru 匿名接口最多两项，站内排序占一项。多标签仍可搜索或按已加载结果排序；手填排序保持原样。'),
              ),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    final query = _draftQuery;
    final tagCount = query.includeTags.length +
        query.excludeTags.length +
        query.orGroups.fold<int>(0, (count, group) => count + group.length);
    final sourceCount =
        _selectedSources.isEmpty ? '全部' : '${_selectedSources.length}';
    final hasFilters = query.isNotEmpty ||
        _selectedSources.isNotEmpty ||
        _media != null ||
        _aspect != AspectRatioFilter.all ||
        _sort != FeedSortOrder.newest ||
        (_canUseNativeDanbooruSort && _danbooruSort != null) ||
        _collectionId != null;
    final panel = ChannelFilterPanel(
      title: widget.isOnline ? '筛选作品' : '本地筛选',
      header: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: SegmentedButton<FilterSection>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: FilterSection.sources, label: Text('来源')),
            ButtonSegment(value: FilterSection.tags, label: Text('标签')),
            ButtonSegment(value: FilterSection.specs, label: Text('规格')),
          ],
          selected: {_section},
          onSelectionChanged: (selected) {
            FocusScope.of(context).unfocus();
            setState(() => _section = selected.single);
          },
        ),
      ),
      body: switch (_section) {
        FilterSection.sources => _sourceOptions(context),
        FilterSection.tags => _tagOptions(query),
        FilterSection.specs => _specOptions(),
      },
      footer: Row(
        children: [
          OutlinedButton(
            style: channelSecondaryButtonStyle(context),
            onPressed: hasFilters ? _clearAll : null,
            child: const Text('清空已选'),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(
                SearchFilterResult(
                  query: query,
                  selectedSources: Set<String>.of(_selectedSources),
                  media: _media,
                  aspect: _aspect,
                  sort: _sort,
                  danbooruSort:
                      _canUseNativeDanbooruSort ? _danbooruSort : null,
                  showDanbooruRank: _showDanbooruRank,
                  hanime: _hanime,
                  collectionId: _collectionId,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('应用筛选'),
                  Builder(
                    builder: (buttonContext) => Text(
                      '标签 $tagCount · 来源 $sourceCount',
                      style: Theme.of(buttonContext)
                          .textTheme
                          .labelSmall
                          ?.copyWith(
                            color: DefaultTextStyle.of(buttonContext)
                                .style
                                .color,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    // 键盘或横屏会把可用高度压到不足以容纳标题和操作栏。保持同一棵
    // 输入子树以保留焦点；极矮窗口改为整面板可滚动而非裁掉输入或完成键。
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxHeight <
          178 + MediaQuery.textScalerOf(context).scale(42);
      return SingleChildScrollView(
        primary: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: compact ? double.infinity : constraints.maxHeight),
          child: panel,
        ),
      );
    });
  }
}
