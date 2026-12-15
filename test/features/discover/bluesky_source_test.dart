import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';

/// 按 UTF-8 发送，和真实接口一致（http.Response 的字符串 body 默认按 Latin-1 编码）。
http.Response _okJson(String body) => http.Response.bytes(
      utf8.encode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// 样例数据按 Bluesky 文档里 getAuthorFeed 的结构手写，尚未对照真实接口。
String _fixture() =>
    File('test/fixtures/bluesky_author_feed.json').readAsStringSync();

void main() {
  group('parseAuthorFeed', () {
    late List<FeedItem> items;

    setUp(() {
      items = parseAuthorFeed(
        jsonDecode(_fixture()) as Map<String, dynamic>,
      );
    });

    test('作者头像缺失时留空，仅保留公开 HTTPS 地址', () {
      expect(items.first.authorAvatarUrl, isNull);
      final data = jsonDecode(_fixture()) as Map<String, dynamic>;
      final author = data['feed'][0]['post']['author'] as Map;
      author['avatar'] = 'https://cdn.bsky.app/img/avatar/plain/did:plc:example/fixture@jpeg';
      expect(parseAuthorFeed(data).first.authorAvatarUrl,
          'https://cdn.bsky.app/img/avatar/plain/did:plc:example/fixture@jpeg');
      author['avatar'] = 'http://cdn.bsky.app/img/avatar/plain/did:plc:example/fixture@jpeg';
      expect(parseAuthorFeed(data).first.authorAvatarUrl, isNull);
    });

    test('只保留带图片或视频的帖子，纯文字帖子被跳过', () {
      expect(items, hasLength(3));
    });

    test('图片帖子：取原图和缩略图、尺寸、作者、来源网址和话题标签', () {
      final image = items[0];
      expect(image.kind, MediaKind.image);
      expect(image.rating, ContentRating.general);
      expect(image.mediaUrl, 'https://cdn.example.test/full1.jpg');
      expect(image.thumbnailUrl, 'https://cdn.example.test/thumb1.jpg');
      expect(image.authorName, '画师甲');
      expect(
        image.pageUrl,
        'https://bsky.app/profile/artist-one.example.social/post/3kaaaaaaaa1',
      );
      expect(image.width, 1200);
      expect(image.height, 1600);
      expect(image.tags, containsAll(['original', '原创', 'illustration']));
      expect(image.source, SourceId.bluesky);
    });

    test('视频帖子：播放地址是 HLS 播放列表，封面来自 thumbnail', () {
      final video = items[1];
      expect(video.kind, MediaKind.video);
      expect(video.mediaUrl, 'https://video.example.test/pl.m3u8');
      expect(video.thumbnailUrl, 'https://cdn.example.test/vthumb.jpg');
    });

    test('带 porn 标签的帖子分级为成人', () {
      expect(items[2].rating, ContentRating.adult);
    });
  });

  group('fetchPage', () {
    test('没有添加画师时报 notConfigured', () async {
      final source = BlueskyFeedSource(
        handles: const [],
        client: MockClient((_) async => http.Response('', 500)),
      );
      await expectLater(
        source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((e) => e.notConfigured, 'notConfigured', isTrue),
        ),
      );
    });

    test('请求的参数正确，并解析返回内容', () async {
      Uri? requested;
      final source = BlueskyFeedSource(
        handles: const ['artist-one.example.social'],
        client: MockClient((request) async {
          requested = request.url;
          return _okJson(_fixture());
        }),
      );

      final page = await source.fetchPage();

      expect(requested?.host, 'public.api.bsky.app');
      expect(requested?.path, '/xrpc/app.bsky.feed.getAuthorFeed');
      expect(requested?.queryParameters['actor'], 'artist-one.example.social');
      expect(requested?.queryParameters['filter'], 'posts_with_media');
      expect(page.items, hasLength(3));
      expect(page.nextCursor, isNull);
    });

    test('所有画师都失败时抛出错误', () async {
      final source = BlueskyFeedSource(
        handles: const ['a.example.social', 'b.example.social'],
        client: MockClient((_) async => http.Response('', 500)),
      );
      await expectLater(
        source.fetchPage(),
        throwsA(isA<FeedSourceException>()),
      );
    });

    test('只有部分画师失败时，其余画师的结果仍然返回', () async {
      final source = BlueskyFeedSource(
        handles: const ['bad.example.social', 'artist-one.example.social'],
        client: MockClient((request) async {
          if (request.url.queryParameters['actor'] == 'bad.example.social') {
            return http.Response('', 404);
          }
          return _okJson(_fixture());
        }),
      );

      final page = await source.fetchPage();
      expect(page.items, hasLength(3));
    });
  });
}
