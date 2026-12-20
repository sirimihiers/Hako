import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart';
import '../../../shared/channel/channel_media_filter_bar.dart';
import '../../../shared/glass_top_bar.dart';
import '../../../shared/media/media_masonry_grid.dart';
import '../../../shared/media/sensitive_reveal.dart';
import '../../discover/data/custom_booru_source.dart'
    show CustomBooruFeedSource;
import '../../discover/data/feed_source.dart';
import '../../discover/data/pixiv_feed_sources.dart'
    show PixivTagSearchFeedSource;
import '../../discover/data/tag_synonyms.dart';
import '../../discover/discover_tag_query.dart';
import '../../discover/feed_channel_card.dart';
import '../../discover/feed_controller.dart';
import '../../discover/feed_source_failures.dart';
import '../../discover/hanime_verification_page.dart';
import '../../discover/model/feed_item.dart';
import '../widgets/search_chrome.dart';
import 'facets/hanime_facet.dart';
import 'facets/online_source_facet.dart';
import 'online_item_actions.dart';
import 'online_search_session.dart';

/// 在线搜索结果：瀑布流、错误横幅、空态、无来源卡、分页 Footer 与计数条。
class OnlineSearchView extends StatefulWidget {
  const OnlineSearchView({
    super.key,
    required this.host,
    required this.session,
    required this.facets,
    required this.itemActions,
    required this.scroll,
    required this.bottomInset,
    required this.headerBuilder,
    required this.onOpenPixivLogin,
    required this.onOpenBrowser,
    required this.onOpenSources,
    this.onVerifyHanime,
  });

  final OnlineFacetHost host;
  final OnlineSearchSession session;
  final List<OnlineSourceFacet> facets;
  final OnlineItemActions itemActions;
  final ScrollController scroll;
  final double bottomInset;
  final List<Widget> Function() headerBuilder;
  final VoidCallback? onOpenPixivLogin;
  final VoidCallback? onOpenBrowser;
  final VoidCallback? onOpenSources;
  final HanimeVerificationRunner? onVerifyHanime;

  @override
  State<OnlineSearchView> createState() => _OnlineSearchViewState();
}

class _OnlineSearchViewState extends State<OnlineSearchView> {
  final GlobalKey _filterBarKey = GlobalKey();
  final HanimeVerificationTracker _hanimeVerification =
      HanimeVerificationTracker();

  @override
  void initState() {
    super.initState();
    widget.session.reference.addListener(_onSessionReferenceChanged);
  }

