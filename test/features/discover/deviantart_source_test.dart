import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/deviantart_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';

/// 样例数据按 DeviantArt browse 接口的结构手写，尚未对照真实接口。
final _browseBody = jsonEncode({
  'results': [
    {
      'deviationid': 'AAA-1',
      'title': 'Art A',
      'url': 'https://www.deviantart.com/artist/art/a-1',
      'author': {
        'username': 'artist',
        'usericon': 'https://a.deviantart.net/avatars/a/b/icon.jpg?11',
      },
      'content': {
        'src': 'https://images.example.test/a.jpg',
        'width': 800,
        'height': 1000,
      },
      'thumbs': [
        {'src': 'https://images.example.test/a_thumb.jpg'},
      ],
      'is_mature': false,
      'published_time': '1733659200',
    },
    {
      'deviationid': 'BBB-2',
      'title': 'Mature',
      'url': 'https://www.deviantart.com/artist/art/b-2',
      'author': {'username': 'artist2'},
      'content': {
        'src': 'https://images.example.test/b.jpg',
        'width': 900,
        'height': 900,
      },
      'thumbs': <Object>[],
      'is_mature': true,
      'published_time': '1733659300',
    },
    {
      // 文字作品没有 content，应当跳过。
      'deviationid': 'CCC-3',
      'title': 'Literature',
      'url': 'https://www.deviantart.com/artist/lit/c-3',
      'author': {'username': 'writer'},
      'published_time': '1733659400',
    },
  ],
  'has_more': true,
  'next_offset': 24,
});

DeviantArtFeedSource _source(http.Client client) => DeviantArtFeedSource(
      tag: 'anime',
      clientId: 'test-id',
      clientSecret: 'test-secret',
      client: client,
    );

