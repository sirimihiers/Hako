import 'package:flutter/foundation.dart' show immutable, setEquals;

import '../data/content_rules.dart';
import '../data/feed_source.dart';
import '../data/hanime_browse_options.dart';
import '../discover_tag_query.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import '../source_filter.dart';

typedef PendingFeedReview
    = ({FeedItem published, Iterable<String> reviewedTags})? Function(FeedItem);

/// 发现页的纯浏览状态快照与无 UI 依赖的过滤、排序、摘要计算。
@immutable
class DiscoverBrowseState {
  const DiscoverBrowseState({
    this.mediaKind,
    this.nsfwFilter = NsfwFilter.sfwOnly,
    this.activeQuery = const DiscoverTagQuery(),
    this.sourceFilter = const {},
    this.selectedSources = const {},
    this.aspectFilter = AspectRatioFilter.all,
    this.sortOrder = FeedSortOrder.newest,
    this.criteriaSynced = false,
    this.hanimeOptions = defaultHanimeBrowseOptions,
    this.activeRankGenre,
  });

  static const defaultQuickTags = [
    'original',
    'animated',
    'effects',
    'fighting',
    'video',
    'landscape',
  ];

  static const Object _unset = Object();

  /// 顶部媒体条选中的媒体类型；null 是全部。
  final MediaKind? mediaKind;

  /// 顶栏快捷开关控制的 NSFW 筛选模式；默认隐藏成人内容。
  final NsfwFilter nsfwFilter;

  /// 当前生效的标签筛查条件（支持多标签与 `-tag` 排除）；留空为不筛。
  final DiscoverTagQuery activeQuery;

  /// 来源多选过滤；为空表示全部来源（由外部 [DiscoverFilterCriteria] 驱动）。
  final Set<SourceId> sourceFilter;

  /// 来源菜单选中的频道。不写入订阅源配置。
  final Set<DiscoverSourceOption> selectedSources;

  /// 画幅比例过滤；默认不限。
  final AspectRatioFilter aspectFilter;

  /// 瀑布流排序方式；默认最新优先。
  final FeedSortOrder sortOrder;

  /// 标记当前精细条件是否由外部 [DiscoverFilterCriteria] 激活。
  final bool criteriaSynced;

  /// Hanime1 单频道或选中时的远端排序与类型浏览参数。
  final HanimeBrowseOptions hanimeOptions;

  /// Hanime1 多类型榜单当前激活的分类 Tab。
  final HanimeGenre? activeRankGenre;

  String get activeTagQuery => activeQuery.normalized;

  String get sourceSummary {
    if (selectedSources.isNotEmpty) {
      return selectedSources.length == 1
          ? selectedSources.single.selectionLabel
          : '${selectedSources.length} 个来源';
    }
    return switch (sourceFilter.length) {
      0 => '全部来源',
      1 => sourceFilter.single.label,
      final count => '$count 个来源',
    };
  }

  /// 只标记能在面板里调整且正在生效的条件。
  bool panelActive({required bool allowLocalSort}) =>
      aspectFilter != AspectRatioFilter.all ||
      (allowLocalSort && sortOrder != FeedSortOrder.newest);

  bool get hasFineCriteriaActive =>
      criteriaSynced ||
      sourceFilter.isNotEmpty ||
      aspectFilter != AspectRatioFilter.all ||
      sortOrder != FeedSortOrder.newest;

  bool get hasAnyFilter =>
      activeQuery.isNotEmpty ||
      selectedSources.isNotEmpty ||
      mediaKind != null ||
      nsfwFilter != NsfwFilter.sfwOnly ||
      hasFineCriteriaActive;

  bool get hasHanimeBrowseFilters =>
      activeQuery.isNotEmpty ||
      mediaKind != null ||
      aspectFilter != AspectRatioFilter.all ||
      hanimeOptions.hasGenreFilter;

  static bool _supportsHanimeSortAndRank(SourceId? id) =>
      id != null &&
      defaultCapabilitiesFor(id).remoteSortKind ==
          SourceRemoteSortKind.hanimeSortAndRank;

