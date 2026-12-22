import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:hako/features/saved/saved_page.dart' show SavedChannelCard;
import 'package:hako/features/search/local/recent_search_store.dart';
import 'package:hako/features/search/search_models.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/incognito_preference.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/media_headers.dart';

FeedItem _item({
  required String author,
  required String pageUrl,
  SourceId source = SourceId.bluesky,
  MediaKind kind = MediaKind.image,
  ContentRating rating = ContentRating.general,
  List<String> tags = const ['anime'],
  int? width,
  int? height,
  DateTime? publishedAt,
}) {
  return FeedItem(
    id: '${source.name}:$pageUrl',
    source: source,
    kind: kind,
    rating: rating,
    mediaUrl: '$pageUrl/media.jpg',
    pageUrl: pageUrl,
    authorName: author,
    tags: tags,
    width: width,
    height: height,
    publishedAt: publishedAt ?? DateTime.utc(2026, 12, 9),
  );
}

FeedItem _onlineItem({
  required String author,
  required String id,
  String sourceLabel = 'Pixiv',
  List<String> tags = const ['original', 'landscape'],
}) {
  return FeedItem(
    id: 'pixiv:$id',
    source: SourceId.custom,
    sourceLabelOverride: sourceLabel,
    kind: MediaKind.image,
    rating: ContentRating.general,
    mediaUrl: 'https://i.pximg.net/img-master/img/2026/12/09/$id.jpg',
    thumbnailUrl:
        'https://i.pximg.net/c/360x360_70/img-master/img/2026/12/09/$id.jpg',
    pageUrl: 'https://www.pixiv.net/artworks/$id',
    authorName: author,
    authorAvatarUrl: 'https://i.pximg.net/user-profile/$id.jpg',
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 9),
    width: 1000,
    height: 1400,
  );
}

class _FakeOnlineSource extends FeedSource {
  _FakeOnlineSource(this.pages, {this.key = 'fake:online'});

  final List<List<FeedItem>> pages;

  @override
  SourceId get id => SourceId.custom;

  @override
  final String key;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    if (page < 1 || page > pages.length) {
      return const FeedPage(items: []);
    }
    return FeedPage(
      items: pages[page - 1],
      nextCursor: page < pages.length ? '${page + 1}' : null,
    );
  }
}

class _TrackedSource extends FeedSource {
  _TrackedSource({
    required this.sourceId,
    required this.sourceKey,
    required this.items,
    required this.onFetch,
  });

  final SourceId sourceId;
  final String sourceKey;
  final List<FeedItem> items;
  final VoidCallback onFetch;

  @override
  SourceId get id => sourceId;

  @override
  String get key => sourceKey;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    onFetch();
    return FeedPage(items: items);
  }
}

class _TrackedCustomBooruSource extends CustomBooruFeedSource {
  _TrackedCustomBooruSource({
    required super.config,
    required this.items,
    required this.onFetch,
  });

  final List<FeedItem> items;
  final VoidCallback onFetch;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    onFetch();
    return FeedPage(items: items);
  }
}