void main() {
  test('没有凭据时报 notConfigured，且不发出任何请求', () async {
    var requests = 0;
    final source = DeviantArtFeedSource(
      tag: 'anime',
      clientId: '',
      clientSecret: '',
      client: MockClient((_) async {
        requests++;
        return http.Response('', 500);
      }),
    );

    await expectLater(
      source.fetchPage(),
      throwsA(
        isA<FeedSourceException>()
            .having((e) => e.notConfigured, 'notConfigured', isTrue),
      ),
    );
    expect(requests, 0);
  });

  test('parseBrowseResults：跳过没有图片的作品，并标注成熟内容为敏感', () {
    final page = parseBrowseResults(
      jsonDecode(_browseBody) as Map<String, dynamic>,
      tag: 'anime',
    );

    expect(page, hasLength(2));

    final first = page[0];
    expect(first.id, 'deviantart:AAA-1');
    expect(first.source, SourceId.deviantArt);
    expect(first.rating, ContentRating.general);
    expect(first.mediaUrl, 'https://images.example.test/a.jpg');
    expect(first.thumbnailUrl, 'https://images.example.test/a_thumb.jpg');
    expect(first.authorName, 'artist');
    expect(first.authorAvatarUrl, 'https://a.deviantart.net/avatars/a/b/icon.jpg');
    expect(first.width, 800);
    expect(first.height, 1000);
    expect(first.tags, ['anime']);
    expect(first.publishedAt.millisecondsSinceEpoch, 1733659200 * 1000);

    final mature = page[1];
    expect(mature.rating, ContentRating.sensitive);
    expect(mature.thumbnailUrl, isNull);
    expect(mature.authorAvatarUrl, isNull);
  });

  test('fetchPage：先授权，再按标签浏览，并返回下一页的 offset', () async {
    final paths = <String>[];
    final source = _source(
      MockClient((request) async {
        paths.add(request.url.path);
        if (request.url.path == '/oauth2/token') {
          return http.Response(
            jsonEncode({'access_token': 'token-1', 'expires_in': 3600}),
            200,
          );
        }
        return http.Response(_browseBody, 200);
      }),
    );

    final page = await source.fetchPage();

    expect(page.items, hasLength(2));
    expect(page.nextCursor, '24');
    expect(paths, contains('/oauth2/token'));
    expect(paths, contains('/api/v1/oauth2/browse/tags'));
  });

  test('令牌在有效期内只授权一次', () async {
    var tokenRequests = 0;
    final source = _source(
      MockClient((request) async {
        if (request.url.path == '/oauth2/token') {
          tokenRequests++;
          return http.Response(
            jsonEncode({'access_token': 'token-1', 'expires_in': 3600}),
            200,
          );
        }
        expect(request.headers['Authorization'], 'Bearer token-1');
        return http.Response(_browseBody, 200);
      }),
    );

    await source.fetchPage();
    await source.fetchPage(cursor: '24');

    expect(tokenRequests, 1);
  });

  test('授权失败时报错，并给出可操作的提示', () async {
    final source = _source(
      MockClient((_) async => http.Response('{"error":"invalid_client"}', 401)),
    );
    await expectLater(
      source.fetchPage(),
      throwsA(
        isA<FeedSourceException>().having(
          (e) => e.message,
          'message',
          contains('API 凭据'),
        ),
      ),
    );
  });

  test('授权或列表请求超时/连接异常时使用固定脱敏文案', () async {
    const injected = '127.0.0.1:7890 private-contract-token';
    final cases = <(Object, FeedFailureKind, bool)>[
      (TimeoutException(injected), FeedFailureKind.timeout, true),
      (http.ClientException(injected), FeedFailureKind.network, true),
      (TimeoutException(injected), FeedFailureKind.timeout, false),
      (http.ClientException(injected), FeedFailureKind.network, false),
    ];
    for (final (error, kind, failToken) in cases) {
      final client = MockClient((request) async {
        if (request.url.path == '/oauth2/token') {
          if (failToken) throw error;
          return http.Response(
            jsonEncode({'access_token': 'token-1', 'expires_in': 3600}),
            200,
          );
        }
        throw error;
      });
      addTearDown(client.close);
      await expectLater(
        _source(client).fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.kind, 'kind', kind)
              .having((e) => e.message, 'message', isNot(contains('127.0.0.1')))
              .having((e) => e.message, 'message',
                  isNot(contains('private-contract-token'))),
        ),
      );
    }
  });

  test('dispose 释放自有 client、不关闭注入 client 且释放后不再请求', () async {
    final fake = _CloseTrackingHttpClient();
    await HttpOverrides.runZoned(() async {
      final source = DeviantArtFeedSource(
        tag: 'anime',
        clientId: 'test-id',
        clientSecret: 'test-secret',
      );
      source.dispose();
      source.dispose();
    }, createHttpClient: (_) => fake);
    expect(fake.closed, isTrue);

    final injected = _TrackingClient((_) async => http.Response('{}', 200));
    final source = _source(injected);
    source.dispose();
    source.dispose();
    expect(injected.closed, isFalse);
    final page = await source.fetchPage();
    expect(page.items, isEmpty);
    expect(injected.requests, 0);
  });

  test('取消在途授权请求返回空页，随后仍可正常拉取', () async {
    final tokenResponse = http.Response(
      jsonEncode({'access_token': 'token-1', 'expires_in': 3600}),
      200,
    );
    final started = Completer<void>();
    final release = Completer<http.Response>();
    var calls = 0;
    final source = _source(
      MockClient((request) async {
        calls++;
        if (request.url.path == '/oauth2/token') {
          if (calls == 1) {
            if (!started.isCompleted) started.complete();
            return release.future;
          }
          return tokenResponse;
        }
        return http.Response(_browseBody, 200);
      }),
    );

    final pending = source.fetchPage();
    await started.future;
    source.cancelActiveRequests();
    release.complete(tokenResponse);
    final cancelled = await pending;
    expect(cancelled.items, isEmpty);

    final page = await source.fetchPage();
    expect(page.items, hasLength(2));
  });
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
