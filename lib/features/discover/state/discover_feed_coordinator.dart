import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../shared/media/sensitive_reveal.dart';
import '../data/content_rules.dart';
import '../data/feed_diagnostic_log.dart';
import '../data/feed_source.dart';
import '../data/hanime_browse_options.dart';
import '../data/hanime_feed_cache.dart';
import '../data/hanime_source.dart';
import '../discover_tag_query.dart';
import '../feed_controller.dart';
import '../feed_item_access_guard.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import '../source_filter.dart';
import '../sources_config.dart';
import '../sources_store.dart';
import 'discover_browse_state.dart';

/// 下拉 / 顶部刷新请求的处理结果。
enum DiscoverRefreshOutcome {
  skipped,
  appliedImmediately,
  pendingAtTop,
  discardedIncomplete,
}

/// 发现页单次渲染所需的投影结果与摘要数据。
class DiscoverFeedProjection {
  const DiscoverFeedProjection({
    required this.items,
    required this.popularTags,
    required this.fineSummaries,
    required this.revokedRevealIds,
  });

  final List<FeedItem> items;
  final List<String> popularTags;
  final List<String> fineSummaries;
  final Set<String> revokedRevealIds;
}

/// 发现页数据请求、控制器生命周期、暂存刷新状态机与序位冻结投影的协调器。
class DiscoverFeedCoordinator extends ChangeNotifier {
  DiscoverFeedCoordinator({
    FeedController? controller,
    this.sourcesStore,
    this.customBlockedTagsStore,
    NsfwFilter? initialNsfwFilter,
    ValueNotifier<DiscoverFilterCriteria>? filterCriteria,
    this.onResetScroll,
    FeedController Function(DiscoverBrowseState state, String? tagOverride)?
        controllerFactory,
    bool autoLoadInitial = true,
  })  : ownsController = controller == null,
        _filterCriteria = filterCriteria,
        _controllerFactory = controllerFactory {
    if (initialNsfwFilter != null) {
      _browseState = _browseState.copyWith(nsfwFilter: initialNsfwFilter);
    }
    final initialCriteria = _filterCriteria?.value;
    if (initialCriteria != null && initialCriteria.isNotEmpty) {
      _browseState = _browseState.withCriteria(initialCriteria);
    }
    controllerRef = FeedControllerReference(
      controller ??
          _buildOwnedController(
            tagOverride: _browseState.activeTagQuery.isEmpty
                ? null
                : _browseState.activeTagQuery,
          ),
    );
    controllerRef.addListener(_onControllerUpdated);
    sourcesStore?.addListener(_onSourcesChanged);
    _filterCriteria?.addListener(_onFilterCriteriaChanged);
    if (autoLoadInitial) {
      unawaited(loadInitial(this.controller));
    }
  }

  final SourcesStore? sourcesStore;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final VoidCallback? onResetScroll;
  final FeedController Function(
    DiscoverBrowseState state,
    String? tagOverride,
  )? _controllerFactory;

  final bool ownsController;
  late final FeedControllerReference controllerRef;
  ValueNotifier<DiscoverFilterCriteria>? _filterCriteria;

  DiscoverBrowseState _browseState = const DiscoverBrowseState();
  final MediaRevealController<String> _revealed =
      MediaRevealController<String>();
  final Set<String> _presentedOrder = {};
  final Map<String, ContentRating> _presentedRatings = {};
  bool _freezeOrder = false;
  Object? _refreshSession;
  bool _refreshStayedAtTop = false;
  bool _refreshPending = false;
  DiscoverFilterCriteria? _publishingCriteria;
  bool _disposed = false;

  FeedController get controller => controllerRef.value;
  DiscoverBrowseState get browseState => _browseState;
  ValueNotifier<DiscoverFilterCriteria>? get filterCriteria => _filterCriteria;
  bool get refreshPending => _refreshPending;
  bool get refreshBusy => controller.isLoading || _refreshPending;
  bool get isRefreshing => _refreshSession != null;
  bool get orderFrozen => _freezeOrder;