  @override
  void didUpdateWidget(OnlineSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.reference != widget.session.reference) {
      oldWidget.session.reference.removeListener(_onSessionReferenceChanged);
      widget.session.reference.addListener(_onSessionReferenceChanged);
    }
    _hanimeVerification.prune(widget.session.controller);
  }

  @override
  void dispose() {
    widget.session.reference.removeListener(_onSessionReferenceChanged);
    super.dispose();
  }

  void _onSessionReferenceChanged() {
    _hanimeVerification.prune(widget.session.controller);
  }

  Future<void> _verifyHanime(
    FeedController controller, {
    Set<String>? sourceKeys,
  }) =>
      _hanimeVerification.verify(
        context: context,
        controller: controller,
        currentController: () => widget.session.controller,
        isMounted: () => mounted,
        onStateChanged: () => setState(() {}),
        runner: widget.onVerifyHanime,
        sourceKeys: sourceKeys,
      );

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final session = widget.session;
    final facets = widget.facets;
    final itemActions = widget.itemActions;
    final scroll = widget.scroll;
    final bottomInset = widget.bottomInset;
    final onOpenPixivLogin = widget.onOpenPixivLogin;
    final onOpenBrowser = widget.onOpenBrowser;
    return ListenableBuilder(
      listenable: session.controller,
      builder: (context, _) {
        final controller = session.controller;
        final query = host.activeQuery;
        final onlineQuery = host.onlineQuery;
        final hasQuery = onlineQuery.isNotEmpty;
        final hasSearchSession = hasQuery || host.hasSelectedBrowseChannel;
        final hasSources = controller.sources.isNotEmpty;
        final onlineSourceOptions = host.sourceOptions;
        final selectedOnlineOptions = onlineSourceOptions
            .where((option) => host.selectedSourceKeys.contains(option.key))
            .toList();
        Set<String>? rankKeys;
        for (final facet in facets) {
          final keys = facet.rankSourceKeys(host);
          if (keys != null) {
            rankKeys = keys;
            break;
          }
        }
        final showRank = rankKeys != null;
        final rated = controller.itemsFor(host.nsfwFilter);
        final Iterable<FeedItem> sourceMatched;
        if (showRank) {
          sourceMatched = controller.itemsForSourceKeys(
            rankKeys,
            host.nsfwFilter,
            preserveOrder: true,
          );
        } else if (host.selectedSourceKeys.isEmpty) {
          sourceMatched = rated;
        } else {
          final matchingSources = controller.sources
              .where(
                (source) => selectedOnlineOptions
                    .any((option) => option.matchesFeedSource(source)),
              )
              .toList();
          if (matchingSources.isNotEmpty) {
            sourceMatched = controller.itemsForSourceKeys(
              {for (final source in matchingSources) source.key},
              host.nsfwFilter,
            );
          } else {
            sourceMatched = rated.where(
              (item) => selectedOnlineOptions
                  .any((option) => option.matchesFeedItem(item)),
            );
          }
        }
        final unsortedFiltered = sourceMatched
            .where(
              (item) =>
                  (host.mediaFilter == null || item.kind == host.mediaFilter) &&
                  host.aspectFilter
                      .matchesDimensions(item.width, item.height) &&
                  query.matches(
                    item,
                    remoteFilteredIncludes: session.isRemoteFiltered(
                      item,
                      query: onlineQuery,
                    ),
                    tags: controller.tagsFor(item),
                  ),
            )
            .toList();
        final freezesOrder = facets.any(
          (facet) => facet.freezesLocalSort(host),
        );
        if (!freezesOrder && host.sortOrder != FeedSortOrder.newest) {
          unsortedFiltered.sort((a, b) {
            if (host.sortOrder == FeedSortOrder.oldest) {
              return a.publishedAt.compareTo(b.publishedAt);
            }
            final pixels = ((b.width ?? 0) * (b.height ?? 0))
                .compareTo((a.width ?? 0) * (a.height ?? 0));
            return pixels != 0
                ? pixels
                : b.publishedAt.compareTo(a.publishedAt);
          });
        }
        final filtered = session.project(unsortedFiltered);
        OnlineSourceFacet? emptyOwner;
        if (filtered.isEmpty) {
          for (final facet in facets) {
            if (facet.ownsEmptyState(host, hasVisibleItems: false)) {
              emptyOwner = facet;
              break;
            }
          }
        }
        final extraLabels = <String>[
          if (hasQuery) onlineQuery,
          for (final facet in facets)
            if (facet.resultLabel(host) case final label?) label,
        ];
        final canReset = hasQuery ||
            host.selectedSourceKeys.isNotEmpty ||
            host.aspectFilter != AspectRatioFilter.all ||
            host.sortOrder != FeedSortOrder.newest ||
            facets.any((facet) => facet.hasActiveFilter(host));
        final facetSlivers = [
          for (final facet in facets)
            ...facet.buildSlivers(
              host,
              rankViewActive: showRank,
              emptyStateActive: emptyOwner != null,
            ),
        ];
        final mappingHint = hasQuery && hasSources
            ? _buildSynonymMappingHint(controller.sources, onlineQuery)
            : null;
        final showFilterBar = hasSearchSession && hasSources;
        final failedWithoutResults = controller.errors.isNotEmpty &&
            filtered.isEmpty &&
            controller.sources
                .every((s) => controller.errors.containsKey(s.key));
        final postVerificationFailedKeys =
            _hanimeVerification.activeFailedKeys(controller);
        final scrollView = CustomScrollView(
          key: const PageStorageKey('search-online'),
          controller: scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (!useGlassTopBar)
              SliverToBoxAdapter(
                child: SizedBox(height: channelTopInset(context)),
              ),
            ...widget.headerBuilder(),
            ...facetSlivers,
            if (mappingHint != null)
              SliverToBoxAdapter(
                child: _SynonymMappingHint(text: mappingHint),
              ),
            if (showFilterBar)
              SearchResultCountBar(
                filterBarKey: _filterBarKey,
                mode: 'ONLINE',
                count: filtered.length,
                extraLabels: extraLabels,
                selected: host.mediaFilter,
                onChanged: host.setMediaFilter,
                onReset: canReset ? host.resetAllFilters : null,
              ),
            if (controller.errors.isNotEmpty && emptyOwner == null)
              SliverToBoxAdapter(
                child: FeedSourceFailures(
                  controller: controller,
                  prefs: host.sourcesStore?.prefs,
                  onOpenPixivLogin: onOpenPixivLogin ?? onOpenBrowser,
                  onVerifyHanime: () => _verifyHanime(controller),
                  postVerificationFailedKeys: postVerificationFailedKeys,
                ),
              ),
            if (!hasSearchSession)
              const SliverToBoxAdapter(
                child: ChannelEmptyCard(
                  code: 'Tags // READY',
                  message: '输入标签开始搜索，空格分隔多个标签。\n'
                      '点按标签添加，长按排除。',
                ),
              )
            else if (!hasSources || controller.needsConfiguration)
              SliverToBoxAdapter(
                child: _buildNoSourcesCard(context),
              )
            else if (controller.isLoading &&
                filtered.isEmpty &&
                !failedWithoutResults)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator.adaptive()),
              )
            else if (emptyOwner case final HanimeFacet hanimeOwner)
              SliverToBoxAdapter(
                child: hanimeOwner.buildEmptyState(
                  host,
                  onVerify: () {
                    final key = hanimeOwner.emptySourceKey(host);
                    _verifyHanime(
                      controller,
                      sourceKeys: key == null ? null : {key},
                    );
                  },
                  postVerificationFailed: postVerificationFailedKeys.contains(
                    hanimeOwner.emptySourceKey(host),
                  ),
                ),
              )
            else if (emptyOwner != null)
              SliverToBoxAdapter(
                child: emptyOwner.buildEmptyState(host),
              )
            else if (filtered.isEmpty && !failedWithoutResults)
              SliverToBoxAdapter(
                child: _buildNoMatchCard(context, controller),
              )
            else
              MediaMasonryGrid<FeedItem>(
                items: filtered,
                estimatedHeight: feedMediaCardHeight,
                itemBuilder: (context, item) => SensitiveRevealBuilder<String>(
                  key: ValueKey(item.id),
                  reveal: session.revealedListenable,
                  itemId: item.id,
                  builder: (context, revealed) => FeedChannelCard(
                    item: item,
                    revealed: revealed,
                    resolveOriginal: host.sourcesStore?.resolvePixivOriginal,
                    onTap: (gridImage, originalUrl, motionTag) =>
                        itemActions.onTapItem(
                      context,
                      item,
                      gridImage,
                      originalUrl,
                      motionTag,
                    ),
                    fallbackToMediaUrl: true,
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset + 16),
                child: emptyOwner != null
                    ? const SizedBox(height: 16)
                    : _buildFooter(
                        context,
                        controller,
                        hasVisibleItems: filtered.isNotEmpty,
                        sourceKeys: rankKeys,
                      ),
              ),
            ),
          ],
        );
        return TopScrollEdge(
          controller: scroll,
          showAfter: largeTitleHeight,
          child: ChannelMediaViewport(
            child: ChannelFilterBubbleOverlay(
              controller: scroll,
              filterBarKey: _filterBarKey,
              enabled: showFilterBar,
              selected: host.mediaFilter,
              onChanged: host.setMediaFilter,
              child: scrollView,
            ),
          ),
        );
      },
    );
  }

  Widget _buildNoMatchCard(BuildContext context, FeedController controller) {
    final host = widget.host;
    final query = host.activeQuery;
    final onlineQuery = host.onlineQuery;
    final hasQuery = onlineQuery.isNotEmpty;
    final browseLocalOnly = host.hasSelectedBrowseChannel &&
        !widget.facets.any((facet) => facet.isBrowseMode(host));
    return ChannelEmptyCard(
      code: 'Tags // NO MATCH',
      message: controller.isLoading
          ? (hasQuery ? '正在加载「$onlineQuery」…' : '正在加载频道…')
          : (hasQuery
              ? (browseLocalOnly
                  ? '「$onlineQuery」在所选来源中没有匹配作品。浏览频道仅筛选已加载作品，可加载更多或更换标签。'
                  : '「$onlineQuery」暂时没有搜索结果。\n可以换一个标签，或重新搜索。')
              : (query.isNotEmpty
                  ? '筛查条件「${query.normalized}」下没有匹配作品。'
                  : '所选频道暂时没有可展示的内容。')),
      action: OutlinedButton(
        style: channelSecondaryButtonStyle(context, accent: true),
        onPressed: controller.isLoading ? null : host.refreshOnline,
        child: const Text('重新搜索'),
      ),
    );
  }

  Widget _buildNoSourcesCard(BuildContext context) {
    final host = widget.host;
    if (host.selectedSourceKeys.isNotEmpty) {
      return ChannelEmptyCard(
        code: 'Tags // SOURCE FILTERED',
        message: '当前勾选的来源暂无可搜索的在线源。\n可恢复到全部来源，或在面板中调整来源勾选。',
        action: Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: channelAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: host.clearSelectedOnlineSources,
              child: const Text('恢复全部来源'),
            ),
            FilledButton.tonal(
              onPressed: host.openOnlineFilterSheet,
              child: const Text('调整来源'),
            ),
          ],
        ),
      );
    }

    final store = host.sourcesStore;
    final hasPixiv = store?.prefs.hasPixivSession ?? false;
    final hasBooru = store != null &&
        (store.prefs.enableDanbooru ||
            store.prefs.enableSakugabooru ||
            store.prefs.customSources.any((source) => source.enabled));
    final message = hasPixiv || hasBooru
        ? '当前标签没有可用的在线来源。\n'
            'Pixiv 标签搜索需要有效的登录态；Booru 源需要先在订阅源里开启。'
        : 'Pixiv 尚未登录，也没有启用 Danbooru / Sakugabooru。\n'
            '先打开内置网页登录 Pixiv，或在「发现页订阅源」里开启 Booru 标签源。';

    return ChannelEmptyCard(
      code: 'Tags // NOT CONFIGURED',
      message: message,
      action: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          if (widget.onOpenBrowser != null)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: channelAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: widget.onOpenBrowser,
              child: const Text('打开网页登录 Pixiv'),
            ),
          if (widget.onOpenSources != null)
            FilledButton.tonal(
              onPressed: widget.onOpenSources,
              child: const Text('配置订阅源'),
            ),
        ],
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context,
    FeedController controller, {
    required bool hasVisibleItems,
    Set<String>? sourceKeys,
  }) {
    final scopedErrors = [
      for (final entry in controller.errors.entries)
        if (sourceKeys == null || sourceKeys.contains(entry.key)) entry.key,
    ];
    final retrying = scopedErrors.any(controller.isSourceLoading);
    final hasPaginationErrors = hasVisibleItems && scopedErrors.isNotEmpty;
    final failureBar = hasPaginationErrors
        ? FeedPaginationFailureBar(
            controller: controller,
            prefs: widget.host.sourcesStore?.prefs,
            sourceKeys: sourceKeys,
            onVerifyHanime: () =>
                _verifyHanime(controller, sourceKeys: sourceKeys),
            postVerificationFailedKeys:
                _hanimeVerification.activeFailedKeys(controller),
          )
        : null;
    if (controller.isLoading && !retrying) {
      if (!hasVisibleItems) return const SizedBox(height: 16);
      const spinner = Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator.adaptive()),
      );
      return failureBar == null
          ? spinner
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [failureBar, spinner],
            );
    }
    if (!controller.hasMoreForSources(sourceKeys)) {
      return failureBar ?? const SizedBox(height: 16);
    }
    final loadMoreButton = Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: Visibility(
          visible: !retrying,
          maintainSize: true,
          maintainState: true,
          maintainAnimation: true,
          child: OutlinedButton(
            style: channelSecondaryButtonStyle(context, accent: true),
            onPressed: () => controller.loadMoreForSources(sourceKeys),
            child: const Text('加载更多'),
          ),
        ),
      ),
    );
    return failureBar == null
        ? loadMoreButton
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [failureBar, loadMoreButton],
          );
  }

  static String? _buildSynonymMappingHint(
    List<FeedSource> sources,
    String onlineQuery,
  ) {
    final parsed = DiscoverTagQuery.parse(onlineQuery);
    if (parsed.isEmpty) return null;

    var hasBooru = false;
    var hasPixiv = false;
    var hasHanime = false;
    for (final source in sources) {
      if (!source.capabilities.supportsRemoteTagSearch) continue;
      if (source is PixivTagSearchFeedSource ||
          source.key.startsWith('pixiv:tag_search')) {
        hasPixiv = true;
      } else if (source.id == SourceId.hanime) {
        hasHanime = true;
      } else if (source.id == SourceId.danbooru ||
          source.id == SourceId.sakugabooru ||
          source is CustomBooruFeedSource) {
        hasBooru = true;
      }
    }

    final targets = <(String label, TagSynonymTarget target)>[
      if (hasBooru) ('Booru', TagSynonymTarget.booruEn),
      if (hasPixiv) ('Pixiv', TagSynonymTarget.pixivJa),
      if (hasHanime) ('Hanime1', TagSynonymTarget.hanimeZh),
    ];

    final segments = <String>[];
    for (final entry in targets) {
      final rewritten = rewriteQuery(parsed, entry.$2);
      if (!rewritten.hasChanges) continue;
      final mapped = rewritten.changes.map((c) => c.to).join(', ');
      segments.add('${entry.$1} → $mapped');
    }
    if (segments.isEmpty) return null;
    return '已映射：${segments.join(' · ')}';
  }
}

class _SynonymMappingHint extends StatelessWidget {
  const _SynonymMappingHint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
      child: Tooltip(
        message: text,
        child: Row(
          children: [
            const Icon(
              Icons.translate_rounded,
              size: 13,
              color: channelAccent,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: channelMono(context, size: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
