import 'package:flutter/foundation.dart';

import '../../../shared/media/sensitive_reveal.dart';
import '../../discover/data/content_rules.dart'
    show CustomBlockedTagsStore, NsfwFilter;
import '../../discover/data/feed_diagnostic_log.dart';
import '../../discover/data/feed_source.dart';
import '../../discover/discover_tag_query.dart' show DiscoverTagQuery;
import '../../discover/feed_controller.dart';
import '../../discover/feed_item_access_guard.dart';
import '../../discover/model/feed_item.dart';
import '../../discover/source_filter.dart' show trustsRemoteTagSearch;
import '../../discover/source_request_queue.dart';
import 'facets/online_source_facet.dart';

/// 在线多源搜索会话：控制器生命周期、分页、序位冻结与远端标签信任。
///
/// 页面只负责提交查询和渲染；本会话保证替换控制器时旧路由的访问守卫同步
/// 指向新控制器，并在分级收紧时撤销已揭开的敏感卡片。
class OnlineSearchSession {
  OnlineSearchSession({
    required CustomBlockedTagsStore? customBlockedTagsStore,
    required NsfwFilter Function() diagnosticFilter,
    this.requestQueue,
  })  : _customBlockedTagsStore = customBlockedTagsStore,
        _diagnosticFilter = diagnosticFilter {
    _reference = FeedControllerReference(_create(const []));
  }

  final SourceRequestQueue? requestQueue;
  final CustomBlockedTagsStore? _customBlockedTagsStore;
  final NsfwFilter Function() _diagnosticFilter;
  late final FeedControllerReference _reference;

  final MediaRevealController<String> _revealed =
      MediaRevealController<String>();
  final Set<String> _presentedOrder = {};
  final Map<String, ContentRating> _presentedRatings = {};
  bool _freezeOrder = false;

  FeedController get controller => _reference.value;
  FeedControllerReference get reference => _reference;

  FeedController _create(
    List<FeedSource> sources, {
    bool preserveSingleSourceOrder = false,
    VoidCallback? onDispose,
  }) {
    return FeedController(
      sources: sources,
      requestQueue: requestQueue,
      diagnosticLog: FeedDiagnosticLog.shared,
      diagnosticContext: FeedDiagnosticContext.search,
      diagnosticFilter: _diagnosticFilter,
      preserveSingleSourceOrder: preserveSingleSourceOrder,
      onDispose: onDispose,
      customBlockedTagsStore: _customBlockedTagsStore,
    );
  }

  /// 按 Facet 配置来源并替换控制器，随后刷新第一页。
  ///
  /// [update] 在控制器已替换、刷新开始前调用，用于页面同步 `onlineQuery`
  /// 等渲染字段；旧控制器在页面拿到新快照后才释放。
  void start({
    required List<FeedSource> sources,
    required DiscoverTagQuery query,
    required List<OnlineSourceFacet> facets,
    void Function()? update,
  }) {
    resetPresentation();
    var configured = OnlineFacetSources(sources);
    var preserveOrder = false;
    final disposers = <VoidCallback>[];
    for (final facet in facets) {
      final result = facet.configureSources(configured.sources, query: query);
      configured = result;
      preserveOrder = preserveOrder || result.preserveSingleSourceOrder;
      final dispose = result.onDispose;
      if (dispose != null) disposers.add(dispose);
    }
    final previous = controller;
    final next = _create(
      configured.sources,
      preserveSingleSourceOrder: preserveOrder,
      onDispose: disposers.isEmpty
          ? null
          : () {
              for (final dispose in disposers) {
                dispose();
              }
            },
    );
    _reference.value = next;
    update?.call();
    previous.dispose();
    next.refresh();
  }

  /// 清空在线结果，把已打开的路由与页面都切到空控制器。
  void clear({void Function()? update}) {
    resetPresentation();
    final previous = controller;
    final next = _create(const []);
    _reference.value = next;
    update?.call();
    previous.dispose();
  }

  /// 刷新所有来源第一页，并允许后续追加结果按新命中顺序重新冻结。
  Future<void> refresh() {
    resetPresentation();
    return controller.refresh();
  }

  Future<void> loadMore({Set<String>? sourceKeys}) =>
      controller.loadMoreForSources(sourceKeys);

  void resetPresentation() {
    _freezeOrder = false;
    _presentedOrder.clear();
  }

  bool isRevealed(String itemId) => _revealed.isRevealed(itemId);

  Set<String> get revealedIds => Set.unmodifiable(_revealed.value);

  /// 供单卡订阅的揭示状态；揭开不会触发整页重建。
  ValueListenable<Set<String>> get revealedListenable => _revealed;

  void reveal(String itemId) => _revealed.reveal(itemId);

  /// 冻结首次展示顺序；分级被收紧的条目会撤销揭开，绝不保留旧顺序特权。
  List<FeedItem> project(List<FeedItem> ordered) {
    final byId = {for (final item in ordered) item.id: item};
    for (final item in ordered) {
      final previousRating = _presentedRatings[item.id];
      if (previousRating != null && item.rating.index > previousRating.index) {
        _revealed.revokeSilently(item.id);
      }
    }
    _revealed.value.removeWhere((id) => !byId.containsKey(id));
    _presentedRatings
      ..clear()
      ..addEntries(ordered.map((item) => MapEntry(item.id, item.rating)));
    if (!_freezeOrder) {
      if (ordered.isNotEmpty) {
        _presentedOrder
          ..clear()
          ..addAll(ordered.map((item) => item.id));
        _freezeOrder = true;
      }
      return ordered;
    }
    _presentedOrder.removeWhere((id) => !byId.containsKey(id));
    _presentedOrder.addAll(byId.keys);
    return [for (final id in _presentedOrder) byId[id]!];
  }

  /// 当前条目是否由可信任远端标签检索的来源持有。
  bool isRemoteFiltered(FeedItem item, {required String query}) {
    if (query.isEmpty) return false;
    final sourceKeys = controller.sourceKeysForItem(item.id);
    if (sourceKeys.isEmpty) return false;
    for (final source in controller.sources) {
      if (sourceKeys.contains(source.key) &&
          trustsRemoteTagSearch(source, tagQuery: query)) {
        return true;
      }
    }
    return false;
  }

  void dispose() {
    _revealed.dispose();
    _reference.dispose();
    controller.dispose();
  }
}
