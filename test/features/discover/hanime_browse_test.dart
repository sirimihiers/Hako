import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/channel_source_menu.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _html(String value) => http.Response(value, 200,
    headers: {'content-type': 'text/html; charset=utf-8'});

String _index(List<int> ids, {int? next}) => '''
<div class="content-padding">
  ${ids.map((id) => '<div class="horizontal-card"><a href="/watch?v=$id">Item</a></div>').join()}
</div>
${next == null ? '' : '<a rel="next" href="/search?page=$next">Next</a>'}
''';

String _detail(String date, String genre, {String extraTag = ''}) => '''
<meta property="og:title" content="Synthetic">
<meta property="video:release_date" content="$date">
<div class="video-description-panel"><a href="/search?genre=$genre">$genre</a></div>
<div class="video-tags-wrapper"><div class="single-video-tag">
<a href="/search?tags[]=animation">animation</a>
<a href="/search?tags[]=R-18">R-18</a>
${extraTag.isEmpty ? '' : '<a href="/search?tags[]=$extraTag">$extraTag</a>'}
</div></div>
''';

List<String> _ids(FeedController controller) =>
    controller.itemsFor(NsfwFilter.includeNsfw).map((item) => item.id).toList();

void main() {
  testWidgets('Hanime options use the existing SourcePicker and checkmarks',
      (tester) async {
    var options = defaultHanimeBrowseOptions;
    final selection = <String>{};
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, update) => ChannelSourceMenu(
            options: [
              DiscoverSourceOption.pixivTagSearch(),
              DiscoverSourceOption.builtIn(SourceId.hanime),
              DiscoverSourceOption.builtIn(SourceId.hanimeBookmarks),
            ],
            selectedKeys: selection,
            onToggle: (option) => update(() {
              if (!selection.remove(option.key)) selection.add(option.key);
            }),
            onClear: () => update(selection.clear),
            hanimeOptions: options,
            onHanimeChanged: (selected) => update(() => options = selected),
          ),
        ),
      ),
    ));
    expect(find.text('排序 · 最新'), findsNothing);
    for (final label in ['Pixiv', 'Hanime1']) {
      final row =
          find.ancestor(of: find.text(label), matching: find.byType(InkWell));
      expect(
          find.descendant(
              of: row, matching: find.byIcon(Icons.chevron_right_rounded)),
          findsOneWidget);
    }
    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pixiv 标签搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hanime1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('排序 · 最新'));
    await tester.pumpAndSettle();
    expect(find.text('月榜'), findsOneWidget);
    await tester.tap(find.text('周榜'));
    await tester.pumpAndSettle();
    expect(
        options,
        HanimeBrowseOptions(
            sort: HanimeSort.weekly, genres: [HanimeGenre.all]));
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('类型 · 全部'));
    await tester.pumpAndSettle();
    expect(find.text('里番'), findsOneWidget);
    for (final label in ['泡面番', 'Motion Anime', '2D动画', 'MMD', '2.5D']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('AI生成'), findsNothing);
    await tester.tap(find.text('MMD'));
    await tester.pumpAndSettle();
    expect(
        options,
        HanimeBrowseOptions(
            sort: HanimeSort.weekly, genres: [HanimeGenre.mmd]));
    await tester.tap(find.text('3D动画'));
    await tester.pumpAndSettle();
    expect(
        options,
        HanimeBrowseOptions(
            sort: HanimeSort.weekly,
            genres: [HanimeGenre.cg3d, HanimeGenre.mmd]));
    await tester.tap(find.text('MMD'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.text('排序 · 周榜'), findsOneWidget);
    expect(selection, {'pixiv:tag_search', SourceId.hanime.name});
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hanime1 · 在线书签'));
    await tester.pumpAndSettle();
    expect(find.text('排序 · 周榜'), findsNothing);
    expect(find.text('类型 · 3D动画'), findsNothing);
  });

  testWidgets(
      'Hanime1 supports root left toggle and hanimeGenre header select-all',
      (tester) async {
    var options = const HanimeBrowseOptions.all(sort: HanimeSort.weekly);
    final selection = <String>{};
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, update) => ChannelSourceMenu(
            options: [DiscoverSourceOption.builtIn(SourceId.hanime)],
            selectedKeys: selection,
            onToggle: (option) => update(() {
              if (!selection.remove(option.key)) selection.add(option.key);
            }),
            onClear: () => update(selection.clear),
            hanimeOptions: options,
            onHanimeChanged: (selected) => update(() => options = selected),
          ),
        ),
      ),
    ));

    await tester.tap(find.byTooltip('全选 Hanime1'));
    await tester.pumpAndSettle();
    expect(selection, {SourceId.hanime.name});
    expect(find.byTooltip('取消全选 Hanime1'), findsOneWidget);

    await tester.tap(find.byTooltip('取消全选 Hanime1'));
    await tester.pumpAndSettle();
    expect(selection, isEmpty);

    await tester.tap(find.text('Hanime1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('类型 · 全部'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, '全选'));
    await tester.pumpAndSettle();
    expect(selection, {SourceId.hanime.name});
    expect(
      options.genres,
      HanimeGenre.values.where((g) => g != HanimeGenre.all).toList(),
    );
    expect(find.widgetWithText(TextButton, '取消全选'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '取消全选'));
    await tester.pumpAndSettle();
    expect(options, const HanimeBrowseOptions.all(sort: HanimeSort.weekly));
    expect(selection, {SourceId.hanime.name});
    expect(find.widgetWithText(TextButton, '全选'), findsOneWidget);
  });

  test('rankings, newest and genre use exact /search query values', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return _html(_index([]));
    });
    addTearDown(client.close);

    for (final sort in HanimeSort.values) {
      await HanimeFeedSource(
        client: client,
        query: ' light blue ',
        browseOptions:
            HanimeBrowseOptions(sort: sort, genres: [HanimeGenre.anime]),
      ).fetchPage();
    }
    expect(requests.map((url) => url.queryParameters['sort']), [
      null,
      '最新上傳',
      '本日排行',
      '本週排行',
      '本月排行',
    ]);
    expect(
      requests.every((url) =>
          url.host == 'hanime1.me' &&
          url.path == '/search' &&
          url.queryParameters['genre'] == '裏番' &&
          url.queryParameters['query'] == 'light blue'),
      isTrue,
    );
    await HanimeFeedSource(
      client: client,
      browseOptions: defaultHanimeBrowseOptions,
    ).fetchPage();
    expect(requests.last.queryParameters, {'page': '1', 'sort': '最新上傳'});
  });

  const expandedGenres = [
    (genre: HanimeGenre.noodleAnime, query: '泡麵番', detail: '泡面番'),
    (
      genre: HanimeGenre.motionAnime,
      query: 'Motion Anime',
      detail: 'motion anime'
    ),
    (genre: HanimeGenre.animation2d, query: '2D動畫', detail: '2D动画'),
    (genre: HanimeGenre.mmd, query: 'MMD', detail: 'mmd'),
  ];
  for (final fixture in expandedGenres) {
    test(
        '${fixture.query} sends the exact category and requires verified genre',
        () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        final url = request.url;
        requests.add(url);
        if (url.path == '/search') return _html(_index([41, 42, 43, 44]));
        final detail = switch (url.queryParameters['v']) {
          '41' => _detail('2026-01-01', fixture.detail),
          '42' => _detail(
              '2026-01-01',
              fixture.genre == HanimeGenre.mmd ? '3DCG' : 'MMD',
              extraTag:
                  '<a href="/search?tags[]=${fixture.query}">category tag</a>',
            ),
          '43' => _detail(
              '2026-01-01',
              fixture.detail,
              extraTag: '<a href="/search?tags[]=loli">loli</a>',
            ),
          _ => _detail(
              '2026-01-01',
              '2.5D',
              extraTag:
                  '<a href="/search?tags[]=${fixture.query}">category tag</a>',
            ),
        };
        return _html(detail);
      });
      addTearDown(client.close);
      final page = await HanimeFeedSource(
        client: client,
        query: 'fixture',
        browseOptions: HanimeBrowseOptions(
            sort: HanimeSort.weekly, genres: [fixture.genre]),
      ).fetchPage();
      expect(requests.first.queryParameters, {
        'page': '1',
        'query': 'fixture',
        'sort': '本週排行',
        'genre': fixture.query,
      });
      expect(page.items.map((item) => item.id), ['hanime:41']);
    });
  }

  test('2.5D has an independent route and is not inferred from 3DCG/MMD',
      () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      final url = request.url;
      requests.add(url);
      if (url.path == '/search') return _html(_index([41, 42, 43, 44]));
      final detail = switch (url.queryParameters['v']) {
        '41' => _detail('2026-01-01', '2.5D').replaceFirst(
            '2.5D</a>', '2.5D</a><a href="/search?genre=3DCG">3DCG</a>'),
        '42' => _detail('2026-01-01', '3DCG'),
        '43' => _detail('2026-01-01', 'MMD'),
        _ => _detail('2026-01-01', '2.5D'),
      };
      return _html(detail);
    });
    addTearDown(client.close);

    for (final (genre, query, ids) in [
      (HanimeGenre.hybrid25d, '2.5D', ['hanime:41', 'hanime:44']),
      (HanimeGenre.cg3d, '3DCG', ['hanime:42']),
      (HanimeGenre.mmd, 'MMD', ['hanime:43']),
    ]) {
      requests.clear();
      final page = await HanimeFeedSource(
        client: client,
        browseOptions:
            HanimeBrowseOptions(sort: HanimeSort.daily, genres: [genre]),
      ).fetchPage();
      expect(requests.first.queryParameters,
          {'page': '1', 'sort': '本日排行', 'genre': query});
      expect(page.items.map((item) => item.id), ids);
    }
  });

  test(
      'latest/default union visits only two classes per round, keeps cursors and merges evidence',
      () async {
    final searches = <String>[];
    var inFlight = 0;
    var peak = 0;
    final client = MockClient((request) async {
      final url = request.url;
      if (url.path == '/search') {
        final genre = url.queryParameters['genre'];
        final page = url.queryParameters['page'];
        searches.add('$genre:$page');
        expect(url.queryParametersAll['genre'], hasLength(1));
        expect(url.queryParameters['query'], 'fixture');
        expect(url.queryParameters.containsKey('sort'), isFalse);
        return _html(switch ((genre, page)) {
          ('裏番', '1') => _index([41, 42], next: 2),
          ('裏番', '2') => _index([45]),
          ('3DCG', '1') => _index([41, 43], next: 2),
          ('3DCG', '2') => _index([46]),
          ('MMD', '1') => _index([44]),
          _ => _index([]),
        });
      }
      inFlight++;
      if (inFlight > peak) peak = inFlight;
      await Future<void>.delayed(Duration.zero);
      inFlight--;
      return _html(switch (url.queryParameters['v']) {
        '41' => _detail('2021-01-01', '裏番').replaceFirst(
            '裏番</a>', '裏番</a><a href="/search?genre=3DCG">3DCG</a>'),
        '42' => _detail('2022-01-01', '裏番'),
        '43' => _detail('2023-01-01', '3DCG'),
        '44' => _detail('2024-01-01', 'MMD'),
        '45' => _detail('2025-01-01', '裏番'),
        _ => _detail('2020-01-01', '3DCG'),
      });
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(
      client: client,
      query: 'fixture',
      browseOptions: HanimeBrowseOptions(
        sort: HanimeSort.standard,
        genres: [HanimeGenre.mmd, HanimeGenre.cg3d, HanimeGenre.anime],
      ),
    );
    final controller =
        FeedController(sources: [source], onDispose: source.cancelBrowse);
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(searches, ['裏番:1', '3DCG:1']);
    expect(_ids(controller), ['hanime:43', 'hanime:42', 'hanime:41']);
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(searches, ['裏番:1', '3DCG:1', 'MMD:1', '裏番:2']);
    await controller.loadMore();
    expect(searches.last, '3DCG:2');
    expect(controller.hasMore, isFalse);
    expect(_ids(controller), [
      'hanime:45',
      'hanime:44',
      'hanime:43',
      'hanime:42',
      'hanime:41',
      'hanime:46'
    ]);
    expect(peak, 2);
  });

  test('union exposes partial failure and reaches later classes', () async {
    final searches = <String>[];
    final client = MockClient((request) async {
      final url = request.url;
      if (url.path != '/search') return _html(_detail('2026-01-01', 'MMD'));
      final genre = url.queryParameters['genre']!;
      searches.add(genre);
      return genre == 'MMD' ? _html(_index([41])) : http.Response('', 403);
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(
      client: client,
      browseOptions: HanimeBrowseOptions(
        sort: HanimeSort.latest,
        genres: [HanimeGenre.anime, HanimeGenre.cg3d, HanimeGenre.mmd],
      ),
    );
    final first = await source.fetchPage();
    expect(first.items, isEmpty);
    expect(first.availability, FeedAvailability.incomplete);
    expect(first.nextCursor, isNotNull);
    expect(searches, ['裏番', '3DCG']);
    final second = await source.fetchPage(cursor: first.nextCursor);
    expect(second.items.map((i) => i.id), ['hanime:41']);
    expect(second.nextCursor, isNull);
    expect(searches, ['裏番', '3DCG', 'MMD']);
  });

  test('overlapping union fetches share one transport budget', () async {
    final gate = Completer<http.Response>();
    final searches = <String>[];
    final client = MockClient((request) {
      searches.add(request.url.queryParameters['genre']!);
      return searches.length == 1
          ? gate.future
          : Future.value(_html(_index([])));
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(
      client: client,
      browseOptions: HanimeBrowseOptions(
        sort: HanimeSort.latest,
        genres: [HanimeGenre.anime, HanimeGenre.cg3d],
      ),
    );
    final first = source.fetchPage();
    await Future<void>.delayed(Duration.zero);
    expect(searches, ['裏番']);
    final overlapping = source.fetchPage();
    await Future<void>.delayed(Duration.zero);
    expect(searches, ['裏番']);
    gate.complete(_html(_index([])));
    await Future.wait([first, overlapping]);
    expect(searches, ['裏番', '裏番', '3DCG']);
  });

  test('cancelling a union stops before the next category', () async {
    final gate = Completer<http.Response>();
    final searches = <String>[];
    final client = MockClient((request) {
      searches.add(request.url.queryParameters['genre']!);
      return gate.future;
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(
      client: client,
      browseOptions: HanimeBrowseOptions(
        sort: HanimeSort.latest,
        genres: [HanimeGenre.anime, HanimeGenre.cg3d, HanimeGenre.mmd],
      ),
    );
    final fetch = source.fetchPage();
    await Future<void>.delayed(Duration.zero);
    expect(searches, ['裏番']);
    source.cancelBrowse();
    gate.complete(_html(_index([])));
    expect((await fetch).items, isEmpty);
    expect(searches, ['裏番']);
  });

  test('ranking uses remote order across pages, refresh and NSFW filtering',
      () async {
    final requests = <Uri>[];
    var searches = 0;
    final firstReview = Completer<void>();
    final client = MockClient((request) async {
      final url = request.url;
      if (url.path == '/search') {
        requests.add(url);
        switch (searches++) {
          case 0:
            return _html(_index([41, 42, 43], next: 2));
          case 1:
            return _html(_index([44, 41]));
          default:
            return _html(_index([44, 42]));
        }
      }
      final id = url.queryParameters['v'];
      switch (id) {
        case '41':
          await firstReview.future;
          return _html(_detail('2020-01-01', '3DCG'));
        case '42':
          if (!firstReview.isCompleted) firstReview.complete();
          return _html(_detail('2024-01-01', '3DCG'));
        case '43':
          return _html(_detail('2023-01-01', 'MMD', extraTag: '3DCG'));
        default:
          return _html(_detail('2025-01-01', '3DCG'));
      }
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(
      client: client,
      query: 'fixture',
      pageSize: 2,
      detailConcurrency: 2,
      browseOptions: HanimeBrowseOptions(
          sort: HanimeSort.weekly, genres: [HanimeGenre.cg3d]),
    );
    final controller = FeedController(
      sources: [source],
      preserveSingleSourceOrder: true,
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(_ids(controller), ['hanime:41', 'hanime:42']);
    expect(controller.items, isEmpty);
    expect(controller.hasMore, isTrue);

    // Page 1 within-page cursor first attempts the MMD entry and rejects it,
    // even though it has a freeform 3DCG tag. The following call goes to page 2.
    await controller.loadMore();
    expect(_ids(controller), ['hanime:41', 'hanime:42']);
    expect(requests, hasLength(1));
    await controller.loadMore();
    expect(_ids(controller), ['hanime:41', 'hanime:42', 'hanime:44']);
    expect(
      controller.itemsForSourceKeys(
          {source.key}, NsfwFilter.includeNsfw).map((item) => item.id),
      ['hanime:41', 'hanime:42', 'hanime:44'],
    );
    expect(requests.last.queryParameters, {
      'page': '2',
      'query': 'fixture',
      'sort': '本週排行',
      'genre': '3DCG',
    });

    await controller.refresh();
    expect(_ids(controller), ['hanime:44', 'hanime:42']);
    expect(requests.last.queryParameters['page'], '1');
    expect(controller.hasMore, isFalse);
  });
}
