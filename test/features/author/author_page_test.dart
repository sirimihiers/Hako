import 'dart:async';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:hako/features/discover/actions/online_media_actions.dart';
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/search/online/online_item_actions.dart';
import 'package:hako/features/search/online/online_search_session.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/shared/media/channel_detail_sheet.dart';
import 'package:hako/shared/media/channel_media_detail.dart';
import 'package:hako/shared/media/local_author_follows.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/primitives/hako_panel.dart';
import 'package:hako/features/author/author_page.dart';
import 'package:hako/features/author/author_source.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_item_access_guard.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:material_ui/material_ui.dart';

FeedItem _item(int index,
        {bool pixiv = false,
        List<String> tags = const ['sky'],
        ContentRating rating = ContentRating.general}) =>
    FeedItem(
      id: pixiv
          ? 'pixiv:$index'
          : 'bluesky:at://did:plc:test/app.bsky.feed.post/$index',
      authorId: pixiv ? '42' : 'did:plc:test',
      authorName: '作者甲',
      source: pixiv ? SourceId.custom : SourceId.bluesky,
      kind: MediaKind.image,
      title: '作品 $index',
      rating: rating,
      tags: tags,
      mediaUrl: 'https://cdn.example.test/img-original/$index.jpg',
      pageUrl: pixiv
          ? 'https://www.pixiv.net/artworks/$index'
          : 'https://bsky.app/profile/artist.test/post/$index',
      publishedAt: DateTime.utc(2026, 1, 1),
    );

class _AuthorSource extends FeedSource {
  _AuthorSource(this.pages, {this.pixiv = false});

  final bool pixiv;
  final Future<FeedPage> Function(String? cursor) pages;
  final requests = <String?>[];
  int disposals = 0;

  @override
  SourceId get id => pixiv ? SourceId.custom : SourceId.bluesky;

  @override
  String get key =>
      pixiv ? 'pixiv:artist:pixiv:42' : 'bluesky:artist:did:plc:test';

  @override
  Future<FeedPage> fetchPage({String? cursor}) {
    requests.add(cursor);
    return pages(cursor);
  }

  @override
  void dispose() => disposals++;
}

class _Fixture {
  _Fixture({bool pixiv = false}) {
    access = AuthorAccess(
        authorIdentityFor(_item(1, pixiv: pixiv))!, store, origin, () => true);
    addTearDown(() {
      history.dispose();
      origin.dispose();
      origin.value.dispose();
      store.dispose();
    });
  }

  final store = SourcesStore.memory(
      initial: const SourcesPreferences(
    enablePixivTop: true,
    pixivCookie: 'PHPSESSID=fixture',
    blueskyHandles: ['artist.test'],
  ));
  final history = BrowseHistoryStore(resolveFile: () async => null);
  final origin = FeedControllerReference(FeedController(sources: const []));
  late final AuthorAccess access;

  Future<void> show(WidgetTester tester, FeedSource source,
      {double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: AuthorPage(
          access: access,
          filter: NsfwFilter.sfwOnly,
          source: source,
          history: history),
    ));
    await tester.pump();
  }

  Future<void> showStatus(
      WidgetTester tester, Future<bool?> Function() read) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PixivFollowStatus(access: access, read: read)),
    ));
    await tester.pump();
  }
}