  bool isRevealed(String itemId) => _revealed.isRevealed(itemId);

  /// 供单卡订阅的揭示状态；揭开不会触发整页重建。
  ValueListenable<Set<String>> get revealedListenable => _revealed;

  bool get showHanimeRankTabs =>
      ownsController &&
      _browseState.explicitlySelectedHanime &&
      _browseState.hanimeOptions.showsRankTabs &&
      controller.sources.any(
        (source) =>
            source.capabilities.remoteSortKind ==
                SourceRemoteSortKind.hanimeSortAndRank &&
            source.capabilities.supportsCategoryFilter,
      );

  bool get showHanimeBrowse =>
      _browseState.selectedOnlyHanime &&
      controller.sources.length == 1 &&
      controller.sources.single.capabilities.remoteSortKind ==
          SourceRemoteSortKind.hanimeSortAndRank &&
      (controller.preserveSingleSourceOrder ||
          (ownsController && _browseState.hanimeOptions.isUnion)) &&
      sourcesStore?.prefs.enableHanime == true;

  // 只有实际使用本地排序时才展示该控件、摘要与激活标记。
  Iterable<FeedSource> get _selectedChannels => controller.sources.where(
      (source) => _browseState.selectedSources.isNotEmpty
          ? _browseState.selectedSources
              .any((option) => option.matchesFeedSource(source))
          : _browseState.sourceFilter.isEmpty ||
              _browseState.sourceFilter.contains(source.id));

  bool _isRanking(FeedSource source) =>
      source.capabilities.requiresSourceOrder ||
      (_browseState.explicitlySelectedHanime &&
          _browseState.hanimeOptions.sort.isRanking &&
          source.capabilities.remoteSortKind ==
              SourceRemoteSortKind.hanimeSortAndRank);

  // 当前有请求的频道不一定覆盖用户选择：全站 Pixiv 标签搜索在无正向词时
  // 没有实例。只有显式且完全限定在榜单内时，才允许跳过查询重建。
  bool get onlyRankings {
    final selected = _browseState.selectedSources;
    if (selected.isEmpty) {
      return _browseState.selectedOnlyHanime &&
          _browseState.hanimeOptions.sort.isRanking;
    }
    return selected.every((option) =>
        option.booruRanking != null ||
        option.kind == DiscoverSourceKind.pixivRanking ||
        (option.sourceId == SourceId.hanime &&
            _browseState.hanimeOptions.sort.isRanking));
  }

  bool get allowLocalSort {
    final channels = _selectedChannels.toList();
    if (channels.length != 1) return true;
    if (_isRanking(channels.single)) return false;
    return !showHanimeBrowse || _browseState.hanimeOptions.isUnion;
  }

  /// 是否存在返回了部分可用结果、支持增量提示的来源。
  bool get hasIncompletePartialSource => controller.sources.any(
        (source) =>
            source.capabilities.supportsPartialAvailability &&
            controller.availabilityForSource(source.key) ==
                FeedAvailability.incomplete,
      );

  void _onControllerUpdated() {
    if (_disposed) return;
    notifyListeners();
  }

  /// 执行首次加载并在完成后冻结当前瀑布流序位。
  Future<void> loadInitial(FeedController target) async {
    await target.refresh();
    if (_disposed || !identical(controller, target)) return;
    if (!_freezeOrder) {
      _presentedOrder.clear();
      _freezeOrder = true;
    }
  }

