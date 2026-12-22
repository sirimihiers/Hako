import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/data/hanime_feed_cache.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _html(String body) => http.Response(
      body,
      200,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );

FeedItem _hanimeItem(
  String id, {
  List<String> tags = const ['animation', '2D動畫'],
}) =>
    FeedItem(
      id: 'hanime:$id',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=$id',
      authorName: 'Hanime1',
      tags: tags,
      publishedAt: DateTime.utc(2026),
    );

String _watchPage(
  String id,
  List<String> tags, {
  bool hasAnimationCategory = true,
  String genre = '2D動畫',
}) {
  final tagLinks = tags.map((tag) => '''
    <div class="single-video-tag">
      <a href="/search?tags%5B%5D=${Uri.encodeQueryComponent(tag)}">$tag</a>
    </div>
    ''').join();
  final category = hasAnimationCategory
      ? '''<div class="video-description-panel">
             <a href="/search?genre=${Uri.encodeQueryComponent(genre)}">$genre</a>
           </div>'''
      : '';
  return '''
<!doctype html>
<html>
<head>
  <meta property="og:title" content="Episode $id &amp; Extra">
  <meta property="og:image" content="https://images.example.test/$id.jpg">
</head>
<body>
  <div class="video-tags-wrapper">
    $tagLinks
  </div>
  $category
  <video id="player" controls>
    <source src="https://video.hanime1.me/$id.mp4" type="video/mp4">
    <source src="https://media.example.test/$id.mp4" type="video/mp4">
  </video>
</body>
</html>
''';
}

