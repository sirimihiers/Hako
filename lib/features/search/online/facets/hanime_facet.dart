import 'package:material_ui/material_ui.dart';

import '../../../discover/data/feed_source.dart';
import '../../../discover/data/hanime_browse_options.dart';
import '../../../discover/data/hanime_source.dart';
import '../../../discover/discover_tag_query.dart';
import '../../../discover/feed_controller.dart';
import '../../../discover/hanime_empty_card.dart';
import '../../../discover/hanime_rank_category_strip.dart';
import '../../../discover/model/feed_item.dart';
import '../../../discover/model/source_capabilities.dart';
import 'online_source_facet.dart';

/// Hanime1 浏览能力：站内排序、排行分类、合集浏览与专属空态。
class HanimeFacet extends OnlineSourceFacet {
  HanimeFacet(this._host);

  final OnlineFacetHost _host;

  HanimeBrowseOptions _options = defaultHanimeBrowseOptions;
  HanimeGenre? _activeRankGenre;

  HanimeBrowseOptions get options => _options;
  HanimeGenre? get activeRankGenre => _activeRankGenre;

  /// 重置筛选时恢复默认排序与分类。
  void resetOptions() {
    _options = defaultHanimeBrowseOptions;
    _activeRankGenre = null;
  }

  @override
  String get id => 'hanime_browse';

  bool get enabled => _host.sourcesStore?.prefs.enableHanime != false;

  bool explicitlySelected(Set<String> selected) =>
      selected.contains(SourceId.hanime.name) && enabled;

  bool selectedOnly(Set<String> selected) =>
      selected.length == 1 &&
      selected.single == SourceId.hanime.name &&
      enabled;

  bool showsRankTabs(OnlineFacetHost host) =>
      explicitlySelected(host.selectedSourceKeys) &&
      _options.showsRankTabs &&
      host.controller.sources.any(
        (source) => source is HanimeFeedSource && source.id == SourceId.hanime,
      );

  bool showsBrowse(OnlineFacetHost host) =>
      selectedOnly(host.selectedSourceKeys) &&
      host.controller.sources.length == 1 &&
      host.controller.sources.single is HanimeFeedSource &&
      (host.controller.preserveSingleSourceOrder || _options.isUnion);

  bool hasBrowseFilters(OnlineFacetHost host) =>
      host.activeQuery.isNotEmpty ||
      host.mediaFilter != null ||
      host.aspectFilter != AspectRatioFilter.all ||
      _options.hasGenreFilter;

  /// 当前是否只剩一个 Hanime1 来源并需要专属空态。
  String? emptySourceKey(OnlineFacetHost host) =>
      selectedOnly(host.selectedSourceKeys)
          ? singleHanimeSourceKey(host.controller)
          : null;

  @override
  bool ownsEmptyState(
    OnlineFacetHost host, {
    required bool hasVisibleItems,
  }) =>
      !hasVisibleItems && emptySourceKey(host) != null;

  @override
  bool isBrowseMode(OnlineFacetHost host) => showsBrowse(host);

  @override
  bool freezesLocalSort(OnlineFacetHost host) => showsBrowse(host);

  @override
  OnlineFacetSources configureSources(
    List<FeedSource> sources, {
    required DiscoverTagQuery query,
  }) {
    if (!explicitlySelected(_host.selectedSourceKeys)) {
      return OnlineFacetSources(sources);
    }
    final configured = [
      for (final source in sources)
        if (source is HanimeFeedSource && source.id == SourceId.hanime)
          source.withBrowseOptions(
            _options.forRankGenre(_activeRankGenre),
          )
        else
          source,
    ];
    final configuredHanime = <HanimeFeedSource>[
      for (var i = 0; i < configured.length; i++)
        if (!identical(configured[i], sources[i]) &&
            configured[i] is HanimeFeedSource)
          configured[i] as HanimeFeedSource,
    ];
    return OnlineFacetSources(
      configured,
      preserveSingleSourceOrder: selectedOnly(_host.selectedSourceKeys) &&
          configuredHanime.isNotEmpty &&
          !_options.isUnion,
      onDispose: configuredHanime.isEmpty
          ? null
          : () {
              for (final source in configuredHanime) {
                source.cancelBrowse();
              }
            },
    );
  }

