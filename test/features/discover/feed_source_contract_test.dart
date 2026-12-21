import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/artist_feed_sources.dart';
import 'package:hako/features/discover/data/artist_profile_parser.dart';
import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/booru_rankings.dart';
import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/deviantart_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';

import '../../support/feed_source_contract.dart';

const _cookie = 'PHPSESSID=contract-secret';
const _xArtist = FollowedArtist(
  id: 'x:contract_artist',
  name: 'Contract X Artist',
  platform: ArtistPlatform.x,
  identifier: 'contract_artist',
  profileUrl: 'https://x.com/contract_artist',
  host: 'x.com',
);
const _pixivArtist = FollowedArtist(
  id: 'pixiv:9001',
  name: 'Contract Pixiv Artist',
  platform: ArtistPlatform.pixiv,
  identifier: '9001',
  profileUrl: 'https://www.pixiv.net/users/9001',
  host: 'www.pixiv.net',
);

Map<String, Object?> _danbooruPost({int id = 101}) => {
      'id': id,
      'file_url': 'https://assets.example.test/$id.jpg',
      'large_file_url': 'https://assets.example.test/$id-large.jpg',
      'preview_file_url': 'https://assets.example.test/$id-preview.jpg',
      'file_ext': 'jpg',
      'rating': 'g',
      'tag_string': 'fixture landscape',
      'tag_string_artist': 'Contract_Artist',
      'tag_string_character': 'Fixture_Character',
      'created_at': '2026-01-01T00:00:00.000Z',
      'image_width': 900,
      'image_height': 1200,
    };

Map<String, Object?> _pixivIllust({String id = '9101'}) => {
      'illustId': id,
      'illustTitle': 'Contract Illustration',
      'url': 'https://i.pximg.net/c/360x360_70/img-master/$id-square1200.jpg',
      'userName': 'Contract Pixiv Artist',
      'userId': '9001',
      'profileImageUrl': 'https://i.pximg.net/user-profile/$id.jpg',
      'tags': ['fixture', 'original'],
      'createDate': '2026-01-01T00:00:00+09:00',
      'width': 800,
      'height': 1200,
      'pageCount': 1,
    };

http.Response _pixivTopResponse() => jsonResponse({
      'body': {
        'illust': [
          {..._pixivIllust()},
        ],
      },
    });

String _hanimeWatchPage(String id) => '''
<!doctype html>
<html>
<head>
  <meta property="og:title" content="Contract Episode $id">
  <meta property="og:image" content="https://images.example.test/$id.jpg">
</head>
<body>
  <div class="video-tags-wrapper">
    <div class="single-video-tag">
      <a href="/search?tags%5B%5D=animation">animation</a>
    </div>
  </div>
  <div class="video-description-panel">
    <a href="/search?genre=2D動畫">2D動畫</a>
  </div>
  <video id="player" controls>
    <source src="https://video.hanime1.me/$id.mp4" type="video/mp4">
  </video>
</body>
</html>
''';

const _hanimeIndex = '''
<div class="content-padding">
  <div class="horizontal-card"><a href="/watch?v=101">Contract A</a></div>
  <div class="horizontal-card"><a href="/watch?v=102">Contract B</a></div>
</div>
''';

const _xRss = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <title>Contract X Artist</title>
    <item>
      <title>Contract artwork</title>
      <link>https://x.com/contract_artist/status/1</link>
      <guid>contract-rss-1</guid>
      <pubDate>Thu, 01 Jan 2026 00:00:00 GMT</pubDate>
      <description><![CDATA[<img src="https://images.example.test/rss.jpg" />]]></description>
    </item>
  </channel>