  /// 发起暂存刷新请求；留在顶部时自动应用，离开顶部时进入待应用状态。
  Future<DiscoverRefreshOutcome> requestRefresh({
    required bool Function() isAtTop,
  }) async {
    if (_disposed ||
        !_freezeOrder ||
        _refreshSession != null ||
        _refreshPending) {
      return DiscoverRefreshOutcome.skipped;
    }
    final target = controller;
    final hadVisibleBefore = buildProjection().items.isNotEmpty;
    final session = _refreshSession = Object();
    _refreshStayedAtTop = isAtTop();
    await target.stageRefresh();
    if (_disposed ||
        !identical(controller, target) ||
        _refreshSession != session) {
      return DiscoverRefreshOutcome.skipped;
    }
    _refreshSession = null;
    if (_refreshStayedAtTop && isAtTop()) {
      if (target.hasStagedRefreshPages) _presentedOrder.clear();
      target.applyStagedRefresh();
      if (hadVisibleBefore) {
        await _backfillIfEmpty(target);
      }
      return DiscoverRefreshOutcome.appliedImmediately;
    }
    if (target.hasStagedRefreshPages) {
      _refreshPending = true;
      notifyListeners();
      return DiscoverRefreshOutcome.pendingAtTop;
    }
    // 展开的失败详情也可能滚离顶部。没有旧卡可保留时，提交本次失败原因，
    // 否则丢弃批次会清空错误，误显示“没有内容”且失去逐源恢复入口。
    if (target.allAllowedItems.isEmpty) {
      target.applyStagedRefresh();
      return DiscoverRefreshOutcome.appliedImmediately;
    }
    target.discardStagedRefresh();
    return DiscoverRefreshOutcome.discardedIncomplete;
  }

  /// 应用待定刷新结果并回到顶部。
  void applyPendingRefresh() {
    if (_disposed || !_refreshPending) return;
    final target = controller;
    final hadVisibleBefore = buildProjection().items.isNotEmpty;
    _refreshPending = false;
    _presentedOrder.clear();
    onResetScroll?.call();
    target.applyStagedRefresh();
    notifyListeners();
    if (hadVisibleBefore) {
      unawaited(_backfillIfEmpty(target));
    }
  }

  /// 刷新替换首屏后若当前筛选下无可见项但还有后续页，自动补拉最多 2 页，
  /// 避免 Booru 最新页恰好全被分级或类型过滤时误落入空态死胡同。
  Future<void> _backfillIfEmpty(FeedController target) async {
    for (var step = 0; step < 2; step++) {
      if (_disposed ||
          !identical(controller, target) ||
          target.isLoading ||
          !target.hasMore ||
          target.errors.isNotEmpty ||
          buildProjection().items.isNotEmpty) {
        return;
      }
      await target.loadMore();
    }
  }

  /// 响应列表滚动：记录刷新期间是否离开顶部，并在接近底部时续页。
  void handleScrollMetrics({
    required bool isAtTop,
    required double extentAfter,
    bool allowPagination = true,
  }) {
    if (_disposed) return;
    if (!isAtTop && _refreshSession != null) {
      _refreshStayedAtTop = false;
    }
    if (!allowPagination || extentAfter > 900) return;
    if (controller.isLoading || !controller.hasMore) return;
    unawaited(controller.loadMore());
  }

  /// 对有序列表做序位冻结投影，并返回本次因分级收紧或消失而撤销揭示的 ID 集合。
  ({List<FeedItem> items, Set<String> revokedRevealIds}) projectFeed(
    List<FeedItem> ordered,
  ) {
    final byId = {for (final item in ordered) item.id: item};
    final revoked = <String>{};
    for (final item in ordered) {
      final previousRating = _presentedRatings[item.id];
      if (previousRating != null && item.rating.index > previousRating.index) {
        _revealed.revokeSilently(item.id);
        revoked.add(item.id);
      }
    }
    // 安全条件收紧导致作品不可见时，撤销其已揭示状态。
    final disappeared =
        _revealed.value.where((id) => !byId.containsKey(id)).toList();
    for (final id in disappeared) {
      _revealed.revokeSilently(id);
      revoked.add(id);
    }
    _presentedRatings
      ..clear()
      ..addEntries(ordered.map((item) => MapEntry(item.id, item.rating)));
    // 榜内补齐标签或解除屏蔽后，恢复原始名次而非追加到尾部。
    // 待应用的刷新尚未进入 ordered，不会提前插入新榜。
    if (!_freezeOrder || !allowLocalSort) {
      if (ordered.isNotEmpty) {
        _presentedOrder
          ..clear()
          ..addAll(ordered.map((item) => item.id));
        _freezeOrder = true;
      }
      return (items: ordered, revokedRevealIds: Set.unmodifiable(revoked));
    }
    // 仅保留 ID 序位；分级、元数据与归属均取自当前控制器结果。
    _presentedOrder.removeWhere((id) => !byId.containsKey(id));
    _presentedOrder.addAll(byId.keys);
    return (
      items: [for (final id in _presentedOrder) byId[id]!],
      revokedRevealIds: Set.unmodifiable(revoked),
    );
  }