  @override
  List<Widget> buildSlivers(
    OnlineFacetHost host, {
    required bool rankViewActive,
    required bool emptyStateActive,
  }) {
    final slivers = <Widget>[];
    if (!rankViewActive && showsRankTabs(host)) {
      slivers.add(
        SliverToBoxAdapter(
          child: HanimeRankCategoryStrip(
            showSourceName: !selectedOnly(host.selectedSourceKeys),
            options: _options,
            active: _options.activeRankGenre(_activeRankGenre),
            onSelect: (genre) => selectRankGenre(host, genre),
          ),
        ),
      );
    }
    if (!emptyStateActive &&
        host.controller.availabilityForSource(SourceId.hanime.name) ==
            FeedAvailability.incomplete) {
      slivers.add(
        SliverToBoxAdapter(
          child: HanimeUnionIncompleteNotice(
            isUnion: _options.isUnion,
            onRefresh: host.controller.isLoading ? null : host.refreshOnline,
          ),
        ),
      );
    }
    return slivers;
  }

  void selectRankGenre(OnlineFacetHost host, HanimeGenre genre) {
    if (!showsRankTabs(host) ||
        !_options.contains(genre) ||
        _options.activeRankGenre(_activeRankGenre) == genre) {
      return;
    }
    host.updateOnlineState(() => _activeRankGenre = genre);
    host.startOnlineSearch();
  }

  @override
  Widget? buildEmptyState(
    OnlineFacetHost host, {
    VoidCallback? onVerify,
    bool postVerificationFailed = false,
  }) {
    final sourceKey = emptySourceKey(host);
    if (sourceKey == null) return null;
    return HanimeEmptyCard(
      controller: host.controller,
      sourceKey: sourceKey,
      nsfwFilter: host.nsfwFilter,
      onShowNsfw: host.showNsfwResults,
      onRefresh: host.refreshOnline,
      onResetFilters:
          hasBrowseFilters(host) ? () => resetBrowseFilters(host) : null,
      onVerify: onVerify,
      postVerificationFailed: postVerificationFailed,
    );
  }

  /// 清除关键词、分类与画幅，但保留已选来源、排行和内容分级。
  void resetBrowseFilters(OnlineFacetHost host) {
    final reload =
        host.activeQuery.includeQuery.isNotEmpty || _options.hasGenreFilter;
    host.resetOnlinePresentation();
    host.updateOnlineState(() {
      _options = HanimeBrowseOptions.all(sort: _options.sort);
    });
    host.clearOnlineQueryInput();
    host.setMediaFilter(null);
    host.setAspectFilter(AspectRatioFilter.all);
    if (reload) host.startOnlineSearch(const DiscoverTagQuery());
    host.jumpOnlineToTop();
  }

  /// 筛选面板返回的 Hanime1 排序/分类；返回是否发生变化。
  bool applyFilterResult({
    required bool isOnline,
    required Set<String> selectedSources,
    required HanimeBrowseOptions next,
  }) {
    final changed = isOnline &&
        selectedSources.contains(SourceId.hanime.name) &&
        next != _options;
    if (changed) {
      _options = next;
      _activeRankGenre = null;
    }
    return changed;
  }

  /// 关闭 Hanime1 后移除残留勾选。
  void sanitizeSelection(Set<String> selected) {
    if (enabled) return;
    selected
      ..remove(SourceId.hanime.name)
      ..remove(SourceId.hanimeBookmarks.name);
  }

  /// 关闭 Hanime1 时，当前控制器是否仍持有其来源。
  bool disabledWhileActive(FeedController controller) =>
      !enabled &&
      controller.sources.any((source) => source.id.usesHanimePlayer);
}