  bool get explicitlySelectedHanime =>
      selectedSources
          .any((option) => _supportsHanimeSortAndRank(option.sourceId)) ||
      (selectedSources.isEmpty && sourceFilter.any(_supportsHanimeSortAndRank));

  bool get selectedOnlyHanime =>
      (selectedSources.length == 1 &&
          _supportsHanimeSortAndRank(selectedSources.single.sourceId)) ||
      (selectedSources.isEmpty &&
          sourceFilter.length == 1 &&
          _supportsHanimeSortAndRank(sourceFilter.single));

  HanimeBrowseOptions get activeHanimePreset =>
      hanimeOptions.sort == HanimeSort.standard &&
              activeQuery.includeQuery.isEmpty
          ? hanimeOptions.withSort(HanimeSort.latest)
          : hanimeOptions;

  DiscoverBrowseState copyWith({
    Object? mediaKind = _unset,
    NsfwFilter? nsfwFilter,
    DiscoverTagQuery? activeQuery,
    Set<SourceId>? sourceFilter,
    Set<DiscoverSourceOption>? selectedSources,
    AspectRatioFilter? aspectFilter,
    FeedSortOrder? sortOrder,
    bool? criteriaSynced,
    HanimeBrowseOptions? hanimeOptions,
    Object? activeRankGenre = _unset,
  }) {
    return DiscoverBrowseState(
      mediaKind: identical(mediaKind, _unset)
          ? this.mediaKind
          : mediaKind as MediaKind?,
      nsfwFilter: nsfwFilter ?? this.nsfwFilter,
      activeQuery: activeQuery ?? this.activeQuery,
      sourceFilter: sourceFilter ?? this.sourceFilter,
      selectedSources: selectedSources ?? this.selectedSources,
      aspectFilter: aspectFilter ?? this.aspectFilter,
      sortOrder: sortOrder ?? this.sortOrder,
      criteriaSynced: criteriaSynced ?? this.criteriaSynced,
      hanimeOptions: hanimeOptions ?? this.hanimeOptions,
      activeRankGenre: identical(activeRankGenre, _unset)
          ? this.activeRankGenre
          : activeRankGenre as HanimeGenre?,
    );
  }

  /// 应用来自外部 [DiscoverFilterCriteria] 的完整筛选条件快照。
  DiscoverBrowseState withCriteria(DiscoverFilterCriteria criteria) {
    return copyWith(
      activeQuery: criteria.parsedTagQuery,
      sourceFilter: Set<SourceId>.unmodifiable(criteria.sources),
      selectedSources: const {},
      mediaKind: criteria.mediaKind,
      aspectFilter: criteria.aspectFilter,
      nsfwFilter: criteria.nsfwFilter,
      sortOrder: criteria.sortOrder,
      criteriaSynced: criteria.isNotEmpty,
    );
  }

  /// 重置全部筛选、来源选择与 Hanime 浏览参数。
  DiscoverBrowseState cleared() {
    return const DiscoverBrowseState();
  }

  /// 重置 Hanime 浏览面板下的常规筛选与类型选择，保留当前排序。
  DiscoverBrowseState withHanimeFiltersReset() {
    return copyWith(
      activeQuery: const DiscoverTagQuery(),
      mediaKind: null,
      aspectFilter: AspectRatioFilter.all,
      hanimeOptions: HanimeBrowseOptions.all(sort: hanimeOptions.sort),
      activeRankGenre: null,
    );
  }

  /// 按当前来源选择或外部来源过滤器筛出候选条目。
  Iterable<FeedItem> selectSourceMatched({
    required List<FeedItem> ratedItems,
    required List<FeedSource> sources,
    required List<FeedItem> Function(Set<String> sourceKeys, NsfwFilter filter)
        itemsForSourceKeys,
  }) {
    if (selectedSources.isNotEmpty) {
      final matchingSources = sources
          .where((source) =>
              selectedSources.any((option) => option.matchesFeedSource(source)))
          .toList();
      if (matchingSources.isNotEmpty) {
        return itemsForSourceKeys(
          {for (final source in matchingSources) source.key},
          nsfwFilter,
        );
      }
      return ratedItems.where(
        (item) => selectedSources.any((option) => option.matchesFeedItem(item)),
      );
    }
    if (sourceFilter.isNotEmpty) {
      return ratedItems.where(
        (item) => sourceFilter.contains(item.source),
      );
    }
    return ratedItems;
  }