  /// 计算当前发现页的可见作品、热门标签与精细筛选摘要。
  DiscoverFeedProjection buildProjection() {
    final canUseRemoteTagSearch = ownsController && sourcesStore != null;
    final ratedItems = controller.itemsFor(_browseState.nsfwFilter);
    final sourceMatched = _browseState.selectSourceMatched(
      ratedItems: ratedItems,
      sources: controller.sources,
      itemsForSourceKeys: (keys, filter) => controller
          .itemsForSourceKeys(keys, filter, preserveOrder: !allowLocalSort),
    );
    final filtered = _browseState.filterItems(
      sourceMatched,
      canUseRemoteTagSearch: canUseRemoteTagSearch,
      sources: controller.sources,
      sourceKeysForItem: controller.sourceKeysForItem,
      tagsForItem: controller.tagsFor,
      pendingReviewFor: controller.pendingReviewFor,
    );
    final ordered =
        allowLocalSort ? _browseState.sortItems(filtered) : filtered;
    final projected = projectFeed(ordered);
    final sourceMatchedList = sourceMatched.toList();
    final popularTags = DiscoverBrowseState.extractPopularTags(
      sourceMatchedList.isNotEmpty ? sourceMatchedList : ratedItems,
    );
    final fineSummaries = _browseState.hasFineCriteriaActive
        ? _browseState.fineCriteriaSummaries(showHanimeBrowse: !allowLocalSort)
        : const <String>[];
    return DiscoverFeedProjection(
      items: projected.items,
      popularTags: popularTags,
      fineSummaries: fineSummaries,
      revokedRevealIds: projected.revokedRevealIds,
    );
  }

  bool matchesTagFilter(FeedItem item) => _browseState.matchesTagFilter(
        item,
        canUseRemoteTagSearch: ownsController && sourcesStore != null,
        sources: controller.sources,
        sourceKeysForItem: controller.sourceKeysForItem,
        tagsForItem: controller.tagsFor,
        pendingReviewFor: controller.pendingReviewFor,
      );

  bool stagedContainsNewItem() => controller.stagedContainsNewItem(
        _browseState.nsfwFilter,
        (source, item) => _browseState.matchesStagedCandidate(
          source,
          item,
          canUseRemoteTagSearch: ownsController && sourcesStore != null,
          sources: controller.sources,
          sourceKeysForItem: controller.sourceKeysForItem,
          tagsForItem: controller.tagsFor,
        ),
      );

  void revealItem(String itemId) {
    if (_disposed) return;
    _revealed.reveal(itemId);
  }

  void setMediaKind(MediaKind? kind) {
    if (_disposed || kind == _browseState.mediaKind) return;
    _browseState = _browseState.copyWith(mediaKind: kind);
    _publishDisplayFilters();
    _scopeChanged();
  }

  void applyDisplayFilters({
    required AspectRatioFilter aspect,
    required FeedSortOrder sort,
  }) {
    if (_disposed) return;
    final effectiveSort = allowLocalSort ? sort : _browseState.sortOrder;
    if (_browseState.aspectFilter == aspect &&
        _browseState.sortOrder == effectiveSort) {
      return;
    }
    _browseState = _browseState.copyWith(
      aspectFilter: aspect,
      sortOrder: effectiveSort,
    );
    _publishDisplayFilters();
    _scopeChanged();
  }

