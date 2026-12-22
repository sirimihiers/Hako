import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/plugin_work_access.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_test/flutter_test.dart';

void main() {
  const detached = [
    FeedSafetyEvidence(
        itemId: 'shared',
        tags: ['strict'],
        rating: ContentRating.adult,
        hasExplicitAdultRating: true),
  ];
  test('先到的无媒体复核不产生归属或卡片，晚到的同 ID 作品保持最严分级', () async {
    final cards = _Source('cards');
    final reviews = _Source('reviews');
    final controller = FeedController(sources: [cards, reviews]);
    addTearDown(controller.dispose);
    final load = controller.refresh();
    reviews.succeed([], detached: detached);
    await _settle();
    expect(controller.allAllowedItems, isEmpty);
    expect(controller.sourceKeysForItem('shared'), isEmpty);
    cards.succeed([
      _item('shared', tags: ['first'])
    ]);
    await load;
    expect(controller.items, isEmpty);
    expect(controller.sourceKeysForItem('shared'), {'cards'});
    expect(controller.tagsFor(controller.allAllowedItems.single),
        unorderedEquals(['first', 'strict']));
    expect(controller.itemsForSourceKeys({'reviews'}, NsfwFilter.includeNsfw),
        isEmpty);
    expect(
        controller
            .itemsForSourceKeys({'cards'}, NsfwFilter.includeNsfw)
            .single
            .rating,
        ContentRating.adult);
  });

  test('待刷证据立即收紧，不提前授予；取消和部分失败不清除，只有对应来源成功替换才解除', () async {
    final cards = _Source('cards');
    final reviews = _Source('reviews');
    final controller = FeedController(sources: [cards, reviews]);
    addTearDown(controller.dispose);
    final load = controller.refresh();
    cards.succeed([_item('shared')]);
    reviews.succeed([]);
    await load;
    expect(_ids(controller), ['shared']);
    final pending = controller.stageRefresh();
    reviews.succeed([], detached: detached);
    await _settle();
    expect(controller.items, isEmpty);
    expect(controller.itemsFor(NsfwFilter.nsfwOnly), isEmpty);
    expect(
        controller.canDisplayItem(
            controller.allAllowedItems.single, NsfwFilter.nsfwOnly),
        isFalse);
    controller.discardStagedRefresh();
    cards.succeed([]);
    await pending;
    expect(controller.items, isEmpty);
    final partial = controller.stageRefresh();
    cards.succeed([_item('shared')]);
    reviews.fail();
    await partial;
    controller.applyStagedRefresh();
    expect(controller.errors.keys, ['reviews']);
    expect(controller.items, isEmpty);
    final retry = controller.retrySource('reviews');
    reviews.succeed([]);
    await retry;
    expect(_ids(controller), ['shared']);
    expect(cards.cursors, hasLength(3));
  });

  test('取消后迟到的无媒体屏蔽不生效，已接收的永久屏蔽跨刷新保持', () async {
    final source = _Source('rank');
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    final item = _item('shared');
    final evidence = [
      FeedSafetyEvidence(
          itemId: item.id,
          tags: [ContentRules.blockedTags.first],
          rating: ContentRating.general)
    ];
    final start = controller.refresh();
    source.succeed([item]);
    await start;
    final late = controller.stageRefresh();
    controller.discardStagedRefresh();
    source.succeed([], detached: evidence);
    await late;
    expect(_ids(controller), ['shared']);
    final allowed = controller.stageRefresh();
    source.succeed([], detached: evidence);
    await allowed;
    expect(controller.canAccessItem(item), isFalse);
    controller.discardStagedRefresh();
    final another = controller.refresh();
    source.succeed([item]);
    await another;
    expect(controller.allAllowedItems, isEmpty);
    expect(controller.canAccessItem(item), isFalse);
  });

  test('频道独立发布、刷新时保留旧作品，失败后仅补拉该频道', () async {
    final first = _Source('first');
    final slow = _Source('slow');
    final controller = FeedController(sources: [first, slow]);
    addTearDown(controller.dispose);
    final visible = <List<String>>[];
    controller.addListener(() => visible.add(_ids(controller)));

    final initial = controller.refresh();
    expect(controller.refresh(), same(initial));
    first.succeed([_item('first-old', day: 2)]);
    await _settle();
    expect(visible.last, ['first-old']);
    expect(controller.isSourceLoading(first.key), isFalse);
    expect(controller.isSourceLoading(slow.key), isTrue);
    slow.succeed([_item('slow-old')]);
    await initial;

    final refresh = controller.refresh();
    expect(_ids(controller), ['first-old', 'slow-old']);
    first.succeed([_item('first-new', day: 3)]);
    await _settle();
    expect(_ids(controller), ['first-new', 'slow-old']);
    slow.fail();
    await refresh;
    expect(_ids(controller), ['first-new', 'slow-old']);
    expect(controller.errors.keys, [slow.key]);

    final retry = controller.retrySource(slow.key);
    final duplicate = controller.retrySource(slow.key);
    expect(first.cursors, [null, null]);
    expect(slow.cursors, [null, null, null]);
    expect(controller.isSourceLoading(slow.key), isTrue);
    expect(_ids(controller), ['first-new', 'slow-old']);
    slow.succeed([_item('slow-new', day: 4)]);
    await Future.wait([retry, duplicate]);
    expect(controller.errors, isEmpty);
    expect(_ids(controller), ['slow-new', 'first-new']);
  });

  test('部分残缺但不阻断续页：状态降级、保留下一页并继续加载', () async {
    final source = _Source('partial');
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    final initial = controller.refresh();
    source.succeed(
      [_item('first')],
      cursor: 'next',
      availability: FeedAvailability.incomplete,
    );
    await initial;
    expect(controller.errors, isEmpty);
    expect(controller.hasMore, isTrue);
    expect(
      controller.statusForSource(source.key),
      const SourceStatus(
        sourceKey: 'partial',
        health: SourceHealthStatus.degraded,
        hasMore: true,
        itemCount: 1,
      ),
    );

    final more = controller.loadMore();
    expect(source.cursors, [null, 'next']);
    source.succeed([_item('second', day: 2)]);
    await more;
    expect(_ids(controller), ['second', 'first']);
    expect(controller.hasMore, isFalse);
    expect(controller.errors, isEmpty);
  });

  test('partialFailure 保留旧结果并停止续页，重试同一游标恢复', () async {
    final source = _Source('blocked');
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    final initial = controller.refresh();
    source.succeed([_item('first')], cursor: 'next');
    await initial;

    final more = controller.loadMore();
    source.succeed(
      [_item('second', day: 2)],
      cursor: 'after',
      availability: FeedAvailability.incomplete,
      partialFailure: const FeedSourceException('部分结果无法核验'),
    );
    await more;
    expect(_ids(controller), ['second', 'first']);
    expect(controller.errors.keys, [source.key]);
    expect(controller.hasMore, isFalse);
    expect(controller.statusForSource(source.key).errorMessage, '部分结果无法核验');

    final retry = controller.retrySource(source.key);
    expect(source.cursors, [null, 'next', 'next']);
    source.succeed([_item('second', day: 2)]);
    await retry;
    expect(controller.errors, isEmpty);
    expect(_ids(controller), ['second', 'first']);
    expect(controller.hasMore, isFalse);
  });

  test('翻页失败重试使用同一游标，已有内容与健康频道保留', () async {
    final first = _Source('first');
    final second = _Source('second');
    final controller = FeedController(sources: [first, second]);
    addTearDown(controller.dispose);

    final initial = controller.refresh();
    first.succeed([_item('first-page')], cursor: 'next-first');
    second.succeed([_item('second-page')], cursor: 'next-second');
    await initial;

    final more = controller.loadMore();
    final duplicate = controller.loadMore();
    first.fail();
    second.succeed([_item('second-more', day: 3)]);
    await Future.wait([more, duplicate]);
    expect(controller.errors.keys, [first.key]);
    expect(_ids(controller), ['second-more', 'first-page', 'second-page']);
    expect(controller.hasMore, isFalse);

    final retry = controller.retrySource(first.key);
    expect(first.cursors, [null, 'next-first', 'next-first']);
    expect(second.cursors, [null, 'next-second']);
    first.succeed([_item('first-page'), _item('first-more', day: 2)]);
    await retry;
    expect(
      _ids(controller),
      ['second-more', 'first-more', 'first-page', 'second-page'],
    );
  });

  test('刷新盖过未完成的翻页，晚到的翻页和销毁后的结果不回写', () async {
    final source = _Source('source');
    final controller = FeedController(sources: [source]);
    final initial = controller.refresh();
    source.succeed([_item('old')], cursor: 'next');
    await initial;

    final more = controller.loadMore();
    final refresh = controller.refresh();
    expect(source.cursors, [null, 'next', null]);
    source.succeed([_item('fresh')], index: 2);
    await refresh;
    source.succeed([_item('stale')], index: 1);
    await more;
    expect(_ids(controller), ['fresh']);
    expect(controller.hasMore, isFalse);

    final disposed = controller.refresh();
    controller.dispose();
    source.succeed([_item('after-dispose')]);
    await disposed;
    expect(_ids(controller), ['fresh']);
  });

  test('后到永久黑名单移除所有频道版本，刷新也不让已命中的作品复现', () async {
    final first = _Source('first');
    final second = _Source('second');
    final controller = FeedController(sources: [first, second]);
    addTearDown(controller.dispose);
    final firstVersion = _item('shared', tags: ['sky']);

    final initial = controller.refresh();
    first.succeed([firstVersion, _item('safe')]);
    await _settle();
    expect(_ids(controller), ['shared', 'safe']);
    second.succeed([
      _item('shared', tags: ['  PHOTO  '])
    ]);
    await initial;
    expect(_ids(controller), ['safe']);
    expect(controller.itemsForSourceKeys({second.key}, NsfwFilter.sfwOnly), []);
    expect(
      controller.itemsForSourceKeys(
          {first.key}, NsfwFilter.includeNsfw).map((item) => item.id),
      ['safe'],
    );
    expect(controller.canAccessItem(firstVersion), isFalse);

    final refresh = controller.refresh();
    first.succeed([firstVersion]);
    second.succeed([]);
    await refresh;
    expect(controller.allAllowedItems, isEmpty);
  });

  test('自定义标签按频道并集即时隐藏和恢复，保留固定规则与分级偏好', () async {
    final prior = contentBlockPreferences.value;
    contentBlockPreferences.value = const ContentBlockPreferences();
    addTearDown(() => contentBlockPreferences.value = prior);
    final first = _Source('first');
    final second = _Source('second');
    final store = CustomBlockedTagsStore.memory();
    addTearDown(store.dispose);
    final controller = FeedController(
      sources: [first, second],
      rules: const ContentRules(customBlockedTags: {'fixed'}),
      customBlockedTagsStore: store,
    );
    addTearDown(controller.dispose);
    final firstVersion = _item('shared', tags: ['sky']);

    final initial = controller.refresh();
    first.succeed([
      firstVersion,
      _item('fixed', tags: ['fixed'])
    ]);
    second.succeed([
      _item('shared', tags: ['SKY', '重口', 'personal'])
    ]);
    await initial;
    expect(controller.tagsFor(firstVersion), ['sky', '重口', 'personal']);
    expect(_ids(controller), ['shared']);

    final changes = <List<String>>[];
    controller.addListener(() => changes.add(_ids(controller)));
    await store.add('#PERSONAL');
    expect(changes.last, isEmpty);
    expect(controller.itemsForSourceKeys({first.key}, NsfwFilter.sfwOnly), []);
    await store.remove('personal');
    expect(changes.last, ['shared']);

    contentBlockPreferences.value =
        const ContentBlockPreferences(blockHeavy: true);
    expect(changes.last, isEmpty);
    expect(controller.canAccessItem(firstVersion), isTrue);
  });

  test('同作品合并补齐两个投影，刷新移除的元数据不残留', () async {
    final first = _Source('first');
    final second = _Source('second');
    final controller = FeedController(sources: [first, second]);
    addTearDown(controller.dispose);

    const origin = 'https://example.test/original/2';
    const avatar = 'https://img.example.test/icon.png';
    final early = _item('same', author: '', title: 'A');
    final loading = controller.refresh();
    first.succeed([early]);
    await _settle();
    expect(controller.items.single.authorRole, FeedAuthorRole.unknown);
    second.succeed([
      _item(
        'same',
        author: 'Artist',
        role: FeedAuthorRole.artist,
        origin: origin,
        avatar: avatar,
        pages: 4,
        pixivXRestrict: 2,
      ),
    ]);
    await loading;
    expect(controller.items, isEmpty);
    for (final item in [
      controller.allAllowedItems.single,
      for (final key in [first.key, second.key])
        controller.itemsForSourceKeys({key}, NsfwFilter.includeNsfw).single,
    ]) {
      expect(item.displayAuthorName, 'Artist');
      expect(item.authorRole, FeedAuthorRole.artist);
      expect(item.authorAvatarUrl, avatar);
      expect(item.originSourceUrl, origin);
      expect(item.title, 'A');
      expect(item.pixivPageCount, 4);
      expect(item.pageUrl, early.pageUrl);
      expect(item.rating, ContentRating.adult);
    }

    final refresh = controller.refresh();
    first.succeed([early]);
    second.succeed([]);
    await refresh;
    expect(controller.items.single.displayAuthorName, isEmpty);
    expect(controller.items.single.authorAvatarUrl, isNull);
    expect(controller.items.single.originSourceUrl, isNull);
    expect(controller.items.single.pixivPageCount, isNull);
  });

  test('翻页重复仅补同作品缺失字段，未知身份和不同作者不借头像', () async {
    const avatar = 'https://img.example.test/icon.png';
    final unknown = _item('same', author: '');
    final anonymous = _item('same', author: '', avatar: avatar);
    final first = _item('same', author: 'A');
    final other = _item('same', author: 'B', avatar: avatar);
    final elsewhere = _item('same', author: 'A', avatar: avatar,
        page: 'https://second.example.test/same');
    expect(unknown.fillMissingMetadata(anonymous).authorAvatarUrl, isNull);
    expect(first.fillMissingMetadata(other).authorAvatarUrl, isNull);
    expect(first.fillMissingMetadata(elsewhere), same(first));

    final source = _Source('only');
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    final loading = controller.refresh();
    source.succeed([first], cursor: 'next');
    await loading;
    final more = controller.loadMore();
    source.succeed([_item('same', author: 'A', avatar: avatar)]);
    await more;
    expect(controller.items.single.authorAvatarUrl, avatar);
    expect(controller.itemsForSourceKeys({source.key}, NsfwFilter.sfwOnly)
        .single.authorAvatarUrl, avatar);
  });

  test('后到的成人分级覆盖早到版本，保留各频道自己的展示信息', () async {
    final first = _Source('first');
    final second = _Source('second');
    final controller = FeedController(sources: [first, second]);
    addTearDown(controller.dispose);

    final loading = controller.refresh();
    final early = _item('shared', author: 'early');
    first.succeed([early]);
    await _settle();
    expect(controller.items.single.rating, ContentRating.general);
    expect(controller.canDisplayItem(early, NsfwFilter.sfwOnly), isTrue);

    second.succeed([
      _item('shared', author: 'late', pixivXRestrict: 2),
    ]);
    await loading;
    expect(controller.items, isEmpty);
    expect(controller.canDisplayItem(early, NsfwFilter.sfwOnly), isFalse);
    expect(controller.canDisplayItem(early, NsfwFilter.includeNsfw), isTrue);
    expect(controller.itemWithCurrentRating(early).rating, ContentRating.adult);
    expect(controller.itemsFor(NsfwFilter.nsfwOnly), isEmpty);
    expect(controller.allAllowedItems.single.rating, ContentRating.adult);
    expect(controller.allAllowedItems.single.pixivXRestrict, 2);
    expect(controller.allAllowedItems.single.authorName, 'early');
    final sourceItems = controller.itemsForSourceKeys(
      {second.key},
      NsfwFilter.includeNsfw,
    );
    expect(sourceItems.single.authorName, 'late');
    expect(sourceItems.single.rating, ContentRating.adult);
  });

  test('磁盘屏蔽词完成读取前隐藏结果，缺失文件完成后通知并显示', () async {
    final dir = await Directory.systemTemp.createTemp('hako-blocked-tags-');
    addTearDown(() => dir.delete(recursive: true));
    final resolvedFile = Completer<File>();
    final store =
        CustomBlockedTagsStore(resolveFile: () => resolvedFile.future);
    addTearDown(store.dispose);
    final source = _Source('source');
    final controller = FeedController(
      sources: [source],
      customBlockedTagsStore: store,
    );
    addTearDown(controller.dispose);

    final loading = store.load();
    expect(store.load(), same(loading));
    final refresh = controller.refresh();
    source.succeed([_item('ready')]);
    await refresh;
    expect(store.loaded, isFalse);
    expect(controller.items, isEmpty);

    final visible = <List<String>>[];
    controller.addListener(() => visible.add(_ids(controller)));
    resolvedFile.complete(File('${dir.path}/missing.json'));
    await loading;
    expect(store.loaded, isTrue);
    expect(visible.last, ['ready']);
  });

  test('dispose() 统一调用每个来源的 dispose()，且 statusForSource 精确反映运行状态',
      () async {
    final source = _Source('alpha');
    final controller = FeedController(sources: [source]);

    expect(
      controller.statusForSource('alpha'),
      const SourceStatus(
        sourceKey: 'alpha',
        health: SourceHealthStatus.idle,
      ),
    );
    expect(
      controller.statusForSource('unknown').health,
      SourceHealthStatus.idle,
    );

    final firstLoad = controller.refresh();
    expect(
      controller.statusForSource('alpha'),
      const SourceStatus(
        sourceKey: 'alpha',
        health: SourceHealthStatus.loading,
        isLoading: true,
      ),
    );

    source.succeed([_item('a1')], cursor: 'next');
    await firstLoad;
    expect(
      controller.statusForSource('alpha'),
      const SourceStatus(
        sourceKey: 'alpha',
        health: SourceHealthStatus.healthy,
        hasMore: true,
        itemCount: 1,
      ),
    );

    final partial = controller.refresh();
    source.succeed(
      [_item('a2')],
      availability: FeedAvailability.incomplete,
    );
    await partial;
    expect(
      controller.statusForSource('alpha'),
      const SourceStatus(
        sourceKey: 'alpha',
        health: SourceHealthStatus.degraded,
        itemCount: 1,
      ),
    );

    final authFail = controller.refresh();
    source.failWith(const FeedSourceException('expired', httpStatus: 401));
    await authFail;
    expect(
      controller.statusForSource('alpha'),
      const SourceStatus(
        sourceKey: 'alpha',
        health: SourceHealthStatus.authRequired,
        itemCount: 1,
        failureKind: FeedFailureKind.authExpired,
        httpStatus: 401,
        errorMessage: 'expired',
        retryable: false,
      ),
    );

    final unconfigured = controller.refresh();
    source.failWith(const FeedSourceException('missing', notConfigured: true));
    await unconfigured;
    expect(
      controller.statusForSource('alpha'),
      const SourceStatus(
        sourceKey: 'alpha',
        health: SourceHealthStatus.unconfigured,
        itemCount: 1,
        failureKind: FeedFailureKind.notConfigured,
        errorMessage: 'missing',
        retryable: false,
      ),
    );

    expect(source.disposed, isFalse);
    controller.dispose();
    expect(source.disposed, isTrue);
  });

  test('来源抛出未知异常时使用固定脱敏文案，超时归类为 timeout', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    final source = _Source('alpha');
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);

    final timeout = controller.refresh();
    source.failRaw(TimeoutException(injected));
    await timeout;
    final timeoutStatus = controller.statusForSource('alpha');
    expect(timeoutStatus.failureKind, FeedFailureKind.timeout);
    expect(timeoutStatus.errorMessage, '自定义 连接超时，请稍后重试。');
    expect(timeoutStatus.errorMessage, isNot(contains('127.0.0.1')));
    expect(
      timeoutStatus.errorMessage,
      isNot(contains('private-contract-token')),
    );

    final unknown = controller.refresh();
    source.failRaw(StateError(injected));
    await unknown;
    final unknownStatus = controller.statusForSource('alpha');
    expect(unknownStatus.errorMessage, '自定义 读取失败，请稍后重试。');
    expect(unknownStatus.errorMessage, isNot(contains('127.0.0.1')));
    expect(
      unknownStatus.errorMessage,
      isNot(contains('private-contract-token')),
    );
  });

  test('控制器跨页、跨频道与内置源去重时同步收紧原图与插件下载许可', () async {
    FeedItem pluginVideo(String id, {required bool allowSave}) => FeedItem(
          id: id,
          source: SourceId.custom,
          kind: MediaKind.video,
          rating: ContentRating.general,
          hasVerifiedOriginal: allowSave,
          mediaUrl: 'https://video.example/clip.mp4',
          pageUrl: 'https://video.example/posts/1',
          authorName: '画师',
          tags: const ['sky'],
          publishedAt: DateTime(2026, 1, 1),
          pluginAccess: _StubPluginAccess(
            workId: id,
            canSaveLocally: allowSave,
            canBookmark: allowSave,
          ),
        );

    // 1. 同一插件源跨页重复（先允许、后禁下 & 先禁下、后允许）
    for (final firstAllowed in [true, false]) {
      final paged = _Source('plugin:paged');
      final controller = FeedController(sources: [paged]);
      addTearDown(controller.dispose);
      final refresh = controller.refresh();
      paged.succeed(
        [pluginVideo('plugin:org.example:v:1', allowSave: firstAllowed)],
        cursor: 'p2',
      );
      await refresh;
      final more = controller.loadMore();
      paged.succeed(
        [pluginVideo('plugin:org.example:v:1', allowSave: !firstAllowed)],
      );
      await more;
      final merged = controller.items.single;
      expect(merged.hasVerifiedOriginal, isFalse);
      expect(merged.pluginAccess?.canSaveLocally, isFalse);
      expect(merged.pluginAccess?.canBookmark, isFalse);
    }

    // 2. 跨频道重复（先允许、后禁下 & 先禁下、后允许）
    for (final firstAllowed in [true, false]) {
      final chA = _Source('plugin:chA');
      final chB = _Source('plugin:chB');
      final controller = FeedController(sources: [chA, chB]);
      addTearDown(controller.dispose);
      final refresh = controller.refresh();
      chA.succeed(
        [pluginVideo('plugin:org.example:v:2', allowSave: firstAllowed)],
      );
      chB.succeed(
        [pluginVideo('plugin:org.example:v:2', allowSave: !firstAllowed)],
      );
      await refresh;
      final merged = controller.items.single;
      expect(merged.hasVerifiedOriginal, isFalse);
      expect(merged.pluginAccess?.canSaveLocally, isFalse);
    }

    // 3. 内置 Danbooru 同页重复记录
    final builtin = _Source('danbooru');
    final controller = FeedController(sources: [builtin]);
    addTearDown(controller.dispose);
    final refresh = controller.refresh();
    builtin.succeed([
      FeedItem(
        id: 'danbooru:42',
        source: SourceId.danbooru,
        kind: MediaKind.image,
        rating: ContentRating.general,
        hasVerifiedOriginal: true,
        mediaUrl: 'https://cdn.donmai.us/original/42.png',
        pageUrl: 'https://danbooru.donmai.us/posts/42',
        authorName: 'artist',
        tags: const ['sky'],
        publishedAt: DateTime(2026, 1, 1),
      ),
      FeedItem(
        id: 'danbooru:42',
        source: SourceId.danbooru,
        kind: MediaKind.image,
        rating: ContentRating.general,
        hasVerifiedOriginal: false,
        mediaUrl: 'https://cdn.donmai.us/sample/42.jpg',
        pageUrl: 'https://danbooru.donmai.us/posts/42',
        authorName: 'artist',
        tags: const ['sky'],
        publishedAt: DateTime(2026, 1, 1),
      ),
    ]);
    await refresh;
    expect(controller.items.single.hasVerifiedOriginal, isFalse);
  });
}

