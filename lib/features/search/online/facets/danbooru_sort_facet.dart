import 'package:material_ui/material_ui.dart';

import '../../../discover/data/danbooru_source.dart';
import '../../../discover/data/feed_source.dart';
import '../../../discover/discover_tag_query.dart';
import '../../../discover/feed_controller.dart';
import '../../../discover/model/feed_item.dart';
import '../../search_models.dart';
import 'online_source_facet.dart';

/// Danbooru 站内排序：菜单、榜单视图与来源实例配置。
class DanbooruSortFacet extends OnlineSourceFacet {
  DanbooruSortFacet(this._host);

  final OnlineFacetHost _host;

  DanbooruTagSort? _sort;
  bool _showRank = false;

  DanbooruTagSort? get sort => _sort;
  bool get showRank => _showRank;

  @override
  String get id => 'danbooru_sort';

  @override
  OnlineFacetSources configureSources(
    List<FeedSource> sources, {
    required DiscoverTagQuery query,
  }) {
    final selectedSort =
        canUseDanbooruSort(_host.selectedSourceKeys, query) ? _sort : null;
    final ordered = <FeedSource>[];
    for (final source in sources) {
      if (selectedSort != null &&
          source is DanbooruFeedSource &&
          source.id == SourceId.danbooru) {
        ordered.add(source.withSearchOrder(selectedSort));
        source.dispose();
      } else {
        ordered.add(source);
      }
    }
    final applied = ordered.whereType<DanbooruFeedSource>().any((source) =>
            source.id == SourceId.danbooru &&
            source.searchOrder == selectedSort)
        ? selectedSort
        : null;
    _sort = applied;
    if (applied == null) _showRank = false;
    return OnlineFacetSources(
      ordered,
      preserveSingleSourceOrder: ordered.length == 1 &&
          ordered.single is DanbooruFeedSource &&
          (ordered.single as DanbooruFeedSource).searchOrder != null,
    );
  }

  /// 筛选面板返回的排序草稿；来源或标签不允许时退回默认。
  DanbooruTagSort? resolveFilterSort({
    required bool isOnline,
    required Set<String> selectedSources,
    required DiscoverTagQuery query,
    required DanbooruTagSort? requested,
  }) =>
      isOnline && canUseDanbooruSort(selectedSources, query) ? requested : null;

  /// 应用筛选结果，返回排序是否发生变化。
  bool applyFilterSort(DanbooruTagSort? sort, {required bool showRank}) {
    final changed = sort != _sort;
    _sort = sort;
    _showRank = sort != null && showRank;
    return changed;
  }

  /// 筛选面板初始「Danbooru 榜单」开关。
  bool initialShowRank(FeedController controller) =>
      _showRank || (_sort != null && controller.sources.length == 1);

  bool _rankingView(FeedController controller) =>
      _sort != null && (_showRank || controller.sources.length == 1);

  @override
  Widget? buildToolbar(OnlineFacetHost host) {
    final controller = host.controller;
    if (host.hideGenericSortControl ||
        controller.sources.isEmpty ||
        controller.needsConfiguration) {
      return null;
    }
    final options = host.sourceOptions;
    final available =
        options.any((option) => option.key == SourceId.danbooru.name);
    final eligible = available &&
        canUseDanbooruSort(host.selectedSourceKeys, host.activeQuery);
    final showHint = available &&
        host.activeQuery.includeQuery.isNotEmpty &&
        (host.selectedSourceKeys.isEmpty ||
            host.selectedSourceKeys.contains(SourceId.danbooru.name)) &&
        !eligible;
    final rankingView = _rankingView(controller);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: PopupMenuButton<Object>(
          tooltip: '排序',
          position: PopupMenuPosition.under,
          onSelected: (value) => _select(host, value),
          itemBuilder: (_) => [
            if (eligible)
              for (final order in DanbooruTagSort.values)
                CheckedPopupMenuItem<Object>(
                  value: order,
                  checked: rankingView && _sort == order,
                  child: Text('Danbooru ${order.label}'),
                ),
            if (eligible && _sort != null)
              const PopupMenuItem<Object>(
                value: SearchSortReset.resetDanbooru,
                child: Text('Danbooru 恢复默认'),
              ),
            if (showHint)
              const PopupMenuItem<Object>(
                enabled: false,
                child: Text('Danbooru 站内排序需要一个普通标签。多标签可按已加载结果排序。'),
              ),
            for (final order in FeedSortOrder.values)
              CheckedPopupMenuItem<Object>(
                value: order,
                checked: !rankingView && host.sortOrder == order,
                child: Text('${order.label}（已加载）'),
              ),
          ],
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.sort, size: 17),
                SizedBox(width: 5),
                Text('排序'),
                Icon(Icons.keyboard_arrow_down, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _select(OnlineFacetHost host, Object value) {
    if (value == SearchSortReset.resetDanbooru) {
      host.updateOnlineState(() {
        _sort = null;
        _showRank = false;
      });
      host.startOnlineSearch();
      return;
    }
    if (value is DanbooruTagSort) {
      final changed = value != _sort;
      host.updateOnlineState(() {
        _showRank = true;
        _sort = value;
      });
      if (changed) host.startOnlineSearch();
      return;
    }
    if (value is FeedSortOrder) {
      final singleRank = host.controller.sources.length == 1 && _sort != null;
      host.resetOnlinePresentation();
      host.setSortOrder(value);
      host.updateOnlineState(() {
        _showRank = false;
        if (singleRank) _sort = null;
      });
      if (singleRank) host.startOnlineSearch();
    }
  }

  @override
  Set<String>? rankSourceKeys(OnlineFacetHost host) {
    final keys = _appliedRankKeys(host.controller);
    if (keys.isEmpty) return null;
    final showRank = _showRank || host.controller.sources.length == 1;
    return showRank ? keys : null;
  }

  Set<String> _appliedRankKeys(FeedController controller) {
    if (_sort == null) return const {};
    return {
      for (final source in controller.sources)
        if (source is DanbooruFeedSource &&
            source.id == SourceId.danbooru &&
            source.searchOrder == _sort)
          source.key,
    };
  }

  @override
  bool freezesLocalSort(OnlineFacetHost host) => rankSourceKeys(host) != null;

  @override
  List<Widget> buildSlivers(
    OnlineFacetHost host, {
    required bool rankViewActive,
    required bool emptyStateActive,
  }) {
    final controller = host.controller;
    final appliedKeys = _appliedRankKeys(controller);
    if (appliedKeys.isEmpty ||
        controller.sources.length <= appliedKeys.length) {
      return const [];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('全部来源'),
                selected: !rankViewActive,
                onSelected: (_) {
                  host.resetOnlinePresentation();
                  host.updateOnlineState(() => _showRank = false);
                },
              ),
              ChoiceChip(
                label: const Text('Danbooru 站内排序'),
                selected: rankViewActive,
                onSelected: (_) {
                  host.resetOnlinePresentation();
                  host.updateOnlineState(() => _showRank = true);
                },
              ),
            ],
          ),
        ),
      ),
    ];
  }

  @override
  String? resultLabel(OnlineFacetHost host) {
    final sort = _sort;
    if (sort == null || rankSourceKeys(host) == null) return null;
    return 'Danbooru ${sort.label}';
  }

  @override
  bool hasActiveFilter(OnlineFacetHost host) => _sort != null;
}
