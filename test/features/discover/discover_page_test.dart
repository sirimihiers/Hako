import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/features/discover/channel_source_menu.dart';
import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/widgets/discover_tag_bar.dart';
import 'package:hako/features/discover/state/discover_feed_coordinator.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/feed_original_image.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/channel_filter_popup.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/filters/tag_chip.dart';
import 'package:hako/shared/media/media_thumbnail.dart';

FeedItem _item({
  required String author,
  SourceId source = SourceId.bluesky,
  String? sourceLabelOverride,
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['anime'],
  MediaKind kind = MediaKind.image,
}) {
  return FeedItem(
    id: 'test:$author',
    source: source,
    sourceLabelOverride: sourceLabelOverride,
    kind: kind,
    rating: rating,
    hasExplicitAdultRating: rating == ContentRating.adult,
    mediaUrl: kind == MediaKind.video
        ? 'https://video.example.test/$author.m3u8'
        : 'https://cdn.example.test/$author.jpg',
    pageUrl: 'https://example.test/$author',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 8),
  );
}

/// 同一 Pixiv 作品在不同频道的记录：同 id，标签可能因频道附带翻译而不同。
FeedItem _sharedPixivItem({
  required String author,
  required String sourceLabel,
  required List<String> tags,
}) {
  return FeedItem(
    id: 'pixiv:701',
    source: SourceId.custom,
    sourceLabelOverride: sourceLabel,
    kind: MediaKind.image,
    rating: ContentRating.general,
    mediaUrl: 'https://i.pximg.net/701.jpg',
    pageUrl: 'https://www.pixiv.net/artworks/701',
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 9, 3),
  );
}

/// 直接返回固定条目的假来源，测试界面时不走网络。
class _FakeSource extends FeedSource {
  _FakeSource(this.items);

  final List<FeedItem> items;

  @override
  SourceId get id => SourceId.bluesky;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

class _KeyedFakeSource extends FeedSource {
  _KeyedFakeSource({
    required this.sourceId,
    required this.sourceKey,
    required this.items,
  });

  final SourceId sourceId;
  final String sourceKey;
  final List<FeedItem> items;

  @override
  SourceId get id => sourceId;

  @override
  String get key => sourceKey;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

/// 由测试决定何时返回的来源，用于验证同 id 条目跨频道的到达顺序。
class _ControlledKeyedFakeSource extends FeedSource {
  _ControlledKeyedFakeSource({
    required this.sourceId,
    required this.sourceKey,
  });

  final SourceId sourceId;
  final String sourceKey;
  final Completer<FeedPage> _page = Completer<FeedPage>();

  void complete(List<FeedItem> items) {
    if (!_page.isCompleted) _page.complete(FeedPage(items: items));
  }

  @override
  SourceId get id => sourceId;

  @override
  String get key => sourceKey;

  @override
  Future<FeedPage> fetchPage({String? cursor}) => _page.future;
}

typedef _StubHttpHandler = Future<(int statusCode, String body)> Function(
  Uri uri,
);

class _StubHttpClient implements HttpClient {
  _StubHttpClient(this.handler);

  final _StubHttpHandler handler;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _StubHttpClientRequest(url, handler);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHttpClientRequest implements HttpClientRequest {
  _StubHttpClientRequest(this.uri, this.handler);

  @override
  final Uri uri;
  final _StubHttpHandler handler;
  final _FakeHttpHeaders _headers = _FakeHttpHeaders();

  @override
  HttpHeaders get headers => _headers;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  int contentLength = -1;

  @override
  bool persistentConnection = true;

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  Future<HttpClientResponse> close() async {
    final (status, body) = await handler(uri);
    return _StubHttpClientResponse(status, body);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _StubHttpClientResponse(this.statusCode, String body)
      : _bytes = utf8.encode(body);

  @override
  final int statusCode;
  final List<int> _bytes;
  final _FakeHttpHeaders _headers = _FakeHttpHeaders();

  @override
  int get contentLength => _bytes.length;

  @override
  HttpHeaders get headers => _headers;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'ERR';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_bytes).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {}

  @override
  String? value(String name) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 放大测试画布，让多频道条目同屏可见，避免 sliver 未构建导致断言漏判。
void _useLargeSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('D2 榜单页：最早切日榜按站序展示，退出恢复排序', (tester) async {
    _useLargeSurface(tester);
    final store = SourcesStore.memory(
        initial: const SourcesPreferences(enableDanbooru: true));
    addTearDown(store.dispose);
    final criteria = ValueNotifier(
        const DiscoverFilterCriteria(sortOrder: FeedSortOrder.oldest));
    addTearDown(criteria.dispose);
    final requests = <Uri>[];
    Iterable<String> names() => tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .where((name) => name.startsWith('画师'));
    DiscoverTagBar tagBar() =>
        tester.widget<DiscoverTagBar>(find.byType(DiscoverTagBar));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(MaterialApp(
          home: DiscoverPage(sourcesStore: store, filterCriteria: criteria)));
      await tester.pumpAndSettle();
      expect(tagBar().filterActive, isTrue);
      expect(names(), ['画师1', '画师2', '画师3']);
      requests.clear();
      await tap(find.byType(ChannelSourceSummary));
      await tap(find.descendant(
          of: find.byType(ChannelSourceMenu), matching: find.text('Danbooru')));
      await tap(find.text('日榜'));
      expect(requests, isEmpty);
      await tap(find.text('完成'));
      expect(requests.single.path, '/explore/posts/popular.json');
      expect(names(), ['画师2', '画师1', '画师3']);
      expect(tagBar().filterActive, isFalse);
      expect(tagBar().allowLocalSort, isFalse);
      expect(find.text('最早优先'), findsNothing);
      await tap(find.byTooltip('画幅'));
      expect(find.text('排序 · 已加载作品'), findsNothing);
      await tap(find.text('完成'));
      requests.clear();
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(find.textContaining('当前榜单中没有匹配作品'), findsOneWidget);
      await tap(find.byTooltip('清空标签'));
      expect(names(), ['画师2', '画师1', '画师3']);
      await tap(find.byType(ChannelSourceSummary));
      await tap(find.descendant(
          of: find.byType(ChannelSourceMenu), matching: find.text('全部来源')));
      await tap(find.text('完成'));
      expect(tagBar().filterActive, isTrue);
      expect(tagBar().allowLocalSort, isTrue);
      expect(names(), ['画师1', '画师2', '画师3']);
      expect(criteria.value.sortOrder, FeedSortOrder.oldest);
    },
        createHttpClient: (_) => _StubHttpClient((uri) async {
              if (uri.host != 'danbooru.donmai.us') return (404, '');
              requests.add(uri);
              return (
                200,
                jsonEncode([
                  for (final id in [2, 1, 3])
                    {
                      'id': id,
                      'tag_string_artist': '画师$id',
                      'tag_string': 'sky',
                      'file_url': 'https://cdn.donmai.us/data/$id.jpg',
                      'file_ext': 'jpg',
                      'rating': 'g',
                      'created_at': '2026-01-0${id}T12:00:00Z',
                    }
                ])
              );
            }));
  });

  test('仅启用 Pixiv 榜单时，全部或显式含标签搜索从无词切到正向才新增全站请求', () async {
    final requested = <Uri>[];
    await HttpOverrides.runZoned(() async {
      final store = SourcesStore.memory(
          initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=fixture',
        enablePixivRanking: true,
      ));
      addTearDown(store.dispose);
      final coordinator =
          DiscoverFeedCoordinator(sourcesStore: store, autoLoadInitial: false);
      addTearDown(coordinator.dispose);
      final daily = DiscoverSourceOption.pixivRanking();
      expect(coordinator.controller.sources.single.key, daily.key);
      expect(coordinator.onlyRankings, isFalse);
      await coordinator.loadInitial(coordinator.controller);
      for (final explicit in [false, true]) {
        if (explicit) {
          coordinator.applySourcePickerSelection(
              sources: {daily, DiscoverSourceOption.pixivTagSearch()},
              hanimeOptions: defaultHanimeBrowseOptions);
          await coordinator.controller.refresh();
        }
        expect(coordinator.onlyRankings, isFalse);
        expect(coordinator.controller.sources.single.key, daily.key);
        requested.clear();
        coordinator.applyTagQuery('sky -rain');
        await coordinator.controller.refresh();
        expect(coordinator.controller.sources.map((s) => s.key),
            unorderedEquals([daily.key, 'pixiv:tag_search:空']));
        expect(requested.where((uri) => uri.path.startsWith('/ajax/search/')),
            hasLength(1));
        expect(
            requested
                .where((uri) => uri.path == '/ranking.php')
                .single
                .queryParameters
                .containsKey('word'),
            isFalse);
        requested.clear();
        coordinator.applyTagQuery('-rain');
        await coordinator.controller.refresh();
        expect(coordinator.controller.sources.single.key, daily.key);
        expect(requested.where((uri) => uri.path.startsWith('/ajax/search/')),
            isEmpty);
      }
      coordinator.applySourcePickerSelection(
          sources: {daily}, hanimeOptions: defaultHanimeBrowseOptions);
      await coordinator.controller.refresh();
      requested.clear();
      coordinator.applyTagQuery('private');
      expect(coordinator.onlyRankings, isTrue);
      expect(coordinator.controller.sources.single.key, daily.key);
      expect(requested, isEmpty);
    },
        createHttpClient: (_) => _StubHttpClient((uri) async {
              requested.add(uri);
              return (
                200,
                uri.path == '/ranking.php'
                    ? '{"contents":[]}'
                    : '{"body":{"illustManga":{"data":[]}}}'
              );
            }));
  });