void main() {
  test('网页标签保留链接和可见标签，拒绝其他作品或缺少动画分类的页面', () {
    final page = hanimeWatchUri('123').toString();
    final scan = <String, dynamic>{
      'url': page,
      'canonical': '/watch?v=123',
      'hasEmbeddedContent': false,
      'tags': [
        {'href': '/search?tags%5B%5D=R-18', 'text': '#Animation (42)'},
      ],
      'genres': [
        {'href': '/search?genre=MMD', 'text': 'MMD'},
      ],
    };
    expect(parseHanimeWebTags(scan, page), ['R-18', 'Animation', 'MMD']);
    expect(parseHanimeWebTags({...scan, 'genres': []}, page), isNull);
    expect(
        parseHanimeWebTags(
            {...scan, 'url': hanimeWatchUri('456').toString()}, page),
        isNull);
    expect(parseHanimeWebTags({...scan, 'canonical': '/watch?v=456'}, page),
        isNull);
  });

  test('2.5D 与多辅助 genre 网页与原生详情可正常解析，实拍与黑名单门禁不变', () {
    final page = hanimeWatchUri('123').toString();
    const hybrid = (href: '/search?genre=2.5D', text: '2.5D');
    const animation = (href: '/search?genre=3DCG', text: '3DCG');
    const auxiliary = (href: '/search?genre=同人作品', text: '同人作品');
    const trailer = (href: '/search?genre=新番預告', text: '新番預告');
    const liveAction = (href: '/search?genre=實寫', text: '實寫');
    const outside =
        (href: 'https://other.invalid/search?genre=3DCG', text: '3DCG');
    const textOnly = (href: '/search?genreName=3DCG', text: '3DCG');
    const clean = ['animation', 'R-18'];

    String html(
      List<({String href, String text})> genres,
      List<String> tags,
    ) =>
        _watchPage('123', tags, hasAnimationCategory: false).replaceFirst(
          '<video',
          '<div class="video-description-panel">'
              '${genres.map((g) => '<a href="${g.href}">${g.text}</a>').join()}'
              '</div><video',
        );

    Map<String, dynamic> web(
      List<({String href, String text})> genres,
      List<String> tags,
    ) =>
        {
          'url': page,
          'canonical': '/watch?v=123',
          'hasEmbeddedContent': false,
          'tags': [
            for (final tag in tags)
              {
                'href': '/search?tags%5B%5D=${Uri.encodeQueryComponent(tag)}',
                'text': tag
              },
          ],
          'genres': [
            for (final genre in genres)
              {'href': genre.href, 'text': genre.text},
          ],
        };

    final native = parseHanimeDetailWithQualities(
        html([hybrid, animation], clean), '123',
        playback: true);
    expect(native?.genres, {'2.5D', '3DCG'});
    expect(native?.item.tags, ['animation', 'R-18', '2.5D', '3DCG']);
    expect(native?.streams, hasLength(1));
    expect(parseHanimeWebTags(web([hybrid, animation], clean), page),
        native?.item.tags);

    final pure25d = parseHanimeDetailWithQualities(
        html([hybrid], [...clean, '2.5D']), '123');
    expect(pure25d?.item.tags, ['animation', 'R-18', '2.5D']);
    expect(parseHanimeWebTags(web([hybrid], [...clean, '2.5D']), page),
        pure25d?.item.tags);

    final withAuxiliary = parseHanimeDetailWithQualities(
        html([animation, auxiliary, trailer], ['animation']), '123');
    expect(withAuxiliary?.item.rating, ContentRating.adult);
    expect(withAuxiliary?.item.tags, ['animation', '3DCG']);

    final hybrid25dAdult =
        parseHanimeDetailWithQualities(html([hybrid], ['騎乘位', '巨乳']), '123');
    expect(hybrid25dAdult?.item.rating, ContentRating.adult);
    expect(hybrid25dAdult?.item.hasExplicitAdultRating, isFalse);
    expect(hybrid25dAdult?.item.tags, ['騎乘位', '巨乳', '2.5D']);

    for (final rejected in [
      (genres: [outside], tags: clean),
      (genres: [textOnly], tags: clean),
      (genres: [hybrid, liveAction], tags: clean),
      (genres: [hybrid, animation], tags: [...clean, '真人版']),
      (genres: [animation], tags: [...clean, 'Cosplay']),
      (genres: [auxiliary, trailer], tags: clean),
    ]) {
      expect(
          parseHanimeDetailWithQualities(
              html(rejected.genres, rejected.tags), '123',
              playback: true),
          isNull,
          reason: '$rejected');
      expect(
          parseHanimeWebTags(web(rejected.genres, rejected.tags), page), isNull,
          reason: '$rejected');
    }
  });

  test('网页与原生详情过滤标签区 Material Icon 噪声词并保留真实标签', () {
    final page = hanimeWatchUri('123').toString();
    const iconNoise = [
      'add',
      'Remove',
      '#add_circle',
      'REMOVE_CIRCLE (12)',
      'close',
      'CHECK',
      'edit',
      'more_horiz',
      'more_vert',
    ];
    final body = '''
<!doctype html>
<html><body>
  <div class="video-tags-wrapper">
    <div class="single-video-tag"><a href="/search?tags%5B%5D=%E5%B7%A8%E4%B9%B3">巨乳</a></div>
    <div class="single-video-tag"><a href="/search?tags%5B%5D=%E9%A8%8E%E4%B9%98%E4%BD%8D">#騎乘位 (8)</a></div>
    ${iconNoise.map((text) => '<div class="single-video-tag"><a href="#">$text</a></div>').join()}
    <div class="single-video-tag"><a href="/search?tags%5B%5D=add">add</a></div>
  </div>
  <div class="video-description-panel">
    <a href="/search?genre=2.5D">2.5D</a>
  </div>
</body></html>
''';
    final detail = parseHanimeDetailWithQualities(body, '123');
    expect(detail, isNotNull);
    expect(detail!.item.rating, ContentRating.adult);
    expect(detail.item.tags, ['巨乳', '騎乘位', '2.5D']);

    final scan = <String, dynamic>{
      'url': page,
      'canonical': '/watch?v=123',
      'hasEmbeddedContent': false,
      'tags': [
        {'href': '/search?tags%5B%5D=%E5%B7%A8%E4%B9%B3', 'text': '巨乳'},
        {
          'href': '/search?tags%5B%5D=%E9%A8%8E%E4%B9%98%E4%BD%8D',
          'text': '#騎乘位 (8)'
        },
        for (final text in iconNoise) {'href': '#', 'text': text},
        {'href': '/search?tags%5B%5D=remove', 'text': 'remove'},
      ],
      'genres': [
        {'href': '/search?genre=2.5D', 'text': '2.5D'},
      ],
    };
    expect(parseHanimeWebTags(scan, page), ['巨乳', '騎乘位', '2.5D']);

    final noiseOnlyBody = '''
<!doctype html>
<html><body>
  <div class="video-tags-wrapper">
    <div class="single-video-tag"><a href="#">add</a></div>
    <div class="single-video-tag"><a href="#">remove</a></div>
  </div>
  <div class="video-description-panel">
    <a href="/search?genre=2.5D">2.5D</a>
  </div>
</body></html>
''';
    expect(parseHanimeDetailWithQualities(noiseOnlyBody, '123'), isNull);
    expect(
      parseHanimeWebTags({
        ...scan,
        'tags': [
          {'href': '#', 'text': 'add'},
          {'href': '#', 'text': 'remove'},
        ],
      }, page),
      isNull,
    );
  });

  test('已关闭的 Hanime1 不会由在线筛选的旧来源和已加载条目补回', () {
    const prefs =
        SourcesPreferences(enableHanime: false, hanimeBookmarks: ['123']);
    final options = collectOnlineTagSearchSourceOptions(
      prefs: prefs,
      activeSources: [
        HanimeFeedSource(),
        HanimeFeedSource(bookmarks: ['123'])
      ],
      loadedItems: [_hanimeItem('123')],
    );
    expect(options.map((option) => option.key),
        isNot(contains(anyOf('hanime', 'hanimeBookmarks'))));
  });

  test('解析视频并去重，拦截缺标签、缺动画分类、命中黑名单和外链的条目', () async {
    final watchedIds = <String>[];
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.scheme, 'https');
      expect(request.url.host, 'hanime1.me');
      if (request.url.path == '/search') {
        expect(request.url.queryParameters, {'page': '1', 'sort': '最新上傳'});
        return _html('''
<a href="/watch?v=129">Unrelated link outside the results</a>
<div class="content-padding-new">
  <div class="horizontal-card"><a href="/watch?v=123">Episode 123</a></div>
  <div class="horizontal-card"><a href="/watch?v=123">Duplicate</a></div>
  <div class="horizontal-card"><a href="/watch?v=124">Untagged</a></div>
  <div class="horizontal-card"><a href="/watch?v=125">Blocked tag</a></div>
  <div class="horizontal-card"><a href="/watch?v=126">Blocked tag</a></div>
  <div class="horizontal-card"><a href="/watch?v=127">Blocked tag</a></div>
  <div class="horizontal-card"><a href="/watch?v=128">No category</a></div>
  <div class="horizontal-card">
    <a href="https://hanime1.me.example.test/watch?v=130">External link</a>
  </div>
</div>
''');
      }

      expect(request.url.path, '/watch');
      final id = request.url.queryParameters['v']!;
      watchedIds.add(id);
      final List<String> tags = switch (id) {
        '123' => ['animation'],
        '124' => [],
        '125' => ['animation', 'Underage'],
        '126' => ['Cosplay'],
        '127' => ['正太'],
        '128' => ['animation', '2D動畫'],
        _ => throw StateError('Unexpected detail request for $id'),
      };
      return _html(_watchPage(id, tags, hasAnimationCategory: id != '128'));
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client);

    final page = await source.fetchPage();

    expect(source.id, SourceId.hanime);
    expect(source.key, 'hanime');
    expect(watchedIds,
        unorderedEquals(['123', '124', '125', '126', '127', '128']));
    expect(page.items, hasLength(1));
    expect(page.nextCursor, isNull);

    final item = page.items.single;
    expect(item.id, 'hanime:123');
    expect(item.source, SourceId.hanime);
    expect(item.title, 'Episode 123 & Extra');
    expect(item.kind, MediaKind.video);
    expect(item.rating, ContentRating.adult);
    expect(item.hasExplicitAdultRating, isFalse);
    expect(item.tags, contains('animation'));
    expect(item.thumbnailUrl, 'https://images.example.test/123.jpg');
    expect(item.pageUrl, 'https://hanime1.me/watch?v=123');
    expect(item.mediaUrl, isEmpty);
  });

  test('解析播放时重新验证作品标签并仅返回同站 HTTPS 地址', () async {
    var tags = ['animation', 'R-18'];
    final client = MockClient((request) async {
      expect(request.url.toString(), 'https://hanime1.me/watch?v=123');
      return _html(_watchPage('123', tags));
    });
    addTearDown(client.close);
    final item = _hanimeItem('123');

    final resolved = await resolveHanimeVideo(item, client: client);
    expect(resolved, isNotNull);
    expect(resolved!.item.hasExplicitAdultRating, isTrue);
    expect(resolved.streams.map((uri) => uri.toString()), [
      'https://video.hanime1.me/123.mp4',
    ]);

    tags = ['animation', 'Cosplay'];
    expect(await resolveHanimeVideo(item, client: client), isNull);
  });

  test('播放解析放行 vdownload 直链并按 480/720/1080/2160 排序', () async {
    final client = MockClient((request) async {
      expect(request.url.toString(), 'https://hanime1.me/watch?v=123');
      return _html('''
<video id="player">
  <source src="https://vdownload.hembed.com/123-2160p.mp4?secure=x" size="2160" />
  <source src="https://vdownload.hembed.com/123-1080p.mp4?secure=x" size="1080" />
  <source src="https://vdownload.hembed.com/123-720p.mp4?secure=x" size="720" />
  <source src="https://vdownload.hembed.com/123-480p.mp4?secure=x" size="480" />
</video>
<div class="video-tags-wrapper">
  <div class="single-video-tag"><a href="/search?tags[]=animation">animation</a></div>
</div>
<div class="video-description-panel">
  <a href="/search?genre=2D動畫">2D動畫</a>
</div>
''');
    });
    addTearDown(client.close);
    final resolved =
        await resolveHanimeVideo(_hanimeItem('123'), client: client);
    expect(resolved, isNotNull);
    expect(resolved!.streams.map((uri) => uri.toString()), [
      'https://vdownload.hembed.com/123-480p.mp4?secure=x',
      'https://vdownload.hembed.com/123-720p.mp4?secure=x',
      'https://vdownload.hembed.com/123-1080p.mp4?secure=x',
      'https://vdownload.hembed.com/123-2160p.mp4?secure=x',
    ]);
  });

  test('每批最多读取八条详情并在翻页时保留查询词', () async {
    final requestedPages = <String>[];
    final watchedIds = <String>[];
    const query = 'night scene & sky';
    final client = MockClient((request) async {
      final uri = request.url;
      if (uri.path == '/watch') {
        final id = uri.queryParameters['v']!;
        watchedIds.add(id);
        return _html(_watchPage(id, ['animation']));
      }
      expect(uri.path, '/search');
      expect(uri.queryParameters['query'], query);
      final page = uri.queryParameters['page']!;
      requestedPages.add(page);
      final ids =
          page == '1' ? [for (var id = 201; id <= 209; id++) id] : [210];
      final cards = ids.map((id) => '''
<div class="horizontal-card"><a href="/watch?v=$id">Episode $id</a></div>
''').join();
      final linkedPage = page == '1' ? '2' : '1';
      return _html('''
<div class="content-padding-new">
  $cards
</div>
<ul class="pagination">
  <li class="page-item"><a class="page-link"
    href="/search?page=$linkedPage&amp;query=${Uri.encodeQueryComponent(query)}"
    >$linkedPage</a></li>
</ul>
''');
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client, query: query);

    final first = await source.fetchPage();
    expect(first.items.map((item) => item.id), [
      for (var id = 201; id <= 208; id++) 'hanime:$id',
    ]);
    expect(watchedIds, hasLength(8));
    expect(first.nextCursor, isNotNull);

    final second = await source.fetchPage(cursor: first.nextCursor);
    expect(second.items.map((item) => item.id), ['hanime:209']);
    expect(watchedIds, hasLength(9));
    expect(second.nextCursor, isNotNull);

    final third = await source.fetchPage(cursor: second.nextCursor);
    expect(third.items.map((item) => item.id), ['hanime:210']);
    expect(third.nextCursor, isNull);
    expect(requestedPages, ['1', '2']);
  });

  test('详情暂时无法读取时重试同一候选页，无内容不等于零候选', () async {
    var watchAttempts = 0;
    final indexPages = <String>[];
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        final page = request.url.queryParameters['page']!;
        indexPages.add(page);
        if (page == '1') {
          return _html('''
<div class="content-padding"></div>
<a rel="next" href="/search?page=2">Next</a>
''');
        }
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=123">Synthetic</a></div>
</div>
''');
      }
      switch (watchAttempts++) {
        case 0:
          return http.Response('Unavailable', 503);
        case 1:
          return _html('<html><body>Unexpected watch markup</body></html>');
        default:
          return _html(_watchPage('123', ['animation', 'Underage']));
      }
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client);
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.availabilityForSource(source.key),
        FeedAvailability.upstreamEmpty);
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(controller.errors, contains(source.key));
    expect(controller.hasMore, isFalse);
    await controller.retrySource(source.key);
    expect(controller.errors, contains(source.key));
    await controller.retrySource(source.key);
    expect(controller.errors, isEmpty);
    expect(controller.allAllowedItems, isEmpty);
    expect(controller.availabilityForSource(source.key),
        FeedAvailability.candidates);
    expect(indexPages, ['1', '2']);
    expect(watchAttempts, 3);
  });

  test('部分详情失败时保留已核验作品并标记结果不完整', () async {
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=123">Fixture A</a></div>
  <div class="horizontal-card"><a href="/watch?v=124">Fixture B</a></div>
</div>
''');
      }
      return request.url.queryParameters['v'] == '123'
          ? _html(_watchPage('123', ['animation']))
          : http.Response('Unavailable', 503);
    });
    addTearDown(client.close);
    final page = await HanimeFeedSource(client: client).fetchPage();
    expect(page.availability, FeedAvailability.incomplete);
    expect(page.items.map((item) => item.id), ['hanime:123']);
  });

  test('卡片列表格式无法识别时，不当作站点零作品', () async {
    final client = MockClient((_) async => _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/new-format/123">Synthetic</a></div>
</div>
'''));
    addTearDown(client.close);
    await expectLater(HanimeFeedSource(client: client).fetchPage(),
        throwsA(isA<FeedSourceException>()));
  });

  test('列表请求失败时报告来源错误', () async {
    final client = MockClient((_) async => http.Response('Unavailable', 503));
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client);

    await expectLater(
      source.fetchPage(),
      throwsA(isA<FeedSourceException>()
          .having((error) => error.notConfigured, 'notConfigured', isFalse)),
    );
  });

  test('列表错误分类仅取受控选项，不泄露诊断原文', () async {
    const sentinel = 'PRIVATE_RESPONSE_TOKEN';
    final cases = <(
      FutureOr<http.Response> Function(http.Request),
      HanimeFeedFailureKind
    )>[
      ((_) => http.Response(sentinel, 403), HanimeFeedFailureKind.accessDenied),
      ((_) => http.Response(sentinel, 429), HanimeFeedFailureKind.rateLimited),
      (
        (_) => http.Response(sentinel, 503),
        HanimeFeedFailureKind.pageUnavailable
      ),
      ((_) => throw TimeoutException(sentinel), HanimeFeedFailureKind.timeout),
      (
        (_) => throw http.ClientException(sentinel),
        HanimeFeedFailureKind.transport
      ),
      (
        (_) => _html('<title>Just a Moment</title><p>$sentinel</p>'),
        HanimeFeedFailureKind.verificationRequired
      ),
      (
        (_) => _html('<main>$sentinel</main>'),
        HanimeFeedFailureKind.pageFormat
      ),
    ];
    for (final (respond, expected) in cases) {
      final client = MockClient((request) async => respond(request));
      addTearDown(client.close);
      final source = HanimeFeedSource(client: client);
      await expectLater(
        source.fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expected)
            .having((e) => e.stage, 'stage', HanimeFeedStage.listing)
            .having((e) => e.message, 'message', isNot(contains(sentinel)))
            .having(
                (e) => e.displayMessage, 'display', isNot(contains(sentinel)))),
      );
    }
  });

  test('设备离线与 TLS 传输失败保持独立分类且不泄露异常正文', () async {
    const sentinel = 'PRIVATE_TRANSPORT_TOKEN';
    final cases = <(
      FutureOr<http.Response> Function(http.Request),
      HanimeFeedFailureKind,
      String,
    )>[
      (
        (_) => throw SocketException(sentinel),
        HanimeFeedFailureKind.offline,
        '设备当前离线',
      ),
      (
        (_) => throw HandshakeException(sentinel),
        HanimeFeedFailureKind.transport,
        'TLS/代理/传输失败',
      ),
      (
        (_) => throw TlsException(sentinel),
        HanimeFeedFailureKind.transport,
        'TLS/代理/传输失败',
      ),
    ];
    for (final (respond, expected, displayText) in cases) {
      final client = MockClient((request) async => respond(request));
      addTearDown(client.close);
      await expectLater(
        HanimeFeedSource(client: client).fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expected)
            .having((e) => e.displayMessage, 'display', contains(displayText))
            .having((e) => e.message, 'message', isNot(contains(sentinel)))),
      );
    }
  });

  test('详情全失败保留同类原因，混合原因不误称为单一限制', () async {
    const index = '<div class="content-padding">'
        '<div class="horizontal-card"><a href="/watch?v=123">A</a></div>'
        '<div class="horizontal-card"><a href="/watch?v=124">B</a></div></div>';
    for (final mixed in [false, true]) {
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add(request.url.path);
        if (request.url.path == '/search') return _html(index);
        return http.Response('PRIVATE_PAYLOAD',
            mixed && request.url.queryParameters['v'] == '124' ? 410 : 403);
      });
      addTearDown(client.close);
      final controller =
          FeedController(sources: [HanimeFeedSource(client: client)]);
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.allAllowedItems, isEmpty);
      expect(
          controller.errors[SourceId.hanime.name],
          isA<HanimeFeedFailure>()
              .having((e) => e.stage, 'stage', HanimeFeedStage.details)
              .having(
                  (e) => e.hanimeKind,
                  'hanimeKind',
                  mixed
                      ? HanimeFeedFailureKind.detailsUnavailable
                      : HanimeFeedFailureKind.accessDenied));
      expect(requests, ['/search', '/watch', '/watch']);
    }
  });

  test('书签可保存和恢复，只请求已保存的作品且默认隐藏成人条目', () async {
    final dir = await Directory.systemTemp.createTemp('hanime_bookmarks_test_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/sources_prefs.json');
    Future<File> resolveFile() async => file;

    final store = SourcesStore(
      initial: const SourcesPreferences(
        enableHanime: true,
        enableDanbooru: true,
        blueskyHandles: [],
        deviantArtTags: [],
      ),
      resolveFile: resolveFile,
    );
    addTearDown(store.dispose);
    final item = _hanimeItem('123');
    await store.toggleHanimeBookmark(item);
    await store.toggleHanimeBookmark(
      _hanimeItem('124', tags: ['animation', '2D動畫', 'Cosplay']),
    );
    expect(store.prefs.hanimeBookmarks, ['123']);

    final restored = SourcesStore(resolveFile: resolveFile);
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.prefs.hanimeBookmarks, ['123']);

    final selected = collectOnlineTagSearchSourceOptions(prefs: restored.prefs)
        .singleWhere((option) => option.sourceId == SourceId.hanimeBookmarks);
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.url.toString());
      expect(request.url.toString(), item.pageUrl);
      return _html(_watchPage('123', ['animation', 'R-18']));
    });
    addTearDown(client.close);
    final sources = restored.prefs.buildSelectedOnlineSearchSources(
      'animation',
      selectedMatches: selected.matchesFeedSource,
      client: client,
    );
    expect(sources.map((source) => source.id), [SourceId.hanimeBookmarks]);
    final controller = FeedController(sources: sources);
    addTearDown(controller.dispose);
    await controller.refresh();

    expect(requests, [item.pageUrl]);
    expect(controller.errors, isEmpty);
    expect(controller.items, isEmpty);
    expect(
      controller.itemsFor(NsfwFilter.includeNsfw).map((entry) => entry.id),
      [item.id],
    );

    await restored.toggleHanimeBookmark(item);
    expect(restored.prefs.hanimeBookmarks, isEmpty);
    final reloaded = SourcesStore(resolveFile: resolveFile);
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.prefs.enableHanime, isTrue);
    expect(reloaded.prefs.hanimeBookmarks, isEmpty);
  });

  test('来源默认关闭，启用后可持久化并出现在发现和在线搜索来源组合中', () {
    final client = MockClient((request) {
      throw StateError('Unexpected request ${request.url}');
    });
    addTearDown(client.close);
    const defaults = SourcesPreferences(
      enableDanbooru: true,
      blueskyHandles: [],
      deviantArtTags: [],
    );
    expect(defaults.enableHanime, isFalse);
    expect(SourcesPreferences.fromJson({}).enableHanime, isFalse);
    expect(defaults.buildSources(client: client).map((source) => source.key),
        ['danbooru']);
    expect(collectDiscoverSourceOptions(prefs: defaults).map((o) => o.key),
        isNot(contains('hanime')));
    expect(
        collectOnlineTagSearchSourceOptions(prefs: defaults).map((o) => o.key),
        isNot(contains('hanime')));

    final prefs = SourcesPreferences.fromJson(
      defaults.copyWith(enableHanime: true).toJson(),
    );
    expect(prefs.enableHanime, isTrue);
    expect(prefs.copyWith(enableHanime: false).enableHanime, isFalse);
    expect(prefs.enabledCount, 2);
    expect(prefs.summary, contains('Hanime1'));
    expect(prefs.buildSources(client: client).map((source) => source.key),
        unorderedEquals(['danbooru', 'hanime']));
    expect(
        prefs
            .buildTagSearchSources('animation', client: client)
            .map((source) => source.key),
        unorderedEquals(['danbooru', 'hanime']));
    expect(
        prefs
            .buildDiscoverTagSources(
              tagQuery: 'animation',
              pixivWord: 'animation',
              client: client,
            )
            .map((source) => source.key),
        unorderedEquals(['danbooru', 'hanime']));

    final discoverOptions = collectDiscoverSourceOptions(prefs: prefs);
    expect(discoverOptions.where((option) => option.key == 'hanime'),
        hasLength(1));
    final searchOptions = collectOnlineTagSearchSourceOptions(prefs: prefs);
    final selected =
        searchOptions.singleWhere((option) => option.key == 'hanime');
    expect(selected.sourceId, SourceId.hanime);
    expect(
      prefs
          .buildSelectedOnlineSearchSources(
            'animation',
            selectedMatches: selected.matchesFeedSource,
            client: client,
          )
          .map((source) => source.key),
      ['hanime'],
    );
  });

  test('HanimeFeedCache 支持 genres 持久化、旧缓存回退、批量写入与 LRU 容量上限', () async {
    final dir = await Directory.systemTemp.createTemp('hanime_cache_test_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/cache.json');
    // 写入一条不带 genres 的旧版缓存条目。
    await file.writeAsString('''
{
  "version": 1,
  "items": {
    "hanime:1": {
      "pageUrl": "https://hanime1.me/watch?v=1",
      "authorName": "Legacy",
      "tags": ["animation", "3DCG"],
      "publishedAt": "2026-01-01T00:00:00.000Z",
      "savedAt": "${DateTime.now().toUtc().toIso8601String()}"
    }
  }
}
''');

    final cache = HanimeFeedCache(resolveFile: () async => file, maxEntries: 2);
    await cache.load();
    // 旧缓存仅在 HanimeGenre.all 命中，按分类筛选时回源补全。
    expect(cache.read('hanime:1')?.authorName, 'Legacy');
    expect(cache.read('hanime:1', genre: HanimeGenre.cg3d), isNull);

    await cache.writeAll([
      (
        item: _hanimeItem('2', tags: ['animation', 'MMD']),
        genres: {'MMD'},
      ),
      (
        item: _hanimeItem('3', tags: ['animation', '2D動畫']),
        genres: {'2D動畫'},
      ),
    ]);
    // 容量上限为 2，最久未用的 hanime:1 已被淘汰。
    expect(cache.read('hanime:1'), isNull);
    expect(cache.read('hanime:2', genre: HanimeGenre.mmd), isNotNull);
    expect(cache.read('hanime:2', genre: HanimeGenre.cg3d), isNull);

    final reopened =
        HanimeFeedCache(resolveFile: () async => file, maxEntries: 2);
    await reopened.load();
    expect(reopened.read('hanime:2', genre: HanimeGenre.mmd), isNotNull);
    expect(
        reopened.read('hanime:3', genre: HanimeGenre.animation2d), isNotNull);
  });

  test('HanimeFeedSource 分类命中缓存复用且对在途详情去重', () async {
    final dir = await Directory.systemTemp.createTemp('hanime_dedupe_test_');
    addTearDown(() => dir.delete(recursive: true));
    final cache = HanimeFeedCache(
      resolveFile: () async => File('${dir.path}/cache.json'),
    );
    var watchHits = 0;
    final gate = Completer<void>();
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=901">One</a></div>
</div>
''');
      }
      watchHits++;
      await gate.future;
      return _html(_watchPage('901', ['animation', 'R-18']));
    });
    addTearDown(client.close);

    final sourceA = HanimeFeedSource(client: client, cache: cache);
    final sourceB = HanimeFeedSource(
      client: client,
      cache: cache,
      browseOptions: HanimeBrowseOptions(
          sort: HanimeSort.daily, genres: [HanimeGenre.animation2d]),
    );
    final pending = sourceA.fetchPage();
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    final pageA = await pending;
    expect(pageA.items.single.id, 'hanime:901');
    expect(watchHits, 1);

    // 切换到 2D動畫 分类时直接命中带 genres 的缓存，不再请求 /watch。
    final pageB = await sourceB.fetchPage();
    expect(pageB.items.single.id, 'hanime:901');
    expect(watchHits, 1);
  });

  test('同源并发详情请求通过 _inFlightDetails 合并去重', () async {
    var watchHits = 0;
    final gate = Completer<void>();
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=801">A</a></div>
  <div class="horizontal-card"><a href="/watch?v=802">B</a></div>
</div>
''');
      }
      watchHits++;
      if (request.url.queryParameters['v'] == '802') {
        await gate.future;
      }
      return _html(
          _watchPage(request.url.queryParameters['v']!, ['animation']));
    });
    addTearDown(client.close);
    final dir = await Directory.systemTemp.createTemp('hanime_inflight_test_');
    addTearDown(() => dir.delete(recursive: true));
    final cache = HanimeFeedCache(
      resolveFile: () async => File('${dir.path}/cache.json'),
    );
    final source = HanimeFeedSource(
      client: client,
      cache: cache,
      pageSize: 1,
      detailConcurrency: 1,
    );
    // 第一页取 801 并触发后台 _prefetch(802)，此时立即 loadMore 请求 802。
    final first = await source.fetchPage();
    expect(first.items.single.id, 'hanime:801');
    final secondFuture = source.fetchPage(cursor: first.nextCursor);
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    final second = await secondFuture;
    expect(second.items.single.id, 'hanime:802');
    expect(watchHits, 2);
  });

  test('正常目录和详情附带 Cloudflare 脚本时仍可解析，明确验证优先', () {
    const script =
        '<script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script>';
    const listing = '<div class="content-padding-new">'
        '<div class="horizontal-card"><a href="/watch?v=123">作品</a></div>'
        '</div>$script';
    expect(parseHanimeCards(listing, 1).cards.single.id, '123');
    final detail = _watchPage('123', ['animation', '2D動畫']);
    expect(parseHanimeDetailWithQualities('$detail$script', '123'), isNotNull);
    expect(
        isHanimeChallengePage(
            '$listing<script src="https://challenges.cloudflare.com/turnstile/v0/api.js"></script>'),
        isFalse);
    expect(isHanimeChallengePage('$listing<form id="challenge-form"></form>'),
        isTrue);
    expect(isHanimeChallengePage('<title>Just a moment...</title>$listing'),
        isTrue);
  });

  test('isHanimeChallengePage 精确识别 Cloudflare 验证标记且不误判普通页面', () {
    expect(isHanimeChallengePage(''), isFalse);
    expect(
        isHanimeChallengePage('<main>PRIVATE_RESPONSE_TOKEN</main>'), isFalse);
    expect(
        isHanimeChallengePage(
            '<html><body>Unexpected watch markup</body></html>'),
        isFalse);
    expect(isHanimeChallengePage(_watchPage('123', ['animation', '2D動畫'])),
        isFalse);

    expect(isHanimeChallengePage('<form id="challenge-form"></form>'), isTrue);
    expect(
        isHanimeChallengePage('<div id="cf-challenge-running"></div>'), isTrue);
    expect(isHanimeChallengePage('<div class="cf-turnstile"></div>'), isTrue);
    expect(isHanimeChallengePage('<title>Just a moment...</title>'), isTrue);
    expect(
        isHanimeChallengePage(
            '<script src="/cdn-cgi/challenge-platform/h/g/orchestrate"></script>'),
        isTrue);
    expect(isHanimeChallengePage('<div class="cf-challenge">checking</div>'),
        isTrue);
  });

  test('列表与详情响应按验证头、验证页和普通 403/503 精确分类，不泄露正文', () async {
    const sentinel = 'PRIVATE_CHALLENGE_SECRET';
    final cases = <(
      FutureOr<http.Response> Function(http.Request),
      HanimeFeedFailureKind,
      int?,
    )>[
      (
        (_) => http.Response(sentinel, 403,
            headers: {'cf-mitigated': 'challenge'}),
        HanimeFeedFailureKind.verificationRequired,
        403,
      ),
      (
        (_) => http.Response(sentinel, 503,
            headers: {'CF-Mitigated': 'challenge'}),
        HanimeFeedFailureKind.verificationRequired,
        503,
      ),
      (
        (_) => http.Response(
              '<div class="cf-turnstile">$sentinel</div>',
              403,
              headers: {'content-type': 'text/html; charset=utf-8'},
            ),
        HanimeFeedFailureKind.verificationRequired,
        403,
      ),
      (
        (_) => http.Response(
              '<script src="/cdn-cgi/challenge-platform/foo"></script>$sentinel',
              503,
            ),
        HanimeFeedFailureKind.verificationRequired,
        503,
      ),
      (
        (_) => _html('<div id="cf-challenge-running">$sentinel</div>'),
        HanimeFeedFailureKind.verificationRequired,
        null,
      ),
      (
        (_) => http.Response(sentinel, 403,
            headers: {'content-type': 'application/json'}),
        HanimeFeedFailureKind.accessDenied,
        403,
      ),
      (
        (_) => http.Response('<html><body>$sentinel</body></html>', 403,
            headers: {'content-type': 'text/html'}),
        HanimeFeedFailureKind.accessDenied,
        403,
      ),
      (
        (_) => http.Response('<html><body>$sentinel</body></html>', 503,
            headers: {'content-type': 'text/html'}),
        HanimeFeedFailureKind.pageUnavailable,
        503,
      ),
    ];
    for (final (respond, expectedKind, expectedStatus) in cases) {
      final client = MockClient((request) async => respond(request));
      addTearDown(client.close);
      final source = HanimeFeedSource(client: client);
      await expectLater(
        source.fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expectedKind)
            .having((e) => e.httpStatus, 'httpStatus', expectedStatus)
            .having((e) => e.stage, 'stage', HanimeFeedStage.listing)
            .having((e) => e.message, 'message', isNot(contains(sentinel)))
            .having(
                (e) => e.displayMessage, 'display', isNot(contains(sentinel)))),
      );
    }

    // 403 读取错误正文流异常时降级回原 403 accessDenied，不误报也不泄露。
    final brokenStreamClient =
        MockClient.streaming((request, bodyStream) async {
      return http.StreamedResponse(
        Stream<List<int>>.error(StateError('stream broken $sentinel')),
        403,
        headers: {'content-type': 'text/html'},
      );
    });
    addTearDown(brokenStreamClient.close);
    await expectLater(
      HanimeFeedSource(client: brokenStreamClient).fetchPage(),
      throwsA(isA<HanimeFeedFailure>()
          .having((e) => e.hanimeKind, 'hanimeKind',
              HanimeFeedFailureKind.accessDenied)
          .having((e) => e.httpStatus, 'httpStatus', 403)
          .having((e) => e.message, 'message', isNot(contains(sentinel)))),
    );
  });

  test('详情全为 verificationRequired 时合并保留验证分类并区分同/异状态码', () async {
    const index = '<div class="content-padding">'
        '<div class="horizontal-card"><a href="/watch?v=123">A</a></div>'
        '<div class="horizontal-card"><a href="/watch?v=124">B</a></div></div>';
    for (final sameStatus in [true, false]) {
      final client = MockClient((request) async {
        if (request.url.path == '/search') return _html(index);
        final isB = request.url.queryParameters['v'] == '124';
        return http.Response(
          '<form id="challenge-form">PRIVATE_PAYLOAD</form>',
          sameStatus || !isB ? 403 : 503,
          headers: {'content-type': 'text/html'},
        );
      });
      addTearDown(client.close);
      await expectLater(
        HanimeFeedSource(client: client).fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind',
                HanimeFeedFailureKind.verificationRequired)
            .having((e) => e.stage, 'stage', HanimeFeedStage.details)
            .having(
                (e) => e.httpStatus, 'httpStatus', sameStatus ? 403 : null)),
      );
    }
  });

  test('在线书签模式跳过单条 404/410，但保留 403/验证页/429/超时/网络失败并标记部分结果', () async {
    const sentinel = 'BOOKMARK_PRIVATE_PAYLOAD';
    // 1. 404 + 正常作品 -> 跳过 404，返回正常条目，不标 incomplete。
    final partial404 = MockClient((request) async {
      final id = request.url.queryParameters['v'];
      if (id == '123') return http.Response('Gone', 404);
      return _html(_watchPage('124', ['animation', '2D動畫']));
    });
    addTearDown(partial404.close);
    final okPage = await HanimeFeedSource(
      client: partial404,
      bookmarks: const ['123', '124'],
    ).fetchPage();
    expect(okPage.items.map((e) => e.id), ['hanime:124']);
    expect(okPage.availability, isNull);

    // 2. 部分成功 + 真实失败 -> 保留成功条目且标记 incomplete。
    final partialFail = MockClient((request) async {
      final id = request.url.queryParameters['v'];
      if (id == '123') {
        return http.Response(
          '<div class="cf-turnstile">$sentinel</div>',
          403,
          headers: {'content-type': 'text/html'},
        );
      }
      return _html(_watchPage('124', ['animation', '2D動畫']));
    });
    addTearDown(partialFail.close);
    final incompletePage = await HanimeFeedSource(
      client: partialFail,
      bookmarks: const ['123', '124'],
    ).fetchPage();
    expect(incompletePage.items.map((e) => e.id), ['hanime:124']);
    expect(incompletePage.availability, FeedAvailability.incomplete);

    // 3. 全失败 -> 不再吞掉非 403 失败，准确向上抛出对应分类与脱敏文案。
    final fullFailureCases = <(
      FutureOr<http.Response> Function(http.Request),
      HanimeFeedFailureKind,
      int?,
    )>[
      (
        (_) => http.Response(sentinel, 403,
            headers: {'content-type': 'text/plain'}),
        HanimeFeedFailureKind.accessDenied,
        403,
      ),
      (
        (_) => http.Response(
              '<title>Just a moment...</title>$sentinel',
              503,
              headers: {'content-type': 'text/html'},
            ),
        HanimeFeedFailureKind.verificationRequired,
        503,
      ),
      (
        (_) => http.Response(sentinel, 429),
        HanimeFeedFailureKind.rateLimited,
        429,
      ),
      (
        (_) => throw TimeoutException(sentinel),
        HanimeFeedFailureKind.timeout,
        null,
      ),
      (
        (_) => throw http.ClientException(sentinel),
        HanimeFeedFailureKind.transport,
        null,
      ),
      (
        (_) => _html('<html><body>$sentinel</body></html>'),
        HanimeFeedFailureKind.pageFormat,
        null,
      ),
    ];
    for (final (respond, expectedKind, expectedStatus) in fullFailureCases) {
      final client = MockClient((request) async => respond(request));
      addTearDown(client.close);
      await expectLater(
        HanimeFeedSource(client: client, bookmarks: const ['123']).fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expectedKind)
            .having((e) => e.httpStatus, 'httpStatus', expectedStatus)
            .having((e) => e.stage, 'stage', HanimeFeedStage.details)
            .having((e) => e.message, 'message', isNot(contains(sentinel)))),
      );
    }
  });

  test('fetchPage 首批详情全因阻塞性错误失败时立即停止拉取后续批次并抛出对应错误', () async {
    const sentinel = 'BLOCKING_DETAIL_SECRET';
    const index = '''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=101">A</a></div>
  <div class="horizontal-card"><a href="/watch?v=102">B</a></div>
  <div class="horizontal-card"><a href="/watch?v=103">C</a></div>
  <div class="horizontal-card"><a href="/watch?v=104">D</a></div>
</div>
''';
    final cases = <(
      FutureOr<http.Response> Function(http.Request),
      HanimeFeedFailureKind,
      int?,
      List<String>,
    )>[
      (
        (_) => http.Response(
              '<div class="cf-turnstile">$sentinel</div>',
              403,
              headers: {'content-type': 'text/html; charset=utf-8'},
            ),
        HanimeFeedFailureKind.verificationRequired,
        403,
        ['101', '102'],
      ),
      (
        (_) => http.Response(
              sentinel,
              503,
              headers: {'cf-mitigated': 'challenge'},
            ),
        HanimeFeedFailureKind.verificationRequired,
        503,
        ['101', '102'],
      ),
      (
        (_) => http.Response(
              sentinel,
              403,
              headers: {'content-type': 'text/plain'},
            ),
        HanimeFeedFailureKind.accessDenied,
        403,
        ['101', '102'],
      ),
      (
        (_) => http.Response(sentinel, 429),
        HanimeFeedFailureKind.rateLimited,
        429,
        ['101', '102'],
      ),
      // 对照组：普通 503 非阻塞错误会继续尝试第二批候选。
      (
        (_) => http.Response(
              sentinel,
              503,
              headers: {'content-type': 'text/plain'},
            ),
        HanimeFeedFailureKind.pageUnavailable,
        503,
        ['101', '102', '103', '104'],
      ),
    ];

    for (final (respond, expectedKind, expectedStatus, expectedWatched)
        in cases) {
      final watchedIds = <String>[];
      final client = MockClient((request) async {
        if (request.url.path == '/search') return _html(index);
        expect(request.url.path, '/watch');
        watchedIds.add(request.url.queryParameters['v']!);
        return respond(request);
      });
      addTearDown(client.close);
      final source = HanimeFeedSource(
        client: client,
        pageSize: 2,
        detailConcurrency: 2,
      );

      await expectLater(
        source.fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expectedKind)
            .having((e) => e.httpStatus, 'httpStatus', expectedStatus)
            .having((e) => e.stage, 'stage', HanimeFeedStage.details)
            .having((e) => e.message, 'message', isNot(contains(sentinel)))
            .having(
                (e) => e.displayMessage, 'display', isNot(contains(sentinel)))),
      );
      expect(watchedIds, unorderedEquals(expectedWatched));
    }
  });

  test('部分核验成功后限流或验证立即停派，原游标仅手动重试', () async {
    for (final verification in [true, false]) {
      var blocked = true;
      final seen = <String>[];
      final client = MockClient((request) async {
        final id = request.url.queryParameters['v']!;
        seen.add(id);
        if (id == '102' && blocked) {
          return verification
              ? http.Response('<form id="challenge-form"></form>', 403,
                  headers: {'content-type': 'text/html'})
              : http.Response('', 429);
        }
        return _html(_watchPage(id, ['animation', 'music']));
      });
      final source = HanimeFeedSource(
          client: client,
          bookmarks: const ['101', '102', '103', '104'],
          detailConcurrency: 1);
      final controller = FeedController(sources: [source]);
      addTearDown(client.close);
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.allAllowedItems.map((e) => e.id), ['hanime:101']);
      expect(
          (controller.errors[source.key] as HanimeFeedFailure).hanimeKind,
          verification
              ? HanimeFeedFailureKind.verificationRequired
              : HanimeFeedFailureKind.rateLimited);
      await controller.loadMore();
      expect(seen, ['101', '102']);
      blocked = false;
      await controller.retrySource(source.key);
      expect(seen, ['101', '102', '101', '102', '103', '104']);
      expect(controller.errors, isEmpty);
      expect(controller.allAllowedItems, hasLength(4));
    }
  });

  test('多分类 _fetchUnion 在全部失败且命中限流/手动验证时立即抛出，普通 403 仍可触达后续分类', () async {
    const sentinel = 'UNION_BLOCKING_SECRET';
    final options = HanimeBrowseOptions(
      sort: HanimeSort.latest,
      genres: const [
        HanimeGenre.cg3d,
        HanimeGenre.animation2d,
        HanimeGenre.mmd,
      ],
    );
    expect(options.isUnion, isTrue);

    final listingCases = <(
      FutureOr<http.Response> Function(),
      HanimeFeedFailureKind,
      int?,
    )>[
      (
        () => http.Response(sentinel, 429),
        HanimeFeedFailureKind.rateLimited,
        429,
      ),
      (
        () => http.Response(
              '<title>Just a moment...</title>$sentinel',
              403,
              headers: {'content-type': 'text/html'},
            ),
        HanimeFeedFailureKind.verificationRequired,
        403,
      ),
    ];

    for (final (respondBlocking, expectedKind, expectedStatus)
        in listingCases) {
      final requestedGenres = <String?>[];
      final client = MockClient((request) async {
        expect(request.url.path, '/search');
        final genre = request.url.queryParameters['genre'];
        requestedGenres.add(genre);
        if (genre == '3DCG') return respondBlocking();
        if (genre == '2D動畫') return http.Response(sentinel, 503);
        throw StateError('Should not request remaining genre $genre');
      });
      addTearDown(client.close);
      final source = HanimeFeedSource(client: client, browseOptions: options);

      await expectLater(
        source.fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expectedKind)
            .having((e) => e.httpStatus, 'httpStatus', expectedStatus)
            .having((e) => e.stage, 'stage', HanimeFeedStage.listing)
            .having((e) => e.message, 'message', isNot(contains(sentinel)))
            .having(
                (e) => e.displayMessage, 'display', isNot(contains(sentinel)))),
      );
      expect(requestedGenres, ['3DCG']);
    }

    // 详情阶段命中阻塞错误同样立即抛出，不会因第三个分类 hasMore 而返回空页。
    const detailIndex = '''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=301">A</a></div>
  <div class="horizontal-card"><a href="/watch?v=302">B</a></div>
  <div class="horizontal-card"><a href="/watch?v=303">C</a></div>
</div>
''';
    final detailCases = <(
      FutureOr<http.Response> Function(),
      HanimeFeedFailureKind,
      int?,
    )>[
      (
        () => http.Response(
              '<div class="cf-turnstile">$sentinel</div>',
              403,
              headers: {'content-type': 'text/html'},
            ),
        HanimeFeedFailureKind.verificationRequired,
        403,
      ),
      (
        () => http.Response(sentinel, 429),
        HanimeFeedFailureKind.rateLimited,
        429,
      ),
    ];

    for (final (respondDetail, expectedKind, expectedStatus) in detailCases) {
      final requestedGenres = <String?>[];
      final watchedIds = <String>[];
      final client = MockClient((request) async {
        if (request.url.path == '/search') {
          final genre = request.url.queryParameters['genre'];
          requestedGenres.add(genre);
          if (genre == '3DCG') return _html(detailIndex);
          if (genre == '2D動畫') return http.Response(sentinel, 503);
          throw StateError('Should not request remaining genre $genre');
        }
        expect(request.url.path, '/watch');
        watchedIds.add(request.url.queryParameters['v']!);
        return respondDetail();
      });
      addTearDown(client.close);
      final source = HanimeFeedSource(client: client, browseOptions: options);

      await expectLater(
        source.fetchPage(),
        throwsA(isA<HanimeFeedFailure>()
            .having((e) => e.hanimeKind, 'hanimeKind', expectedKind)
            .having((e) => e.httpStatus, 'httpStatus', expectedStatus)
            .having((e) => e.stage, 'stage', HanimeFeedStage.details)
            .having((e) => e.message, 'message', isNot(contains(sentinel)))
            .having(
                (e) => e.displayMessage, 'display', isNot(contains(sentinel)))),
      );
      expect(requestedGenres, ['3DCG']);
      // union 子源 pageSize 上限为 2，且因阻塞早停不再请求 303。
      expect(watchedIds, unorderedEquals(['301', '302']));
    }

    // 对照：列表遇到普通 403（非手动验证/限流）时继续保留 incomplete 游标触达后续 MMD。
    final fallbackGenres = <String?>[];
    final fallbackClient = MockClient((request) async {
      if (request.url.path == '/search') {
        final genre = request.url.queryParameters['genre'];
        fallbackGenres.add(genre);
        if (genre == 'MMD') {
          return _html(
              '<div class="content-padding"><div class="horizontal-card"><a href="/watch?v=399">M</a></div></div>');
        }
        return http.Response(sentinel, 403);
      }
      return _html(_watchPage('399', ['animation', 'music'], genre: 'MMD'));
    });
    addTearDown(fallbackClient.close);
    final fallbackSource =
        HanimeFeedSource(client: fallbackClient, browseOptions: options);
    final first = await fallbackSource.fetchPage();
    expect(first.items, isEmpty);
    expect(first.availability, FeedAvailability.incomplete);
    expect(first.nextCursor, isNotNull);
    expect(fallbackGenres, ['3DCG', '2D動畫']);
    final second = await fallbackSource.fetchPage(cursor: first.nextCursor);
    expect(second.items.map((i) => i.id), ['hanime:399']);
    expect(fallbackGenres, ['3DCG', '2D動畫', 'MMD']);
  });

  test('取消在途请求只终止本次拉取，同一实例之后仍可正常重新拉取', () async {
    final started = Completer<void>();
    final firstResponse = Completer<http.Response>();
    var listRequests = 0;
    const index = '<div class="content-padding">'
        '<div class="horizontal-card"><a href="/watch?v=101">Contract</a></div>'
        '</div>';
    final client = MockClient((request) async {
      if (request.url.path == '/watch') {
        return _html(_watchPage(
            request.url.queryParameters['v']!, const ['animation', '2D動畫']));
      }
      expect(request.url.path, '/search');
      listRequests++;
      if (listRequests == 1) {
        if (!started.isCompleted) started.complete();
        return firstResponse.future;
      }
      return _html(index);
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client, pageSize: 1);

    final cancelled = source.fetchPage();
    await started.future;
    source.cancelActiveRequests();
    firstResponse.complete(_html(index));
    final cancelledPage = await cancelled;
    expect(cancelledPage.items, isEmpty);

    final page = await source.fetchPage();
    expect(page.items.map((item) => item.id), ['hanime:101']);
  });

  test('dispose 后拒绝后续拉取且不再发出请求', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _html('<div class="content-padding"></div>');
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client);

    source.dispose();
    final page = await source.fetchPage();
    expect(page.items, isEmpty);
    expect(requests, 0);
  });

  test('旧列表请求慢返回时不覆盖新分页状态，也不触发旧详情', () async {
    final slowSearch = Completer<http.Response>();
    final searchStarted = Completer<void>();
    var searchHits = 0;
    final watchIds = <String>[];
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        searchHits++;
        if (searchHits == 1) {
          if (!searchStarted.isCompleted) searchStarted.complete();
          return slowSearch.future;
        }
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=201">New A</a></div>
  <div class="horizontal-card"><a href="/watch?v=202">New B</a></div>
</div>
''');
      }
      final id = request.url.queryParameters['v']!;
      watchIds.add(id);
      return _html(_watchPage(id, ['animation']));
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client, pageSize: 1);

    final oldRequest = source.fetchPage();
    await searchStarted.future;
    final fresh = await source.fetchPage();
    expect(fresh.items.single.id, 'hanime:201');
    expect(fresh.nextCursor, isNotNull);
    expect(watchIds, contains('201'));
    expect(watchIds, isNot(contains('101')));

    slowSearch.complete(_html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=101">Old</a></div>
</div>
'''));
    final oldPage = await oldRequest;
    expect(oldPage.items, isEmpty);
    expect(watchIds, isNot(contains('101')));

    final more = await source.fetchPage(cursor: fresh.nextCursor);
    expect(more.items.single.id, 'hanime:202');
    expect(watchIds, contains('202'));
  });

  test('旧代次多卡片慢列表在刷新后返回时不得触发预取或污染缓存', () async {
    final dir =
        await Directory.systemTemp.createTemp('hanime_stale_prefetch_');
    final cache = HanimeFeedCache(
      resolveFile: () async => File('${dir.path}/cache.json'),
    );
    addTearDown(() async {
      await cache.clearStorage();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final slowSearch = Completer<http.Response>();
    final searchStarted = Completer<void>();
    var searchHits = 0;
    final watchIds = <String>[];
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        searchHits++;
        if (searchHits == 1) {
          if (!searchStarted.isCompleted) searchStarted.complete();
          return slowSearch.future;
        }
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=201">New A</a></div>
  <div class="horizontal-card"><a href="/watch?v=202">New B</a></div>
</div>
''');
      }
      final id = request.url.queryParameters['v']!;
      watchIds.add(id);
      return _html(_watchPage(id, ['animation']));
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client, cache: cache, pageSize: 1);

    final oldRequest = source.fetchPage();
    await searchStarted.future;
    final fresh = await source.fetchPage();
    expect(fresh.items.single.id, 'hanime:201');

    slowSearch.complete(_html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=101">Old 1</a></div>
  <div class="horizontal-card"><a href="/watch?v=102">Old 2</a></div>
  <div class="horizontal-card"><a href="/watch?v=103">Old 3</a></div>
  <div class="horizontal-card"><a href="/watch?v=104">Old 4</a></div>
</div>
'''));
    final oldPage = await oldRequest;
    expect(oldPage.items, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    for (final oldId in ['101', '102', '103', '104']) {
      expect(watchIds, isNot(contains(oldId)));
      expect(cache.read('hanime:$oldId'), isNull);
    }
    expect(cache.read('hanime:201'), isNotNull);
  });

  test('多分类联合请求在并发刷新或 invalidateCache 后不再推进下一分类或污染缓存', () async {
    for (final mode in ['refresh', 'invalidate']) {
      final dir =
          await Directory.systemTemp.createTemp('hanime_union_generation_');
      final cache = HanimeFeedCache(
        resolveFile: () async => File('${dir.path}/cache.json'),
      );
      addTearDown(() async {
        await cache.clearStorage();
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final slowFirst = Completer<http.Response>();
      final firstStarted = Completer<void>();
      final requestedGenres = <String>[];
      final watchIds = <String>[];
      var firstGenreHits = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/search') {
          final genre = request.url.queryParameters['genre'] ?? '';
          requestedGenres.add(genre);
          if (genre == HanimeGenre.cg3d.queryValue) {
            firstGenreHits++;
            if (firstGenreHits == 1) {
              if (!firstStarted.isCompleted) firstStarted.complete();
              return slowFirst.future;
            }
            return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=501">Fresh A</a></div>
</div>
''');
          }
          return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=601">Second Cat</a></div>