Future<SavedRepository> _openRepository(
  WidgetTester tester,
  List<FeedItem> items,
) async {
  final repository = await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('search_page_test_');
    final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    for (var i = 0; i < items.length; i++) {
      await repo.save(
        item: items[i],
        bytes: Uint8List.fromList(utf8.encode('search-content-$i')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    return repo;
  });
  return repository!;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _switchToLocal(WidgetTester tester) async {
  await tester.tap(find.text('收藏库'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Q1 最近搜索只记录提交，双模式完整回填，当前模式一键清空不影响另一个模式', (tester) async {
    final repository = await _openRepository(tester, [
      _item(author: '蓝天', pageUrl: 'https://bsky.app/blue', tags: ['blue sky']),
    ]);

    final history = RecentSearchStore();
    final privacy = IncognitoPreference();
    await privacy.setEnabled(false);
    addTearDown(privacy.dispose);
    final requests = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repository,
      recentSearchStore: history,
      incognitoPreference: privacy,
      onlineSourcesBuilder: (word) {
        requests.add(word);
        return [_FakeOnlineSource(const [])];
      },
    )));
    await _settle(tester);
    final field = find.byType(TextField);
    Future<void> clearInput() async {
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
    }

    expect(find.byIcon(Icons.tune), findsOneWidget);
    expect(find.text('搜索标签或关键词'), findsOneWidget);
    expect(find.text('换一批'), findsNothing);
    const online = 'cloud OR sky -rain';
    const local = '蓝天 #"blue sky" -#water';
    await tester.enterText(field, online);
    await tester.pumpAndSettle();
    expect(history.queries(SearchMode.online), isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(history.queries(SearchMode.online), [online]);
    expect(find.text('最近搜索'), findsNothing);
    await clearInput();
    expect(find.text(online), findsOneWidget);
    await _switchToLocal(tester);
    expect(find.text('最近搜索'), findsNothing);
    await tester.enterText(field, local);
    await tester.pumpAndSettle();
    expect(find.text('蓝天'), findsOneWidget);
    expect(history.queries(SearchMode.local), isEmpty);
    await tester.tap(find.byTooltip('筛选本地库'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await clearInput();
    expect(find.text(local), findsOneWidget);
    await tester.tap(find.text(local));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, local);
    expect(find.text('蓝天'), findsOneWidget);
    expect(requests, ['cloud OR sky']);
    await clearInput();
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(history.queries(SearchMode.local), isEmpty);
    expect(find.text('最近搜索'), findsNothing);
    await tester.tap(find.text('在线搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(online));
    await tester.pumpAndSettle();
    expect(requests, ['cloud OR sky', 'cloud OR sky']);
    expect(tester.widget<TextField>(field).controller!.text, online);
    expect(history.queries(SearchMode.online), [online]);
    expect(tester.takeException(), isNull);
    await tester.runAsync(repository.database.close);
  });

  testWidgets('Q1 320dp 160% 换一批、切换来源、草稿切换都不发起在线请求', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = await _openRepository(tester, []);

    final store = SourcesStore.memory(
        initial: const SourcesPreferences(enableDanbooru: true));
    addTearDown(store.dispose);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.6),
          ),
          child: child!),
      home: SearchPage(
          repository: repository,
          sourcesStore: store,
          onlineSourcesBuilder: (_) {
            calls++;
            return [];
          }),
    ));
    await _settle(tester);
    expect(find.text('#original'), findsOneWidget);
    expect(find.text('#風景'), findsNothing);
    await tester.tap(find.text('换一批'));
    await tester.pumpAndSettle();
    expect(find.text('#original'), findsNothing);
    expect(find.text('#sunset'), findsOneWidget);
    await store
        .update(const SourcesPreferences(pixivCookie: 'PHPSESSID=fixture'));
    await tester.pumpAndSettle();
    expect(find.text('#風景'), findsOneWidget);
    expect(find.text('#original'), findsNothing);
    expect(find.text('#sunset'), findsNothing);
    await store.update(store.prefs.copyWith(enableDanbooru: true));
    await tester.pumpAndSettle();
    expect(find.text('#original'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Danbooru'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    expect(find.text('#風景'), findsOneWidget); // 只在草稿下方的原页，面板不混入 Pixiv。
    expect(find.text('#original'), findsNWidgets(2));
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await tester.pumpAndSettle();
    await store.update(const SourcesPreferences());
    await tester.pumpAndSettle();
    expect(find.text('推荐标签'), findsNothing);
    expect(calls, 0);
    await tester.runAsync(repository.database.close);
  });

  testWidgets('Q1 两种结果滚过媒体条后轻回不浮出，左下角气泡接管筛选且不重拉，双击标题回顶，拖动收键盘', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final items = [
      for (var i = 0; i < 32; i++)
        _item(
            author: '作品$i',
            pageUrl: 'https://bsky.app/post/$i',
            tags: ['cloud'],
            width: 500,
            height: 700,
            kind: i.isEven ? MediaKind.image : MediaKind.video),
    ];
    final repository = await _openRepository(tester, items);

    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repository,
      onlineSourcesBuilder: (_) {
        calls++;
        return [
          _FakeOnlineSource([items])
        ];
      },
    )));
    await _settle(tester);
    final input = find.byType(TextField);
    await tester.enterText(input, 'cloud');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    for (final mode in ['online', 'local']) {
      if (mode == 'local') {
        await _switchToLocal(tester);
        await _settle(tester);
      }
      expect(find.byType(ChannelFilterBubble), findsNothing);
      final list = find.byKey(PageStorageKey('search-$mode'));
      final scroll = tester.widget<CustomScrollView>(list).controller!;
      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.timedDrag(
          list, const Offset(0, -520), const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      final filter = find.byKey(const ValueKey('channel-kind-video'));
      expect(scroll.offset, greaterThan(400));
      expect(filter.hitTestable(), findsNothing);
      expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);
      await tester.timedDrag(
          list, const Offset(0, 32), const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(350));
      expect(filter.hitTestable(), findsNothing);
      final bubble = find.byType(ChannelFilterBubble);
      expect(bubble.hitTestable(), findsOneWidget);
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(
          tester.widget<ChannelFilterBubble>(bubble).selected, MediaKind.image);
      await tester.tap(bubble);
      await tester.pumpAndSettle();
      expect(
          tester.widget<ChannelFilterBubble>(bubble).selected, MediaKind.video);
      expect(calls, 1);
      await tester.tap(find.text('搜索'));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(0, 0.01));
      expect(find.byType(ChannelFilterBubble), findsNothing);
      expect(
          tester
              .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
              .selected,
          MediaKind.video);
      expect(find.text('16 项'), findsOneWidget);
      expect(calls, 1);
      await tester.tap(find.byKey(const ValueKey('channel-kind-all')));
      await tester.pumpAndSettle();
      expect(find.text('32 项'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(repository.database.close);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('Q1 草稿改词后换来源用当前输入，取消不查询，跨无痕不复用已揭开卡片', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
          author: '测试记录',
          pageUrl: 'https://bsky.app/test',
          tags: ['sky'],
          rating: ContentRating.sensitive)
    ]);
    final privacy = IncognitoPreference();
    await privacy.setEnabled(false);
    addTearDown(privacy.dispose);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableDanbooru: true),
    );
    addTearDown(store.dispose);
    final requests = <String>[];
    final history = RecentSearchStore();
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repository,
      recentSearchStore: history,
      incognitoPreference: privacy,
      sourcesStore: store,
      onlineSourcesBuilder: (word) {
        requests.add(word);
        return [
          _TrackedSource(
              sourceId: SourceId.danbooru,
              sourceKey: SourceId.danbooru.name,
              items: const [],
              onFetch: () {})
        ];
      },
    )));
    await _settle(tester);
    final input = find.byType(TextField);
    await tester.enterText(input, 'old-term');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.enterText(input, 'new-term -rain');
    await tester.pumpAndSettle();
    for (final apply in [false, true]) {
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Danbooru'));
      await tester.pumpAndSettle();
      expect(requests, ['old-term']);
      if (apply) {
        await tester.tap(find.text('应用筛选'));
      } else {
        Navigator.of(tester.element(find.text('应用筛选'))).pop();
      }
      await tester.pumpAndSettle();
      expect(
          tester.widget<TextField>(input).controller!.text, 'new-term -rain');
    }
    expect(requests, ['old-term', 'new-term']);
    expect(history.queries(SearchMode.online), ['new-term -rain', 'old-term']);
    await privacy.setEnabled(true);
    await tester.pumpAndSettle();
    await _switchToLocal(tester);
    await _settle(tester);
    bool blurred() =>
        tester.widget<SavedChannelCard>(find.byType(SavedChannelCard)).blurred;
    expect(blurred(), isTrue);
    await tester.tap(find.text('测试记录'));
    await tester.pumpAndSettle();
    expect(blurred(), isFalse);
    await privacy.setEnabled(false);
    await tester.pumpAndSettle();
    expect(blurred(), isTrue);
    expect(requests, ['old-term', 'new-term']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(repository.database.close);
  });

  testWidgets('Q1 屏蔽加载前后，旧记录不得通过历史、提示或面板泄露；仅显式清空才删除', (tester) async {
    final repository = await _openRepository(tester, []);
    final history = RecentSearchStore();
    const terms = ['early OR photo', 'blue OR private', 'sky -private'];
    for (final term in terms) {
      await history.remember(SearchMode.online, term, allowed: () => true);
    }
    await history.remember(SearchMode.local, '蓝天 #"private tag"',
        allowed: () => true);
    final readAllowed = Completer<void>();
    final blocker = CustomBlockedTagsStore(
      initial: ['private', 'private tag'],
      resolveFile: () async {
        await readAllowed.future;
        return File(p.join(repository.filesDirectory.path, 'blocked.json'));
      },
    );
    addTearDown(blocker.dispose);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repository,
      recentSearchStore: history,
      customBlockedTagsStore: blocker,
      onlineSourcesBuilder: (_) {
        calls++;
        return const [];
      },
    )));
    await _settle(tester);
    expect(find.text('最近搜索'), findsNothing);
    expect(find.byTooltip(terms.last), findsNothing);
    readAllowed.complete();
    await _settle(tester);
    expect(blocker.loaded, isTrue);
    expect(find.text(terms.last), findsOneWidget);
    for (final term in terms.take(2)) {
      expect(find.text(term), findsNothing);
      expect(find.byTooltip(term), findsNothing);
    }
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    expect(find.text('#sky'), findsOneWidget);
    expect(find.text('#private'), findsNothing);
    expect(find.text('#photo'), findsNothing);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await tester.pumpAndSettle();
    expect(history.queries(SearchMode.online), terms.reversed.toList());
    await _switchToLocal(tester);
    await _settle(tester);
    expect(find.text('蓝天 #"private tag"'), findsNothing);
    expect(history.queries(SearchMode.local), ['蓝天 #"private tag"']);
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(history.queries(SearchMode.local), isEmpty);
    expect(history.queries(SearchMode.online), terms.reversed.toList());
    expect(calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(repository.database.close);
  });

  testWidgets('Q1 横屏键盘展开只剩 144dp 时，标签输入与应用可达', (tester) async {
    await tester.binding.setSurfaceSize(const Size(700, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.view.resetViewInsets);
    final repository = await _openRepository(tester, []);
    final requests = <String>[];
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!),
      home: SearchPage(
          repository: repository,
          onlineSourcesBuilder: (word) {
            requests.add(word);
            return [_FakeOnlineSource(const [])];
          }),
    ));
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    final input = find.byType(TextField).last;
    await tester.ensureVisible(input);
    await tester.enterText(input, 'blue_sky');
    tester.view.viewInsets =
        FakeViewPadding(bottom: 176 * tester.view.devicePixelRatio);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.ensureVisible(input);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(input).dy, lessThanOrEqualTo(144.1));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('应用筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用筛选').hitTestable());
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(requests, ['blue_sky']);
    await tester.runAsync(repository.database.close);
  });

  testWidgets('Danbooru 站内排序可从工具栏进入；多选保留混合结果，多标签不会删标签', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
          enableDanbooru: true, enableSakugabooru: true),
    );
    addTearDown(store.dispose);
    final requests = <Uri>[];
    final danbooru = MockClient((request) async {
      requests.add(request.url);
      final page = request.url.queryParameters['page'];
      return http.Response(
          jsonEncode(page == '2'
              ? []
              : [
                  {
                    'id': 1,
                    'file_url': 'https://assets.example.test/1.jpg',
                    'file_ext': 'jpg',
                    'rating': 'g',
                    'tag_string': 'landscape',
                    'tag_string_artist': 'Fixture_Oldest',
                    'created_at': '2020-01-01T10:00:00.000Z',
                  },
                  {
                    'id': 2,
                    'file_url': 'https://assets.example.test/2.jpg',
                    'file_ext': 'jpg',
                    'rating': 'g',
                    'tag_string': 'landscape',
                    'tag_string_artist': 'Fixture_Newest',
                    'created_at': '2025-01-01T10:00:00.000Z',
                  },
                ]),
          200);
    });
    var sakugaFetches = 0;
    addTearDown(danbooru.close);

    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repository,
      sourcesStore: store,
      onlineSourcesBuilder: (query) => [
        DanbooruFeedSource(tags: query, limit: 2, client: danbooru),
        _TrackedSource(
          sourceId: SourceId.sakugabooru,
          sourceKey: 'sakugabooru',
          items: [
            _item(
                author: 'Fixture Other',
                pageUrl: 'https://example.test/other',
                source: SourceId.sakugabooru,
                tags: const ['landscape']),
          ],
          onFetch: () => sakugaFetches++,
        ),
      ],
    )));
    await _settle(tester);
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await _settle(tester);
    }

    Future<void> submit(String tags) async {
      await tester.enterText(find.byType(TextField), tags);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester);
    }

    Future<void> top() async {
      tester
          .widget<CustomScrollView>(find.byType(CustomScrollView).first)
          .controller!
          .jumpTo(0);
      await _settle(tester);
    }

    final filter = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源'));

    await submit('landscape');
    expect(requests.last.queryParameters['tags'], 'landscape');
    await tap(filter);
    await tap(find.text('规格'));
    expect(find.text('收藏数（站内）'), findsOneWidget); // All includes Danbooru.
    await tap(find.text('来源'));
    await tap(find.text('Danbooru'));
    await tap(find.text('规格'));
    expect(find.text('最新优先（已加载）'), findsOneWidget);
    final beforeApply = requests.length;
    await tap(find.text('收藏数（站内）'));
    expect(requests, hasLength(beforeApply));
    await tap(find.text('应用筛选'));
    expect(requests.last.queryParameters['tags'], 'landscape order:favcount');
    expect(requests.last.queryParameters['page'], '1');
    expect(find.textContaining('Danbooru 收藏数（站内）'), findsOneWidget);
    final labels = tester
        .widgetList<Text>(find.byWidgetPredicate((w) =>
            w is Text && ['Fixture Oldest', 'Fixture Newest'].contains(w.data)))
        .map((w) => w.data)
        .toList();
    expect(labels, ['Fixture Oldest', 'Fixture Newest']);
    final beforeLocal = requests.length;
    await tap(find.text('收藏库'));
    await tap(filter);
    await tap(find.text('规格'));
    await tap(find.text('横图'));
    await tap(find.text('应用筛选'));
    await tap(find.text('在线搜索'));
    expect(requests, hasLength(beforeLocal));
    expect(find.textContaining('Danbooru 收藏数（站内）'), findsOneWidget);
    await tap(find.text('加载更多'));
    expect(requests.last.queryParameters['tags'], 'landscape order:favcount');
    expect(requests.last.queryParameters['page'], '2');

    for (final entry in {
      '赞成票（站内）': 'upvotes',
      '净评分（站内）': 'score',
      '最新（站内）': 'id_desc',
      '最早（站内）': 'id_asc',
    }.entries) {
      await top();
      await tap(filter);
      await tap(find.text('规格'));
      await tap(find.text(entry.key));
      await tap(find.text('应用筛选'));
      expect(requests.last.queryParameters['tags'],
          'landscape order:${entry.value}');
      expect(requests.last.queryParameters['page'], '1');
    }

    await top();
    await tap(filter);
    await tap(find.text('Sakugabooru'));
    await tap(find.text('规格'));
    expect(find.text('最早（站内）'), findsOneWidget);
    await tap(find.text('应用筛选'));
    expect(requests.last.queryParameters['tags'], 'landscape order:id_asc');

    await top();
    await tap(find.byTooltip('排序'));
    await tap(find.ancestor(
      of: find.text('Danbooru 收藏数（站内）'),
      matching: find.byType(CheckedPopupMenuItem<Object>),
    ));
    expect(requests.last.queryParameters['tags'], 'landscape order:favcount');
    expect(find.text('Danbooru 站内排序'), findsOneWidget);
    List<String?> authorLabels() => tester
        .widgetList<Text>(find.byWidgetPredicate((w) =>
            w is Text && ['Fixture Oldest', 'Fixture Newest'].contains(w.data)))
        .map((w) => w.data)
        .toList();
    expect(authorLabels(), ['Fixture Oldest', 'Fixture Newest']);
    expect(find.text('Fixture Other'), findsNothing);
    final requestCount = requests.length;
    await tap(find.text('全部来源'));
    expect(authorLabels(), ['Fixture Newest', 'Fixture Oldest']);
    expect(find.text('Fixture Other'), findsOneWidget);
    expect(requests, hasLength(requestCount));
    await tap(find.text('Danbooru 站内排序'));
    expect(authorLabels(), ['Fixture Oldest', 'Fixture Newest']);
    expect(requests, hasLength(requestCount));
    final priorSakugaFetches = sakugaFetches;
    await tap(find.text('加载更多'));
    expect(requests.last.queryParameters['page'], '2');
    expect(requests.last.queryParameters['tags'], 'landscape order:favcount');
    expect(sakugaFetches, priorSakugaFetches);

    await top();
    await tap(filter);
    await tap(find.text('Sakugabooru')); // Remove the extra source.
    await tap(find.text('应用筛选'));
    expect(requests.last.queryParameters['tags'], 'landscape order:favcount');

    await top();
    await tap(find.byTooltip('排序'));
    await tap(find.ancestor(
      of: find.text('Danbooru 恢复默认'),
      matching: find.byType(PopupMenuItem<Object>),
    ));
    expect(requests.last.queryParameters['tags'], 'landscape');

    await submit('landscape cityscape');
    expect(requests.last.queryParameters['tags'], 'landscape cityscape');
    await tap(filter);
    await tap(find.text('规格'));
    expect(find.text('最早（站内）'), findsNothing);
    expect(find.text('最早优先（已加载）'), findsOneWidget);
    expect(find.textContaining('站内排序占一项'), findsOneWidget);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await _settle(tester);

    await top();
    await submit('landscape order:score');
    expect(requests.last.queryParameters['tags'], 'landscape order:score');
    await tap(filter);
    await tap(find.text('规格'));
    expect(find.text('净评分（站内）'), findsNothing);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await _settle(tester);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('仅选 Hanime1 可叠加排行、类型和关键词；切换后丢弃旧页', (tester) async {
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableHanime: true),
    );
    addTearDown(store.dispose);
    final requests = <Uri>[];
    final stale = Completer<http.Response>();
    final watchRequests = <Uri>[];
    http.Response html(String value) =>
        http.Response(value, 200, headers: {'content-type': 'text/html'});
    final client = MockClient((request) async {
      final uri = request.url;
      if (uri.path == '/search') {
        requests.add(uri);
        final query = uri.queryParameters;
        if (requests.length == 1 &&
            query['sort'] == '本日排行' &&
            query['genre'] == null) {
          return stale.future;
        }
        return html('<div class="content-padding"></div>');
      }
      watchRequests.add(uri);
      return html('');
    });
    addTearDown(client.close);

    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        sourcesStore: store,
        onlineSourcesBuilder: (query) => [
          HanimeFeedSource(client: client, query: query),
          _FakeOnlineSource(const []),
        ],
      ),
    ));
    await _settle(tester);
    final filter = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源'));

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await _settle(tester);
    }

    Future<void> back() => tap(find.byTooltip('返回上一级'));
    Future<void> apply() => tap(find.text('应用筛选'));

    await tap(filter);
    expect(find.text('排序 · 最新'), findsNothing);
    await tap(find.text('Hanime1'));
    expect(find.text('排序 · 最新'), findsOneWidget);
    await tap(find.text('排序 · 最新'));
    await tap(find.text('日榜'));
    expect(requests, isEmpty);
    await apply();
    expect(requests.last.queryParameters, {'page': '1', 'sort': '本日排行'});

    await tap(filter);
    await tap(find.text('Hanime1'));
    await tap(find.text('类型 · 全部'));
    await tap(find.text('里番'));
    // Outside dismissal must not launch a request or keep the draft category.
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await _settle(tester);
    expect(requests, hasLength(1));
    await tap(filter);
    await tap(find.text('Hanime1'));
    expect(find.text('类型 · 全部'), findsOneWidget);
    await tap(find.text('类型 · 全部'));
    await tap(find.text('3D动画'));
    await back();
    expect(find.text('排序 · 日榜'), findsOneWidget);
    await apply();
    expect(requests.last.queryParameters,
        {'page': '1', 'sort': '本日排行', 'genre': '3DCG'});

    stale.complete(html(
      '<div class="content-padding"><div class="horizontal-card">'
      '<a href="/watch?v=808">Stale rank</a></div></div>',
    ));
    await _settle(tester);
    expect(watchRequests, isEmpty);

    await tester.enterText(find.byType(TextField), 'example');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(requests.last.queryParameters, {
      'page': '1',
      'query': 'example',
      'sort': '本日排行',
      'genre': '3DCG',
    });

    await tap(filter);
    await tap(find.text('Hanime1'));
    await tap(find.text('排序 · 日榜'));
    await tap(find.text('默认'));
    await apply();
    expect(requests.last.queryParameters, {
      'page': '1',
      'query': 'example',
      'genre': '3DCG',
    });

    expect(find.text('当前分类暂无结果。'), findsOneWidget);
    expect(find.byTooltip(NsfwFilter.sfwOnly.tooltip), findsOneWidget);

    await tap(filter);
    await tap(find.text('Hanime1'));
    await tap(find.text('排序 · 默认'));
    await tap(find.text('周榜'));
    await back();
    await tap(find.text('类型 · 3D动画'));
    final beforeMulti = requests.length;
    await tap(find.text('MMD'));
    expect(requests.length, beforeMulti);
    await apply();
    expect(requests.length, beforeMulti + 1);
    expect(requests.last.queryParameters['genre'], '3DCG');
    expect(find.text('分类周榜'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'MMD'));
    expect(requests.length, beforeMulti + 2);
    expect(requests.last.queryParameters, {
      'page': '1',
      'query': 'example',
      'sort': '本週排行',
      'genre': 'MMD',
    });
    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView).first);
    scrollView.controller!.jumpTo(0);
    await _settle(tester);

    await tap(find.text('重置浏览筛选'));
    expect(requests.last.queryParameters, {'page': '1', 'sort': '本週排行'});
    expect(find.byTooltip(NsfwFilter.sfwOnly.tooltip), findsOneWidget);
    await tap(filter);
    await tap(find.text('Hanime1'));
    expect(find.text('类型 · 全部'), findsOneWidget);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await _settle(tester);

    await store.update(store.prefs.copyWith(enableHanime: false));
    await _settle(tester);
    await tap(filter);
    expect(find.text('Hanime1'), findsNothing);
    expect(find.text('类型 · 3D动画'), findsNothing);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await _settle(tester);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('Pixiv 标签搜索与 Hanime1 类型可一起应用', (tester) async {
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        enableHanime: true,
        pixivCookie: 'PHPSESSID=fixture',
      ),
    );
    addTearDown(store.dispose);
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response('<div class="content-padding"></div>', 200,
          headers: {'content-type': 'text/html'});
    });
    addTearDown(client.close);
    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        sourcesStore: store,
        onlineSourcesBuilder: (query) => [
          HanimeFeedSource(client: client, query: query),
          _FakeOnlineSource(const [], key: 'pixiv:tag_search'),
        ],
      ),
    ));
    await _settle(tester);
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await _settle(tester);
    }

    final filter = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源'));
    await tap(filter);
    await tap(find.text('Pixiv'));
    await tap(find.text('Pixiv 标签搜索'));
    await tap(find.byTooltip('返回上一级'));
    await tap(find.text('Hanime1'));
    await tap(find.text('类型 · 全部'));
    await tap(find.text('3D动画'));
    await tap(find.text('MMD'));
    await tap(find.byTooltip('返回上一级'));
    await tap(find.text('排序 · 最新'));
    await tap(find.text('日榜'));
    expect(requests, isEmpty);
    await tap(find.text('应用筛选'));
    expect(requests.last.queryParameters, {
      'page': '1',
      'sort': '本日排行',
      'genre': '3DCG',
    });
    expect(find.text('Hanime1 · 分类日榜'), findsOneWidget);
    await tap(find.widgetWithText(ChoiceChip, 'MMD'));
    expect(requests.last.queryParameters['genre'], 'MMD');
    tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!
        .jumpTo(0);
    await _settle(tester);
    await tap(filter);
    await tap(find.text('Pixiv'));
    final row = find.widgetWithText(InkWell, 'Pixiv 标签搜索');
    expect(find.descendant(of: row, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await _settle(tester);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('关闭 Hanime1 清理在线筛选，重新启用也不会恢复书签选择', (tester) async {
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory(
        initial: const SourcesPreferences(
      enableHanime: true,
      hanimeBookmarks: ['123'],
    ));
    addTearDown(store.dispose);
    final fetched = <SourceId>[];
    final item = FeedItem(
      // 不匹配的作品编号使真实解析器在发出请求前返回。
      id: 'hanime:fixture',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      hasExplicitAdultRating: true,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=123',
      authorName: '书签作者',
      tags: const ['MMD', 'R-18', 'animation'],
      publishedAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        sourcesStore: store,
        onlineSourcesBuilder: (_) => [
          for (final id in [SourceId.hanime, SourceId.hanimeBookmarks])
            _TrackedSource(
              sourceId: id,
              sourceKey: id.name,
              items: [item],
              onFetch: () => fetched.add(id),
            ),
        ],
      ),
    ));
    await _settle(tester);
    final filter = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源'));
    await tester.tap(filter);
    await tester.pumpAndSettle();
    final bookmark = find.text('Hanime1 · 在线书签');
    await tester.tap(bookmark);
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    expect(fetched, [SourceId.hanimeBookmarks]);

    await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(NsfwFilter.includeNsfw.tooltip));
    await tester.pumpAndSettle();
    final author = find.text('书签作者');
    for (var tap = 0; tap < 2; tap++) {
      await tester.tap(author);
      await tester.pumpAndSettle();
    }
    final play = find.text('播放');
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pumpAndSettle();
    final player =
        tester.widget<HanimePlayerPage>(find.byType(HanimePlayerPage));
    expect(player.nsfwFilter, NsfwFilter.nsfwOnly);
    Navigator.of(tester.element(find.byType(HanimePlayerPage))).pop();
    await tester.pumpAndSettle();

    await store.update(store.prefs.copyWith(enableHanime: false));
    await tester.pumpAndSettle();
    expect(author, findsNothing);
    expect(find.textContaining('来源 1'), findsNothing);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(bookmark, findsNothing);
    expect(find.text('Hanime1'), findsNothing);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await tester.pumpAndSettle();

    await store.update(store.prefs.copyWith(enableHanime: true));
    await tester.pumpAndSettle();
    expect(fetched, [SourceId.hanimeBookmarks]);
    expect(store.prefs.hanimeBookmarks, ['123']);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地已保存模式按标签、来源和收藏夹实时筛选，并保留详情与 NSFW', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '能天使',
        pageUrl: 'https://bsky.app/1',
        source: SourceId.bluesky,
        tags: const ['天台', '蓝调'],
      ),
      _item(
        author: '远山',
        pageUrl: 'https://www.deviantart.com/2',
        source: SourceId.deviantArt,
        kind: MediaKind.video,
        tags: const ['星象', '动画'],
      ),
      _item(
        author: '蕾缪安',
        pageUrl: 'https://www.pixiv.net/artworks/3',
        source: SourceId.browser,
        rating: ContentRating.adult,
        tags: const ['厚涂', '角色'],
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(home: SearchPage(repository: repository)),
    );
    await _settle(tester);
    await _switchToLocal(tester);

    // 默认隐藏 adult，能看到前两条。
    expect(find.text('能天使'), findsOneWidget);
    expect(find.text('远山'), findsOneWidget);
    expect(find.text('蕾缪安'), findsNothing);

    // 输入标签关键词「星象」只命中远山。
    await tester.enterText(find.byType(TextField), '星象');
    await tester.pumpAndSettle();
    expect(find.text('能天使'), findsNothing);
    expect(find.text('远山'), findsOneWidget);

    // 清空关键词后按来源芯片「Bluesky」筛选。
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bluesky'));
    await tester.pumpAndSettle();
    expect(find.text('能天使'), findsOneWidget);
    expect(find.text('远山'), findsNothing);

    // 点「重置筛选」恢复全部，再开顶栏 NSFW 看到成人条目。
    await tester.tap(find.text('重置筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pumpAndSettle();
    expect(find.text('蕾缪安'), findsOneWidget);

    // 点热门标签芯片 #厚涂 精准过滤。
    await tester.ensureVisible(find.text('#厚涂'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#厚涂'));
    await tester.pumpAndSettle();
    expect(find.text('蕾缪安'), findsOneWidget);
    expect(find.text('能天使'), findsNothing);

    // 点开详情，仍保留本地库的来源信息（成人卡片第一次点击只揭开模糊）。
    await tester.tap(find.text('蕾缪安'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('蕾缪安'));
    await tester.pumpAndSettle();
    expect(find.text('网页').last, findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地模式支持 -tag 排除语法和收藏夹芯片', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '作者甲',
        pageUrl: 'https://bsky.app/10',
        source: SourceId.bluesky,
        tags: const ['原画', '精绘'],
      ),
      _item(
        author: '作者乙',
        pageUrl: 'https://danbooru.donmai.us/posts/20',
        source: SourceId.danbooru,
        tags: const ['原画', '草稿'],
      ),
    ]);

    final collectionId = await tester.runAsync(() async {
      final id = await repository.database.createCollection('精选');
      final items = await repository.database.watchActive().first;
      final target = items.firstWhere((i) => i.authorName == '作者甲');
      await repository.database.setItemCollections(target.id, {id});
      return id;
    });

    await tester.pumpWidget(
      MaterialApp(home: SearchPage(repository: repository)),
    );
    await _settle(tester);
    await _switchToLocal(tester);

    expect(collectionId, isNotNull);
    expect(find.text('精选 (1)'), findsOneWidget);

    await tester.tap(find.text('精选 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('作者甲'), findsOneWidget);
    expect(find.text('作者乙'), findsNothing);

    await tester.tap(find.text('全部收藏'));
    await tester.pumpAndSettle();

    // 「原画 -草稿」排除作者乙，仅保留作者甲。
    await tester.enterText(find.byType(TextField), '原画 -草稿');
    await tester.pumpAndSettle();
    expect(find.text('作者甲'), findsOneWidget);
    expect(find.text('作者乙'), findsNothing);
    expect(find.text('排除 -草稿'), findsNothing);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地关键词与带空格的精确标签可复制并重新输入', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
          author: '蓝天作者',
          pageUrl: 'https://bsky.app/exact',
          tags: ['blue sky']),
      _item(
          author: '蓝天作者二',
          pageUrl: 'https://bsky.app/long',
          tags: ['blue sky extra']),
      _item(
          author: 'blue sky',
          pageUrl: 'https://bsky.app/author',
          tags: ['other']),
    ]);
    await tester
        .pumpWidget(MaterialApp(home: SearchPage(repository: repository)));
    await _settle(tester);
    await _switchToLocal(tester);
    await tester.enterText(find.byType(TextField), '蓝天');
    await tester.pumpAndSettle();
    expect(find.text('蓝天作者'), findsOneWidget);
    expect(find.text('蓝天作者二'), findsOneWidget);

    await tester.tap(find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#blue sky').last);
    await tester.tap(find.text('#blue sky').last);
    await tester.ensureVisible(find.text('应用筛选'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    final text =
        tester.widget<TextField>(find.byType(TextField)).controller!.text;
    expect(text, '蓝天 #"blue sky"');
    expect(find.text('蓝天作者'), findsOneWidget);
    expect(find.text('蓝天作者二'), findsNothing);
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
    expect(find.text('蓝天作者'), findsOneWidget);
    expect(find.text('蓝天作者二'), findsNothing);

    await tester.enterText(find.byType(TextField), '-#"blue sky"');
    await tester.pumpAndSettle();
    expect(find.text('蓝天作者'), findsNothing);
    expect(find.text('蓝天作者二'), findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('切换本地与在线时分别恢复输入和已提交的在线搜索', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
          author: '本地作者',
          pageUrl: 'https://bsky.app/local',
          tags: ['blue sky']),
    ]);
    final queries = <String>[];
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repository,
      onlineSourcesBuilder: (query) {
        queries.add(query);
        return [_FakeOnlineSource(const [])];
      },
    )));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'online');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await _switchToLocal(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty);
    await tester.enterText(find.byType(TextField), '#"blue sky"');
    await tester.pumpAndSettle();
    expect(find.text('本地作者'), findsOneWidget);
    await tester.tap(find.text('在线搜索'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'online');
    expect(queries.last, 'online');
    await _switchToLocal(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '#"blue sky"');
    expect(find.text('本地作者'), findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('窄屏低高度下可滚动筛选面板并应用', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = await _openRepository(tester, [
      _item(
          author: '小屏作者',
          pageUrl: 'https://bsky.app/small',
          tags: ['small tag'],
          width: 800,
          height: 1200),
    ]);
    await tester
        .pumpWidget(MaterialApp(home: SearchPage(repository: repository)));
    await _settle(tester);
    await _switchToLocal(tester);
    await tester.tap(find.byTooltip('选择标签与来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#small tag').last);
    await tester.tap(find.text('#small tag').last);
    await tester.ensureVisible(find.text('应用筛选'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '#"small tag"');
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('规格'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('横图'));
    await tester.tap(find.text('横图'));
    await tester.tap(find.text('应用筛选').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('小屏作者'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('在线搜索模式通过可注入来源展示瀑布流、分页并支持一键保存', (tester) async {
    final repository = await _openRepository(tester, const []);
    final saved = <FeedItem>[];
    var sourceQueries = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          repository: repository,
          onlineSourcesBuilder: (tagQuery) {
            sourceQueries.add(tagQuery);
            return [
              _FakeOnlineSource([
                [_onlineItem(author: '在线画师A', id: '1001')],
                [_onlineItem(author: '在线画师B', id: '1002')],
              ]),
            ];
          },
          onSaveImage: (item) async {
            saved.add(item);
            return const BookmarkResult(41, BookmarkStatus.added);
          },
        ),
      ),
    );
    await _settle(tester);

    expect(find.textContaining('输入标签搜索'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'original');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(sourceQueries, ['original']);
    expect(find.textContaining('ONLINE // 1 ITEMS'), findsOneWidget);
    expect(find.text('在线画师A'), findsOneWidget);
    expect(find.text('在线画师B'), findsNothing);
    final cardAvatar = find.descendant(
      of: find.byType(ChannelAvatar),
      matching: find.byType(Image),
    );
    final rawAvatarImage = tester.widget<Image>(cardAvatar).image;
    expect(rawAvatarImage, isA<ResizeImage>());
    final avatarImage =
        (rawAvatarImage as ResizeImage).imageProvider as NetworkImage;
    expect(avatarImage.url, 'https://i.pximg.net/user-profile/1001.jpg');
    expect(avatarImage.headers?['Referer'], pixivWebReferer);

    // 分页加载第二页。
    await tester.scrollUntilVisible(
      find.text('加载更多'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('加载更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.text('在线画师B'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('在线画师B'));
    await tester.pumpAndSettle();
    expect(find.text('在线画师B'), findsOneWidget);

    // 打开详情并一键保存到收藏库。
    await tester.tap(find.text('在线画师B'));
    await tester.pumpAndSettle();
    expect(find.text('在线画师B').last, findsOneWidget);
    expect(find.text('Pixiv').last, findsOneWidget);
    final detailAvatar = find.byWidgetPredicate(
      (widget) => widget is ChannelAvatar && widget.size == 36,
    );
    expect(tester.widget<ChannelAvatar>(detailAvatar).imageUrl,
        'https://i.pximg.net/user-profile/1002.jpg');
    await tester.ensureVisible(find.text('收藏图片'));
    await tester.tap(find.text('收藏图片'));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.id, 'pixiv:1002');
    expect(find.text('已加入收藏库。'), findsOneWidget);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('在线模式未登录且没有启用来源时，给出登录与配置引导', (tester) async {
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory();
    var openedBrowser = 0;
    var openedSources = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          repository: repository,
          sourcesStore: store,
          onOpenBrowser: () => openedBrowser++,
          onOpenSources: () => openedSources++,
        ),
      ),
    );
    await _settle(tester);

    await tester.enterText(find.byType(TextField), 'original');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.textContaining('暂无可用搜索源'), findsOneWidget);
    await tester.tap(find.text('登录 Pixiv'));
    expect(openedBrowser, 1);
    await tester.tap(find.text('配置订阅源'));
    expect(openedSources, 1);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('收藏库为空时本地模式显示空状态提示', (tester) async {
    final repository = await _openRepository(tester, const []);
    await tester.pumpWidget(
      MaterialApp(home: SearchPage(repository: repository)),
    );
    await _settle(tester);
    await _switchToLocal(tester);

    expect(find.textContaining('暂无收藏'), findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('搜索框点外部或提交后自动失焦收起输入法，且列表开启拖动收键盘', (tester) async {
    final repository = await _openRepository(tester, const []);
    await tester.pumpWidget(
      MaterialApp(home: SearchPage(repository: repository)),
    );
    await _settle(tester);

    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    expect(
      scrollView.keyboardDismissBehavior,
      ScrollViewKeyboardDismissBehavior.onDrag,
    );

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isFalse,
    );

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('筛选页点左侧 # 面板勾选多标签（含/排除）与来源，确认后限制在线搜索并支持恢复全部来源', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '本地收藏作者',
        pageUrl: 'https://yande.re/post/show/99',
        source: SourceId.custom,
        tags: const ['星象'],
      ),
    ]);

    const yandereConfig = CustomSourceConfig(
      id: 'yandere',
      name: 'Yande.re',
      type: CustomSourceType.moebooru,
      host: 'yande.re',
      enabled: true,
    );
    const safebooruConfig = CustomSourceConfig(
      id: 'safebooru',
      name: 'Safebooru',
      type: CustomSourceType.gelbooru,
      host: 'safebooru.org',
      enabled: true,
    );

    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=test-session',
        enableDanbooru: true,
        customSources: [yandereConfig, safebooruConfig],
      ),
    );

    final fetchedSources = <String>[];
    final searchedQueries = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          repository: repository,
          sourcesStore: store,
          onlineSourcesBuilder: (tagQuery) {
            searchedQueries.add(tagQuery);
            return [
              _TrackedSource(
                sourceId: SourceId.custom,
                sourceKey: 'pixiv:tag_search:$tagQuery',
                items: [
                  _onlineItem(
                    author: 'Pixiv在线作者',
                    id: '501',
                    tags: const ['星象', 'original', 'landscape'],
                  ),
                ],
                onFetch: () => fetchedSources.add('pixiv'),
              ),
              _TrackedSource(
                sourceId: SourceId.danbooru,
                sourceKey: SourceId.danbooru.name,
                items: [
                  _item(
                    author: 'Danbooru在线作者',
                    pageUrl: 'https://danbooru.donmai.us/posts/502',
                    source: SourceId.danbooru,
                    tags: const ['星象', 'original'],
                  ),
                ],
                onFetch: () => fetchedSources.add('danbooru'),
              ),
              _TrackedCustomBooruSource(
                config: yandereConfig,
                items: [
                  FeedItem(
                    id: 'custom:yandere:503',
                    source: SourceId.custom,
                    sourceLabelOverride: 'Yande.re',
                    kind: MediaKind.image,
                    rating: ContentRating.general,
                    mediaUrl: 'https://files.yande.re/503.jpg',
                    pageUrl: 'https://yande.re/post/show/503',
                    authorName: 'Yande保留作者',
                    tags: const ['星象', 'original'],
                    publishedAt: DateTime.utc(2026, 12, 9),
                  ),
                  FeedItem(
                    id: 'custom:yandere:504',
                    source: SourceId.custom,
                    sourceLabelOverride: 'Yande.re',
                    kind: MediaKind.image,
                    rating: ContentRating.general,
                    mediaUrl: 'https://files.yande.re/504.jpg',
                    pageUrl: 'https://yande.re/post/show/504',
                    authorName: 'Yande被排除作者',
                    tags: const ['星象', 'landscape'],
                    publishedAt: DateTime.utc(2026, 12, 9),
                  ),
                ],
                onFetch: () => fetchedSources.add('yandere'),
              ),
              _TrackedCustomBooruSource(
                config: safebooruConfig,
                items: [
                  FeedItem(
                    id: 'custom:safebooru:505',
                    source: SourceId.custom,
                    sourceLabelOverride: 'Safebooru',
                    kind: MediaKind.image,
                    rating: ContentRating.general,
                    mediaUrl: 'https://safebooru.org/505.jpg',
                    pageUrl:
                        'https://safebooru.org/index.php?page=post&s=view&id=505',
                    authorName: 'Safebooru在线作者',
                    tags: const ['星象', 'original'],
                    publishedAt: DateTime.utc(2026, 12, 9),
                  ),
                ],
                onFetch: () => fetchedSources.add('safebooru'),
              ),
            ];
          },
        ),
      ),
    );
    await _settle(tester);

    // 点左侧 # 打开共享浮层（非底部 BottomSheet，也无拖拽柄）。
    await tester.tap(find.byTooltip('选择标签与来源'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ChannelSheetHandle), findsNothing);
    expect(find.text('全部来源'), findsOneWidget);
    expect(find.text('Pixiv'), findsOneWidget);
    expect(find.text('标签'), findsOneWidget);
    expect(find.text('规格'), findsOneWidget);
    expect(find.text('Danbooru'), findsOneWidget);
    expect(find.text('Yande.re'), findsOneWidget);
    expect(find.text('Safebooru'), findsOneWidget);
    // 勾选来源 Yande.re、包含标签 #星象 与 #original，并切换点按模式为排除 -#landscape。
    await tester.ensureVisible(find.text('Yande.re'));
    await tester.tap(find.text('Yande.re'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#星象'));
    await tester.tap(find.text('#星象'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#original').last);
    await tester.tap(find.text('#original').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('排除 -'));
    await tester.tap(find.text('排除 -'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#landscape').last);
    await tester.tap(find.text('#landscape').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('应用筛选'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    // 搜索框、标签胶囊与搜索范围同步生效。
    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.controller?.text, '星象 original -landscape');
    expect(searchedQueries, ['星象 original']);
    expect(fetchedSources, ['yandere']);
    expect(find.text('来源: Yande.re'), findsOneWidget);
    expect(find.text('含 星象'), findsOneWidget);
    expect(find.text('含 original'), findsOneWidget);
    expect(find.text('排除 -landscape'), findsOneWidget);
    expect(find.text('Yande保留作者'), findsOneWidget);
    expect(find.text('Yande被排除作者'), findsNothing);
    expect(find.text('Pixiv在线作者'), findsNothing);
    expect(find.text('Danbooru在线作者'), findsNothing);
    expect(find.text('Safebooru在线作者'), findsNothing);

    // 不持久化修改 SourcesStore。
    expect(store.prefs.enableDanbooru, isTrue);
    expect(store.prefs.customSources.every((s) => s.enabled), isTrue);

    // 再次点开 # 面板点「恢复全部来源」并确认，应恢复全部在线源请求。
    fetchedSources.clear();
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部来源').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('应用筛选'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    expect(fetchedSources,
        containsAll(['pixiv', 'danbooru', 'yandere', 'safebooru']));
    expect(find.text('来源: Yande.re'), findsNothing);
    expect(find.text('Danbooru在线作者'), findsOneWidget);
    expect(find.text('Yande保留作者'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Safebooru在线作者'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Safebooru在线作者'), findsOneWidget);
    expect(find.text('Pixiv在线作者'), findsNothing);

    // 移除 -landscape 排除条件后，Pixiv在线作者恢复展示。
    await tester.scrollUntilVisible(
      find.text('排除 -landscape'),
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('排除 -landscape'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Pixiv在线作者'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Pixiv在线作者'), findsOneWidget);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('筛选页本地模式区分 Pixiv 与自定义站点并支持 # 面板多标签和来源筛选', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: 'Pixiv作者',
        pageUrl: 'https://www.pixiv.net/artworks/100',
        source: SourceId.custom,
        tags: const ['原画', '插画'],
      ),
      _item(
        author: 'Yande作者',
        pageUrl: 'https://yande.re/post/show/200',
        source: SourceId.custom,
        tags: const ['原画', '草稿'],
      ),
      _item(
        author: 'Bsky作者',
        pageUrl: 'https://bsky.app/profile/a/post/300',
        source: SourceId.bluesky,
        tags: const ['风景'],
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(home: SearchPage(repository: repository)),
    );
    await _settle(tester);
    await _switchToLocal(tester);

    // 来源条正确识别 Pixiv、Yande.re 与 Bluesky，不混为一颗「自定义」。
    expect(find.text('Pixiv'), findsOneWidget);
    expect(find.text('Yande.re'), findsOneWidget);
    expect(find.text('Bluesky'), findsOneWidget);
    expect(find.text('自定义'), findsNothing);

    // 打开 # 面板勾选 Yande.re 与标签 #原画 并应用。
    await tester.tap(find.byTooltip('选择标签与来源'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Yande.re').last);
    await tester.tap(find.text('Yande.re').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#原画').last);
    await tester.tap(find.text('#原画').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('应用筛选'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '#原画');
    expect(find.text('Yande作者'), findsOneWidget);
    expect(find.text('Pixiv作者'), findsNothing);
    expect(find.text('Bsky作者'), findsNothing);
    expect(find.text('来源: Yande.re'), findsOneWidget);

    // 再点 # 面板「恢复全部来源」并长按排除 #草稿，仅剩 Pixiv作者。
    await tester.tap(find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('全部来源').last);
    await tester.tap(find.text('全部来源').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('标签').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('#草稿').last);
    await tester.longPress(find.text('#草稿').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('应用筛选'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '#原画 -#草稿',
    );
    expect(find.text('Pixiv作者'), findsOneWidget);
    expect(find.text('Yande作者'), findsNothing);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('筛选页在线模式细分 Pixiv 频道组合搜索并严格排除无关图', (tester) async {
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=search-sess',
        enablePixivFollowLatest: true,
        enablePixivTop: true,
        enablePixivRanking: true,
        enableDanbooru: true,
      ),
    );
    final requestedUris = <Uri>[];

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            home: SearchPage(
              repository: repository,
              sourcesStore: store,
            ),
          ),
        );
        await _settle(tester);

        // 1. 默认全站搜标签：只请求 Pixiv 全站标签搜索 + Danbooru，不请求关注/热门/榜单。
        await tester.enterText(find.byType(TextField), 'blue_sky');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _settle(tester);

        expect(find.text('全站标签作者'), findsOneWidget);
        expect(find.text('全站标签无关作者'), findsNothing);
        expect(find.text('Danbooru作者'), findsOneWidget);
        expect(
          requestedUris.any(
            (u) => Uri.decodeComponent(u.path)
                .startsWith('/ajax/search/artworks/青空'),
          ),
          isTrue,
        );
        expect(
          requestedUris.any((u) => u.path == '/ajax/follow_latest/illust'),
          isFalse,
        );

        // 2. 打开 # 浮层：4 个 Pixiv 频道独立可选，勾选「Pixiv 关注动态」+「Danbooru」。
        requestedUris.clear();
        await tester.tap(find.byWidgetPredicate(
            (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Pixiv'));
        await tester.pumpAndSettle();
        expect(find.text('Pixiv 标签搜索'), findsOneWidget);
        expect(find.text('Pixiv 关注动态'), findsOneWidget);
        expect(find.text('Pixiv 热门推荐'), findsOneWidget);
        expect(find.text('Pixiv 排行榜'), findsOneWidget);

        await tester.ensureVisible(find.text('Pixiv 关注动态'));
        await tester.tap(find.text('Pixiv 关注动态'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('返回上一级'));
        await tester.tap(find.byTooltip('返回上一级'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Danbooru'));
        await tester.tap(find.text('Danbooru'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('应用筛选'));
        await tester.tap(find.text('应用筛选'));
        await _settle(tester);

        // 关注动态里的无关图（即便作者名/标题包含 blue_sky）必须被排除。
        expect(find.text('关注命中作者'), findsOneWidget);
        expect(find.text('无关撞词_blue_sky'), findsNothing);
        expect(find.text('Danbooru作者'), findsOneWidget);
        expect(find.text('全站标签作者'), findsNothing);
        expect(
          requestedUris.any((u) => u.path == '/ajax/follow_latest/illust'),
          isTrue,
        );
        expect(
          requestedUris.any((u) => u.path.startsWith('/ajax/search/artworks/')),
          isFalse,
        );

        // 3. 切换到「Pixiv 排行榜」并搜索不存在的标签：显示无匹配空态，不展示榜单无关图。
        await tester.tap(find.byWidgetPredicate(
            (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('全部来源').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pixiv'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Pixiv 排行榜'));
        await tester.tap(find.text('Pixiv 排行榜'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('今日榜'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('本周榜'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('应用筛选'));
        await tester.tap(find.text('应用筛选'));
        await _settle(tester);

        expect(
          requestedUris
              .where((uri) => uri.path == '/ranking.php')
              .map((uri) => uri.queryParameters['mode']),
          containsAll(['daily', 'weekly']),
        );

        await tester.enterText(find.byType(TextField), 'no_such_tag');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await _settle(tester);
        expect(find.text('Tags // NO MATCH'), findsOneWidget);
        expect(find.text('榜单无关作者'), findsNothing);

        // 4. 点「重置筛选」回到初始状态，不改变订阅源配置。
        await tester.tap(find.text('重置筛选'));
        await _settle(tester);
        expect(find.text('Tags // READY'), findsOneWidget);
        expect(store.prefs.enablePixivFollowLatest, isTrue);
        expect(store.prefs.enablePixivTop, isTrue);
        expect(store.prefs.enablePixivRanking, isTrue);
      },
      createHttpClient: (_) => _SearchStubHttpClient((uri) async {
        requestedUris.add(uri);
        if (uri.path.startsWith('/ajax/search/artworks/')) {
          return (
            200,
            jsonEncode({
              'body': {
                'tagTranslation': {
                  '青空': {'en': 'blue sky'},
                },
                'illustManga': {
                  'lastPage': true,
                  'data': [
                    {
                      'id': '6001',
                      'title': '搜索命中',
                      'url': 'https://i.pximg.net/6001.jpg',
                      'userName': '全站标签作者',
                      'tags': ['青空'],
                    },
                    {
                      'illustId': '6004',
                      'illustTitle': 'blue_sky 标题撞词',
                      'url': 'https://i.pximg.net/6004.jpg',
                      'userName': '全站标签无关作者',
                      'tags': ['food'],
                    },
                  ],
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
                      'illustId': '6002',
                      'illustTitle': '关注命中',
                      'url': 'https://i.pximg.net/6002.jpg',
                      'userName': '关注命中作者',
                      'tags': ['blue_sky'],
                    },
                    {
                      'illustId': '6003',
                      'illustTitle': 'blue_sky 标题撞词',
                      'url': 'https://i.pximg.net/6003.jpg',
                      'userName': '无关撞词_blue_sky',
                      'tags': ['unrelated'],
                    },
                  ],
                },
              },
            }),
          );
        }
        if (uri.path == '/ranking.php') {
          return (
            200,
            jsonEncode({
              'contents': [
                {
                  'illust_id': '6004',
                  'title': '榜单图',
                  'url': 'https://i.pximg.net/6004.jpg',
                  'user_name': '榜单无关作者',
                  'tags': ['original'],
                },
              ],
            }),
          );
        }
        if (uri.host == 'danbooru.donmai.us') {
          return (
            200,
            jsonEncode([
              {
                'id': 7001,
                'file_url': 'https://cdn.donmai.us/7001.jpg',
                'large_file_url': 'https://cdn.donmai.us/7001.jpg',
                'file_ext': 'jpg',
                'rating': 'g',
                'tag_string': 'blue_sky',
                'tag_string_artist': 'Danbooru作者',
              },
            ]),
          );
        }
        return (200, '{}');
      }),
    );

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('SearchPage 切换本地与在线保留相同条件结果、为卡片提供 ValueKey 且冻结分页顺序',
      (tester) async {
    final repository = await _openRepository(tester, const []);
    var fetchCount = 0;
    final page1 = [
      FeedItem(
        id: 'custom:1',
        source: SourceId.custom,
        sourceLabelOverride: 'Pixiv',
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://cdn.example.test/1.jpg',
        pageUrl: 'https://example.test/1',
        authorName: 'First Page Author',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 1),
      ),
      FeedItem(
        id: 'custom:1b',
        source: SourceId.custom,
        sourceLabelOverride: 'Pixiv',
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://cdn.example.test/1b.jpg',
        pageUrl: 'https://example.test/1b',
        authorName: 'First Page Author B',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 1),
      ),
    ];
    final page2 = [
      FeedItem(
        id: 'custom:2',
        source: SourceId.custom,
        sourceLabelOverride: 'Pixiv',
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://cdn.example.test/2.jpg',
        pageUrl: 'https://example.test/2',
        authorName: 'Second Page Newer',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 12),
      ),
    ];

    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        onlineSourcesBuilder: (_) {
          fetchCount++;
          return [
            _FakeOnlineSource([page1, page2])
          ];
        },
      ),
    ));
    await _settle(tester);

    await tester.enterText(find.byType(TextField), 'anime');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(fetchCount, 1);
    expect(find.byKey(const ValueKey('custom:1')), findsOneWidget);

    // 翻页追加第二页更晚时间的条目时，第一页已展示条目的位置保持冻结不跳位。
    await tester.scrollUntilVisible(
      find.text('加载更多'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('custom:2')), findsOneWidget);
    final firstPos = tester.getTopLeft(find.byKey(const ValueKey('custom:1')));
    final secondPos = tester.getTopLeft(find.byKey(const ValueKey('custom:2')));
    expect(
      secondPos.dy > firstPos.dy ||
          (secondPos.dy == firstPos.dy && secondPos.dx > firstPos.dx),
      isTrue,
    );

    // 切到收藏库再切回在线搜索：相同条件下保留已加载的两页内容，不重拉第 1 页。
    tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!
        .jumpTo(0);
    await tester.pumpAndSettle();
    await _switchToLocal(tester);
    await tester.tap(find.text('在线搜索'));
    await _settle(tester);
    expect(fetchCount, 1);
    expect(find.byKey(const ValueKey('custom:1')), findsOneWidget);
    expect(find.byKey(const ValueKey('custom:2')), findsOneWidget);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('在线搜索自动按源站语种映射，仅在实际映射时展示单行轻提示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = await _openRepository(tester, const []);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        enableDanbooru: true,
        pixivCookie: 'PHPSESSID=fixture',
      ),
    );
    addTearDown(store.dispose);

    final danbooruTags = <String>[];
    final pixivPaths = <String>[];
    final danbooruClient = MockClient((request) async {
      danbooruTags.add(request.url.queryParameters['tags'] ?? '');
      return http.Response(
        jsonEncode([
          {
            'id': 11,
            'file_url': 'https://assets.example.test/11.jpg',
            'file_ext': 'jpg',
            'rating': 'g',
            'tag_string': 'white_hair 1girl',
            'tag_string_artist': 'booru_artist',
            'created_at': '2026-01-01T00:00:00.000Z',
          },
        ]),
        200,
      );
    });
    final pixivClient = MockClient((request) async {
      pixivPaths.add(Uri.decodeComponent(request.url.path));
      return http.Response(
        jsonEncode({
          'error': false,
          'body': {
            'illustManga': {
              'data': [
                {
                  'id': '901',
                  'title': '白髪少女',
                  'userId': '10',
                  'userName': 'pixiv_artist',
                  'xRestrict': 0,
                  'tags': ['白髪', 'オリジナル'],
                  'url':
                      'https://i.pximg.net/c/360x360_70/img-master/img/2026/01/01/901_p0_square1200.jpg',
                  'width': 900,
                  'height': 1200,
                  'createDate': '2026-01-01T00:00:00+09:00',
                },
              ],
            },
          },
        }),
        200,
      );
    });
    final pixivBridge = PixivHttpBridge(client: pixivClient);
    addTearDown(danbooruClient.close);
    addTearDown(pixivClient.close);

    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          repository: repository,
          sourcesStore: store,
          onlineSourcesBuilder: (query) => store.prefs.buildTagSearchSources(
            query,
            client: danbooruClient,
            pixivBridge: pixivBridge,
          ),
        ),
      ),
    );
    await _settle(tester);

    final field = find.byType(TextField);
    await tester.enterText(field, '白毛');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);

    expect(danbooruTags, ['white_hair']);
    expect(pixivPaths.single, '/ajax/search/artworks/白髪');
    expect(find.text('已映射：Booru → white_hair · Pixiv → 白髪'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 未发生映射的冷门词不渲染提示，不占用空间。
    await tester.enterText(field, 'unmapped_xyz_tag');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(find.textContaining('已映射：'), findsNothing);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地搜索不通过来源或标签建议泄露隐藏记录，并在规则变更和筛选变化时撤销揭示', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '可见敏感记录',
        pageUrl: 'https://bsky.app/visible',
        source: SourceId.bluesky,
        rating: ContentRating.sensitive,
        tags: const ['blue sky'],
      ),
      _item(
        author: '黑名单来源记录',
        pageUrl: 'https://danbooru.donmai.us/posts/1',
        source: SourceId.danbooru,
        rating: ContentRating.general,
        tags: const ['#REAL_PERSON', 'hidden_tag'],
      ),
    ]);
    final blocked = CustomBlockedTagsStore.memory();
    addTearDown(blocked.dispose);

    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        customBlockedTagsStore: blocked,
      ),
    ));
    await _settle(tester);
    await _switchToLocal(tester);
    await _settle(tester);

    expect(find.text('可见敏感记录'), findsOneWidget);
    expect(find.text('黑名单来源记录'), findsNothing);
    expect(find.text('Danbooru'), findsNothing);
    expect(find.text('#hidden_tag'), findsNothing);

    // 筛选面板同样不能暴露隐藏记录来源。
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.text('来源').last);
    await tester.pumpAndSettle();
    expect(find.text('Danbooru'), findsNothing);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await tester.pumpAndSettle();

    // 揭开后通过搜索词让记录消失再恢复，必须重新模糊。
    bool blurred() =>
        tester.widget<SavedChannelCard>(find.byType(SavedChannelCard)).blurred;
    expect(blurred(), isTrue);
    await tester.tap(find.text('可见敏感记录'));
    await tester.pumpAndSettle();
    expect(blurred(), isFalse);
    await tester.enterText(find.byType(TextField), 'no-match-term');
    await tester.pumpAndSettle();
    expect(find.byType(SavedChannelCard), findsNothing);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(blurred(), isTrue);

    // 揭开后变更屏蔽规则再解除，必须重新模糊。
    await tester.tap(find.text('可见敏感记录'));
    await tester.pumpAndSettle();
    expect(blurred(), isFalse);
    await blocked.add('#BLUE__SKY');
    await _settle(tester);
    expect(find.byType(SavedChannelCard), findsNothing);
    await blocked.remove('#BLUE__SKY');
    await _settle(tester);
    expect(blurred(), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() => repository.database.close());
  });
}

class _SearchStubHttpClient implements HttpClient {
  _SearchStubHttpClient(this.handler);

  final Future<(int, String)> Function(Uri uri) handler;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _SearchStubHttpRequest(url, handler);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SearchStubHttpRequest implements HttpClientRequest {
  _SearchStubHttpRequest(this.uri, this.handler);

  @override
  final Uri uri;
  final Future<(int, String)> Function(Uri uri) handler;
  final _SearchFakeHeaders _headers = _SearchFakeHeaders();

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
    return _SearchStubHttpResponse(status, body);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SearchStubHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _SearchStubHttpResponse(this.statusCode, String body)
      : _bytes = utf8.encode(body);

  @override
  final int statusCode;
  final List<int> _bytes;
  final _SearchFakeHeaders _headers = _SearchFakeHeaders();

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

class _SearchFakeHeaders implements HttpHeaders {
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
