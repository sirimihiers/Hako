import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/author/author_source.dart';
import 'package:hako/features/discover/data/artist_feed_sources.dart';
import 'package:hako/features/discover/data/artist_profile_parser.dart';
import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/data/pixiv_session_check.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _cookie = 'PHPSESSID=fixture';
const _did = 'did:plc:fixture';
const _session = {
  'error': false,
  'body': {
    'thumbnails': {'illust': []}
  },
};

http.Response _json(Object value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);

Map<String, Object?> _work(String id, Object? user) => {
      'id': id,
      'userId': user,
      'userName': '同名作者',
      'title': '作品标题',
      'url': 'https://i.pximg.net/img-master/$id.jpg',
      'tags': ['sky'],
    };

Map<String, Object?> _post(String key,
        {String did = _did, String? owner, String handle = 'first.test'}) =>
    {
      'post': {
        'uri': 'at://${owner ?? did}/app.bsky.feed.post/$key',
        'author': {'did': did, 'displayName': '同名作者', 'handle': handle},
        'record': {'text': '作者说明 #sky'},
        'embed': {
          r'$type': 'app.bsky.embed.images#view',
          'images': [
            {'fullsize': 'https://cdn.example.test/$key.jpg'},
          ],
        },
      },
    };

void main() {
  final artist = parseArtistProfileUrl('https://www.pixiv.net/users/42')!;
  final identity = authorIdentityFor(parsePixivIllustMap(_work('11', 42))!)!;

  test('仅使用站方 UID，不从同名作品、缩略图或自定义站名推测', () {
    expect(identity.key, 'pixiv:42');
    expect(identity.name, '同名作者');
    final other = parsePixivIllustMap({
      ..._work('12', null),
      'user_id': '43',
    })!;
    expect(authorIdentityFor(other)!.key, 'pixiv:43');
    for (final invalid in [null, 0, -3, 1.2, '42/other']) {
      expect(authorIdentityFor(parsePixivIllustMap(_work('11', invalid))!),
          isNull);
    }
    final first = identity.createSource(pixivCookie: _cookie);
    final second = authorIdentityFor(other)!.createSource(pixivCookie: _cookie);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    expect(first.key, isNot(second.key));
    expect((first as PixivArtistFeedSource).artist.identifier, '42');
  });

  test('同作品补齐身份与纯文本简介，分级合并保留二者，不混入同名异号头像', () {
    final item = parsePixivIllustMap(_work('10', null))!;
    final details = parsePixivIllustMap({
      ..._work('10', 42),
      'description': '<b>作品说明</b><script>hidden</script>',
      'xRestrict': 1,
    })!;
    final other = parsePixivIllustMap({
      ..._work('10', 43),
      'profileImageUrl': 'https://i.pximg.net/user-profile/43.jpg',
    })!;
    expect(other.authorAvatarUrl, isNotNull);
    final merged =
        item.mergeSourceDuplicate(details).fillMissingMetadata(other);
    expect(merged.authorId, '42');
    expect(merged.rating, ContentRating.adult);
    expect(merged.description, '作品说明');
    expect(merged.authorAvatarUrl, isNull);
    expect(
        parsePixivIllustMap({..._work('11', 42), 'description': '作品标题'})!
            .description,
        isNull);
  });

  test('Pixiv 按首次作品清单翻页，忽略额外或非本人作品，当前页失败后原游标重试', () async {
    var profiles = 0;
    var batches = 0;
    final source = PixivArtistFeedSource(
      artist: artist,
      pixivCookie: _cookie,
      limit: 2,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/all')) {
          profiles++;
          return _json({
            'body': {
              'illusts': {'9': null, '12': null, '11': null},
              'manga': {'10': null, '11': null},
            }
          });
        }
        batches++;
        final ids = request.url.queryParametersAll['ids[]'];
        if (batches == 1) {
          expect(ids, ['12', '11']);
          return _json({
            'body': {
              'works': {
                '12': _work('12', 42),
                '11': _work('11', 43),
                '10': _work('10', 42),
              },
            },
          });
        }
        expect(ids, ['10', '9']);
        if (batches == 2) return http.Response('', 429);
        return _json({
          'body': {
            'works': {'10': _work('10', null), '9': _work('7', 42)}
          }
        });
      }),
    );
    addTearDown(source.dispose);
    final first = await source.fetchPage();
    expect(first.items.single.id, 'pixiv:12');
    expect(first.nextCursor, '2');
    await expectLater(
        source.fetchPage(cursor: first.nextCursor),
        throwsA(isA<FeedSourceException>()
            .having((e) => e.kind, 'kind', FeedFailureKind.rateLimited)));
    final last = await source.fetchPage(cursor: first.nextCursor);
    expect(last.items.single.id, 'pixiv:10');
    expect(last.items.single.authorId, '42');
    expect(last.nextCursor, isNull);
    expect(profiles, 1);
    expect(batches, 3);
  });

  test('Pixiv 登录错误可区分，作品清单返回前退出不再发第二个请求', () async {
    final failed = PixivArtistFeedSource(
      artist: artist,
      pixivCookie: _cookie,
      client: MockClient(
          (_) async => _json({'error': true, 'message': '请登录 private-marker'})),
    );
    await expectLater(
        failed.fetchPage(),
        throwsA(isA<FeedSourceException>()
            .having((e) => e.kind, 'kind', FeedFailureKind.authExpired)
            .having((e) => e.message, 'message',
                isNot(contains('private-marker')))));
    final deferred = Completer<http.Response>();
    var requests = 0;
    final source = PixivArtistFeedSource(
      artist: artist,
      pixivCookie: _cookie,
      client: MockClient((_) {
        requests++;
        return deferred.future;
      }),
    );
    final pending = source.fetchPage();
    source.dispose();
    deferred.complete(_json({
      'body': {
        'illusts': {'12': null}
      }
    }));
    expect((await pending).items, isEmpty);
    expect(requests, 1);
  });

  test('Bluesky 按作者 DID 与帖子 URI 双重核验，改名保留身份，重复游标停止', () async {
    final initial = parseAuthorFeed({
      'feed': [_post('a')]
    }).single;
    expect(initial.description, '作者说明 #sky');
    expect(authorIdentityFor(initial)!.key, 'bluesky:$_did');
    expect(
        authorIdentityFor(parseAuthorFeed({
          'feed': [_post('a', owner: 'did:plc:other')]
        }).single),
        isNull);
    final source = BlueskyFeedSource.forAuthor(
      did: _did,
      client: MockClient((request) async {
        final args = request.url.queryParameters;
        expect(args['actor'], _did);
        expect(args['filter'], 'posts_with_media');
        expect(request.headers.containsKey('Cookie'), isFalse);
        if (args['cursor'] == null) {
          return _json({
            'cursor': 'opaque+#=',
            'feed': [
              _post('a'),
              _post('b', did: 'did:plc:other'),
              _post('c', owner: 'did:plc:other')
            ],
          });
        }
        expect(args['cursor'], 'opaque+#=');
        return _json({
          'cursor': 'opaque+#=',
          'feed': [_post('a'), _post('d', handle: 'new.test')]
        });
      }),
    );
    final feed = FeedController(sources: [source]);
    addTearDown(feed.dispose);
    await feed.refresh();
    expect(feed.items.single.id, initial.id);
    expect(feed.hasMore, isTrue);
    await feed.loadMore();
    expect(feed.items.map((item) => item.id).toSet(), hasLength(2));
    expect(
        feed.items.map((item) => item.pageUrl), contains(contains('new.test')));
    expect(feed.hasMore, isFalse);
  });

  test('Pixiv 确认登录后只读目标 UID 的布尔关注，字段缺失或身份不符保持未知', () async {
    for (final row in [
      (42, true, true),
      ('42', false, false),
      ('43', true, null),
      ('42', 'false', null),
      ('42', null, null),
    ]) {
      final requests = <String>[];
      final bridge = PixivHttpBridge(client: MockClient((request) async {
        expect(request.method, 'GET');
        requests.add(request.url.path);
        if (request.url.path == Uri.parse(pixivSessionCheckPath).path) {
          return _json(_session);
        }
        expect(request.url.queryParameters['full'], '1');
        return _json({
          'error': false,
          'body': {'userId': row.$1, if (row.$2 != null) 'isFollowed': row.$2},
        });
      }));
      expect(
          await identity.readPixivFollow(pixivCookie: _cookie, bridge: bridge),
          row.$3);
      expect(requests, ['/ajax/follow_latest/illust', '/ajax/user/42']);
    }
  });

  test('Pixiv 无凭据不联网，未核验与网络失败均不推断未关注，账号切换丢弃迟到结果', () async {
    var count = 0;
    var current = true;
    final bridge = PixivHttpBridge(client: MockClient((request) async {
      count++;
      if (count == 1) return http.Response('', 401);
      if (count == 2) throw TimeoutException('fixture');
      if (count == 3 || count == 4) {
        current = count != 3;
        return _json(_session);
      }
      current = false;
      return _json({
        'error': false,
        'body': {'userId': 42, 'isFollowed': true}
      });
    }));
    expect(await identity.readPixivFollow(pixivCookie: '', bridge: bridge),
        isNull);
    expect(count, 0);
    for (final expected in [1, 2, 3, 5]) {
      current = true;
      expect(
          await identity.readPixivFollow(
              pixivCookie: _cookie, bridge: bridge, isCurrent: () => current),
          isNull);
      expect(count, expected);
    }
  });
}
