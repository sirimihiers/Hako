import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/sources_store.dart';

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
}