  /// 只同步本地展示维度。外部标签、来源和分级仍由原入口管理；
  /// 对自身写入不再套用 withCriteria，否则会清掉精确频道与标签草稿。
  void _publishDisplayFilters({bool resetTag = false}) {
    final notifier = _filterCriteria;
    if (notifier == null) return;
    final current = notifier.value;
    final next = DiscoverFilterCriteria(
      tagQuery: resetTag ? '' : current.tagQuery,
      sources: current.sources,
      nsfwFilter: current.nsfwFilter,
      mediaKind: _browseState.mediaKind,
      aspectFilter: _browseState.aspectFilter,
      sortOrder: _browseState.sortOrder,
    );
    if (next == current) return;
    _publishingCriteria = next;
    try {
      notifier.value = next;
    } finally {
      _publishingCriteria = null;
    }
  }

  void changeNsfwFilter(NsfwFilter next) {
    if (_disposed || next == _browseState.nsfwFilter) return;
    _browseState = _browseState.copyWith(nsfwFilter: next);
    _scopeChanged();
  }

  void applyTagQuery(String raw) {
    if (_disposed) return;
    final next = DiscoverTagQuery.parse(raw);
    if (next.normalized == _browseState.activeTagQuery) return;
    _browseState = _browseState.copyWith(activeQuery: next);
    _scopeChanged(rebuild: sourcesStore != null && !onlyRankings);
  }

  void toggleTagChip(String tag) {
    final lower = tag.toLowerCase();
    final includes = List<String>.of(_browseState.activeQuery.includeTags);
    final excludes = List<String>.of(_browseState.activeQuery.excludeTags);

    if (includes.any((t) => t.toLowerCase() == lower)) {
      includes.removeWhere((t) => t.toLowerCase() == lower);
    } else if (excludes.any((t) => t.toLowerCase() == lower)) {
      excludes.removeWhere((t) => t.toLowerCase() == lower);
    } else {
      includes.add(tag);
    }
    applyTagQuery(
      DiscoverTagQuery(
        includeTags: includes,
        excludeTags: excludes,
        orGroups: _browseState.activeQuery.orGroups,
      ).normalized,
    );
  }

  void toggleExcludeChip(String tag) {
    final lower = tag.toLowerCase();
    final includes = List<String>.of(_browseState.activeQuery.includeTags)
      ..removeWhere((t) => t.toLowerCase() == lower);
    final excludes = List<String>.of(_browseState.activeQuery.excludeTags);

    if (excludes.any((t) => t.toLowerCase() == lower)) {
      excludes.removeWhere((t) => t.toLowerCase() == lower);
    } else {
      excludes.add(tag);
    }
    applyTagQuery(
      DiscoverTagQuery(
        includeTags: includes,
        excludeTags: excludes,
        orGroups: _browseState.activeQuery.orGroups,
      ).normalized,
    );
  }

  void removeIncludeTag(String tag) {
    final lower = tag.toLowerCase();
    final includes = _browseState.activeQuery.includeTags
        .where((t) => t.toLowerCase() != lower)
        .toList();
    applyTagQuery(
      DiscoverTagQuery(
        includeTags: includes,
        excludeTags: _browseState.activeQuery.excludeTags,
        orGroups: _browseState.activeQuery.orGroups,
      ).normalized,
    );
  }

  void removeExcludeTag(String tag) {
    final lower = tag.toLowerCase();
    final excludes = _browseState.activeQuery.excludeTags
        .where((t) => t.toLowerCase() != lower)
        .toList();
    applyTagQuery(
      DiscoverTagQuery(
        includeTags: _browseState.activeQuery.includeTags,
        excludeTags: excludes,
        orGroups: _browseState.activeQuery.orGroups,
      ).normalized,
    );
  }

  void removeOrGroup(List<String> group) {
    final remaining =
        _browseState.activeQuery.orGroups.where((g) => g != group).toList();
    applyTagQuery(
      DiscoverTagQuery(
        includeTags: _browseState.activeQuery.includeTags,
        excludeTags: _browseState.activeQuery.excludeTags,
        orGroups: remaining,
      ).normalized,
    );
  }

