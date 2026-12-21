import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart';
import '../../../shared/channel/channel_media_filter_bar.dart';
import '../../../shared/glass_top_bar.dart';
import '../../../shared/media/media_masonry_grid.dart';
import '../../discover/data/content_rules.dart';
import '../../discover/discover_tag_query.dart';
import '../../discover/model/feed_item.dart';
import '../../discover/source_filter.dart';
import '../../discover/sources_store.dart';
import '../../saved/data/saved_database.dart';
import '../../saved/data/saved_rating_filter.dart';
import '../../saved/data/saved_repository.dart';
import '../../saved/saved_page.dart';
import '../widgets/search_chrome.dart';
import 'local_search_engine.dart';
import 'local_search_query.dart';

/// 本地收藏库一次流数据下的渲染输入，供页面继续复用统一的头部 slivers。
class LocalSearchSnapshot {
  const LocalSearchSnapshot({
    required this.collections,
    required this.allItems,
    required this.matched,
    required this.tagChips,
    required this.sourceOptions,
    required this.hasActiveFilter,
  });

  final List<CollectionSummary> collections;
  final List<SavedItem> allItems;
  final List<SavedItem> matched;
  final List<String> tagChips;
  final List<DiscoverSourceOption> sourceOptions;
  final bool hasActiveFilter;
}

/// 收藏库模式的本地瀑布流：监听收藏库与收藏夹，应用本地筛选后渲染。
///
/// 结果摘要与媒体类型使用同一条浮动栏；
/// 头部 slivers 由 [headerBuilder] 提供，与在线模式共用同一套布局。
class LocalSearchView extends StatefulWidget {
  const LocalSearchView({
    super.key,
    required this.repository,
    required this.scroll,
    required this.searchText,
    required this.nsfwFilter,
    required this.mediaFilter,
    required this.aspectFilter,
    required this.sortOrder,
    required this.selectedSourceKeys,
    required this.collectionId,
    required this.sourcesStore,
    this.customSourceNames = const {},
    required this.blockedTagsStore,
    required this.headerBuilder,
    required this.itemBuilder,
    required this.onReset,
    required this.onMediaFilterChanged,
    this.onCollectionsChanged,
    this.onItemsLoaded,
    this.onVisibleItemsChanged,
  });

  final SavedRepository repository;
  final ScrollController scroll;
  final String searchText;
  final NsfwFilter nsfwFilter;
  final MediaKind? mediaFilter;
  final AspectRatioFilter aspectFilter;
  final FeedSortOrder sortOrder;
  final Set<String> selectedSourceKeys;
  final int? collectionId;
  final SourcesStore? sourcesStore;
  final Map<String, String> customSourceNames;
  final CustomBlockedTagsStore? blockedTagsStore;
  final List<Widget> Function(LocalSearchSnapshot snapshot) headerBuilder;
  final Widget Function(BuildContext context, SavedItem item) itemBuilder;
  final VoidCallback onReset;
  final ValueChanged<MediaKind?> onMediaFilterChanged;
  final ValueChanged<List<CollectionSummary>>? onCollectionsChanged;
  final ValueChanged<List<SavedItem>>? onItemsLoaded;
  final ValueChanged<List<SavedItem>>? onVisibleItemsChanged;

  @override
  State<LocalSearchView> createState() => _LocalSearchViewState();
}

class _LocalSearchViewState extends State<LocalSearchView> {
  final GlobalKey _filterBarKey = GlobalKey();
  late Stream<List<CollectionSummary>> _collections;
  late Stream<List<SavedItem>> _items;

  @override
  void initState() {
    super.initState();
    _collections = widget.repository.database.watchCollectionsWithCount();
    _items = _watchItems();
  }