  test('榜单 403 不回退；已停用或过期的显式范围不外发榜内词', () async {
    final requests = <Uri>[];
    await HttpOverrides.runZoned(() async {
      final store = SourcesStore.memory(
          initial: const SourcesPreferences(
              enableDanbooru: true,
              pixivCookie: 'PHPSESSID=fixture',
              enablePixivRanking: true));
      addTearDown(store.dispose);
      final coordinator =
          DiscoverFeedCoordinator(sourcesStore: store, autoLoadInitial: false);
      addTearDown(coordinator.dispose);
      final rank =
          DiscoverSourceOption.forBooruRanking(store.prefs.booruRankings.first);
      coordinator.toggleSelectedSource(rank);
      await coordinator.controller.refresh();
      expect(requests.single.path, '/explore/posts/popular.json');
      expect(coordinator.controller.errors[rank.key]?.httpStatus, 403);
      requests.clear();
      coordinator.applyTagQuery('within_rank');
      await store.update(store.prefs.copyWith(enableDanbooru: false));
      await coordinator.controller.refresh();
      expect(coordinator.controller.sources, isEmpty);
      expect(coordinator.browseState.selectedSources, {rank});
      final disabled = DiscoverSourceOption.builtIn(SourceId.hanime);
      coordinator.applySourcePickerSelection(
          sources: {disabled},
          hanimeOptions: HanimeBrowseOptions.all(sort: HanimeSort.daily));
      await coordinator.controller.refresh();
      expect(coordinator.browseState.selectedSources, {disabled});
      expect(coordinator.controller.sources, isEmpty);
      expect(requests, isEmpty);
    },
        createHttpClient: (_) => _StubHttpClient((uri) async {
              requests.add(uri);
              return (403, '');
            }));
  });

  test('在线来源屏蔽独立生效，关闭后无需重新请求即可恢复条目', () async {
    final initial = contentBlockPreferences.value;
    addTearDown(() => contentBlockPreferences.value = initial);
    contentBlockPreferences.value = const ContentBlockPreferences();

    final controller = FeedController(sources: [
      _FakeSource([
        _item(author: '普通'),
        _item(author: '重口', tags: const ['重口']),
        _item(author: '猎奇', tags: const ['guro']),
      ]),
    ]);
    addTearDown(controller.dispose);
    await controller.refresh();

    var notifications = 0;
    controller.addListener(() => notifications++);
    contentBlockPreferences.value = const ContentBlockPreferences(
      blockHeavy: true,
    );
    expect(controller.items.map((item) => item.authorName),
        unorderedEquals(['普通', '猎奇']));

    contentBlockPreferences.value = const ContentBlockPreferences(
      blockGuro: true,
    );
    expect(controller.allAllowedItems.map((item) => item.authorName),
        unorderedEquals(['普通', '重口']));
    expect(
      controller.itemsForSourceKeys(
          {'bluesky'}, NsfwFilter.sfwOnly).map((item) => item.authorName),
      unorderedEquals(['普通', '重口']),
    );

    contentBlockPreferences.value = const ContentBlockPreferences();
    expect(controller.items, hasLength(3));
    expect(notifications, 3);
  });