  void clearAllFilters() {
    if (_disposed) return;
    final hadTagQuery = _browseState.activeQuery.isNotEmpty;
    final hadSourceSelection = _browseState.selectedSources.isNotEmpty ||
        _browseState.sourceFilter.isNotEmpty;
    _browseState = _browseState.cleared();
    final notifier = _filterCriteria;
    if (notifier != null && notifier.value.isNotEmpty) {
      notifier.value = const DiscoverFilterCriteria();
    }
    _scopeChanged(
      rebuild: (hadTagQuery || hadSourceSelection) && sourcesStore != null,
    );
  }

  void resetHanimeBrowseFilters() {
    if (_disposed) return;
    final reload = _browseState.activeQuery.includeQuery.isNotEmpty ||
        _browseState.hanimeOptions.hasGenreFilter;
    _browseState = _browseState.withHanimeFiltersReset();
    // 清除类型与画幅也要回写；不能再经 withCriteria 丢掉精确频道。
    _publishDisplayFilters(resetTag: _browseState.criteriaSynced);
    _scopeChanged(rebuild: reload);
  }

  /// 同时撤销标签和已选频道，只发起一次范围切换，避免中间请求。
  void clearTagAndSourceSelection() {
    if (_disposed || _browseState.selectedSources.isEmpty) return;
    _browseState = _browseState.copyWith(
      activeQuery: const DiscoverTagQuery(),
      selectedSources: const {},
    );
    _scopeChanged(rebuild: sourcesStore != null);
  }

  void clearSelectedSource() {
    if (_disposed) return;
    if (_browseState.selectedSources.isEmpty &&
        _browseState.sourceFilter.isEmpty) {
      return;
    }
    _browseState = _browseState.copyWith(
      selectedSources: const {},
      sourceFilter: const {},
    );
    final previousController = controller;
    final notifier = _filterCriteria;
    if (notifier != null && notifier.value.sources.isNotEmpty) {
      final current = notifier.value;
      notifier.value = DiscoverFilterCriteria(
        tagQuery: current.tagQuery,
        sources: const {},
        mediaKind: current.mediaKind,
        aspectFilter: current.aspectFilter,
        nsfwFilter: current.nsfwFilter,
        sortOrder: current.sortOrder,
      );
    }
    // 外部 notifier 同步时可能已立刻重建控制器，仅未重建时由此处触发范围变更。
    if (identical(previousController, controller)) {
      _scopeChanged(rebuild: sourcesStore != null);
    }
  }

  void applySourcePickerSelection({
    required Set<DiscoverSourceOption> sources,
    required HanimeBrowseOptions hanimeOptions,
  }) {
    if (_disposed) return;
    // 过期草稿对应的源可能已停用；仅显式「全部」允许扩大请求范围。
    // 构造控制器时仍会按当前订阅配置筛掉不可用的频道。
    final chosen = sources;
    final hanimeChanged = chosen.any(
          (option) =>
              option.sourceId != null &&
              defaultCapabilitiesFor(option.sourceId!).remoteSortKind ==
                  SourceRemoteSortKind.hanimeSortAndRank,
        ) &&
        hanimeOptions != _browseState.hanimeOptions;
    if (chosen.isEmpty) {
      clearSelectedSource();
    } else if (!setEquals(chosen, _browseState.selectedSources) ||
        _browseState.sourceFilter.isNotEmpty ||
        hanimeChanged) {
      _browseState = _browseState.copyWith(
        selectedSources: Set<DiscoverSourceOption>.unmodifiable(chosen),
        sourceFilter: const {},
        hanimeOptions: hanimeChanged ? hanimeOptions : null,
        activeRankGenre: hanimeChanged ? null : _browseState.activeRankGenre,
      );
      _scopeChanged(rebuild: sourcesStore != null);
    }
  }