  /// 校验单条作品是否匹配当前标签查询。
  bool matchesTagFilter(
    FeedItem item, {
    required bool canUseRemoteTagSearch,
    required List<FeedSource> sources,
    required Set<String> Function(String itemId) sourceKeysForItem,
    required Iterable<String> Function(FeedItem item) tagsForItem,
    PendingFeedReview? pendingReviewFor,
  }) {
    if (activeQuery.isEmpty) return true;
    // Booru 可以由服务端解析别名，Pixiv 和其他流使用作品标签校验。
    final remoteFiltered = canUseRemoteTagSearch &&
        activeTagQuery.isNotEmpty &&
        _itemCameFromRemoteTagSearchSource(
          item,
          sources: sources,
          sourceKeysForItem: sourceKeysForItem,
        );
    final review = pendingReviewFor?.call(item);
    bool matches(FeedItem candidate, Iterable<String> tags) => activeQuery
        .matches(candidate, remoteFilteredIncludes: remoteFiltered, tags: tags);
    final publishedTags = tagsForItem(item);
    if (review == null) return matches(item, publishedTags);
    // 包括 rating:e、-rating:g：暂存结果只能收紧，不能提前授予。
    return matches(review.published, publishedTags) &&
        matches(item, review.reviewedTags);
  }

  bool _itemCameFromRemoteTagSearchSource(
    FeedItem item, {
    required List<FeedSource> sources,
    required Set<String> Function(String itemId) sourceKeysForItem,
  }) {
    final sourceKeys = sourceKeysForItem(item.id);
    if (sourceKeys.isEmpty) return false;
    for (final source in sources) {
      if (!sourceKeys.contains(source.key) ||
          source.capabilities.requiresSourceOrder ||
          (source.id == SourceId.hanime &&
              explicitlySelectedHanime &&
              hanimeOptions.sort.isRanking) ||
          (selectedSources.isNotEmpty &&
              !selectedSources
                  .any((option) => option.matchesFeedSource(source))) ||
          (sourceFilter.isNotEmpty && !sourceFilter.contains(source.id))) {
        continue;
      }
      if (trustsRemoteTagSearch(source, tagQuery: activeTagQuery)) {
        return true;
      }
    }
    return false;
  }

  /// 依次应用媒体类型、画幅比例与标签筛选。
  List<FeedItem> filterItems(
    Iterable<FeedItem> candidates, {
    required bool canUseRemoteTagSearch,
    required List<FeedSource> sources,
    required Set<String> Function(String itemId) sourceKeysForItem,
    required Iterable<String> Function(FeedItem item) tagsForItem,
    PendingFeedReview? pendingReviewFor,
  }) {
    return candidates
        .where(
          (item) =>
              (mediaKind == null || item.kind == mediaKind) &&
              aspectFilter.matchesDimensions(item.width, item.height) &&
              matchesTagFilter(
                item,
                canUseRemoteTagSearch: canUseRemoteTagSearch,
                sources: sources,
                sourceKeysForItem: sourceKeysForItem,
                tagsForItem: tagsForItem,
                pendingReviewFor: pendingReviewFor,
              ),
        )
        .toList();
  }