  @override
  void didUpdateWidget(LocalSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _collections = widget.repository.database.watchCollectionsWithCount();
    }
    if (oldWidget.collectionId != widget.collectionId ||
        oldWidget.repository != widget.repository) {
      _items = _watchItems();
    }
  }

  Stream<List<SavedItem>> _watchItems() =>
      widget.repository.database.watchActive(collectionId: widget.collectionId);

  bool get _hasActiveFilter =>
      widget.searchText.trim().isNotEmpty ||
      widget.selectedSourceKeys.isNotEmpty ||
      widget.collectionId != null ||
      widget.mediaFilter != null ||
      widget.aspectFilter != AspectRatioFilter.all ||
      widget.sortOrder != FeedSortOrder.newest ||
      widget.nsfwFilter != NsfwFilter.sfwOnly;

  @override
  Widget build(BuildContext context) {
    final store = widget.blockedTagsStore;
    if (store == null) return _buildContent(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return StreamBuilder<List<CollectionSummary>>(
      stream: _collections,
      builder: (context, colSnap) {
        final collections = colSnap.data ?? const <CollectionSummary>[];
        widget.onCollectionsChanged?.call(collections);
        return StreamBuilder<List<SavedItem>>(
          stream: _items,
          builder: (context, snapshot) {
            // 切换收藏夹后，StreamBuilder 在等待新数据时仍可能携带旧夹的快照。
            // 保留搜索框和滚动视图，但不基于旧结果提示可恢复的类型。
            final loading = snapshot.connectionState == ConnectionState.waiting;
            final rawItems = loading || snapshot.hasError
                ? const <SavedItem>[]
                : snapshot.data ?? const <SavedItem>[];
            final allowedItems = rawItems
                .where((item) => matchesSavedRating(
                      item,
                      widget.nsfwFilter,
                      blockedTagsStore: widget.blockedTagsStore,
                    ))
                .toList(growable: false);
            if (widget.collectionId == null && !loading && snapshot.hasData) {
              widget.onItemsLoaded?.call(allowedItems);
            }
            final localSourceOptions = collectLocalSourceOptions(
              allowedItems,
              prefs: widget.sourcesStore?.prefs,
            );
            final localQuery = LocalSearchQuery.parse(widget.searchText);
            bool matches(SavedItem item, MediaKind? kind) =>
                matchesLocalSavedItem(
                  item,
                  localQuery,
                  nsfwFilter: widget.nsfwFilter,
                  localOptions: localSourceOptions,
                  customSourceNames: widget.customSourceNames,
                  blockedTagsStore: widget.blockedTagsStore,
                  mediaFilter: kind,
                  aspectFilter: widget.aspectFilter,
                  selectedSourceKeys: widget.selectedSourceKeys,
                );
            final matched = allowedItems
                .where((item) => matches(item, widget.mediaFilter))
                .toList();
            // 仅空结果需要复核，除类型以外沿用同一份筛选条件与安全规则。
            final canClearType = matched.isEmpty &&
                widget.mediaFilter != null &&
                allowedItems.any((item) => matches(item, null));
            sortSavedItems(matched, sortOrder: widget.sortOrder);
            widget.onVisibleItemsChanged?.call(
              loading || snapshot.hasError ? const <SavedItem>[] : matched,
            );
            final tagChips = widget.searchText.trim().isEmpty
                ? visibleLocalTags(matched,
                    nsfwFilter: widget.nsfwFilter,
                    blockedTagsStore: widget.blockedTagsStore)
                : const <String>[];
            final hasActiveFilter = _hasActiveFilter;
            final headerSlivers = widget.headerBuilder(
              LocalSearchSnapshot(
                collections: collections,
                allItems: allowedItems,
                matched: matched,
                tagChips: tagChips,
                sourceOptions: localSourceOptions,
                hasActiveFilter: hasActiveFilter,
              ),
            );

            final showFilterBar = !loading &&
                snapshot.hasData &&
                (allowedItems.isNotEmpty || hasActiveFilter);
            final scrollView = CustomScrollView(
              key: const PageStorageKey('search-local'),
              controller: widget.scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                if (!useGlassTopBar)
                  SliverToBoxAdapter(
                    child: SizedBox(height: channelTopInset(context)),
                  ),
                ...headerSlivers,
                if (showFilterBar)
                  SearchResultCountBar(
                    filterBarKey: _filterBarKey,
                    mode: 'LOCAL',
                    count: matched.length,
                    selected: widget.mediaFilter,
                    onChanged: widget.onMediaFilterChanged,
                    onReset: hasActiveFilter && matched.isNotEmpty
                        ? widget.onReset
                        : null,
                  ),
                if (snapshot.hasError)
                  const SliverToBoxAdapter(
                    child: ChannelEmptyCard(
                      code: 'Tags // ERROR',
                      message: '无法读取收藏，请稍后再试。',
                    ),
                  )
                else if (loading)
                  const SliverToBoxAdapter(
                    child: Center(child: CircularProgressIndicator.adaptive()),
                  )
                else if (allowedItems.isEmpty)
                  SliverToBoxAdapter(
                    child: ChannelEmptyCard(
                      code: rawItems.isEmpty
                          ? 'Tags // EMPTY'
                          : 'Tags // NO MATCH',
                      message: rawItems.isEmpty
                          ? (widget.collectionId == null
                              ? '收藏库里还没有内容。\n可以切到「在线搜索」查找作品并收藏。'
                              : '这个收藏夹还是空的。')
                          : '没有符合当前条件的作品。',
                    ),
                  )
                else if (matched.isEmpty)
                  SliverToBoxAdapter(
                    child: ChannelEmptyCard(
                      code: 'Tags // NO MATCH',
                      message: canClearType
                          ? '没有符合当前条件的${widget.mediaFilter == MediaKind.video ? '视频' : '图片'}。'
                          : '没有符合当前条件的作品。',
                      action: canClearType
                          ? OutlinedButton(
                              style: channelSecondaryButtonStyle(context,
                                  accent: true),
                              onPressed: () =>
                                  widget.onMediaFilterChanged(null),
                              child: const Text('显示全部类型'),
                            )
                          : null,
                    ),
                  )
                else
                  MediaMasonryGrid<SavedItem>(
                    items: matched,
                    estimatedHeight: savedMediaCardHeight,
                    itemBuilder: widget.itemBuilder,
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: bottomInset + 16),
                ),
              ],
            );

            return TopScrollEdge(
              controller: widget.scroll,
              showAfter: largeTitleHeight,
              child: ChannelMediaViewport(
                child: ChannelFilterBubbleOverlay(
                  controller: widget.scroll,
                  filterBarKey: _filterBarKey,
                  enabled: showFilterBar,
                  selected: widget.mediaFilter,
                  onChanged: widget.onMediaFilterChanged,
                  child: scrollView,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