  void toggleSelectedSource(DiscoverSourceOption option) {
    if (_disposed) return;
    final next = Set<DiscoverSourceOption>.of(_browseState.selectedSources);
    option.toggleIn(next);
    _browseState = _browseState.copyWith(
      selectedSources: Set<DiscoverSourceOption>.unmodifiable(next),
      sourceFilter: const {},
    );
    _scopeChanged(rebuild: sourcesStore != null);
  }

  void applyHanimePreset(HanimeBrowseOptions preset) {
    if (_disposed ||
        !ownsController ||
        !showHanimeBrowse ||
        preset == _browseState.activeHanimePreset) {
      return;
    }
    _browseState = _browseState.copyWith(
      hanimeOptions: preset,
      activeRankGenre: null,
    );
    _scopeChanged(rebuild: true);
  }

  void selectHanimeRankGenre(HanimeGenre genre) {
    if (_disposed ||
        !showHanimeRankTabs ||
        !_browseState.hanimeOptions.contains(genre) ||
        _browseState.hanimeOptions
                .activeRankGenre(_browseState.activeRankGenre) ==
            genre) {
      return;
    }
    _browseState = _browseState.copyWith(activeRankGenre: genre);
    _scopeChanged(rebuild: true);
  }

  void updateFilterCriteria(ValueNotifier<DiscoverFilterCriteria>? next) {
    if (_disposed || identical(_filterCriteria, next)) return;
    _filterCriteria?.removeListener(_onFilterCriteriaChanged);
    _filterCriteria = next;
    _filterCriteria?.addListener(_onFilterCriteriaChanged);
    if (_filterCriteria != null) {
      _onFilterCriteriaChanged();
    }
  }

  void _onFilterCriteriaChanged() {
    final criteria = _filterCriteria?.value;
    if (criteria == null ||
        _disposed ||
        identical(criteria, _publishingCriteria)) {
      return;
    }
    final previousTagQuery = _browseState.activeTagQuery;
    final hadSelectedSource = _browseState.selectedSources.isNotEmpty;
    final previousSourceFilter = _browseState.sourceFilter;
    _browseState = _browseState.withCriteria(criteria);
    _scopeChanged(
      rebuild: sourcesStore != null &&
          (_browseState.activeTagQuery != previousTagQuery ||
              hadSelectedSource ||
              !setEquals(previousSourceFilter, _browseState.sourceFilter)),
    );
  }

  void _onSourcesChanged() {
    if (_disposed) return;
    final prefs = sourcesStore?.prefs;
    if (_browseState.selectedSources.isNotEmpty && prefs != null) {
      final available = collectDiscoverSourceOptions(
          prefs: prefs, includeBooruRankings: true);
      final selected = _browseState.selectedSources;
      final retained = available.where(selected.contains).toSet();
      // 显式范围中的站点均不可用时保留原选择，直至用户清除或重选。
      // 改成空 Set 会向所有来源发送原本仅用于榜内筛选的词。
      if (retained.isEmpty) retained.addAll(selected);
      _browseState = _browseState.copyWith(
        selectedSources: Set<DiscoverSourceOption>.unmodifiable(retained),
      );
    }
    _scopeChanged(rebuild: true);
  }

  void _scopeChanged({bool rebuild = false}) {
    final previous = controller;
    final hadStagedRefresh = previous.hasStagedRefresh;
    _refreshSession = null;
    _refreshPending = false;
    _presentedOrder.clear();
    if (ownsController && (rebuild || hadStagedRefresh)) {
      _freezeOrder = false;
      final next = _buildOwnedController(
        tagOverride: _browseState.activeTagQuery,
      );
      controllerRef.value = next;
      previous.dispose();
      unawaited(loadInitial(next));
    } else {
      // 本地切换只清空旧序位，保留首屏就绪状态。续页/重试进行中即使
      // 切到零匹配也不会再走 loadInitial，不能等非空投影才允许刷新。
      previous.discardStagedRefresh();
      notifyListeners();
    }
    onResetScroll?.call();
  }