  /// 校验暂存刷新的单条候选作品是否匹配当前浏览范围与筛选条件。
  bool matchesStagedCandidate(
    FeedSource source,
    FeedItem item, {
    required bool canUseRemoteTagSearch,
    required List<FeedSource> sources,
    required Set<String> Function(String itemId) sourceKeysForItem,
    required Iterable<String> Function(FeedItem item) tagsForItem,
  }) {
    return (sourceFilter.isEmpty || sourceFilter.contains(item.source)) &&
        (selectedSources.isEmpty ||
            selectedSources
                .any((option) => option.matchesFeedSource(source))) &&
        (mediaKind == null || item.kind == mediaKind) &&
        aspectFilter.matchesDimensions(item.width, item.height) &&
        matchesTagFilter(
          item,
          canUseRemoteTagSearch: canUseRemoteTagSearch,
          sources: sources,
          sourceKeysForItem: sourceKeysForItem,
          tagsForItem: tagsForItem,
        );
  }

  /// 按当前 [sortOrder] 对已筛选作品进行排序。
  List<FeedItem> sortItems(List<FeedItem> items) {
    if (sortOrder == FeedSortOrder.newest) return items;
    final sorted = List<FeedItem>.of(items);
    switch (sortOrder) {
      case FeedSortOrder.newest:
        break;
      case FeedSortOrder.oldest:
        sorted.sort((a, b) => a.publishedAt.compareTo(b.publishedAt));
      case FeedSortOrder.highRes:
        sorted.sort((a, b) {
          final aPixels = (a.width ?? 0) * (a.height ?? 0);
          final bPixels = (b.width ?? 0) * (b.height ?? 0);
          final cmp = bPixels.compareTo(aPixels);
          if (cmp != 0) return cmp;
          return b.publishedAt.compareTo(a.publishedAt);
        });
    }
    return sorted;
  }

  /// 生成顶部「精细筛选」横幅展示的摘要标签。
  List<String> fineCriteriaSummaries({required bool showHanimeBrowse}) {
    final labels = <String>[];
    if (sourceFilter.isNotEmpty) {
      final names = SourceId.values
          .where(sourceFilter.contains)
          .map((s) => s.label)
          .join(' / ');
      labels.add('来源: $names');
    }
    if (mediaKind != null) {
      labels.add(mediaKind == MediaKind.image ? '仅图片' : '仅视频');
    }
    if (aspectFilter != AspectRatioFilter.all) {
      labels.add(aspectFilter.label);
    }
    if (!showHanimeBrowse && sortOrder != FeedSortOrder.newest) {
      labels.add(sortOrder.label);
    }
    if (nsfwFilter != NsfwFilter.sfwOnly) {
      labels.add(nsfwFilter.label);
    }
    if (activeQuery.isNotEmpty) {
      labels.add('标签: $activeTagQuery');
    }
    return labels;
  }

  /// 提取当前列表的常用标签，不足 6 个时由默认快捷标签补齐。
  static List<String> extractPopularTags(Iterable<FeedItem> items) {
    final counts = <String, int>{};
    for (final item in items) {
      for (final tag in item.tags) {
        final trimmed = tag.trim();
        if (trimmed.isEmpty) continue;
        counts[trimmed] = (counts[trimmed] ?? 0) + 1;
      }
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = entries.take(10).map((e) => e.key).toList();
    final seen = top.map((e) => e.toLowerCase()).toSet();
    for (final fallback in defaultQuickTags) {
      if (top.length >= 6) break;
      if (seen.add(fallback.toLowerCase())) {
        top.add(fallback);
      }
    }
    return top;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DiscoverBrowseState &&
        other.mediaKind == mediaKind &&
        other.nsfwFilter == nsfwFilter &&
        other.activeTagQuery == activeTagQuery &&
        setEquals(other.sourceFilter, sourceFilter) &&
        setEquals(other.selectedSources, selectedSources) &&
        other.aspectFilter == aspectFilter &&
        other.sortOrder == sortOrder &&
        other.criteriaSynced == criteriaSynced &&
        other.hanimeOptions == hanimeOptions &&
        other.activeRankGenre == activeRankGenre;
  }

  @override
  int get hashCode => Object.hash(
        mediaKind,
        nsfwFilter,
        activeTagQuery,
        Object.hashAllUnordered(sourceFilter),
        Object.hashAllUnordered(selectedSources),
        aspectFilter,
        sortOrder,
        criteriaSynced,
        hanimeOptions,
        activeRankGenre,
      );
}
