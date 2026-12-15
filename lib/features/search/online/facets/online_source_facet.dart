import 'package:material_ui/material_ui.dart';

import '../../../discover/data/content_rules.dart' show NsfwFilter;
import '../../../discover/data/feed_source.dart';
import '../../../discover/discover_tag_query.dart'
    show AspectRatioFilter, DiscoverTagQuery, FeedSortOrder;
import '../../../discover/feed_controller.dart';
import '../../../discover/model/feed_item.dart';
import '../../../discover/source_filter.dart' show DiscoverSourceOption;
import '../../../discover/sources_store.dart' show SourcesStore;

/// 一个 Facet 对来源列表做完站点特化后的结果。
///
/// [onDispose] 捕获本次真正被替换的来源实例，避免连续搜索时误清理新控制器
/// 正在使用的来源。
class OnlineFacetSources {
  const OnlineFacetSources(
    this.sources, {
    this.preserveSingleSourceOrder = false,
    this.onDispose,
  });

  final List<FeedSource> sources;
  final bool preserveSingleSourceOrder;
  final VoidCallback? onDispose;
}

/// 在线搜索页面暴露给来源 Facet 的只读快照与请求入口。
///
/// Facet 只描述站点特有的排序、浏览与空态规则；搜索词、来源勾选与
/// `FeedController` 生命周期仍由页面和 `OnlineSearchSession` 持有。
abstract class OnlineFacetHost {
  FeedController get controller;
  Set<String> get selectedSourceKeys;
  DiscoverTagQuery get activeQuery;
  List<DiscoverSourceOption> get sourceOptions;
  SourcesStore? get sourcesStore;
  NsfwFilter get nsfwFilter;
  FeedSortOrder get sortOrder;
  MediaKind? get mediaFilter;
  AspectRatioFilter get aspectFilter;

  /// 已提交的在线搜索词（不含筛选面板草稿）。
  String get onlineQuery;

  /// 当前是否有已选中的浏览频道（非远端标签搜索频道）。
  bool get hasSelectedBrowseChannel;

  /// 只有 Hanime1 浏览时隐藏通用排序入口。
  bool get hideGenericSortControl;

  void updateOnlineState(VoidCallback mutate);
  void clearOnlineQueryInput();
  void setMediaFilter(MediaKind? kind);
  void setAspectFilter(AspectRatioFilter filter);
  void setSortOrder(FeedSortOrder order);
  void startOnlineSearch([DiscoverTagQuery? query]);
  void resetOnlinePresentation();
  Future<void> refreshOnline();
  void jumpOnlineToTop();
  void showNsfwResults();
  void resetAllFilters();
  void clearSelectedOnlineSources();
  void openOnlineFilterSheet();
}

/// 在线来源的站点专有能力包。
abstract class OnlineSourceFacet {
  const OnlineSourceFacet();

  /// 稳定标识，用于测试与页面分支。
  String get id;

  /// 开始新搜索前，把站点特化参数应用到来源实例上。
  OnlineFacetSources configureSources(
    List<FeedSource> sources, {
    required DiscoverTagQuery query,
  });

  /// 工具栏中的站点控件（例如 Danbooru 排序菜单）。
  Widget? buildToolbar(OnlineFacetHost host) => null;

  /// 结果列表上方的站点专属 sliver（榜单切换、分类条、提示条）。
  List<Widget> buildSlivers(
    OnlineFacetHost host, {
    required bool rankViewActive,
    required bool emptyStateActive,
  }) =>
      const [];

  /// 榜单视图只展示这些来源键，并按来源顺序返回。
  Set<String>? rankSourceKeys(OnlineFacetHost host) => null;

  /// 结果保持远端顺序时跳过本地「已加载」排序。
  bool freezesLocalSort(OnlineFacetHost host) => false;

  /// 是否由该 Facet 接管空态（同时隐藏通用空态、错误横幅与分页脚）。
  bool ownsEmptyState(
    OnlineFacetHost host, {
    required bool hasVisibleItems,
  }) =>
      false;

  /// 站点专属空态；仅在 [ownsEmptyState] 为 true 时渲染。
  Widget? buildEmptyState(OnlineFacetHost host) => null;

  /// 结果计数条上的附加标签（例如站内排序名称）。
  String? resultLabel(OnlineFacetHost host) => null;

  /// 是否已有站点筛选条件，用于结果栏的「重置筛选」。
  bool hasActiveFilter(OnlineFacetHost host) => false;

  /// 当前是否处于站点浏览模式；浏览模式不显示「仅筛选已加载作品」提示。
  bool isBrowseMode(OnlineFacetHost host) => false;
}
