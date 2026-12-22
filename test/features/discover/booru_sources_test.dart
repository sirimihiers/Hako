import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/managed_http_feed_source.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/search/online/facets/danbooru_sort_facet.dart';
import 'package:hako/features/search/online/facets/online_source_facet.dart';

void main() {
  test('Danbooru 站内排序在续页沿用同一官方参数，保留手填排序', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response(
          '[{"id":1,"file_url":"https://example.test/1.jpg","file_ext":"jpg","rating":"g"}]',
          200);
    });
    addTearDown(client.close);
    const expected = {
      DanbooruTagSort.favorites: 'favcount',
      DanbooruTagSort.upvotes: 'upvotes',
      DanbooruTagSort.score: 'score',
      DanbooruTagSort.newest: 'id_desc',
      DanbooruTagSort.oldest: 'id_asc',
    };
    for (final entry in expected.entries) {
      final source = DanbooruFeedSource(
        tags: ' landscape ',
        limit: 1,
        client: client,
      ).withSearchOrder(entry.key);
      final first = await source.fetchPage();
      await source.fetchPage(cursor: first.nextCursor);
      expect(requests[requests.length - 2].queryParameters['page'], '1');
      expect(requests.last.queryParameters['page'], '2');
      expect(
          requests
              .skip(requests.length - 2)
              .map((u) => u.queryParameters['tags']),
          ['landscape order:${entry.value}', 'landscape order:${entry.value}']);
    }

    for (final tags in [
      'landscape order:id_asc',
      'landscape ORDER:SCORE',
      'landscape ordfav:some_user',
      'landscape cityscape',
      'landscape OR cityscape',
      'order:score',
      ''
    ]) {
      final source = DanbooruFeedSource(tags: tags, client: client)
          .withSearchOrder(DanbooruTagSort.favorites);
      expect(source.searchOrder, isNull);
      await source.fetchPage();
      expect(requests.last.queryParameters['tags'], tags.isEmpty ? null : tags);
    }
  });

  test('Sakugabooru 解析视频与图片条目、分级、相对协议地址与下一页 cursor', () async {
    Uri? requestedUri;
    final client = MockClient((request) async {
      requestedUri = request.url;
      return http.Response(
        jsonEncode([
          {
            'id': 2001,
            'file_url': '//www.sakugabooru.com/data/clip.mp4',
            'preview_url': '//www.sakugabooru.com/data/preview/clip.jpg',
            'file_ext': 'mp4',
            'rating': 's',
            'tags': 'effects fighting animated',
            'author': 'sakuga_fan',
            'source': 'Anime EP 12',
            'width': 1920,
            'height': 1080,
            'created_at': 1765200000,
          },
          {
            'id': 2002,
            'file_url': 'https://www.sakugabooru.com/data/frame.png',
            'preview_url': 'https://www.sakugabooru.com/data/preview/frame.jpg',
            'file_ext': 'png',
            'rating': 'e',
            'tags': 'background',
            'width': 1280,
            'height': 720,
            'created_at': 1765200100,
          },
        ]),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final source = SakugabooruFeedSource(
      tags: 'effects',
      limit: 2,
      client: client,
    );
    final page = await source.fetchPage();

    expect(requestedUri?.path, '/post.json');
    expect(requestedUri?.queryParameters['tags'], 'effects');
    expect(page.nextCursor, '2');
    expect(page.items, hasLength(2));

    final vid = page.items.first;
    expect(vid.source, SourceId.sakugabooru);
    expect(vid.kind, MediaKind.video);
    expect(vid.rating, ContentRating.general);
    expect(vid.mediaUrl, 'https://www.sakugabooru.com/data/clip.mp4');
    expect(
      vid.thumbnailUrl,
      'https://www.sakugabooru.com/data/preview/clip.jpg',
    );
    expect(vid.authorName, isEmpty);
    expect(vid.authorRole, FeedAuthorRole.unknown);
    expect(vid.title, 'Anime EP 12');
    expect(vid.tags, ['effects', 'fighting', 'animated']);

    final adultPic = page.items.last;
    expect(adultPic.kind, MediaKind.image);
    expect(adultPic.rating, ContentRating.adult);
  });

  test('Danbooru 解析图片、直链 mp4 与 ugoira(zip) 视频变体及四级分级', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode([
          {
            'id': 3001,
            'file_url': 'https://cdn.donmai.us/original/a.mp4',
            'preview_file_url': 'https://cdn.donmai.us/180x180/a.jpg',
            'file_ext': 'mp4',
            'rating': 'g',
            'tag_string': 'animated 1girl',
            'tag_string_artist': 'artist_one',
            'tag_string_character': 'amiya_(arknights)',
            'image_width': 1080,
            'image_height': 1920,
            'created_at': '2026-12-09T10:00:00Z',
          },
          {
            'id': 3002,
            'file_url': 'https://cdn.donmai.us/original/b.zip',
            'preview_file_url': 'https://cdn.donmai.us/180x180/b.jpg',
            'file_ext': 'zip',
            'rating': 'q',
            'tag_string': 'ugoira animated',
            'tag_string_artist': 'artist_two',
            'media_asset': {
              'variants': [
                {
                  'type': 'sample',
                  'url': 'https://cdn.donmai.us/sample/b.webm',
                  'file_ext': 'webm',
                },
              ],
            },
            'image_width': 800,
            'image_height': 800,
            'created_at': '2026-12-09T09:00:00Z',
          },
          {
            'id': 3003,
            'file_url': 'https://cdn.donmai.us/original/c.png',
            'large_file_url': 'https://cdn.donmai.us/sample/c.jpg',
            'file_ext': 'png',
            'rating': 'e',
            'tag_string': '1girl',
            'tag_string_artist': '',
            'image_width': 1000,
            'image_height': 1400,
            'created_at': '2026-12-09T08:00:00Z',
          },
        ]),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final page =
        await DanbooruFeedSource(limit: 10, client: client).fetchPage();
    expect(page.nextCursor, isNull);
    expect(page.items, hasLength(3));

    expect(page.items[0].kind, MediaKind.video);
    expect(page.items[0].rating, ContentRating.general);
    expect(page.items[0].authorName, 'artist one');
    expect(page.items[0].title, 'amiya (arknights)');

    expect(page.items[1].kind, MediaKind.video);
    expect(page.items[1].mediaUrl, 'https://cdn.donmai.us/sample/b.webm');
    expect(page.items[1].rating, ContentRating.sensitive);

    expect(page.items[2].kind, MediaKind.image);
    expect(page.items[2].rating, ContentRating.adult);
    expect(page.items[2].authorName, isEmpty);
    expect(page.items[2].authorRole, FeedAuthorRole.unknown);
  });

  test('Danbooru 与 Sakugabooru 超时或连接异常时输出固定脱敏文案', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    final builders = <FeedSource Function(http.Client)>[
      (client) => DanbooruFeedSource(tags: 'fixture', client: client),
      (client) => SakugabooruFeedSource(tags: 'fixture', client: client),
    ];
    for (final build in builders) {
      for (final (error, kind) in <(Object, FeedFailureKind)>[
        (TimeoutException(injected), FeedFailureKind.timeout),
        (http.ClientException(injected), FeedFailureKind.network),
      ]) {
        final client = MockClient((_) => throw error);
        addTearDown(client.close);
        await expectLater(
          build(client).fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((e) => e.kind, 'kind', kind)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );
      }
    }
  });

  test('SourcesStore 持久化读写并构建启用的来源', () async {
    final dir = await Directory.systemTemp.createTemp('sources_store_test_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'sources_prefs.json'));

    final store = SourcesStore(resolveFile: () async => file);
    await store.update(
      const SourcesPreferences(
        enableSakugabooru: true,
        sakugabooruTags: 'effects',
        enableDanbooru: true,
        danbooruTags: 'video',
      ),
    );
    expect(store.prefs.buildSources(), hasLength(2));

    final reloaded = SourcesStore(resolveFile: () async => file);
    await reloaded.load();
    expect(reloaded.prefs.enableSakugabooru, isTrue);
    expect(reloaded.prefs.sakugabooruTags, 'effects');
    expect(reloaded.prefs.enableDanbooru, isTrue);
    expect(reloaded.prefs.danbooruTags, 'video');
  });

  test('Danbooru 与 Sakugabooru dispose 释放自有 client、不关闭注入 client 且不再请求',
      () async {
    final builders = <FeedSource Function(http.Client?)>[
      (client) => DanbooruFeedSource(tags: 'fixture', client: client),
      (client) => SakugabooruFeedSource(tags: 'fixture', client: client),
    ];
    for (final build in builders) {
      final fake = _CloseTrackingHttpClient();
      await HttpOverrides.runZoned(() async {
        final source = build(null);
        source.dispose();
        source.dispose();
      }, createHttpClient: (_) => fake);
      expect(fake.closed, isTrue);

      final injected = _TrackingClient((_) async => http.Response('[]', 200));
      final source = build(injected);
      source.dispose();
      source.dispose();
      expect(injected.closed, isFalse);
      final page = await source.fetchPage();
      expect(page.items, isEmpty);
      expect(injected.requests, 0);
    }
  });

  test('Danbooru 与 Sakugabooru 取消在途请求返回空页，随后仍可正常拉取', () async {
    final cases = <(FeedSource Function(http.Client), http.Response)>[
      (
        (client) => DanbooruFeedSource(tags: 'fixture', client: client),
        http.Response(
          jsonEncode([
            {
              'id': 1,
              'file_url': 'https://cdn.donmai.us/original/1.jpg',
              'file_ext': 'jpg',
              'rating': 'g',
              'tag_string': 'sky',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
      (
        (client) => SakugabooruFeedSource(tags: 'fixture', client: client),
        http.Response(
          jsonEncode([
            {
              'id': 1,
              'file_url': 'https://www.sakugabooru.com/data/1.webm',
              'preview_url': 'https://www.sakugabooru.com/data/1.jpg',
              'file_ext': 'webm',
              'rating': 's',
              'tags': 'animation',
              'author': 'sakuga',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    ];
    for (final (build, okResponse) in cases) {
      final started = Completer<void>();
      final release = Completer<http.Response>();
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 1) {
          if (!started.isCompleted) started.complete();
          return release.future;
        }
        return okResponse;
      });
      addTearDown(client.close);
      final source = build(client);

      final pending = source.fetchPage();
      await started.future;
      source.cancelActiveRequests();
      release.complete(okResponse);
      final cancelled = await pending;
      expect(cancelled.items, isEmpty);

      final page = await source.fetchPage();
      expect(page.items, hasLength(1));
    }
  });

  test('内置 Danbooru 缺少 file_url 或被标记不可下载时关闭 hasVerifiedOriginal', () {
    final items = parseDanbooruPosts([
      {
        'id': 1,
        'file_url': 'https://cdn.donmai.us/original/1.png',
        'large_file_url': 'https://cdn.donmai.us/sample/1.jpg',
        'file_ext': 'png',
        'rating': 'g',
        'tag_string': 'sky',
      },
      {
        'id': 2,
        'large_file_url': 'https://cdn.donmai.us/sample/2.jpg',
        'file_ext': 'jpg',
        'rating': 'g',
        'tag_string': 'sky',
      },
      {
        'id': 3,
        'file_url': 'https://cdn.donmai.us/original/3.png',
        'file_ext': 'png',
        'rating': 'g',
        'tag_string': 'sky',
        'is_banned': true,
      },
      {
        'id': 4,
        'file_url': 'https://cdn.donmai.us/original/4.mp4',
        'file_ext': 'mp4',
        'rating': 'g',
        'tag_string': 'sky',
        'downloadable': false,
      },
    ]);
    expect(items, hasLength(4));
    expect(items[0].hasVerifiedOriginal, isTrue);
    expect(items[1].hasVerifiedOriginal, isFalse);
    expect(items[1].mediaUrl, 'https://cdn.donmai.us/sample/2.jpg');
    expect(items[2].hasVerifiedOriginal, isFalse);
    expect(items[3].hasVerifiedOriginal, isFalse);
  });

  test('DanbooruFeedSource.withSearchOrder 独立管理自建客户端并由 Facet 释放原来源',
      () async {
    final created = <_CloseTrackingHttpClient>[];
    await HttpOverrides.runZoned(() async {
      final original = DanbooruFeedSource(tags: 'sky');
      final ordered = original.withSearchOrder(DanbooruTagSort.score);
      expect(created, hasLength(2));

      original.dispose();
      expect(created[0].closed, isTrue);
      expect(created[1].closed, isFalse);

      ordered.dispose();
      expect(created[1].closed, isTrue);
    }, createHttpClient: (_) {
      final c = _CloseTrackingHttpClient();
      created.add(c);
      return c;
    });

    // 外部注入客户端仍共享，原来源释放不关闭客户端也不影响派生来源拉取。
    final injected = _TrackingClient((_) async => http.Response(
        '[{"id":9,"file_url":"https://cdn.donmai.us/9.png","file_ext":"png","rating":"g"}]',
        200));
    final source = DanbooruFeedSource(tags: 'sky', client: injected);
    final host = _StubDanbooruFacetHost();
    final facet = DanbooruSortFacet(host)
      ..applyFilterSort(DanbooruTagSort.score, showRank: false);
    final configured = facet.configureSources(
      [source],
      query: DiscoverTagQuery.parse('sky'),
    );
    expect(source.disposed, isTrue);
    expect(injected.closed, isFalse);
    final derived = configured.sources.single as DanbooruFeedSource;
    expect(derived.disposed, isFalse);
    final page = await derived.fetchPage();
    expect(page.items, hasLength(1));
    derived.dispose();
    expect(injected.closed, isFalse);
  });

  test('ManagedHttpFeedSource 响应头超时触发 abort 且正文超时/取消关闭非中止客户端流订阅',
      () async {
    // 1. 响应头超时同步触发 abortTrigger。
    var headerAborted = false;
    final headerHangClient = _AbortInspectingClient((request) async {
      if (request is http.AbortableRequest && request.abortTrigger != null) {
        unawaited(request.abortTrigger!.then((_) => headerAborted = true));
      }
      return Completer<http.StreamedResponse>().future;
    });
    final headerSource = _ProbeManagedSource(
      headerHangClient,
      timeout: const Duration(milliseconds: 30),
    );
    await expectLater(
      headerSource.fetchPage(),
      throwsA(isA<TimeoutException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(headerAborted, isTrue);

    // 2. 正文超时在忽略 abortTrigger 的客户端上也能取消单订阅流。
    var bodyCancelledOnTimeout = false;
    var bodyAbortFiredOnTimeout = false;
    final bodyTimeoutClient = _AbortInspectingClient((request) async {
      if (request is http.AbortableRequest && request.abortTrigger != null) {
        unawaited(
            request.abortTrigger!.then((_) => bodyAbortFiredOnTimeout = true));
      }
      final stream = StreamController<List<int>>(
        onCancel: () => bodyCancelledOnTimeout = true,
      );
      return http.StreamedResponse(stream.stream, 200);
    });
    final bodyTimeoutSource = _ProbeManagedSource(
      bodyTimeoutClient,
      timeout: const Duration(milliseconds: 30),
    );
    await expectLater(
      bodyTimeoutSource.fetchPage(),
      throwsA(isA<TimeoutException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(bodyAbortFiredOnTimeout, isTrue);
    expect(bodyCancelledOnTimeout, isTrue);

    // 3. 取消在途正文读取时立即取消单订阅流并返回空页。
    var bodyCancelledOnCancel = false;
    final streamStarted = Completer<void>();
    final bodyCancelClient = _AbortInspectingClient((request) async {
      final stream = StreamController<List<int>>(
        onListen: () {
          if (!streamStarted.isCompleted) streamStarted.complete();
        },
        onCancel: () => bodyCancelledOnCancel = true,
      );
      return http.StreamedResponse(stream.stream, 200);
    });
    final bodyCancelSource = _ProbeManagedSource(
      bodyCancelClient,
      timeout: const Duration(seconds: 10),
    );
    final pending = bodyCancelSource.fetchPage();
    await streamStarted.future;
    bodyCancelSource.cancelActiveRequests();
    final page = await pending;
    expect(page.items, isEmpty);
    expect(bodyCancelledOnCancel, isTrue);
  });

  test('Danbooru 开启刷新轮转后连续刷新推进页码、尾页空结果自动回绕第 1 页且超时回最新', () async {
    var now = DateTime(2026, 12, 22, 12, 0, 0);
    final requestedPages = <String?>[];
    final client = MockClient((request) async {
      final page = request.url.queryParameters['page'];
      requestedPages.add(page);
      if (page == '3') {
        // 模拟推进到空页：应自动回退到 page=1，不返回空列表
        return http.Response('[]', 200);
      }
      final pNum = int.parse(page ?? '1');
      return http.Response(
        jsonEncode([
          {
            'id': pNum * 10 + 1,
            'file_url': 'https://example.test/${pNum}a.jpg',
            'file_ext': 'jpg',
            'rating': 'g',
          },
          {
            'id': pNum * 10 + 2,
            'file_url': 'https://example.test/${pNum}b.jpg',
            'file_ext': 'jpg',
            'rating': 'g',
          },
        ]),
        200,
      );
    });
    addTearDown(client.close);

    final source = DanbooruFeedSource(
      limit: 2,
      client: client,
      rotatePageOnRefresh: true,
      clock: () => now,
    );

    final first = await source.fetchPage();
    expect(first.items.map((e) => e.id), ['danbooru:11', 'danbooru:12']);
    expect(first.nextCursor, '2');

    // 窗口内再次刷新应自动推进到第 2 页，给出新作品
    final second = await source.fetchPage();
    expect(second.items.map((e) => e.id), ['danbooru:21', 'danbooru:22']);
    expect(second.nextCursor, '3');

    // 第 3 页为空时，自动在同一次刷新回退到第 1 页，避免白屏空态
    final third = await source.fetchPage();
    expect(third.items.map((e) => e.id), ['danbooru:11', 'danbooru:12']);
    expect(requestedPages, ['1', '2', '3', '1']);

    // 超过新鲜窗口（>= 3 分钟）直接回到第 1 页抓最新
    now = now.add(const Duration(minutes: 4));
    final fresh = await source.fetchPage();
    expect(fresh.items.map((e) => e.id), ['danbooru:11', 'danbooru:12']);
    expect(requestedPages.last, '1');
  });
}

class _StubDanbooruFacetHost implements OnlineFacetHost {
  @override
  Set<String> get selectedSourceKeys => {SourceId.danbooru.name};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AbortInspectingClient extends http.BaseClient {
  _AbortInspectingClient(this._handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest) _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}

class _ProbeManagedSource extends FeedSource with ManagedHttpFeedSource {
  _ProbeManagedSource(this._client, {required this.timeout});

  final http.Client _client;
  final Duration timeout;

  @override
  SourceId get id => SourceId.danbooru;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    final generation = beginRequest();
    final response = await sendRequest(
      _client,
      generation,
      (abort) => http.AbortableRequest(
        'GET',
        Uri.https('danbooru.donmai.us', '/posts.json'),
        abortTrigger: abort,
      ),
      timeout: timeout,
    );
    if (response == null) return const FeedPage(items: []);
    return const FeedPage(items: []);
  }
}

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._handler);

  final Future<http.Response> Function(http.BaseRequest request) _handler;
  int requests = 0;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    final response = await _handler(request);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      contentLength: response.bodyBytes.length,
    );
  }

  @override
  void close() {
    closed = true;
  }
}

class _CloseTrackingHttpClient implements HttpClient {
  bool closed = false;

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