</rss>
''';

void main() {
  final boards = BooruRanking.available(
    danbooru: true,
    sakugabooru: true,
    customSources: const [
      CustomSourceConfig(
          id: 'y',
          name: 'Y',
          host: 'yande.re',
          type: CustomSourceType.moebooru),
      CustomSourceConfig(
          id: 'k',
          name: 'K',
          host: 'konachan.net',
          type: CustomSourceType.moebooru),
    ],
  );
  for (final board in boards) {
    final paged = board.parentKey == 'danbooru';
    final host = board.host == 'yande.re' ? 'assets.yande.re' : board.host;
    runFeedSourceContract(FeedSourceContractCase(
      name: board.label,
      idPrefix: '${board.parentKey}:',
      build: (client) =>
          BooruRankingFeedSource(board, limit: 1, client: client),
      successResponder: (request) => jsonResponse([
        if (paged)
          _danbooruPost(id: int.parse(request.url.queryParameters['page']!))
            ..['file_url'] = 'https://cdn.donmai.us/original/fixture.jpg'
        else
          {
            'id': 201,
            'file_url': 'https://$host/data/201.webm',
            'rating': 's',
            'tags': 'fixture animation',
            'author': 'Contract Uploader',
            'created_at': 1767225600,
          },
      ]),
      paginates: paged,
      isSecondPageRequest: (uri) =>
          uri.queryParameters['page'] == '2' &&
          uri.queryParameters['scale'] == board.mode.name &&
          uri.queryParameters.containsKey('date'),
    ));
  }

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Danbooru',
    idPrefix: 'danbooru:',
    build: (client) =>
        DanbooruFeedSource(tags: 'fixture', limit: 1, client: client),
    successResponder: (_) => jsonResponse([_danbooruPost()]),
    paginates: true,
    isListRequest: (uri) => uri.path == '/posts.json',
    isSecondPageRequest: (uri) => uri.queryParameters['page'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Sakugabooru',
    idPrefix: 'sakugabooru:',
    build: (client) =>
        SakugabooruFeedSource(tags: 'fixture', limit: 1, client: client),
    successResponder: (_) => jsonResponse([
      {
        'id': 201,
        'file_url': 'https://assets.example.test/201.webm',
        'preview_url': 'https://assets.example.test/201.jpg',
        'file_ext': 'webm',
        'rating': 's',
        'tags': 'fixture animation',
        'author': 'Contract Sakuga',
        'created_at': 1767225600,
        'width': 1280,
        'height': 720,
      },
    ]),
    paginates: true,
    isListRequest: (uri) => uri.path == '/post.json',
    isSecondPageRequest: (uri) => uri.queryParameters['page'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'CustomBooru · Moebooru',
    idPrefix: 'custom:contract_moebooru:',
    build: (client) => CustomBooruFeedSource(
      config: const CustomSourceConfig(
        id: 'contract_moebooru',
        name: 'Contract Moebooru',
        type: CustomSourceType.moebooru,
        host: 'booru.example.test',
      ),
      tags: 'fixture',
      limit: 1,
      client: client,
    ),
    successResponder: (_) => jsonResponse([
      {
        'id': 301,
        'file_url': 'https://assets.example.test/301.jpg',
        'sample_url': 'https://assets.example.test/301-sample.jpg',
        'preview_url': 'https://assets.example.test/301-preview.jpg',
        'file_ext': 'jpg',
        'rating': 's',
        'tags': 'fixture landscape',
        'author': 'Contract Moebooru',
        'created_at': 1767225600,
        'width': 1000,
        'height': 1400,
      },
    ]),
    paginates: true,
    isListRequest: (uri) => uri.path == '/post.json',
    isSecondPageRequest: (uri) => uri.queryParameters['page'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'CustomBooru · Danbooru',
    idPrefix: 'custom:contract_danbooru:',
    build: (client) => CustomBooruFeedSource(
      config: const CustomSourceConfig(
        id: 'contract_danbooru',
        name: 'Contract Danbooru',
        type: CustomSourceType.danbooru,
        host: 'danbooru.example.test',
      ),
      tags: 'fixture',
      limit: 1,
      client: client,
    ),
    successResponder: (_) => jsonResponse([_danbooruPost(id: 302)]),
    paginates: true,
    isListRequest: (uri) => uri.path == '/posts.json',
    isSecondPageRequest: (uri) => uri.queryParameters['page'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'CustomBooru · Gelbooru',
    idPrefix: 'custom:contract_gelbooru:',
    build: (client) => CustomBooruFeedSource(
      config: const CustomSourceConfig(
        id: 'contract_gelbooru',
        name: 'Contract Gelbooru',
        type: CustomSourceType.gelbooru,
        host: 'gelbooru.example.test',
      ),
      tags: 'fixture',
      limit: 1,
      client: client,
    ),
    successResponder: (_) => jsonResponse({
      'post': [
        {
          'id': 303,
          'file_url': 'https://assets.example.test/303.jpg',
          'sample_url': 'https://assets.example.test/303-sample.jpg',
          'preview_url': 'https://assets.example.test/303-preview.jpg',
          'file_ext': 'jpg',
          'rating': 'general',
          'tags': 'fixture landscape',
          'owner': 'Contract Gelbooru',
          'change': 1767225600,
          'width': 1000,
          'height': 1400,
        },
      ],
    }),
    paginates: true,
    isListRequest: (uri) => uri.path == '/index.php',
    isSecondPageRequest: (uri) => uri.queryParameters['pid'] == '1',
  ));

  http.Response blueskyResponse(http.Request request) => jsonResponse({
        if (!request.url.queryParameters.containsKey('cursor'))
          'cursor': 'next',
        'feed': [
          {
            'post': {
              'uri': 'at://did:plc:fixture/app.bsky.feed.post/contract1',
              'author': {
                'did': 'did:plc:fixture',
                'handle': 'artist.example.test',
                'displayName': 'Contract Bluesky Artist',
              },
              'record': {
                'text': '#fixture',
                'createdAt': '2026-01-01T00:00:00.000Z',
                'tags': ['fixture'],
              },
              'embed': {
                r'$type': 'app.bsky.embed.images#view',
                'images': [
                  {
                    'fullsize': 'https://cdn.example.test/contract.jpg',
                    'thumb': 'https://cdn.example.test/contract-thumb.jpg',
                    'aspectRatio': {'width': 1000, 'height': 1400},
                  },
                ],
              },
            },
          },
        ],
      });

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Bluesky',
    idPrefix: 'bluesky:',
    build: (client) => BlueskyFeedSource(
      handles: const ['artist.example.test'],
      client: client,
    ),
    successResponder: blueskyResponse,
    paginates: false,
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Bluesky 单作者',
    idPrefix: 'bluesky:',
    build: (client) => BlueskyFeedSource.forAuthor(
      did: 'did:plc:fixture',
      client: client,
    ),
    successResponder: blueskyResponse,
    paginates: true,
    isSecondPageRequest: (uri) => uri.queryParameters['cursor'] == 'next',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'DeviantArt',
    idPrefix: 'deviantart:',
    build: (client) => DeviantArtFeedSource(
      tag: 'fixture',
      client: client,
      clientId: 'contract-client',
      clientSecret: 'contract-secret',
    ),
    successResponder: (request) {
      if (request.url.path == '/oauth2/token') {
        return jsonResponse({
          'access_token': 'contract-token',
          'expires_in': 3600,
        });
      }
      return jsonResponse({
        'results': [
          {
            'deviationid': 'contract-deviation',
            'url': 'https://www.deviantart.com/contract/art/contract-deviation',
            'title': 'Contract Deviation',
            'published_time': '1767225600',
            'author': {'username': 'contract-artist'},
            'content': {
              'src': 'https://images.example.test/deviation.jpg',
              'width': 900,
              'height': 1200,
            },
            'thumbs': [
              {'src': 'https://images.example.test/deviation-thumb.jpg'},
            ],
            'is_mature': false,
          },
        ],
        'has_more': true,
        'next_offset': 12,
      });
    },
    paginates: true,
    isListRequest: (uri) => uri.path == '/api/v1/oauth2/browse/tags',
    isSecondPageRequest: (uri) => uri.queryParameters['offset'] == '12',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Pixiv · 排行榜',
    idPrefix: 'pixiv:',
    build: (client) => PixivRankingFeedSource(
      pixivCookie: _cookie,
      limit: 1,
      client: client,
    ),
    successResponder: (_) => jsonResponse({
      'contents': [
        {
          'illust_id': '9201',
          'title': 'Contract Ranking',
          'url':
              'https://i.pximg.net/c/360x360_70/img-master/9201-square1200.jpg',
          'user_name': 'Contract Pixiv Artist',
          'tags': ['fixture'],
          'create_date': '2026-01-01 00:00:00',
        },
      ],
    }),
    paginates: true,
    isListRequest: (uri) => uri.path == '/ranking.php',
    isSecondPageRequest: (uri) => uri.queryParameters['p'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Pixiv · 关注动态',
    idPrefix: 'pixiv:',
    build: (client) => PixivFollowLatestFeedSource(
      pixivCookie: _cookie,
      pageSize: 1,
      client: client,
    ),
    successResponder: (_) => jsonResponse({
      'body': {
        'page': {'isLastPage': false},
        'thumbnails': {
          'illust': [_pixivIllust(id: '9202')],
        },
      },
    }),
    paginates: true,
    isListRequest: (uri) => uri.path == '/ajax/follow_latest/illust',
    isSecondPageRequest: (uri) => uri.queryParameters['p'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Pixiv · 热门推荐',
    idPrefix: 'pixiv:',
    build: (client) => PixivTopFeedSource(
      pixivCookie: _cookie,
      client: client,
    ),
    successResponder: (_) => _pixivTopResponse(),
    paginates: false,
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Pixiv · 标签搜索',
    idPrefix: 'pixiv:',
    build: (client) => PixivTagSearchFeedSource(
      word: 'fixture',
      pixivCookie: _cookie,
      pageSize: 1,
      client: client,
    ),
    successResponder: (_) => jsonResponse({
      'body': {
        'tagTranslation': {
          'fixture': {'en': 'fixture'},
        },
        'illustManga': {
          'lastPage': false,
          'data': [_pixivIllust(id: '9203')],
        },
      },
    }),
    paginates: true,
    isListRequest: (uri) => uri.path.startsWith('/ajax/search/artworks/'),
    isSecondPageRequest: (uri) => uri.queryParameters['p'] == '2',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Hanime1',
    idPrefix: 'hanime:',
    expectMediaUrl: false,
    build: (client) => HanimeFeedSource(
      client: client,
      query: 'fixture',
      pageSize: 1,
    ),
    successResponder: (request) {
      if (request.url.path == '/watch') {
        return htmlResponse(
          _hanimeWatchPage(request.url.queryParameters['v']!),
        );
      }
      return htmlResponse(_hanimeIndex);
    },
    paginates: true,
    expectsSecondListRequest: false,
    isListRequest: (uri) => uri.path == '/search',
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'X 画师 · RSS 镜像',
    idPrefix: 'x-rss:',
    build: (client) => XArtistFeedSource(
      artist: _xArtist,
      mirrorHost: 'mirror.example.test',
      client: client,
    ),
    successResponder: (_) => htmlResponse(
      _xRss,
      status: 200,
    ),
    paginates: false,
  ));

  runFeedSourceContract(FeedSourceContractCase(
    name: 'Pixiv 画师动态',
    idPrefix: 'pixiv:',
    build: (client) => PixivArtistFeedSource(
      artist: _pixivArtist,
      pixivCookie: _cookie,
      limit: 1,
      client: client,
    ),
    successResponder: (request) {
      if (request.url.path.endsWith('/profile/all')) {
        return jsonResponse({
          'body': {
            'illusts': {'9204': null, '9203': null},
          },
        });
      }
      final id = request.url.queryParameters['ids[]']!;
      return jsonResponse({
        'body': {
          'works': {
            id: {
              'id': id,
              'title': 'Contract Artist Work',
              'url':
                  'https://i.pximg.net/c/360x360_70/img-master/9204-square1200.jpg',
              'userName': 'Contract Pixiv Artist',
              'tags': ['fixture'],
              'createDate': '2026-01-01T00:00:00+09:00',
              'width': 800,
              'height': 1200,
            },
          },
        },
      });
    },
    paginates: true,
    isListRequest: (uri) => uri.path.endsWith('/profile/illusts'),
    isSecondPageRequest: (uri) =>
        uri.queryParameters['ids[]'] == '9203' &&
        uri.queryParameters['is_first_page'] == '0',
  ));

  test('X 镜像错误文案不泄露私网镜像地址或原始异常', () async {
    const markers = ['127.0.0.1:7890', 'private-contract-token'];
    final cases = <(http.Client, FeedFailureKind)>[
      (
        MockClient(
          (_) => throw TimeoutException(markers.join(' ')),
        ),
        FeedFailureKind.timeout,
      ),
      (
        MockClient(
          (_) => throw http.ClientException(markers.join(' ')),
        ),
        FeedFailureKind.network,
      ),
      (
        MockClient(
          (_) async => http.Response(markers.join(' '), 503),
        ),
        FeedFailureKind.serverError,
      ),
    ];
    for (final (client, kind) in cases) {
      addTearDown(client.close);
      final source = XArtistFeedSource(
        artist: _xArtist,
        mirrorHost: '127.0.0.1:7890',
        client: client,
      );
      await expectLater(
        source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((error) => error.kind, 'kind', kind)
              .having(
                (error) => error.message,
                'message',
                isNot(anyOf([for (final marker in markers) contains(marker)])),
              ),
        ),
      );
    }
  });
}
