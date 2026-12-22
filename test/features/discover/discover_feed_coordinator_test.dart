import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/discover/state/discover_browse_state.dart';
import 'package:hako/features/discover/state/discover_feed_coordinator.dart';

class _TestFeedSource extends FeedSource {
  _TestFeedSource({
    required this.sourceId,
    String? sourceKey,
    SourceCapabilities? capabilities,
    List<FutureOr<FeedPage> Function(String? cursor)>? handlers,
  })  : _sourceKey = sourceKey,
        _capabilities = capabilities,
        _handlers = handlers ?? [];

  final SourceId sourceId;
  final String? _sourceKey;
  final SourceCapabilities? _capabilities;
  final List<FutureOr<FeedPage> Function(String? cursor)> _handlers;
  final List<String?> requestedCursors = [];
  int disposeCount = 0;

  @override
  SourceId get id => sourceId;

  @override
  String get key => _sourceKey ?? sourceId.name;

  @override
  SourceCapabilities get capabilities => _capabilities ?? super.capabilities;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    requestedCursors.add(cursor);
    if (_handlers.isEmpty) {
      return const FeedPage(items: []);
    }
    return _handlers.removeAt(0)(cursor);
  }

  @override
  void dispose() {
    disposeCount++;
    super.dispose();
  }
}

FeedItem _item(
  String id, {
  SourceId source = SourceId.danbooru,
  MediaKind kind = MediaKind.image,
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['original'],
  int? width = 1000,
  int? height = 800,
  int day = 1,
}) =>
    FeedItem(
      id: id,
      source: source,
      kind: kind,
      rating: rating,
      mediaUrl: 'https://example.test/$id.jpg',
      pageUrl: 'https://example.test/$id',
      authorName: 'author-$id',
      tags: tags,
      width: width,
      height: height,
      publishedAt: DateTime.utc(2026, 1, day),
    );