</div>
''');
        }
        final id = request.url.queryParameters['v']!;
        watchIds.add(id);
        return _html(
          _watchPage(
            id,
            ['animation'],
            genre: id == '601'
                ? HanimeGenre.animation2d.queryValue!
                : HanimeGenre.cg3d.queryValue!,
          ),
        );
      });
      addTearDown(client.close);
      final source = HanimeFeedSource(
        client: client,
        cache: cache,
        browseOptions: HanimeBrowseOptions(
          sort: HanimeSort.latest,
          genres: const [HanimeGenre.cg3d, HanimeGenre.animation2d],
        ),
        pageSize: 1,
      );

      final oldRequest = source.fetchPage();
      await firstStarted.future;
      Future<FeedPage>? freshRequest;
      if (mode == 'refresh') {
        freshRequest = source.fetchPage();
      } else {
        source.invalidateCache();
      }

      slowFirst.complete(_html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=401">Old A</a></div>
</div>
'''));
      final oldPage = await oldRequest;
      expect(oldPage.items, isEmpty);
      expect(watchIds, isNot(contains('401')));
      expect(cache.read('hanime:401'), isNull);

      if (freshRequest != null) {
        final freshPage = await freshRequest;
        expect(freshPage.items.map((i) => i.id), contains('hanime:501'));
        expect(freshPage.items.map((i) => i.id), isNot(contains('hanime:401')));
      } else {
        expect(
          requestedGenres,
          [HanimeGenre.cg3d.queryValue],
        );
        expect(watchIds, isEmpty);
        expect(cache.read('hanime:601'), isNull);
      }
    }
  });

  test('旧代次慢详情不污染新请求缓存，也不被新代次复用', () async {
    final dir =
        await Directory.systemTemp.createTemp('hanime_generation_detail_');
    final cache = HanimeFeedCache(
      resolveFile: () async => File('${dir.path}/cache.json'),
    );
    addTearDown(() async {
      await cache.clearStorage();
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final oldDetail = Completer<http.Response>();
    final oldDetailStarted = Completer<void>();
    var watchHits = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=101">Work</a></div>
</div>
''');
      }
      expect(request.url.queryParameters['v'], '101');
      watchHits++;
      if (watchHits == 1) {
        if (!oldDetailStarted.isCompleted) oldDetailStarted.complete();
        return oldDetail.future;
      }
      return _html(_watchPage('101', ['animation', 'R-18']));
    });
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client, cache: cache, pageSize: 1);

    final oldRequest = source.fetchPage();
    await oldDetailStarted.future;
    final fresh = await source.fetchPage();
    expect(fresh.items.single.id, 'hanime:101');
    expect(fresh.items.single.tags, contains('R-18'));
    expect(watchHits, 2);

    oldDetail.complete(_html(_watchPage('101', ['animation'])));
    final oldPage = await oldRequest;
    expect(oldPage.items, isEmpty);
    await Future<void>.delayed(Duration.zero);
    final cached = cache.read('hanime:101');
    expect(cached, isNotNull);
    expect(cached!.tags, contains('R-18'));
  });

  test('取消或失效后迟到详情不会写入缓存或覆盖新结果', () async {
    for (final mode in ['cancel', 'invalidate']) {
      final dir =
          await Directory.systemTemp.createTemp('hanime_generation_late_');
      final cache = HanimeFeedCache(
        resolveFile: () async => File('${dir.path}/cache.json'),
      );
      addTearDown(() async {
        await cache.clearStorage();
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final lateDetail = Completer<http.Response>();
      final lateStarted = Completer<void>();
      var searchHits = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/search') {
          searchHits++;
          final id = searchHits == 1 ? '301' : '302';
          return _html('''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=$id">Work</a></div>
</div>
''');
        }
        final id = request.url.queryParameters['v']!;
        if (id == '301') {
          if (!lateStarted.isCompleted) lateStarted.complete();
          return lateDetail.future;
        }
        return _html(_watchPage('302', ['animation']));
      });
      addTearDown(client.close);
      final source =
          HanimeFeedSource(client: client, cache: cache, pageSize: 1);

      final oldRequest = source.fetchPage();
      await lateStarted.future;
      if (mode == 'cancel') {
        source.cancelActiveRequests();
      } else {
        source.invalidateCache();
      }
      final fresh = await source.fetchPage();
      expect(fresh.items.single.id, 'hanime:302', reason: mode);

      lateDetail.complete(_html(_watchPage('301', ['animation'])));
      final oldPage = await oldRequest;
      expect(oldPage.items, isEmpty, reason: mode);
      await Future<void>.delayed(Duration.zero);
      expect(cache.read('hanime:301'), isNull, reason: mode);
      expect(cache.read('hanime:302'), isNotNull, reason: mode);
    }
  });
}