final class _StubPluginAccess implements PluginWorkAccess {
  _StubPluginAccess({
    required this.workId,
    required this.canSaveLocally,
    required this.canBookmark,
  });

  @override
  bool get active => true;
  @override
  final String workId;
  @override
  List<String> get detailTags => const [];
  @override
  String? originalImageUrl(String handle) => null;
  @override
  Future<void> verifyVideoDownload() async {}
  @override
  http.Client openVideoClient() => http.Client();
  @override
  final bool canBookmark;
  @override
  final bool canSaveLocally;
  @override
  String? get reusableMediaUrl => 'https://video.example/clip.mp4';
  @override
  String? get reusablePreviewUrl => null;
  @override
  Object get cacheScope => this;
  @override
  bool get hasGallery => false;
  @override
  Future<Uint8List> readImage(String handle, bool Function() stillNeeded) =>
      Future.error(UnimplementedError());
  @override
  Future<List<String>> gallery(bool Function() stillNeeded) =>
      Future.error(UnimplementedError());
}

List<String> _ids(FeedController controller) =>
    controller.allAllowedItems.map((item) => item.id).toList();

Future<void> _settle() => Future<void>.delayed(Duration.zero);

FeedItem _item(
  String id, {
  int day = 1,
  List<String> tags = const [],
  String? author,
  FeedAuthorRole? role,
  String? page,
  String? origin,
  String? avatar,
  String? title,
  int? pages,
  int? pixivXRestrict,
}) {
  return FeedItem(
    id: id,
    source: SourceId.custom,
    kind: MediaKind.image,
    rating: ContentRating.general,
    mediaUrl: 'https://example.com/$id.jpg',
    pageUrl: page ?? 'https://example.com/$id',
    authorName: author ?? id,
    authorRole: role,
    originSourceUrl: origin,
    authorAvatarUrl: avatar,
    title: title,
    pixivPageCount: pages,
    tags: tags,
    publishedAt: DateTime(2026, 1, day),
    pixivXRestrict: pixivXRestrict,
  );
}

class _Source extends FeedSource {
  _Source(this.key);

  @override
  final String key;

  @override
  SourceId get id => SourceId.custom;

  final cursors = <String?>[];
  final _requests = <Completer<FeedPage>>[];
  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }

  @override
  Future<FeedPage> fetchPage({String? cursor}) {
    cursors.add(cursor);
    final completion = Completer<FeedPage>();
    _requests.add(completion);
    return completion.future;
  }

  void succeed(
    List<FeedItem> items, {
    String? cursor,
    int? index,
    List<FeedSafetyEvidence> detached = const [],
    FeedAvailability? availability,
    FeedSourceException? partialFailure,
  }) {
    _requests[index ?? _requests.length - 1].complete(
      FeedPage(
        items: items,
        nextCursor: cursor,
        availability: availability,
        partialFailure: partialFailure,
        detachedEvidence: detached,
      ),
    );
  }

  void fail() => failWith(const FeedSourceException('请求失败'));

  void failWith(FeedSourceException error) {
    _requests.last.completeError(error);
  }

  void failRaw(Object error) {
    _requests.last.completeError(error);
  }
}