void main() {
  test('冷启动 NSFW 默认沿用隐藏，首启选择可切到显示全部', () {
    final safe = DiscoverFeedCoordinator(autoLoadInitial: false);
    addTearDown(safe.dispose);
    expect(safe.browseState.nsfwFilter, NsfwFilter.sfwOnly);

    final visible = DiscoverFeedCoordinator(
      autoLoadInitial: false,
      initialNsfwFilter: NsfwFilter.includeNsfw,
    );
    addTearDown(visible.dispose);
    expect(visible.browseState.nsfwFilter, NsfwFilter.includeNsfw);
  });

  group('榜单保序与显式范围', () {
    final dan = DiscoverSourceOption.forBooruRanking(
        const SourcesPreferences(enableDanbooru: true).booruRankings.first);
    final pix = DiscoverSourceOption.pixivRanking();
    for (final option in [dan, pix]) {
      test('${option.selectionLabel}：最早 → 榜内过滤 → 翻页 → 刷新 → 退出恢复最早', () async {
        final store = SourcesStore.memory(
            initial: const SourcesPreferences(enableDanbooru: true));
        addTearDown(store.dispose);
        final ranking = _TestFeedSource(
            sourceId: option.sourceId!,
            sourceKey: option.key,
            capabilities: const SourceCapabilities(requiresSourceOrder: true),
            handlers: [
              (_) => FeedPage(
                  items: [_item('rank1', day: 2), _item('rank2', day: 1)],
                  nextCursor: 'next'),
              (_) => FeedPage(items: [_item('rank3', day: 4)]),
              (_) => FeedPage(items: [
                    _item('third', day: 3),
                    _item('first', day: 1),
                    _item('second', day: 2)
                  ]),
            ]);
        final coordinator = DiscoverFeedCoordinator(
            sourcesStore: store,
            controllerFactory: (state, query) => FeedController(sources: [
                  if (state.selectedSources.contains(option))
                    ranking
                  else
                    _TestFeedSource(sourceId: SourceId.danbooru, handlers: [
                      (_) => FeedPage(
                          items: [_item('new', day: 5), _item('old', day: 1)]),
                    ]),
                ]));
        addTearDown(coordinator.dispose);
        Iterable<String> ids() =>
            coordinator.buildProjection().items.map((item) => item.id);
        await Future<void>.delayed(Duration.zero);
        coordinator.applyDisplayFilters(
            aspect: AspectRatioFilter.all, sort: FeedSortOrder.oldest);
        expect(ids(), ['old', 'new']);
        coordinator.toggleSelectedSource(option);
        await Future<void>.delayed(Duration.zero);
        expect(coordinator.allowLocalSort, isFalse);
        expect(
            coordinator.browseState
                .panelActive(allowLocalSort: coordinator.allowLocalSort),
            isFalse);
        expect(coordinator.buildProjection().fineSummaries, isEmpty);
        expect(ids(), ['rank1', 'rank2']);
        coordinator.applyTagQuery('unmatched');
        expect(ids(), isEmpty);
        coordinator.applyTagQuery('original');
        await coordinator.controller.loadMore();
        expect(ids(), ['rank1', 'rank2', 'rank3']);
        expect(ranking.requestedCursors, [null, 'next']);
        await coordinator.requestRefresh(isAtTop: () => false);
        expect(coordinator.refreshPending, isTrue);
        expect(ids(), ['rank1', 'rank2', 'rank3']);
        coordinator.applyPendingRefresh();
        expect(ids(), ['third', 'first', 'second']);
        coordinator.clearSelectedSource();
        await Future<void>.delayed(Duration.zero);
        expect(coordinator.allowLocalSort, isTrue);
        expect(coordinator.browseState.sortOrder, FeedSortOrder.oldest);
        expect(ids(), ['old', 'new']);
      });
    }

    test('单榜解除自定义屏蔽、翻页补齐标签都恢复原始名次', () async {
      final blocked = CustomBlockedTagsStore.memory();
      addTearDown(blocked.dispose);
      final source = _TestFeedSource(
          sourceId: SourceId.danbooru,
          sourceKey: dan.key,
          capabilities: const SourceCapabilities(requiresSourceOrder: true),
          handlers: [
            (_) => FeedPage(items: [
                  _item('a', tags: ['hidden']),
                  _item('b', tags: ['visible'])
                ], nextCursor: 'p2'),
            (_) => FeedPage(items: [
                  _item('a', tags: ['visible', 'hidden']),
                  _item('c', tags: ['visible'])
                ]),
          ]);
      final controller =
          FeedController(sources: [source], customBlockedTagsStore: blocked);
      addTearDown(controller.dispose);
      final coordinator = DiscoverFeedCoordinator(controller: controller);
      addTearDown(coordinator.dispose);
      await Future<void>.delayed(Duration.zero);
      Iterable<String> ids() =>
          coordinator.buildProjection().items.map((item) => item.id);
      expect(ids(), ['a', 'b']);
      await blocked.add('hidden');
      expect(ids(), ['b']);
      await blocked.remove('hidden');
      expect(ids(), ['a', 'b']);
      coordinator.applyTagQuery('visible');
      expect(ids(), ['b']);
      await controller.loadMore();
      expect(ids(), ['a', 'b', 'c']);
    });

    for (final term in ['rating:e', '-rating:g', '-tighter']) {
      test('暂存分级及负向标签 $term 只收紧不增加可见作品', () async {
        final source = _TestFeedSource(
            sourceId: SourceId.danbooru,
            sourceKey: dan.key,
            capabilities: const SourceCapabilities(requiresSourceOrder: true),
            handlers: [
              (_) => FeedPage(items: [_item('a')]),
              (_) => const FeedPage(items: [], detachedEvidence: [
                    FeedSafetyEvidence(
                        itemId: 'a',
                        tags: ['tighter'],
                        rating: ContentRating.adult,
                        hasExplicitAdultRating: true),
                  ]),
            ]);
        final controller = FeedController(sources: [source]);
        addTearDown(controller.dispose);
        final coordinator = DiscoverFeedCoordinator(controller: controller);
        addTearDown(coordinator.dispose);
        await Future<void>.delayed(Duration.zero);
        coordinator.changeNsfwFilter(NsfwFilter.includeNsfw);
        coordinator.applyTagQuery(term);
        expect(coordinator.buildProjection().items,
            hasLength(term == '-tighter' ? 1 : 0));
        await controller.stageRefresh();
        expect(coordinator.buildProjection().items, isEmpty);
        controller.discardStagedRefresh();
        expect(coordinator.buildProjection().items, isEmpty);
      });
    }

    test('Hanime 多类型最新可本地排序，榜单逐个类型保序且不传入榜内词', () async {
      final store = SourcesStore.memory(
          initial: const SourcesPreferences(enableHanime: true));
      addTearDown(store.dispose);
      final coordinator = DiscoverFeedCoordinator(
          sourcesStore: store,
          controllerFactory: (state, query) => FeedController(
                  preserveSingleSourceOrder:
                      state.selectedOnlyHanime && !state.hanimeOptions.isUnion,
                  sources: [
                    _TestFeedSource(sourceId: SourceId.hanime, handlers: [
                      (_) => FeedPage(items: [
                            _item('second', day: 2),
                            _item('first', day: 1),
                            _item('third', day: 3)
                          ])
                    ])
                  ]));
      addTearDown(coordinator.dispose);
      const genres = [HanimeGenre.cg3d, HanimeGenre.mmd];
      final latest =
          HanimeBrowseOptions(sort: HanimeSort.latest, genres: genres);
      final ranked = latest.withSort(HanimeSort.weekly);
      coordinator.applySourcePickerSelection(
          sources: {DiscoverSourceOption.builtIn(SourceId.hanime)},
          hanimeOptions: latest);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.allowLocalSort, isTrue);
      expect(coordinator.buildProjection().items.map((x) => x.id),
          ['third', 'second', 'first']);
      coordinator.applyHanimePreset(ranked);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.showHanimeRankTabs, isTrue);
      expect(coordinator.allowLocalSort, isFalse);
      expect(coordinator.buildProjection().items.map((x) => x.id),
          ['second', 'first', 'third']);
      final saved = coordinator.controller;
      coordinator.applyTagQuery('fixture');
      expect(coordinator.controller, same(saved));
      expect(coordinator.buildProjection().items, isEmpty);
      final source = HanimeFeedSource(query: 'fixture');
      addTearDown(source.dispose);
      expect(
          source.withBrowseOptions(ranked, queryOverride: '').query, isEmpty);
      expect(source.withBrowseOptions(latest).query, 'fixture');
    });
  });

  group('DiscoverBrowseState 纯过滤、排序与摘要', () {
    test('filterItems 支持媒体类型、画幅比例与远端别名/排除标签混合校验', () {
      final booruSource = _TestFeedSource(
        sourceId: SourceId.danbooru,
        capabilities: const SourceCapabilities(trustsRemoteTagAliases: true),
      );
      final pixivSource = _TestFeedSource(
        sourceId: SourceId.custom,
        sourceKey: 'pixiv:follow_latest',
        capabilities: const SourceCapabilities(trustsRemoteTagAliases: false),
      );
      final sources = [booruSource, pixivSource];

      // 远端别名命中的 Danbooru 条目（本地无 "miku" 字面标签但无排除标签）应放行。
      final booruAliasItem = _item(
        'danbooru:1',
        source: SourceId.danbooru,
        tags: const ['hatsune_miku', 'solo'],
        width: 800,
        height: 1200, // portrait
      );
      // 命中排除标签 -sketch 的 Danbooru 条目应被本地拦截。
      final booruExcluded = _item(
        'danbooru:2',
        source: SourceId.danbooru,
        tags: const ['hatsune_miku', 'sketch'],
        width: 800,
        height: 1200,
      );
      // Pixiv 关注流不信任远端别名，必须严格匹配标签。
      final pixivMissingTag = _item(
        'pixiv:3',
        source: SourceId.custom,
        tags: const ['hatsune_miku'],
        width: 800,
        height: 1200,
      );
      // 横图与视频不符合竖图 + 仅图片筛选。
      final booruLandscape = _item(
        'danbooru:4',
        source: SourceId.danbooru,
        tags: const ['miku'],
        width: 1600,
        height: 900,
      );

      final state = DiscoverBrowseState(
        mediaKind: MediaKind.image,
        aspectFilter: AspectRatioFilter.portrait,
        activeQuery: DiscoverTagQuery.parse('miku -sketch'),
      );

      final filtered = state.filterItems(
        [booruAliasItem, booruExcluded, pixivMissingTag, booruLandscape],
        canUseRemoteTagSearch: true,
        sources: sources,
        sourceKeysForItem: (id) =>
            id.startsWith('danbooru:') ? {'danbooru'} : {'pixiv:follow_latest'},
        tagsForItem: (item) => item.tags,
      );

      expect(filtered.map((e) => e.id), ['danbooru:1']);
    });

    test('sortItems 支持最新、最早与高清分辨率优先（含发布时间兜底）', () {
      final olderLowRes = _item('a', width: 500, height: 500, day: 1);
      final newerMidRes = _item('b', width: 1000, height: 1000, day: 3);
      final olderHighRes = _item('c', width: 2000, height: 1500, day: 2);
      final sameHighResNewer = _item('d', width: 2000, height: 1500, day: 4);
      final input = [newerMidRes, olderLowRes, olderHighRes, sameHighResNewer];

      expect(
        const DiscoverBrowseState(sortOrder: FeedSortOrder.newest)
            .sortItems(input)
            .map((e) => e.id),
        ['b', 'a', 'c', 'd'],
      );
      expect(
        const DiscoverBrowseState(sortOrder: FeedSortOrder.oldest)
            .sortItems(input)
            .map((e) => e.id),
        ['a', 'c', 'b', 'd'],
      );
      expect(
        const DiscoverBrowseState(sortOrder: FeedSortOrder.highRes)
            .sortItems(input)
            .map((e) => e.id),
        ['d', 'c', 'b', 'a'],
      );
    });

    test('fineCriteriaSummaries 与 extractPopularTags 输出准确摘要与补齐标签', () {
      final state = DiscoverBrowseState(
        sourceFilter: const {SourceId.danbooru},
        mediaKind: MediaKind.video,
        aspectFilter: AspectRatioFilter.landscape,
        nsfwFilter: NsfwFilter.includeNsfw,
        sortOrder: FeedSortOrder.highRes,
        activeQuery: DiscoverTagQuery.parse('sakuga -sketch'),
      );

      expect(
        state.fineCriteriaSummaries(showHanimeBrowse: false),
        [
          '来源: Danbooru',
          '仅视频',
          '横图',
          '高清分辨率优先',
          NsfwFilter.includeNsfw.label,
          '标签: sakuga -sketch',
        ],
      );
      expect(
        state.fineCriteriaSummaries(showHanimeBrowse: true),
        [
          '来源: Danbooru',
          '仅视频',
          '横图',
          NsfwFilter.includeNsfw.label,
          '标签: sakuga -sketch',
        ],
      );

      final tags = DiscoverBrowseState.extractPopularTags([
        _item('1', tags: const ['alpha', 'Original', ' ']),
        _item('2', tags: const ['alpha', 'beta']),
      ]);
      expect(tags.first, 'alpha');
      expect(tags.length, 6);
      expect(
        tags.where((t) => t.toLowerCase() == 'original'),
        hasLength(1),
      );
    });

    test('selectSourceMatched 支持已选频道与 SourceId 多选过滤', () {
      final danbooru = _TestFeedSource(sourceId: SourceId.danbooru);
      final bluesky = _TestFeedSource(sourceId: SourceId.bluesky);
      final danbooruItem = _item('d1', source: SourceId.danbooru);
      final blueskyItem = _item('b1', source: SourceId.bluesky);

      final byChannel = DiscoverBrowseState(
        selectedSources: {DiscoverSourceOption.builtIn(SourceId.bluesky)},
      ).selectSourceMatched(
        ratedItems: [danbooruItem, blueskyItem],
        sources: [danbooru, bluesky],
        itemsForSourceKeys: (keys, _) => [
          if (keys.contains('danbooru')) danbooruItem,
          if (keys.contains('bluesky')) blueskyItem,
        ],
      );
      expect(byChannel.map((e) => e.id), ['b1']);

      final bySourceFilter = const DiscoverBrowseState(
        sourceFilter: {SourceId.danbooru},
      ).selectSourceMatched(
        ratedItems: [danbooruItem, blueskyItem],
        sources: [danbooru, bluesky],
        itemsForSourceKeys: (_, __) => const [],
      );
      expect(bySourceFilter.map((e) => e.id), ['d1']);
    });
  });

  group('DiscoverFeedCoordinator 生命周期与故障隔离', () {
    test('外部传入控制器时 ownsController 为 false 且 dispose 不销毁外部来源', () async {
      final source = _TestFeedSource(
        sourceId: SourceId.danbooru,
        handlers: [
          (_) => FeedPage(items: [_item('1')]),
        ],
      );
      final externalController = FeedController(sources: [source]);
      addTearDown(externalController.dispose);

      final coordinator = DiscoverFeedCoordinator(
        controller: externalController,
      );
      expect(coordinator.ownsController, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.orderFrozen, isTrue);

      coordinator.dispose();
      expect(source.disposeCount, 0);
      expect(externalController.items, hasLength(1));
    });

    test('自有控制器重建与释放时自动 dispose 旧控制器及其订阅源', () async {
      final createdSources = <_TestFeedSource>[];
      final store = SourcesStore.memory(
        initial: const SourcesPreferences(enableDanbooru: true),
      );
      addTearDown(store.dispose);

      final coordinator = DiscoverFeedCoordinator(
        sourcesStore: store,
        controllerFactory: (state, tagOverride) {
          final source = _TestFeedSource(
            sourceId: SourceId.danbooru,
            handlers: [
              (_) => FeedPage(items: [
                    _item('item:${tagOverride ?? "all"}'),
                  ]),
            ],
          );
          createdSources.add(source);
          return FeedController(sources: [source]);
        },
      );
      expect(coordinator.ownsController, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(createdSources, hasLength(1));
      expect(createdSources.first.disposeCount, 0);

      final firstController = coordinator.controller;
      coordinator.applyTagQuery('sakuga');
      await Future<void>.delayed(Duration.zero);

      expect(createdSources, hasLength(2));
      expect(createdSources.first.disposeCount, 1);
      expect(identical(coordinator.controller, firstController), isFalse);
      expect(
        coordinator.controller.items.single.id,
        'item:sakuga',
      );

      coordinator.dispose();
      expect(createdSources.last.disposeCount, 1);
    });

    test('单源失败不影响其他健康来源展示，且可单独重试失败源', () async {
      final fast = _TestFeedSource(
        sourceId: SourceId.danbooru,
        handlers: [
          (_) => FeedPage(items: [_item('healthy-1', day: 2)]),
        ],
      );
      final failing = _TestFeedSource(
        sourceId: SourceId.bluesky,
        handlers: [
          (_) => throw const FeedSourceException('network down'),
          (_) =>
              FeedPage(items: [_item('recovered-2', source: SourceId.bluesky)]),
        ],
      );
      final controller = FeedController(sources: [fast, failing]);
      addTearDown(controller.dispose);

      final coordinator = DiscoverFeedCoordinator(controller: controller);
      addTearDown(coordinator.dispose);
      await Future<void>.delayed(Duration.zero);

      expect(controller.errors.keys, ['bluesky']);
      final projection = coordinator.buildProjection();
      expect(projection.items.map((e) => e.id), ['healthy-1']);

      await controller.retrySource('bluesky');
      expect(controller.errors, isEmpty);
      expect(
        coordinator.buildProjection().items.map((e) => e.id),
        ['healthy-1', 'recovered-2'],
      );
    });
  });

  group('DiscoverFeedCoordinator 暂存刷新状态机与序位冻结投影', () {
    test('顶部刷新直接应用；离开顶部进入 pendingAtTop 并支持应用回顶', () async {
      final secondRefresh = Completer<FeedPage>();
      final thirdRefresh = Completer<FeedPage>();
      final source = _TestFeedSource(
        sourceId: SourceId.danbooru,
        handlers: [
          (_) => FeedPage(items: [_item('old-1', day: 1)], nextCursor: '2'),
          (_) => FeedPage(items: [_item('fresh-2', day: 5)], nextCursor: '2'),
          (_) => secondRefresh.future,
          (_) => thirdRefresh.future,
        ],
      );
      final controller = FeedController(sources: [source]);
      addTearDown(controller.dispose);
      var resetScrollCount = 0;

      final coordinator = DiscoverFeedCoordinator(
        controller: controller,
        onResetScroll: () => resetScrollCount++,
        autoLoadInitial: false,
      );
      addTearDown(coordinator.dispose);

      // 首屏尚未加载完成前跳过刷新。
      expect(
        await coordinator.requestRefresh(isAtTop: () => true),
        DiscoverRefreshOutcome.skipped,
      );

      await coordinator.loadInitial(controller);
      expect(coordinator.orderFrozen, isTrue);
      expect(coordinator.buildProjection().items.map((e) => e.id), ['old-1']);

      // 一直留在顶部：立即应用新页面。
      final immediateOutcome =
          await coordinator.requestRefresh(isAtTop: () => true);
      expect(immediateOutcome, DiscoverRefreshOutcome.appliedImmediately);
      expect(coordinator.refreshPending, isFalse);
      expect(coordinator.buildProjection().items.map((e) => e.id), ['fresh-2']);

      // 发起刷新后用户滚动离开顶部，随后即使回到顶部也不覆盖阅读位置。
      var atTop = true;
      final pendingFuture = coordinator.requestRefresh(isAtTop: () => atTop);
      atTop = false;
      coordinator.handleScrollMetrics(isAtTop: false, extentAfter: 1200);
      atTop = true;
      secondRefresh.complete(
        FeedPage(items: [_item('staged-3', day: 8)]),
      );
      final pendingOutcome = await pendingFuture;
      expect(pendingOutcome, DiscoverRefreshOutcome.pendingAtTop);
      expect(coordinator.refreshPending, isTrue);
      expect(coordinator.stagedContainsNewItem(), isTrue);
      expect(coordinator.buildProjection().items.map((e) => e.id), ['fresh-2']);

      coordinator.applyPendingRefresh();
      expect(coordinator.refreshPending, isFalse);
      expect(resetScrollCount, 1);
      expect(
          coordinator.buildProjection().items.map((e) => e.id), ['staged-3']);

      // 离开顶部且全部源均未返回页面时丢弃暂存刷新并保留现有内容。
      final failFuture = coordinator.requestRefresh(isAtTop: () => false);
      thirdRefresh.completeError(const FeedSourceException('timeout'));
      final discardedOutcome = await failFuture;
      expect(discardedOutcome, DiscoverRefreshOutcome.discardedIncomplete);
      expect(coordinator.refreshPending, isFalse);
      expect(
          coordinator.buildProjection().items.map((e) => e.id), ['staged-3']);
    });

    test('projectFeed 保持首次序位并在分级收紧或条目消失时撤销揭示', () {
      final coordinator = DiscoverFeedCoordinator(
        controller: FeedController(sources: const []),
        autoLoadInitial: false,
      );
      addTearDown(coordinator.dispose);

      final itemA = _item('a', rating: ContentRating.sensitive, day: 3);
      final itemB = _item('b', rating: ContentRating.general, day: 2);
      final first = coordinator.projectFeed([itemA, itemB]);
      expect(first.items.map((e) => e.id), ['a', 'b']);
      expect(first.revokedRevealIds, isEmpty);

      coordinator.revealItem('a');
      coordinator.revealItem('b');
      expect(coordinator.isRevealed('a'), isTrue);
      expect(coordinator.isRevealed('b'), isTrue);

      // 后续排序变化时既有顺序保持 a -> b，新元素 c 追加在末尾；
      // a 分级收紧（sensitive -> adult）触发撤销揭示。
      final tightenedA = _item('a', rating: ContentRating.adult, day: 1);
      final itemC = _item('c', rating: ContentRating.general, day: 10);
      final second = coordinator.projectFeed([itemC, itemB, tightenedA]);
      expect(second.items.map((e) => e.id), ['a', 'b', 'c']);
      expect(second.revokedRevealIds, {'a'});
      expect(coordinator.isRevealed('a'), isFalse);
      expect(coordinator.isRevealed('b'), isTrue);

      // b 从当前投影结果消失后，也必须同步撤销其已揭示状态。
      final third = coordinator.projectFeed([tightenedA, itemC]);
      expect(third.items.map((e) => e.id), ['a', 'c']);
      expect(third.revokedRevealIds, {'b'});
      expect(coordinator.isRevealed('b'), isFalse);
    });

    test('filterCriteria 双向同步与 HanimeBrowseOptions 联动', () async {
      final store = SourcesStore.memory(
        initial: const SourcesPreferences(enableHanime: true),
      );
      addTearDown(store.dispose);
      final criteria = ValueNotifier(const DiscoverFilterCriteria());
      addTearDown(criteria.dispose);
      var resetScrollCount = 0;

      final coordinator = DiscoverFeedCoordinator(
        sourcesStore: store,
        filterCriteria: criteria,
        onResetScroll: () => resetScrollCount++,
        controllerFactory: (state, tagOverride) => FeedController(
          sources: [
            _TestFeedSource(
              sourceId: SourceId.hanime,
              capabilities: defaultCapabilitiesFor(SourceId.hanime),
            ),
          ],
          preserveSingleSourceOrder:
              state.selectedOnlyHanime && !state.hanimeOptions.isUnion,
        ),
      );
      addTearDown(coordinator.dispose);
      await Future<void>.delayed(Duration.zero);

      criteria.value = const DiscoverFilterCriteria(
        sources: {SourceId.hanime},
        nsfwFilter: NsfwFilter.includeNsfw,
      );
      await Future<void>.delayed(Duration.zero);

      expect(coordinator.browseState.explicitlySelectedHanime, isTrue);
      expect(coordinator.showHanimeBrowse, isTrue);
      expect(resetScrollCount, greaterThanOrEqualTo(1));

      coordinator.applyHanimePreset(
        HanimeBrowseOptions(
          sort: HanimeSort.weekly,
          genres: const [HanimeGenre.mmd, HanimeGenre.cg3d],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.showHanimeRankTabs, isTrue);

      coordinator.selectHanimeRankGenre(HanimeGenre.mmd);
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.browseState.activeRankGenre, HanimeGenre.mmd);

      coordinator.clearAllFilters();
      await Future<void>.delayed(Duration.zero);
      expect(criteria.value, const DiscoverFilterCriteria());
      expect(coordinator.browseState, const DiscoverBrowseState());
    });

    test('刷新后首屏作品全被当前分级过滤且仍有下一页时自动补拉避免落入空态', () async {
      final source = _TestFeedSource(
        sourceId: SourceId.danbooru,
        handlers: [
          // 首次加载：返回可见作品
          (_) => FeedPage(items: [_item('initial-sfw')], nextCursor: '2'),
          // 刷新首屏：全部是成人分级，SFW 模式下 0 可见，但仍有下一页
          (_) => FeedPage(
                items: [
                  _item('adult-only', rating: ContentRating.adult),
                ],
                nextCursor: '3',
              ),
          // 自动补拉下一页：命中可见作品
          (_) => FeedPage(items: [_item('backfilled-sfw')], nextCursor: '4'),
        ],
      );
      final controller = FeedController(sources: [source]);
      addTearDown(controller.dispose);
      final coordinator = DiscoverFeedCoordinator(controller: controller);
      addTearDown(coordinator.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(
        coordinator.buildProjection().items.map((e) => e.id),
        ['initial-sfw'],
      );

      final outcome = await coordinator.requestRefresh(isAtTop: () => true);
      expect(outcome, DiscoverRefreshOutcome.appliedImmediately);
      expect(
        coordinator.buildProjection().items.map((e) => e.id),
        ['backfilled-sfw'],
      );
      expect(source.requestedCursors, [null, null, '3']);
    });
  });
}