void main() {
  testWidgets('无可见作品时保留翻页，屏蔽与成人规则生效，末页展示空态', (tester) async {
    final fixture = _Fixture();
    final source = _AuthorSource((cursor) async => cursor == null
        ? FeedPage(items: [
            _item(2, tags: ['photo']),
            _item(3, rating: ContentRating.adult)
          ], nextCursor: 'more')
        : const FeedPage(items: []));
    await fixture.show(tester, source, scale: 1.6);
    await tester.pumpAndSettle();
    expect(find.byType(FeedChannelCard), findsNothing);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(source.requests, [null, 'more']);
    expect(find.text('当前没有可显示的作品。'), findsOneWidget);
    expect(find.text('加载更多'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('分页限流保留已有作品，点击重试使用原游标，重复作品不增加卡片', (tester) async {
    final fixture = _Fixture();
    var attempts = 0;
    final source = _AuthorSource((cursor) async {
      if (cursor == null) {
        return FeedPage(items: [_item(1)], nextCursor: 'second');
      }
      if (++attempts == 1) {
        throw const FeedSourceException('private', httpStatus: 429);
      }
      return FeedPage(items: [_item(1), _item(2)]);
    });
    await fixture.show(tester, source);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('请求过于频繁，请稍后再试。'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(find.byType(FeedChannelCard), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(source.requests, [null, 'second', 'second']);
    expect(find.byType(FeedChannelCard), findsNWidgets(2));
    expect(find.text('重试'), findsNothing);
    expect(find.text('加载更多'), findsNothing);
  });

  testWidgets('Pixiv 登录失效只引导重新登录，避免盲重试', (tester) async {
    final fixture = _Fixture(pixiv: true);
    final source = _AuthorSource(
        (_) async =>
            throw const FeedSourceException('private', httpStatus: 401),
        pixiv: true);
    await fixture.show(tester, source);
    await tester.pumpAndSettle();
    expect(find.textContaining('重新登录 Pixiv'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  for (final pixiv in [true, false]) {
    testWidgets('${pixiv ? "Pixiv 清会话" : "停用 Bluesky"}时释放旧来源，恢复设置后仍忽略迟到作品',
        (tester) async {
      final fixture = _Fixture(pixiv: pixiv);
      final initial = fixture.store.prefs;
      final pending = Completer<FeedPage>();
      final source = _AuthorSource((_) => pending.future, pixiv: pixiv);
      await fixture.show(tester, source);
      expect(source.requests, [null]);
      if (pixiv) {
        await fixture.store.clearSession(SourceSessionSite.pixiv);
      } else {
        await fixture.store.update(initial.copyWith(blueskyHandles: []));
      }
      await tester.pump();
      expect(source.disposals, 1);
      await fixture.store.update(initial);
      pending.complete(
          FeedPage(items: [_item(2, pixiv: pixiv)], nextCursor: 'late'));
      await tester.pumpAndSettle();
      expect(find.byType(FeedChannelCard), findsNothing);
      expect(find.textContaining('来源或会话已变更'), findsOneWidget);
      expect(find.text('加载更多'), findsNothing);
      expect(source.requests, [null]);
    });
  }

  testWidgets('滚动到列表末段加载下一页，进入详情再返回保留作者页位置与游标', (tester) async {
    final fixture = _Fixture();
    final source = _AuthorSource((cursor) async => cursor == null
        ? FeedPage(items: List.generate(16, _item), nextCursor: 'page2')
        : FeedPage(items: List.generate(10, (i) => _item(16 + i))));
    await fixture.show(tester, source);
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(source.requests, [null, 'page2']);
    final offset = scroll.offset;
    final card = find.byType(FeedChannelCard).hitTestable().last;
    final tapped = tester.widget<FeedChannelCard>(card).item;
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(ChannelSheetHandle), findsOneWidget);
    expect(fixture.history.entries.single.itemId, tapped.id);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ChannelSheetHandle), findsNothing);
    expect(scroll.offset, closeTo(offset, 0.1));
    expect(source.requests, [null, 'page2']);
    expect(fixture.origin.value.items, isEmpty);
    expect(find.byKey(ValueKey(tapped.id)), findsOneWidget);
  });

  testWidgets('详情打开期间停用来源同步撤销访问权', (tester) async {
    final fixture = _Fixture();
    final source = _AuthorSource((_) async => FeedPage(items: [_item(1)]));
    await fixture.show(tester, source);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FeedChannelCard));
    await tester.pumpAndSettle();
    expect(find.byType(ChannelSheetHandle), findsOneWidget);
    await fixture.store
        .update(fixture.store.prefs.copyWith(blueskyHandles: []));
    await tester.pumpAndSettle();
    expect(find.text('此作品已被屏蔽。'), findsOneWidget);
    expect(find.text('收藏图片'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('来源或会话已变更'), findsOneWidget);
  });

  testWidgets('Pixiv 关系查询异常时隐藏站内状态', (tester) async {
    final fixture = _Fixture(pixiv: true);
    await fixture.showStatus(
        tester, () async => throw TimeoutException('fixture'));
    expect(find.textContaining('Pixiv'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pixiv 更换账号后隐藏既有状态，即使切回也不显示旧证据', (tester) async {
    final fixture = _Fixture(pixiv: true);
    final first = fixture.store.prefs;
    await fixture.showStatus(tester, () async => true);
    expect(find.text('Pixiv 已关注'), findsOneWidget);
    await fixture.store.update(first.copyWith(pixivCookie: 'PHPSESSID=other'));
    await tester.pump();
    expect(find.textContaining('Pixiv'), findsNothing);
    await fixture.store.update(first);
    await tester.pump();
    expect(find.textContaining('Pixiv'), findsNothing);
  });

  testWidgets('Pixiv 清会话后迟到的未关注响应不能覆盖未知状态', (tester) async {
    final fixture = _Fixture(pixiv: true);
    final pending = Completer<bool?>();
    await fixture.showStatus(tester, () => pending.future);
    await fixture.store.clearSession(SourceSessionSite.pixiv);
    pending.complete(false);
    await tester.pump();
    expect(find.textContaining('Pixiv'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  for (final pixiv in [true, false]) {
    for (final search in [true, false]) {
      testWidgets(
          '从${search ? "搜索" : "发现"}详情打开${pixiv ? "Pixiv" : "Bluesky"}作者页，返回后保留原详情和列表',
          (tester) async {
        final item = _item(1, pixiv: pixiv);
        final session = OnlineSearchSession(
            customBlockedTagsStore: null,
            diagnosticFilter: () => NsfwFilter.sfwOnly);
        addTearDown(session.dispose);
        session.start(
            sources: [
              _AuthorSource((_) async => FeedPage(items: [item]), pixiv: pixiv)
            ],
            query: const DiscoverTagQuery(),
            facets: const []);
        final original = session.controller;
        final history = BrowseHistoryStore(resolveFile: () async => null);
        addTearDown(history.dispose);
        final repo = SavedRepository(
            database: SavedDatabase(NativeDatabase.memory()),
            filesDirectory: Directory.systemTemp);
        addTearDown(repo.database.close);
        await tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: Builder(
                    builder: (context) => TextButton(
                        onPressed: () {
                          if (search) {
                            unawaited(OnlineItemActions(
                                    session: session,
                                    repository: Future.value(repo),
                                    sourcesStore: null,
                                    customBlockedTagsStore: null,
                                    nsfwFilter: () => NsfwFilter.sfwOnly,
                                    onSaveImage: null,
                                    onTagSelected: (_) {},
                                    onReveal: (_) {},
                                    browseHistoryStore: history)
                                .showDetail(context, item, null, null, null));
                          } else {
                            unawaited(OnlineMediaActions(
                                    controllerRef: session.reference,
                                    nsfwFilter: () => NsfwFilter.sfwOnly,
                                    browseHistoryStore: history,
                                    repository: () async => repo)
                                .showDetail(context, item));
                          }
                        },
                        child: const Text('打开详情'))))));
        await tester.tap(find.text('打开详情'));
        await tester.pumpAndSettle();
        final author = find.byKey(const ValueKey('detail-open-author'));
        expect(author, findsOneWidget);
        await tester.ensureVisible(author);
        await tester.pumpAndSettle();
        await tester.tap(find.text('作者甲'));
        await tester.pumpAndSettle();
        expect(find.byType(AuthorPage), findsOneWidget);
        expect(find.byType(ChannelSheetHandle, skipOffstage: false),
            findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(author, findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('打开详情'), findsOneWidget);
        expect(session.controller, same(original));
        expect(original.items.single.id, item.id);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('Pixiv 三态与本地标记独立，同名 ID 不继承旧昵称标记', (tester) async {
    final fixture = _Fixture(pixiv: true);
    final store = LocalAuthorFollows.memory();
    addTearDown(store.dispose);
    await store.setFollowing((host: 'pixiv.net', name: '作者甲'), true);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    for (final followed in <bool?>[true, false, null]) {
      final detail = ChannelMediaDetail(
        authorName: '作者甲',
        authorKey: fixture.access.author.key,
        isVideo: false,
        pageUrl: 'https://www.pixiv.net/artworks/1',
        title: '作品 · 远方的山与海',
        sourceLabel: 'Pixiv',
        publishedAtText: '2026-12-15',
        localFollows: store,
        authorStatus: PixivFollowStatus(
            access: fixture.access, read: () async => followed),
        onOpenAuthor: () {},
      );
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!),
          home: Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => showChannelMediaDetail(context, detail),
                      child: const Text('打开详情'))))));
      await tester.tap(find.text('打开详情'));
      await tester.pumpAndSettle();
      expect(find.text('Pixiv · 2026-12-15'), findsOneWidget);
      for (final marked in [false, true]) {
        expect(find.text('Pixiv 已关注'),
            followed == true ? findsOneWidget : findsNothing);
        expect(find.text('Pixiv 未关注'),
            followed == false ? findsOneWidget : findsNothing);
        expect(await store.contains(stableLocalAuthor('pixiv:42')), marked);
        expect(await store.contains(stableLocalAuthor('pixiv:43')), isFalse);
        final button = find.text(marked ? '已标记' : '本地标记');
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('detail-follow-target')),
                matching: find.byIcon(marked ? Icons.check : Icons.add)),
            findsOneWidget);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(await store.contains((host: 'pixiv.net', name: '作者甲')), isTrue);
  });
}