  testWidgets('普通内容可见，成人和黑名单内容不显示', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(author: 'artist-general'),
          _item(author: 'artist-adult', rating: ContentRating.adult),
          _item(author: 'artist-blocked', tags: const ['loli']),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('artist-general').last, findsOneWidget);
    expect(find.text('artist-adult'), findsNothing);
    expect(find.text('artist-blocked'), findsNothing);
  });

  testWidgets('敏感内容默认模糊，点一下才显示', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(author: 'artist-sensitive', rating: ContentRating.sensitive),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ImageFiltered), findsOneWidget);

    await tester.tap(find.text('artist-sensitive'));
    await tester.pumpAndSettle();

    expect(find.byType(ImageFiltered), findsNothing);
  });

  testWidgets('点开普通内容显示来源和作者', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([_item(author: 'artist-general')])
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-general'));
    await tester.pumpAndSettle();

    expect(find.text('Bluesky').last, findsOneWidget);
    expect(find.text('artist-general').last, findsOneWidget);
  });

  testWidgets('Android 瀑布流按实际像素解码，详情复用相同的缩略图提供器', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final item = FeedItem(
      id: 'fixture:sharp',
      source: SourceId.bluesky,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://cdn.example.test/detail.png',
      thumbnailUrl: 'https://cdn.example.test/preview.png',
      pageUrl: 'https://example.test/post',
      authorName: 'offline-sharp-fixture',
      tags: const ['landscape'],
      publishedAt: DateTime.utc(2026),
      width: 1200,
      height: 1000,
    );
    final controller = FeedController(sources: [
      _FakeSource([item])
    ]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: DiscoverPage(controller: controller),
    ));
    await tester.pumpAndSettle();
    final view = tester.widget<MediaThumbnail>(find.byType(MediaThumbnail));
    final provider = view.image! as ResizeImage;
    expect((provider.imageProvider as FeedOriginalImage).url, item.mediaUrl);
    final fallback = view.fallbackImage! as ResizeImage;
    expect((fallback.imageProvider as NetworkImage).url, item.thumbnailUrl);
    expect(provider.width, greaterThanOrEqualTo(512));
    expect(provider.width, lessThanOrEqualTo(768));

    await tester.tap(find.text(item.authorName));
    await tester.pumpAndSettle();

    final detail =
        tester.widget<ProgressiveFeedImage>(find.byType(ProgressiveFeedImage));
    // Flutter test networking deliberately fails both files here: details still
    // receives the card's fallback, while the focused provider test paints it.
    expect(detail.placeholder, anyOf(same(provider), same(fallback)));
    expect((detail.image as FeedOriginalImage).url, item.mediaUrl);
  });

  testWidgets('视频条目的详情里有播放按钮，点了把这条视频交给播放', (tester) async {
    final played = <FeedItem>[];
    final controller = FeedController(
      sources: [
        _FakeSource([_item(author: 'artist-video', kind: MediaKind.video)])
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(controller: controller, onPlayVideo: played.add),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-video'));
    await tester.pumpAndSettle();
    expect(played, isEmpty, reason: '点卡片只打开详情，不直接播放');

    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();

    expect(
        played.single.mediaUrl, 'https://video.example.test/artist-video.m3u8');
    // 详情面板已经收起。
    expect(find.text('Bluesky'), findsNothing);
  });

  testWidgets('图片条目的详情里没有播放按钮', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([_item(author: 'artist-image')])
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-image'));
    await tester.pumpAndSettle();

    expect(find.text('Bluesky'), findsOneWidget);
    expect(find.text('播放'), findsNothing);
  });

  testWidgets('敏感的视频先要点开去掉模糊，之后才能进详情播放', (tester) async {
    final played = <FeedItem>[];
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(
            author: 'artist-sensitive-video',
            kind: MediaKind.video,
            rating: ContentRating.sensitive,
          ),
        ])
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(controller: controller, onPlayVideo: played.add),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-sensitive-video'));
    await tester.pumpAndSettle();
    expect(find.text('播放'), findsNothing, reason: '第一次点只是去掉模糊');

    await tester.tap(find.text('artist-sensitive-video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();

    expect(played, hasLength(1));
  });

  testWidgets('没有配置来源时提示去配置', (tester) async {
    final controller = FeedController(
      sources: [BlueskyFeedSource(handles: const [])],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('来源还没有配置'), findsOneWidget);
  });

  testWidgets('没有启用任何来源时显示空状态，并可以跳到网页页', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: FeedController(sources: const []),
          onOpenBrowser: () => opened++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('发现页暂时没有启用的来源'), findsOneWidget);

    await tester.tap(find.text('打开网页'));
    expect(opened, 1);
  });

  for (final brightness in Brightness.values) {
    testWidgets('320dp 160% $brightness 长标签、键盘激活、筛选按钮与横屏空态', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const longTag = 'this_is_an_unusually_long_source_tag_without_spaces';
      final controller = FeedController(sources: [
        _FakeSource([
          _item(author: 'sample', tags: ['x', longTag])
        ]),
      ]);
      addTearDown(controller.dispose);
      final criteria = ValueNotifier(const DiscoverFilterCriteria(
        sources: {SourceId.bluesky},
        tagQuery: longTag,
      ));
      addTearDown(criteria.dispose);
      Widget app(Widget page) => MaterialApp(
            theme: HakoTheme.build(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: page,
          );
      await tester.pumpWidget(
          app(DiscoverPage(controller: controller, filterCriteria: criteria)));
      await tester.pumpAndSettle();
      final active = find.byType(ActiveFilterChip);
      final quick = find.byType(TagChip).first;
      final clear = find.widgetWithText(TextButton, '清空精细筛选');
      final panel = find.byKey(const ValueKey('discover-filter'));
      for (final target in [
        active,
        quick,
        clear,
        panel,
        find.byType(ChannelSourceSummary)
      ]) {
        expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(44));
      }
      final label = tester.widget<Text>(find.text('含 $longTag'));
      expect(label.overflow, TextOverflow.ellipsis);
      Focus.of(tester.element(find.text('含 $longTag'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(active, findsNothing);
      await tester.longPress(find.text('#x'));
      await tester.pumpAndSettle();
      expect(find.text('排除 -x'), findsOneWidget);
      await tester.tap(panel);
      await tester.pumpAndSettle();
      expect(find.text('画幅与排序'), findsOneWidget);
      expect(find.text('完成').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('画幅与排序'), findsNothing);
      expect(tester.takeException(), isNull);

      final empty = FeedController(sources: const []);
      addTearDown(empty.dispose);
      var opens = 0;
      tester.view.physicalSize = const Size(760, 320);
      await tester.pumpWidget(app(DiscoverPage(
          key: const Key('empty'),
          controller: empty,
          onOpenSources: () => opens++)));
      await tester.pumpAndSettle();
      final setup = find.text('配置订阅源');
      await tester.ensureVisible(setup);
      await tester.pumpAndSettle();
      await tester.tap(setup);
      expect(opens, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('顶部媒体条直接切换图片、视频和全部，旧气泡与范围提示不再出现', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(author: 'artist-pic', kind: MediaKind.image),
          _item(author: 'artist-vid', kind: MediaKind.video),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ChannelFilterBubble), findsNothing);
    expect(find.byIcon(Icons.tag_rounded), findsNothing);
    expect(find.textContaining('范围：'), findsNothing);
    expect(find.text('在当前频道筛选标签'), findsOneWidget);
    expect(find.byType(ChannelMediaFilterBar), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('artist-pic'), findsOneWidget);
    expect(find.text('artist-vid'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('channel-kind-image')));
    await tester.pumpAndSettle();
    expect(find.text('图片'), findsOneWidget);
    expect(find.text('artist-pic'), findsOneWidget);
    expect(find.text('artist-vid'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('channel-kind-video')));
    await tester.pumpAndSettle();
    expect(find.text('视频'), findsOneWidget);
    expect(find.text('artist-pic'), findsNothing);
    expect(find.text('artist-vid'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('channel-kind-all')));
    await tester.pumpAndSettle();
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('artist-pic'), findsOneWidget);
    expect(find.text('artist-vid'), findsOneWidget);
  });

  testWidgets('发现页滚过筛选条后轻回不浮出顶部条，左下角气泡循环筛选并在回顶后隐藏', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = FeedController(
      sources: [
        _FakeSource([
          for (var i = 0; i < 24; i++)
            _item(
              author: 'artist-$i',
              kind: i.isEven ? MediaKind.image : MediaKind.video,
            ),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ChannelFilterBubble), findsNothing);
    final list = find.byType(CustomScrollView);
    final scroll = tester.widget<CustomScrollView>(list).controller!;
    await tester.timedDrag(
        list, const Offset(0, -420), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(300));
    expect(
        find.byKey(const ValueKey('channel-kind-image')).hitTestable(),
        findsNothing);
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.byType(ChannelFilterBubble)).dx, 14);

    // 轻微回滑不再重新浮出顶部筛选条
    await tester.timedDrag(
        list, const Offset(0, 32), const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('channel-kind-image')).hitTestable(),
        findsNothing);
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);

    await tester.tap(find.byType(ChannelFilterBubble));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
            .selected,
        MediaKind.image);

    // 再次滚过顶部筛选条后点按气泡，继续从「图片」切到「视频」
    await tester.timedDrag(
        list, const Offset(0, -420), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);
    await tester.tap(find.byType(ChannelFilterBubble));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
            .selected,
        MediaKind.video);

    // 在视频筛选下深滚后双击顶栏回顶，气泡自动隐藏
    await tester.timedDrag(
        list, const Offset(0, -420), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);

    final title = tester.getCenter(find.text('发现'));
    await tester.tapAt(title);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(title);
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(0, 0.01));
    expect(find.byType(ChannelFilterBubble), findsNothing);
    expect(
        tester
            .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
            .selected,
        MediaKind.video);

    await tester.tap(find.byKey(const ValueKey('channel-kind-all')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
            .selected,
        isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶栏 NSFW 按钮在隐藏、含 NSFW、仅 NSFW 间切换，黑名单始终拦截', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(author: 'artist-general', rating: ContentRating.general),
          _item(author: 'artist-sensitive', rating: ContentRating.sensitive),
          _item(author: 'artist-adult', rating: ContentRating.adult),
          _item(
            author: 'artist-blocked',
            rating: ContentRating.adult,
            tags: const ['loli'],
          ),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    // 默认隐藏 NSFW：看不到 adult，且黑名单绝不出现。
    expect(find.text('artist-general'), findsOneWidget);
    expect(find.text('artist-sensitive'), findsOneWidget);
    expect(find.text('artist-adult'), findsNothing);
    expect(find.text('artist-blocked'), findsNothing);

    // 点一次顶栏 NSFW 按钮：含 NSFW，成人内容出现且带模糊和 NSFW 角标。
    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pumpAndSettle();
    expect(find.text('artist-general'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('artist-adult'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('artist-adult'), findsOneWidget);
    expect(find.text('NSFW'), findsOneWidget);
    expect(find.text('artist-blocked'), findsNothing);

    // 点第二次：仅看 NSFW（只保留成人内容）。
    await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.pumpAndSettle();
    expect(find.text('artist-general'), findsNothing);
    expect(find.text('artist-sensitive'), findsNothing);
    expect(find.text('artist-adult'), findsOneWidget);

    // 滚回顶部点「恢复隐藏」回到默认安全状态。
    await tester.scrollUntilVisible(
      find.text('恢复隐藏'),
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('恢复隐藏'));
    await tester.pumpAndSettle();
    expect(find.text('artist-general'), findsOneWidget);
    expect(find.text('artist-adult'), findsNothing);
  });

  testWidgets('图片详情支持点击「保存图片」一键保存', (tester) async {
    final saved = <FeedItem>[];
    final controller = FeedController(
      sources: [
        _FakeSource([_item(author: 'artist-pic')])
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: controller,
          onSaveImage: (item) async {
            saved.add(item);
            return const BookmarkResult(41, BookmarkStatus.added);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-pic'));
    await tester.pumpAndSettle();

    expect(find.text('收藏图片'), findsOneWidget);
    await tester.tap(find.text('收藏图片'));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(find.text('已收藏'), findsOneWidget);
    expect(find.text('已加入收藏库。'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('图片详情顶部提供固定关闭按钮，点击可返回列表', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(
            author: 'artist-many-tags',
            tags: List.generate(40, (i) => 'tag_$i'),
          ),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-many-tags'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('关闭'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('关闭'), findsNothing);
    expect(find.text('artist-many-tags'), findsOneWidget);
  });

  testWidgets('发现页支持输入框和热门标签芯片筛选，点详情标签也可快捷筛选', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(author: 'artist-mecha', tags: const ['mecha', 'original']),
          _item(author: 'artist-sakuga', tags: const ['effects', 'fighting']),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    expect(find.text('artist-mecha'), findsOneWidget);
    expect(find.text('artist-sakuga'), findsOneWidget);

    // 点热门芯片 #mecha 筛选。
    await tester.tap(find.text('#mecha'));
    await tester.pumpAndSettle();
    expect(find.text('artist-mecha'), findsOneWidget);
    expect(find.text('artist-sakuga'), findsNothing);

    // 再点一次 #mecha 取消筛选。
    await tester.tap(find.text('#mecha'));
    await tester.pumpAndSettle();
    expect(find.text('artist-sakuga'), findsOneWidget);

    // 在标签输入框回车筛选。
    await tester.enterText(find.byType(TextField), 'effects');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('artist-mecha'), findsNothing);
    expect(find.text('artist-sakuga'), findsOneWidget);

    // 点详情里的 #fighting 标签，自动关弹窗并切换为该标签。
    await tester.tap(find.text('artist-sakuga'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#fighting').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭'), findsNothing);
    expect(find.text('artist-sakuga'), findsOneWidget);

    // 点清空标签恢复全部。
    await tester.tap(find.byTooltip('清空标签'));
    await tester.pumpAndSettle();
    expect(find.text('artist-mecha'), findsOneWidget);
    expect(find.text('artist-sakuga'), findsOneWidget);
  });

  test('DiscoverTagQuery 支持多标签与 -tag 排除，远端查询模式下仍强制执行本地排除', () {
    final query = DiscoverTagQuery.parse('original  -sketch  #landscape');
    expect(query.includeTags, ['original', 'landscape']);
    expect(query.excludeTags, ['sketch']);
    expect(query.normalized, 'original landscape -sketch');

    final kept = _item(
      author: 'a',
      source: SourceId.custom,
      sourceLabelOverride: 'Yande.re',
      tags: const ['original', 'landscape'],
    );
    final excluded = _item(
      author: 'b',
      source: SourceId.custom,
      sourceLabelOverride: 'Yande.re',
      tags: const ['original', 'landscape', 'sketch'],
    );
    final aliasItem = _item(
      author: 'c',
      source: SourceId.custom,
      sourceLabelOverride: 'Yande.re',
      tags: const ['scenery'],
    );

    expect(query.matches(kept), isTrue);
    expect(query.matches(excluded), isFalse);
    expect(query.matches(aliasItem), isFalse);

    // 远端包含查询模式下放行别名条目，但严格拦截排除标签。
    expect(query.matches(aliasItem, remoteFilteredIncludes: true), isTrue);
    expect(query.matches(excluded, remoteFilteredIncludes: true), isFalse);
  });

  testWidgets('发现页标签筛查支持多标签 + 排除语法 -tag、长按排除芯片与单个条件清除', (tester) async {
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(
            author: 'artist-clean',
            tags: const ['original', 'color'],
          ),
          _item(
            author: 'artist-sketch',
            tags: const ['original', 'sketch'],
          ),
          _item(
            author: 'artist-other',
            tags: const ['fanart'],
          ),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pumpAndSettle();

    // 输入 original -sketch：保留 artist-clean，排除 artist-sketch 与 artist-other。
    await tester.enterText(find.byType(TextField), 'original -sketch');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('artist-clean'), findsOneWidget);
    expect(find.text('artist-sketch'), findsNothing);
    expect(find.text('artist-other'), findsNothing);
    expect(find.text('含 original'), findsOneWidget);
    expect(find.text('排除 -sketch'), findsOneWidget);
    expect(find.text('清除全部'), findsOneWidget);

    // 点「排除 -sketch」移除排除条件后，artist-sketch 恢复显示。
    await tester.tap(find.text('排除 -sketch'));
    await tester.pumpAndSettle();
    expect(find.text('artist-clean'), findsOneWidget);
    expect(find.text('artist-sketch'), findsOneWidget);
    expect(find.text('artist-other'), findsNothing);

    // 点「清除全部」清空所有条件，3 条卡片全部恢复。
    await tester.tap(find.text('清除全部'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('artist-other'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('artist-other'), findsOneWidget);

    // 滚回顶部后长按热门芯片 #sketch 快捷加入排除条件。
    await tester.scrollUntilVisible(
      find.text('#sketch'),
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.longPress(find.text('#sketch'));
    await tester.pumpAndSettle();
    expect(find.text('排除 -sketch'), findsOneWidget);
    expect(find.text('artist-sketch'), findsNothing);
    expect(find.text('artist-clean'), findsOneWidget);
    expect(find.text('artist-other'), findsOneWidget);
  });

  testWidgets('自定义订阅源在卡片与详情中显示自定义站点名，空结果时标签栏仍保持可用', (tester) async {
    final customController = FeedController(
      sources: [
        _FakeSource([
          _item(
            author: 'yande-artist',
            source: SourceId.custom,
            sourceLabelOverride: 'Yande.re',
            tags: const ['original'],
          ),
        ]),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: customController)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Yande.re.'), findsOneWidget);
    await tester.tap(find.text('yande-artist'));
    await tester.pumpAndSettle();
    expect(find.text('Yande.re').last, findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    // 已配置来源返回空结果时，标签输入框与默认快捷标签仍显示且可点击。
    final emptyResultController = FeedController(
      sources: [_FakeSource(const [])],
    );
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: emptyResultController)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('#original'), findsOneWidget);
    await tester.tap(find.text('#original'));
    await tester.pumpAndSettle();
    expect(find.text('含 original'), findsOneWidget);
  });

  testWidgets('发现页点顶部来源摘要使用共享浮层区分 Pixiv 三频道与各自定义站点，支持外点关闭与恢复全部',
      (tester) async {
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        enableDanbooru: true,
        pixivCookie: 'PHPSESSID=test-session',
        enablePixivFollowLatest: true,
        enablePixivTop: false,
        enablePixivRanking: true,
        customSources: [
          CustomSourceConfig(
            id: 'yandere',
            name: 'Yande.re',
            type: CustomSourceType.moebooru,
            host: 'yande.re',
            enabled: true,
          ),
          CustomSourceConfig(
            id: 'safebooru',
            name: 'Safebooru',
            type: CustomSourceType.gelbooru,
            host: 'safebooru.org',
            enabled: true,
          ),
          CustomSourceConfig(
            id: 'konachan',
            name: 'Konachan',
            type: CustomSourceType.moebooru,
            host: 'konachan.net',
            enabled: false,
          ),
        ],
      ),
    );

    final controller = FeedController(
      sources: [
        _FakeSource([
          FeedItem(
            id: 'pixiv:101',
            source: SourceId.custom,
            sourceLabelOverride: 'Pixiv 关注',
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: 'https://i.pximg.net/101.jpg',
            pageUrl: 'https://www.pixiv.net/artworks/101',
            authorName: 'pixiv-follow-author',
            tags: const ['original'],
            publishedAt: DateTime.utc(2026, 12, 9, 5),
          ),
          FeedItem(
            id: 'pixiv:102',
            source: SourceId.custom,
            sourceLabelOverride: 'Pixiv 榜单',
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: 'https://i.pximg.net/102.jpg',
            pageUrl: 'https://www.pixiv.net/artworks/102',
            authorName: 'pixiv-rank-author',
            tags: const ['original'],
            publishedAt: DateTime.utc(2026, 12, 9, 4),
          ),
          FeedItem(
            id: 'custom:yandere:201',
            source: SourceId.custom,
            sourceLabelOverride: 'Yande.re',
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: 'https://files.yande.re/201.jpg',
            pageUrl: 'https://yande.re/post/show/201',
            authorName: 'yandere-author',
            tags: const ['landscape'],
            publishedAt: DateTime.utc(2026, 12, 9, 3),
          ),
          FeedItem(
            id: 'custom:safebooru:301',
            source: SourceId.custom,
            sourceLabelOverride: 'Safebooru',
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: 'https://safebooru.org/301.jpg',
            pageUrl: 'https://safebooru.org/index.php?page=post&s=view&id=301',
            authorName: 'safebooru-author',
            tags: const ['anime'],
            publishedAt: DateTime.utc(2026, 12, 9, 2),
          ),
          FeedItem(
            id: 'danbooru:401',
            source: SourceId.danbooru,
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: 'https://cdn.donmai.us/401.jpg',
            pageUrl: 'https://danbooru.donmai.us/posts/401',
            authorName: 'danbooru-author',
            tags: const ['mecha'],
            publishedAt: DateTime.utc(2026, 12, 9, 1),
          ),
        ]),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: controller,
          sourcesStore: store,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 顶部摘要从平台进入频道，外点可关闭。
    await tester.tap(find.byType(ChannelSourceSummary));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ChannelSheetHandle), findsNothing);
    expect(
        find.descendant(
            of: find.byType(ChannelSourceMenu), matching: find.text('全部来源')),
        findsOneWidget);
    expect(find.text('Danbooru'), findsOneWidget);
    expect(find.text('Yande.re'), findsOneWidget);
    expect(find.text('Safebooru'), findsOneWidget);
    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    expect(find.text('Pixiv 关注动态'), findsOneWidget);
    expect(find.text('Pixiv 排行榜'), findsOneWidget);
    expect(find.text('Pixiv 热门推荐'), findsNothing);
    // 未启用的自定义站不出现。
    expect(find.text('Konachan'), findsNothing);

    // 点浮层外点可直接关闭。
    await tester.tapAt(const Offset(780, 580));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(ChannelSourceMenu), matching: find.text('全部来源')),
        findsNothing);

    // 勾选属于草稿。点外面取消，结果与来源标签都保持原样。
    await tester.tap(find.byType(ChannelSourceSummary));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yande.re'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget);
    expect(find.text('来源: Yande.re'), findsNothing);
    await tester.tapAt(const Offset(780, 580));
    await tester.pumpAndSettle();
    expect(find.text('pixiv-follow-author'), findsOneWidget);
    expect(find.byType(ChannelSourceSummary), findsOneWidget);

    // 重新勾选并点击完成后，才应用该来源。
    await tester.tap(find.byType(ChannelSourceSummary));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yande.re'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('yandere-author'), findsOneWidget);
    expect(find.text('safebooru-author'), findsNothing);
    expect(find.text('pixiv-follow-author'), findsNothing);
    expect(find.text('danbooru-author'), findsNothing);
    expect(find.text('来源: Yande.re'), findsOneWidget);

    // 选择不会持久化到订阅源开关。
    expect(store.prefs.enableDanbooru, isTrue);
    expect(store.prefs.enablePixivFollowLatest, isTrue);
    expect(
      store.prefs.customSources.where((s) => s.enabled).map((s) => s.id),
      ['yandere', 'safebooru'],
    );

    // 连续勾选站点与 Pixiv 频道，返回上一级保持草稿。
    await tester.tap(find.widgetWithText(ChannelSourceSummary, 'Yande.re'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pixiv 关注动态'));
    await tester.pumpAndSettle();

    expect(find.text('来源: Pixiv 关注动态'), findsNothing);
    expect(find.text('来源: Yande.re'), findsOneWidget);
    expect(find.text('pixiv-rank-author'), findsNothing);
    expect(find.text('已选 2 项'), findsOneWidget);

    await tester.tap(find.text('Pixiv 排行榜'));
    await tester.pumpAndSettle();
    expect(find.text('本周榜'), findsOneWidget);
    await tester.tap(find.text('今日榜'));
    await tester.pumpAndSettle();
    expect(find.text('来源: Pixiv 今日榜'), findsNothing);
    expect(find.text('已选 3 项'), findsOneWidget);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('来源: Pixiv 关注动态'), findsOneWidget);
    expect(find.text('来源: Pixiv 今日榜'), findsOneWidget);
    await tester.tap(find.text('来源: Yande.re'));
    await tester.pumpAndSettle();
    expect(find.text('yandere-author'), findsNothing);

    // 恢复全部来源后回到全量浏览。
    await tester.tap(find.widgetWithText(ChannelSourceSummary, '2 个来源'));
    await tester.pumpAndSettle();
    await tester.tap(find
        .descendant(
            of: find.byType(ChannelSourceMenu), matching: find.text('全部来源'))
        .hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(find.text('pixiv-follow-author'), findsOneWidget);
    expect(find.text('pixiv-rank-author'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('yandere-author'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('yandere-author'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('safebooru-author'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('safebooru-author'), findsOneWidget);
  });

  test('DiscoverTagQuery 严格只匹配条目标签与支持元标签，不被作者/来源/标题或未知元标签放行', () {
    final trapItem = FeedItem(
      id: 'pixiv:trap',
      source: SourceId.custom,
      sourceLabelOverride: 'Pixiv 榜单',
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://i.pximg.net/trap.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/999',
      authorName: 'original_artist',
      title: 'landscape original sketch',
      tags: const ['originality', 'fanart'],
      publishedAt: DateTime.utc(2026, 12, 9),
      width: 600,
      height: 800,
    );

    expect(DiscoverTagQuery.parse('original').matches(trapItem), isFalse);
    expect(DiscoverTagQuery.parse('pixiv').matches(trapItem), isFalse);
    expect(DiscoverTagQuery.parse('landscape').matches(trapItem), isFalse);
    expect(DiscoverTagQuery.parse('sketch').matches(trapItem), isFalse);
    expect(DiscoverTagQuery.parse('fanart').matches(trapItem), isTrue);

    // 布尔 OR / ~ 语法。
    final catItem = _item(author: 'a', tags: const ['cat']);
    final dogItem = _item(author: 'b', tags: const ['dog']);
    final birdItem = _item(author: 'c', tags: const ['bird']);
    final orQuery = DiscoverTagQuery.parse('cat OR dog');
    expect(orQuery.matches(catItem), isTrue);
    expect(orQuery.matches(dogItem), isTrue);
    expect(orQuery.matches(birdItem), isFalse);
    final tildeQuery = DiscoverTagQuery.parse('~cat ~dog');
    expect(tildeQuery.matches(catItem), isTrue);
    expect(tildeQuery.matches(dogItem), isTrue);
    expect(tildeQuery.matches(birdItem), isFalse);

    // 已支持的元标签：rating / type / width / height，未知元标签不默认放行。
    final hdVideo = FeedItem(
      id: 'sakuga:1',
      source: SourceId.sakugabooru,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: 'https://cdn.example.test/1.mp4',
      pageUrl: 'https://www.sakugabooru.com/post/show/1',
      authorName: 'animator',
      tags: const ['effects'],
      publishedAt: DateTime.utc(2026, 12, 9),
      width: 1920,
      height: 1080,
    );
    expect(
      DiscoverTagQuery.parse('effects rating:g type:video width:>=1280')
          .matches(hdVideo),
      isTrue,
    );
    expect(
      DiscoverTagQuery.parse('effects rating:adult').matches(hdVideo),
      isFalse,
    );
    expect(
      DiscoverTagQuery.parse('effects type:image').matches(hdVideo),
      isFalse,
    );
    expect(
      DiscoverTagQuery.parse('effects width:>2000').matches(hdVideo),
      isFalse,
    );
    expect(
      DiscoverTagQuery.parse('effects score:>100').matches(hdVideo),
      isFalse,
    );
  });

  testWidgets('三频道同作品 ID 不被混合去重吃掉，且加载中切换与线上标签路由正确', (tester) async {
    final sharedFollow = FeedItem(
      id: 'pixiv:101',
      source: SourceId.custom,
      sourceLabelOverride: 'Pixiv 关注',
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://i.pximg.net/101.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/101',
      authorName: '同作品-关注入口',
      tags: const ['cat'],
      publishedAt: DateTime.utc(2026, 12, 9, 5),
    );
    final sharedTop = FeedItem(
      id: 'pixiv:101',
      source: SourceId.custom,
      sourceLabelOverride: 'Pixiv 热门',
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://i.pximg.net/101.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/101',
      authorName: '同作品-热门入口',
      tags: const ['cat'],
      publishedAt: DateTime.utc(2026, 12, 9, 5),
    );
    final sharedRanking = FeedItem(
      id: 'pixiv:101',
      source: SourceId.custom,
      sourceLabelOverride: 'Pixiv 榜单',
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://i.pximg.net/101.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/101',
      authorName: '同作品-榜单入口',
      tags: const ['cat'],
      publishedAt: DateTime.utc(2026, 12, 9, 5),
    );

    final mixedController = FeedController(
      sources: [
        _KeyedFakeSource(
          sourceId: SourceId.custom,
          sourceKey: 'pixiv:follow_latest',
          items: [sharedFollow],
        ),
        _KeyedFakeSource(
          sourceId: SourceId.custom,
          sourceKey: 'pixiv:top',
          items: [sharedTop],
        ),
        _KeyedFakeSource(
          sourceId: SourceId.custom,
          sourceKey: 'pixiv:ranking:daily:sfw',
          items: [sharedRanking],
        ),
      ],
    );
    await mixedController.refresh();

    // FeedController 按 sourceKey 独立保留，三频道都不会因全局去重被吞。
    expect(
      mixedController
          .itemsForSourceKeys({'pixiv:follow_latest'}, NsfwFilter.sfwOnly)
          .single
          .authorName,
      '同作品-关注入口',
    );
    expect(
      mixedController
          .itemsForSourceKeys({'pixiv:top'}, NsfwFilter.sfwOnly)
          .single
          .authorName,
      '同作品-热门入口',
    );
    expect(
      mixedController
          .itemsForSourceKeys({'pixiv:ranking:daily:sfw'}, NsfwFilter.sfwOnly)
          .single
          .authorName,
      '同作品-榜单入口',
    );

    // 通过真实 SourcesStore + HttpOverrides 验证：
    // 1) 三频道与同域名不同标签自定义源、DeviantArt 多标签、独立画师全部单独可选；
    // 2) 搜 tag 时只向 Danbooru/CustomBooru 发 tags，Pixiv 关注/热门/榜单走本地严格过滤排除无关图；
    // 3) 加载中切换频道不崩不串，且每个频道保留自己的分页。
    final requestedUris = <Uri>[];
    final slowTopCompleter = Completer<(int, String)>();
    final store = SourcesStore.memory(
      initial: SourcesPreferences(
        pixivCookie: 'PHPSESSID=live-sess',
        enablePixivFollowLatest: true,
        enablePixivTop: true,
        enablePixivRanking: true,
        enableDanbooru: true,
        deviantArtTags: const ['anime', 'scenery'],
        customSources: const [
          CustomSourceConfig(
            id: 'yande_landscape',
            name: 'Yande 风景',
            type: CustomSourceType.moebooru,
            host: 'yande.re',
            tags: 'landscape',
            enabled: true,
          ),
          CustomSourceConfig(
            id: 'yande_original',
            name: 'Yande 原创',
            type: CustomSourceType.moebooru,
            host: 'yande.re',
            tags: 'original',
            enabled: true,
          ),
        ],
        followedArtists: [
          FollowedArtist(
            id: 'pixiv:42',
            name: '望月けい',
            platform: ArtistPlatform.pixiv,
            identifier: '42',
            profileUrl: 'https://www.pixiv.net/users/42',
            host: 'www.pixiv.net',
          ),
        ],
      ),
    );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DiscoverPage(sourcesStore: store),
          ),
        );
        await tester.pumpAndSettle();

        // 搜索 blue_sky：Danbooru/Yande 收到 tags=blue_sky，Pixiv 频道无关图被排除。
        await tester.enterText(find.byType(TextField), 'blue_sky');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.text('Pixiv关注命中作者'), findsOneWidget);
        expect(find.text('Pixiv关注无关作者'), findsNothing);
        expect(find.text('Danbooru远端命中'), findsOneWidget);
        expect(
          requestedUris.any(
            (u) =>
                u.host == 'danbooru.donmai.us' &&
                u.queryParameters['tags'] == 'blue_sky',
          ),
          isTrue,
        );
        expect(
          requestedUris.any(
            (u) =>
                u.path == '/ajax/follow_latest/illust' &&
                u.queryParameters.containsKey('word'),
          ),
          isFalse,
        );

        // 打开来源根菜单，再进入 Pixiv 和榜单。
        await tester.tap(find.byTooltip('清空标签'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ChannelSourceSummary));
        await tester.pumpAndSettle();
        expect(find.text('DeviantArt · #anime'), findsOneWidget);
        expect(find.text('DeviantArt · #scenery'), findsOneWidget);
        expect(find.text('Yande 风景'), findsOneWidget);
        expect(find.text('Yande 原创'), findsOneWidget);
        expect(find.text('画师订阅'), findsOneWidget);
        await tester.tap(find.text('Pixiv'));
        await tester.pumpAndSettle();
        expect(find.text('Pixiv 关注动态'), findsOneWidget);
        expect(find.text('Pixiv 热门推荐'), findsOneWidget);
        expect(find.text('Pixiv 排行榜'), findsOneWidget);

        // 草稿勾选不启动额外的源查询；完成后只请求最终选中的榜单。
        final requestsBeforeDraft = requestedUris.length;
        await tester.tap(find.text('Pixiv 热门推荐'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(requestedUris, hasLength(requestsBeforeDraft));
        await tester.tap(find.text('Pixiv 排行榜'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.text('今日榜'));
        await tester.pump();
        await tester.tap(find.text('本周榜'));
        await tester.pump();
        await tester.tap(find.byTooltip('返回上一级'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.text('Pixiv 热门推荐'));
        await tester.pump();
        expect(requestedUris, hasLength(requestsBeforeDraft));
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(
          requestedUris
              .sublist(requestsBeforeDraft)
              .where((uri) => uri.path == '/ranking.php')
              .map((uri) => uri.queryParameters['mode']),
          unorderedEquals(['daily', 'weekly']),
        );

        // 释放慢请求，旧控制器已安全释放，不会串到排行榜。
        slowTopCompleter.complete((
          200,
          jsonEncode({
            'body': {
              'illust': [
                {
                  'illustId': '888',
                  'illustTitle': '延迟热门',
                  'url': 'https://i.pximg.net/888.jpg',
                  'userName': '延迟热门作者',
                  'tags': ['original'],
                },
              ],
            },
          }),
        ));
        await tester.pumpAndSettle();

        expect(find.text('榜单专属作者'), findsOneWidget);
        expect(find.text('延迟热门作者'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('加载更多'),
          400,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('加载更多'), findsOneWidget);
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        requestedUris.add(uri);
        if (uri.path == '/ajax/follow_latest/illust') {
          return (
            200,
            jsonEncode({
              'body': {
                'page': {'isLastPage': true},
                'thumbnails': {
                  'illust': [
                    {
                      'illustId': '701',
                      'illustTitle': '关注命中',
                      'url': 'https://i.pximg.net/701.jpg',
                      'userName': 'Pixiv关注命中作者',
                      'tags': ['blue_sky'],
                    },
                    {
                      'illustId': '702',
                      'illustTitle': 'blue_sky 标题撞词',
                      'url': 'https://i.pximg.net/702.jpg',
                      'userName': 'blue_sky',
                      'tags': ['unrelated'],
                    },
                  ],
                },
              },
            }),
          );
        }
        if (uri.path == '/ajax/top/illust') {
          return slowTopCompleter.future;
        }
        if (uri.path == '/ranking.php') {
          return (
            200,
            jsonEncode({
              'contents': List.generate(
                50,
                (i) => {
                  'illust_id': '${900 + i}',
                  'title': '榜单$i',
                  'url': 'https://i.pximg.net/${900 + i}.jpg',
                  'user_name': i == 0 ? '榜单专属作者' : '榜单画师$i',
                  'date':
                      '2026-12-09T12:${(59 - i).toString().padLeft(2, '0')}:00Z',
                  'tags': const ['original'],
                },
              ),
            }),
          );
        }
        if (uri.host == 'danbooru.donmai.us') {
          return (
            200,
            jsonEncode([
              {
                'id': 5001,
                'file_url': 'https://cdn.donmai.us/5001.jpg',
                'large_file_url': 'https://cdn.donmai.us/5001.jpg',
                'file_ext': 'jpg',
                'rating': 'g',
                'tag_string': 'scenery',
                'tag_string_artist': 'Danbooru远端命中',
              },
            ]),
          );
        }
        return (200, '[]');
      }),
    );
  });

  testWidgets('发现页外部 DiscoverFilterCriteria 来源与标签联动仍正常生效', (tester) async {
    final criteria = ValueNotifier(
      const DiscoverFilterCriteria(
        sources: {SourceId.danbooru},
        tagQuery: 'mecha',
      ),
    );
    final controller = FeedController(
      sources: [
        _FakeSource([
          _item(
            author: 'danbooru-mecha',
            source: SourceId.danbooru,
            tags: const ['mecha'],
          ),
          _item(
            author: 'bluesky-mecha',
            source: SourceId.bluesky,
            tags: const ['mecha'],
          ),
        ]),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: controller,
          filterCriteria: criteria,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('danbooru-mecha'), findsOneWidget);
    expect(find.text('bluesky-mecha'), findsNothing);
    expect(find.textContaining('精细筛选：'), findsOneWidget);

    await tester.tap(find.text('清空精细筛选'));
    await tester.pumpAndSettle();

    expect(criteria.value.isEmpty, isTrue);
    expect(find.text('danbooru-mecha'), findsOneWidget);
    expect(find.text('bluesky-mecha'), findsOneWidget);
  });

  testWidgets('清空外部来源限制同步标签时只刷新一次', (tester) async {
    _useLargeSurface(tester);
    final criteria = ValueNotifier(
      const DiscoverFilterCriteria(
        sources: {SourceId.danbooru},
        tagQuery: 'mecha',
      ),
    );
    addTearDown(criteria.dispose);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableDanbooru: true),
    );
    final requestedTags = <String?>[];

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DiscoverPage(sourcesStore: store, filterCriteria: criteria),
          ),
        );
        await tester.pumpAndSettle();
        expect(requestedTags, ['mecha']);

        // An inline edit changes the active query but not the external one.
        await tester.enterText(find.byType(TextField), 'forest');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(requestedTags, ['mecha', 'forest']);
        final requestsBeforeDraft = requestedTags.length;

        await tester.tap(find.byType(ChannelSourceSummary));
        await tester.pumpAndSettle();
        final footer = tester
            .widget<ChannelFilterPanel>(find.byType(ChannelFilterPanel))
            .footer;
        expect(
            find.descendant(
                of: find.byWidget(footer), matching: find.text('Danbooru')),
            findsOneWidget);

        await tester.tap(find
            .descendant(
                of: find.byType(ChannelSourceMenu), matching: find.text('全部来源'))
            .hitTestable());
        await tester.pumpAndSettle();
        expect(requestedTags, hasLength(requestsBeforeDraft));
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();

        expect(criteria.value.sources, isEmpty);
        expect(requestedTags.sublist(requestsBeforeDraft), ['mecha']);
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        if (uri.path == '/posts.json') {
          requestedTags.add(uri.queryParameters['tags']);
        }
        return (200, '[]');
      }),
    );
  });

  testWidgets('发现页全部来源标签筛查会请求 Pixiv 全站标签并跨频道展示命中', (tester) async {
    _useLargeSurface(tester);
    final requestedUris = <Uri>[];
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=discover-global',
        enablePixivFollowLatest: true,
        enableDanbooru: true,
      ),
    );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(home: DiscoverPage(sourcesStore: store)),
        );
        await tester.pumpAndSettle();
        requestedUris.clear();

        await tester.enterText(find.byType(TextField), 'blue_sky');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        // 关注动态保留原有浏览请求，不再被当作标签检索通道。
        final followRequests =
            requestedUris.where((u) => u.path == '/ajax/follow_latest/illust');
        expect(followRequests, hasLength(1));
        expect(
          followRequests.single.queryParameters.containsKey('word'),
          isFalse,
        );

        // 全部来源下新增一次 Pixiv 全站标签检索（自动按站点语种映射为日文主标签）。
        final searchRequests = requestedUris
            .where((u) => u.path.startsWith('/ajax/search/artworks/'))
            .toList();
        expect(searchRequests, hasLength(1));
        expect(Uri.decodeComponent(searchRequests.single.path), contains('青空'));
        expect(searchRequests.single.queryParameters['word'], '青空');
        expect(searchRequests.single.queryParameters['s_mode'], 's_tag_full');

        // Booru 仍用实际标签发起远端查询，且同一来源只请求一次。
        final danbooruRequests =
            requestedUris.where((u) => u.host == 'danbooru.donmai.us');
        expect(danbooruRequests, hasLength(1));
        expect(danbooruRequests.single.queryParameters['tags'], 'blue_sky');

        expect(find.text('含 blue_sky'), findsOneWidget);
        expect(find.text('Pixiv关注命中作者'), findsOneWidget);
        expect(find.text('Pixiv关注无关作者'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('Pixiv全站命中作者'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Pixiv全站命中作者'), findsOneWidget);
        // Pixiv 返回同样要按作品标签校验：标题撞词但标签不符的条目被排除。
        expect(find.text('Pixiv标题撞词作者'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('Danbooru命中作者'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Danbooru命中作者'), findsOneWidget);
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        requestedUris.add(uri);
        if (uri.path == '/ajax/follow_latest/illust') {
          return (
            200,
            jsonEncode({
              'body': {
                'page': {'isLastPage': true},
                'thumbnails': {
                  'illust': [
                    {
                      'illustId': '701',
                      'illustTitle': '关注命中',
                      'url': 'https://i.pximg.net/701.jpg',
                      'userName': 'Pixiv关注命中作者',
                      'tags': ['blue_sky'],
                      'createDate': '2026-12-09T10:00:00+09:00',
                    },
                    {
                      'illustId': '702',
                      'illustTitle': '关注无关',
                      'url': 'https://i.pximg.net/702.jpg',
                      'userName': 'Pixiv关注无关作者',
                      'tags': ['unrelated'],
                      'createDate': '2026-12-09T09:00:00+09:00',
                    },
                  ],
                },
              },
            }),
          );
        }
        if (uri.path.startsWith('/ajax/search/artworks/')) {
          return (
            200,
            jsonEncode({
              'error': false,
              'body': {
                'illustManga': {
                  'data': [
                    {
                      'id': '801',
                      'title': '全站命中',
                      'url': 'https://i.pximg.net/801.jpg',
                      'userName': 'Pixiv全站命中作者',
                      'tags': ['blue_sky'],
                      'createDate': '2026-12-09T12:00:00+09:00',
                    },
                    {
                      'id': '802',
                      'title': 'blue_sky 标题撞词',
                      'url': 'https://i.pximg.net/802.jpg',
                      'userName': 'Pixiv标题撞词作者',
                      'tags': ['unrelated'],
                      'createDate': '2026-12-09T11:00:00+09:00',
                    },
                  ],
                  'lastPage': true,
                },
              },
            }),
          );
        }
        if (uri.host == 'danbooru.donmai.us') {
          return (
            200,
            jsonEncode([
              {
                'id': 5001,
                'file_url': 'https://cdn.donmai.us/5001.jpg',
                'large_file_url': 'https://cdn.donmai.us/5001.jpg',
                'file_ext': 'jpg',
                'rating': 'g',
                'tag_string': 'blue_sky',
                'tag_string_artist': 'Danbooru命中作者',
                'created_at': '2026-12-09T03:00:00Z',
              },
            ]),
          );
        }
        return (200, '[]');
      }),
    );
  });

  testWidgets('标签芯片也会触发 Pixiv 全站检索，明确频道与恢复全部不丢标签', (tester) async {
    _useLargeSurface(tester);
    final requestedUris = <Uri>[];
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=discover-chip',
        enablePixivFollowLatest: true,
      ),
    );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(home: DiscoverPage(sourcesStore: store)),
        );
        await tester.pumpAndSettle();

        // 初始热门芯片来自已加载的关注动态。
        expect(find.text('#blue_sky'), findsOneWidget);
        requestedUris.clear();

        await tester.tap(find.text('#blue_sky'));
        await tester.pumpAndSettle();

        int searchCount() => requestedUris
            .where((u) => u.path.startsWith('/ajax/search/artworks/'))
            .length;
        expect(searchCount(), 1);
        await tester.scrollUntilVisible(
          find.text('Pixiv全站命中作者'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Pixiv全站命中作者'), findsOneWidget);

        // 明确选择「Pixiv 关注动态」前先回到顶部标签栏。
        await tester.scrollUntilVisible(
          find.byType(ChannelSourceSummary),
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        // 只保留该频道，不再发起全站检索。
        await tester.tap(find.byType(ChannelSourceSummary));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pixiv'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pixiv 关注动态'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();

        expect(searchCount(), 1);
        expect(find.text('Pixiv全站命中作者'), findsNothing);
        expect(find.text('含 blue_sky'), findsOneWidget);
        expect(find.text('Pixiv关注命中作者'), findsOneWidget);

        // 恢复全部来源：标签条件保留，全站检索重新生效。
        await tester
            .tap(find.widgetWithText(ChannelSourceSummary, 'Pixiv 关注动态'));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(
            of: find.byType(ChannelSourceMenu), matching: find.text('全部来源')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();

        expect(searchCount(), 2);
        expect(find.text('含 blue_sky'), findsOneWidget);
        expect(find.text('Pixiv关注命中作者'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Pixiv全站命中作者'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Pixiv全站命中作者'), findsOneWidget);

        // 选择仅搜索频道「Pixiv 标签搜索」时只保留全站检索结果。
        await tester.tap(find.byType(ChannelSourceSummary));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pixiv'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pixiv 标签搜索'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();

        expect(searchCount(), 3);
        expect(find.text('Pixiv全站命中作者'), findsOneWidget);
        expect(find.text('Pixiv关注命中作者'), findsNothing);
        expect(find.text('含 blue_sky'), findsOneWidget);
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        requestedUris.add(uri);
        if (uri.path.startsWith('/ajax/search/artworks/')) {
          return (
            200,
            jsonEncode({
              'error': false,
              'body': {
                'illustManga': {
                  'data': [
                    {
                      'id': '801',
                      'title': '全站命中',
                      'url': 'https://i.pximg.net/801.jpg',
                      'userName': 'Pixiv全站命中作者',
                      'tags': ['blue_sky'],
                      'createDate': '2026-12-09T12:00:00+09:00',
                    },
                  ],
                  'lastPage': true,
                },
              },
            }),
          );
        }
        if (uri.path == '/ajax/follow_latest/illust') {
          return (
            200,
            jsonEncode({
              'body': {
                'page': {'isLastPage': true},
                'thumbnails': {
                  'illust': [
                    {
                      'illustId': '701',
                      'illustTitle': '关注命中',
                      'url': 'https://i.pximg.net/701.jpg',
                      'userName': 'Pixiv关注命中作者',
                      'tags': ['blue_sky'],
                      'createDate': '2026-12-09T10:00:00+09:00',
                    },
                  ],
                },
              },
            }),
          );
        }
        return (200, '[]');
      }),
    );
  });

  testWidgets('纯排除标签不触发 Pixiv 全站检索，Booru 仍用远端排除并本地强制执行', (tester) async {
    _useLargeSurface(tester);
    final requestedUris = <Uri>[];
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=discover-exclude',
        enablePixivFollowLatest: true,
        enableDanbooru: true,
      ),
    );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(home: DiscoverPage(sourcesStore: store)),
        );
        await tester.pumpAndSettle();
        requestedUris.clear();

        await tester.enterText(find.byType(TextField), '-unrelated');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(
          requestedUris.any(
            (u) => u.path.startsWith('/ajax/search/artworks/'),
          ),
          isFalse,
        );
        final danbooruRequests =
            requestedUris.where((u) => u.host == 'danbooru.donmai.us');
        expect(danbooruRequests, hasLength(1));
        expect(danbooruRequests.single.queryParameters['tags'], '-unrelated');

        expect(find.text('排除 -unrelated'), findsOneWidget);
        expect(find.text('Pixiv关注无关作者'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('Pixiv关注命中作者'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Pixiv关注命中作者'), findsOneWidget);
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        requestedUris.add(uri);
        if (uri.path == '/ajax/follow_latest/illust') {
          return (
            200,
            jsonEncode({
              'body': {
                'page': {'isLastPage': true},
                'thumbnails': {
                  'illust': [
                    {
                      'illustId': '701',
                      'illustTitle': '关注命中',
                      'url': 'https://i.pximg.net/701.jpg',
                      'userName': 'Pixiv关注命中作者',
                      'tags': ['blue_sky'],
                      'createDate': '2026-12-09T10:00:00+09:00',
                    },
                    {
                      'illustId': '702',
                      'illustTitle': '关注无关',
                      'url': 'https://i.pximg.net/702.jpg',
                      'userName': 'Pixiv关注无关作者',
                      'tags': ['unrelated'],
                      'createDate': '2026-12-09T09:00:00+09:00',
                    },
                  ],
                },
              },
            }),
          );
        }
        if (uri.host == 'danbooru.donmai.us') {
          return (
            200,
            jsonEncode([
              {
                'id': 5001,
                'file_url': 'https://cdn.donmai.us/5001.jpg',
                'large_file_url': 'https://cdn.donmai.us/5001.jpg',
                'file_ext': 'jpg',
                'rating': 'g',
                'tag_string': 'blue_sky',
                'tag_string_artist': 'Danbooru命中作者',
                'created_at': '2026-12-09T03:00:00Z',
              },
            ]),
          );
        }
        return (200, '[]');
      }),
    );
  });

  testWidgets('外部来源过滤保持限定，不额外发起 Pixiv 全站检索', (tester) async {
    final requestedUris = <Uri>[];
    final criteria = ValueNotifier(
      const DiscoverFilterCriteria(
        sources: {SourceId.danbooru},
        tagQuery: 'mecha',
      ),
    );
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=discover-filter',
        enablePixivFollowLatest: true,
        enableDanbooru: true,
      ),
    );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: DiscoverPage(sourcesStore: store, filterCriteria: criteria),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          requestedUris.any(
            (u) => u.path.startsWith('/ajax/search/artworks/'),
          ),
          isFalse,
        );
        expect(
          requestedUris.any((u) => u.path == '/ajax/follow_latest/illust'),
          isFalse,
        );
        final danbooruRequests =
            requestedUris.where((u) => u.host == 'danbooru.donmai.us');
        expect(danbooruRequests, hasLength(1));
        expect(danbooruRequests.single.queryParameters['tags'], 'mecha');

        expect(find.text('Danbooru-mecha作者'), findsOneWidget);
        expect(find.text('Pixiv-mecha作者'), findsNothing);
        expect(find.textContaining('精细筛选：'), findsOneWidget);
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        requestedUris.add(uri);
        if (uri.host == 'danbooru.donmai.us') {
          return (
            200,
            jsonEncode([
              {
                'id': 5002,
                'file_url': 'https://cdn.donmai.us/5002.jpg',
                'large_file_url': 'https://cdn.donmai.us/5002.jpg',
                'file_ext': 'jpg',
                'rating': 'g',
                'tag_string': 'mecha',
                'tag_string_artist': 'Danbooru-mecha作者',
                'created_at': '2026-12-09T03:00:00Z',
              },
            ]),
          );
        }
        return (200, '[]');
      }),
    );
  });

  testWidgets('只启用单一来源且无匹配时不伪造结果，也不请求 Pixiv 全站标签', (tester) async {
    final requestedUris = <Uri>[];
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableDanbooru: true),
    );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(home: DiscoverPage(sourcesStore: store)),
        );
        await tester.pumpAndSettle();
        requestedUris.clear();

        await tester.enterText(find.byType(TextField), 'no_such_tag');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(
          requestedUris.any(
            (u) =>
                u.path.startsWith('/ajax/search/artworks/') ||
                u.path == '/ajax/follow_latest/illust',
          ),
          isFalse,
        );
        expect(
          find.text('筛查条件「no_such_tag」下没有内容。'),
          findsOneWidget,
        );
      },
      createHttpClient: (_) => _StubHttpClient((uri) async {
        requestedUris.add(uri);
        return (200, '[]');
      }),
    );
  });

  testWidgets('同一作品跨频道标签取并集：关注先返回时中文标签仍命中且只显示一次', (tester) async {
    _useLargeSurface(tester);
    final follow = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:follow_latest',
    );
    final search = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:tag_search',
    );
    final controller = FeedController(sources: [follow, search]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pump();

    follow.complete([
      _sharedPixivItem(
        author: '关注先到',
        sourceLabel: 'Pixiv 关注',
        tags: const ['blue_sky'],
      ),
    ]);
    await tester.pump();
    search.complete([
      _sharedPixivItem(
        author: '全站后到',
        sourceLabel: 'Pixiv 标签',
        tags: const ['blue_sky', '蓝天'],
      ),
    ]);
    await tester.pumpAndSettle();

    expect(controller.items, hasLength(1));
    expect(controller.items.single.authorName, '关注先到');

    await tester.enterText(find.byType(TextField), '蓝天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('关注先到'), findsOneWidget);
    expect(find.text('全站后到'), findsNothing);
  });

  testWidgets('同一作品跨频道标签取并集：全站搜索先返回时中文标签同样只显示一次', (tester) async {
    _useLargeSurface(tester);
    final follow = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:follow_latest',
    );
    final search = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:tag_search',
    );
    final controller = FeedController(sources: [search, follow]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pump();

    search.complete([
      _sharedPixivItem(
        author: '全站先到',
        sourceLabel: 'Pixiv 标签',
        tags: const ['blue_sky', '蓝天'],
      ),
    ]);
    await tester.pump();
    follow.complete([
      _sharedPixivItem(
        author: '关注后到',
        sourceLabel: 'Pixiv 关注',
        tags: const ['blue_sky'],
      ),
    ]);
    await tester.pumpAndSettle();

    expect(controller.items, hasLength(1));
    expect(controller.items.single.authorName, '全站先到');

    await tester.enterText(find.byType(TextField), '蓝天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('全站先到'), findsOneWidget);
    expect(find.text('关注后到'), findsNothing);
  });

  testWidgets('跨频道排除标签不因先到频道缺翻译而放行', (tester) async {
    _useLargeSurface(tester);
    final follow = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:follow_latest',
    );
    final search = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:tag_search',
    );
    final controller = FeedController(sources: [follow, search]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pump();

    follow.complete([
      _sharedPixivItem(
        author: '关注先到',
        sourceLabel: 'Pixiv 关注',
        tags: const ['blue_sky'],
      ),
    ]);
    await tester.pump();
    search.complete([
      _sharedPixivItem(
        author: '全站后到',
        sourceLabel: 'Pixiv 标签',
        tags: const ['blue_sky', '蓝天'],
      ),
    ]);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '-蓝天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('关注先到'), findsNothing);
    expect(find.text('全站后到'), findsNothing);
    expect(
      find.text('筛查条件「-蓝天」下没有内容。'),
      findsOneWidget,
    );
  });

  test('在线屏蔽标签按同一作品跨频道并集生效', () async {
    final initial = contentBlockPreferences.value;
    addTearDown(() => contentBlockPreferences.value = initial);
    contentBlockPreferences.value = const ContentBlockPreferences();

    final follow = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:follow_latest',
    );
    final search = _ControlledKeyedFakeSource(
      sourceId: SourceId.custom,
      sourceKey: 'pixiv:tag_search',
    );
    final controller = FeedController(sources: [follow, search]);
    addTearDown(controller.dispose);

    final refreshing = controller.refresh();
    follow.complete([
      _sharedPixivItem(
        author: '关注先到',
        sourceLabel: 'Pixiv 关注',
        tags: const ['blue_sky'],
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    search.complete([
      _sharedPixivItem(
        author: '全站后到',
        sourceLabel: 'Pixiv 标签',
        tags: const ['blue_sky', '重口'],
      ),
    ]);
    await refreshing;

    expect(controller.allAllowedItems, hasLength(1));

    contentBlockPreferences.value = const ContentBlockPreferences(
      blockHeavy: true,
    );
    expect(controller.allAllowedItems, isEmpty);
    expect(
      controller.itemsForSourceKeys(
        {'pixiv:follow_latest'},
        NsfwFilter.sfwOnly,
      ),
      isEmpty,
    );
  });

  testWidgets('DiscoverPage 首个非空来源渲染后即冻结已有展示顺序，慢来源后到不会插队跳位', (tester) async {
    _useLargeSurface(tester);
    final fast = _ControlledKeyedFakeSource(
      sourceId: SourceId.danbooru,
      sourceKey: 'fast',
    );
    final slow = _ControlledKeyedFakeSource(
      sourceId: SourceId.sakugabooru,
      sourceKey: 'slow',
    );
    final controller = FeedController(sources: [fast, slow]);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );
    await tester.pump();

    fast.complete([
      FeedItem(
        id: 'fast:1',
        source: SourceId.danbooru,
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://cdn.example.test/fast1.jpg',
        pageUrl: 'https://example.test/fast1',
        authorName: 'Fast Author',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 1),
      ),
      FeedItem(
        id: 'fast:2',
        source: SourceId.danbooru,
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://cdn.example.test/fast2.jpg',
        pageUrl: 'https://example.test/fast2',
        authorName: 'Fast Author Two',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 1),
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Fast Author'), findsOneWidget);
    final fastTopBeforeSlow = tester.getTopLeft(find.text('Fast Author'));

    // 慢来源携带更晚的发布时间到达时，也应追加在后方而非插到 Fast Author 前面。
    slow.complete([
      FeedItem(
        id: 'slow:1',
        source: SourceId.sakugabooru,
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://cdn.example.test/slow1.jpg',
        pageUrl: 'https://example.test/slow1',
        authorName: 'Slow Newer Author',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 12),
      ),
    ]);
    await tester.pumpAndSettle();

    expect(find.text('Slow Newer Author'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Fast Author')), fastTopBeforeSlow);
    final slowPos = tester.getTopLeft(find.text('Slow Newer Author'));
    expect(
      slowPos.dy > fastTopBeforeSlow.dy ||
          (slowPos.dy == fastTopBeforeSlow.dy &&
              slowPos.dx > fastTopBeforeSlow.dx),
      isTrue,
    );
  });
}