  FeedController _buildOwnedController({String? tagOverride}) {
    final factory = _controllerFactory;
    if (factory != null) {
      return factory(_browseState, tagOverride);
    }
    return _createController(tagOverride: tagOverride);
  }

  FeedController _createController({String? tagOverride}) {
    final store = sourcesStore;
    // 普通 Booru 沿用站内负向词与本地双重排除，不为纯排除新增检索源。
    final query = tagOverride?.trim() ?? '';
    final selectedSources = _browseState.selectedSources;
    final sourceFilter = _browseState.sourceFilter;
    // 全部来源与显式勾选 Pixiv 全站搜索都需要按正向标签查询。
    final wantsGlobalTagSearch = query.isNotEmpty &&
        _browseState.activeQuery.includeQuery.trim().isNotEmpty &&
        sourceFilter.isEmpty &&
        (selectedSources.isEmpty ||
            selectedSources.any(
                (option) => option.kind == DiscoverSourceKind.pixivTagSearch));
    final rankingModes =
        selectedSources.isEmpty ? null : PixivRankingMode.values;
    List<FeedSource> sources;
    if (store == null) {
      sources = buildFeedSources();
    } else if (wantsGlobalTagSearch) {
      sources = store.prefs.buildDiscoverTagSources(
        tagQuery: query,
        pixivWord: _browseState.activeQuery.includeQuery,
        rankingModes: rankingModes,
      );
    } else {
      sources = store.prefs.buildSources(
        tagOverride: query,
        rankingModes: rankingModes,
      );
    }
    if (store != null && selectedSources.isNotEmpty) {
      sources.addAll(store.prefs.buildBooruRankingSources(
        selectedKeys: {
          for (final option in selectedSources)
            if (option.booruRanking != null) option.key
        },
      ));
    }
    if (store != null &&
        store.prefs.enableHanime &&
        (selectedSources.any((o) => o.sourceId == SourceId.hanimeBookmarks) ||
            sourceFilter.contains(SourceId.hanimeBookmarks))) {
      sources.add(HanimeFeedSource(
        bookmarks: store.prefs.hanimeBookmarks,
        cache: HanimeFeedCache.shared,
      ));
    }
    if (selectedSources.isNotEmpty) {
      sources = sources
          .where((source) =>
              selectedSources.any((option) => option.matchesFeedSource(source)))
          .toList();
    } else if (sourceFilter.isNotEmpty) {
      sources = sources.where((s) => sourceFilter.contains(s.id)).toList();
    }
    var hasConfiguredHanime = false;
    final configured = [
      for (final source in sources)
        if (_browseState.explicitlySelectedHanime &&
            source.capabilities.remoteSortKind ==
                SourceRemoteSortKind.hanimeSortAndRank &&
            source is HanimeFeedSource)
          () {
            hasConfiguredHanime = true;
            return source.withBrowseOptions(
              _browseState.hanimeOptions
                  .forRankGenre(_browseState.activeRankGenre),
              queryOverride:
                  _browseState.hanimeOptions.sort.isRanking ? '' : null,
            );
          }()
        else
          source,
    ];
    // FeedController.dispose 会统一调用各来源的 source.dispose() 取消在途请求。
    return FeedController(
      sources: configured,
      requestQueue: store?.requestQueue,
      diagnosticLog: FeedDiagnosticLog.shared,
      diagnosticContext: FeedDiagnosticContext.discover,
      diagnosticFilter: () => _browseState.nsfwFilter,
      preserveSingleSourceOrder: _browseState.selectedOnlyHanime &&
          hasConfiguredHanime &&
          !_browseState.hanimeOptions.isUnion,
      customBlockedTagsStore: customBlockedTagsStore,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    sourcesStore?.removeListener(_onSourcesChanged);
    _filterCriteria?.removeListener(_onFilterCriteriaChanged);
    controllerRef.removeListener(_onControllerUpdated);
    controllerRef.dispose();
    _revealed.dispose();
    if (ownsController) {
      controller.dispose();
    } else {
      controller.discardStagedRefresh();
    }
    super.dispose();
  }
}
