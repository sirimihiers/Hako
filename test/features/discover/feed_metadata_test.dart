import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/booru_metadata.dart';
import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/metadata_url.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';

const _config = CustomSourceConfig(
  id: 'gallery',
  name: 'Gallery',
  host: 'gallery.example.test',
  type: CustomSourceType.moebooru,
);

Map<String, dynamic> _post(int id, String tags, {String? source}) => {
      'id': id,
      'tags': tags,
      'tag_string': tags,
      'author': 'Uploader',
      'owner': 'Uploader',
      'rating': 's',
      'file_ext': 'jpg',
      'file_url': 'https://img.example.test/$id.jpg',
      'source': source,
    };

void main() {
  for (final builtin in [true, false]) {
    final label = builtin ? 'Sakugabooru' : '自定义 Moebooru';
    test('$label v2 分类只关联本帖标签，保留原标签和游标，旧数组不补请求', () async {
      const origin = 'https://works.example.test/11';
      final responses = [
        {
          'posts': [
            _post(1, 'sky studio_c artist_a hero_b story_c', source: origin),
            _post(2, 'studio_c sky story_c'),
            _post(3, 'unknown sky', source: 'Illustration Book #42'),
            {'id': 4}, // 媒体缺失，翻页仍按原始数计算。
          ],
          'tags': {
            'other_artist': 'artist',
            'hero_b': 'character',
            'studio_c': 'circle',
            'artist_a': 'artist',
            'story_c': 'copyright',
            'sky': 'general',
            'unknown': 1,
          },
        },
        [_post(5, 'studio_c sky story_c')],
      ];
      var count = 0;
      final client = MockClient((request) async {
        final uri = request.url;
        expect(uri.path, '/post.json');
        expect(uri.queryParameters, {
          'api_version': '2',
          'include_tags': '1',
          'limit': '4',
          'page': (count + 1).toString(),
          'tags': 'sky',
        });
        return http.Response(jsonEncode(responses[count++]), 200);
      });
      addTearDown(client.close);
      final FeedSource source = builtin
          ? SakugabooruFeedSource(client: client, limit: 4, tags: 'sky')
          : CustomBooruFeedSource(
              config: _config,
              client: client,
              limit: 4,
              tags: 'sky',
            );
      final page = await source.fetchPage();
      expect(count, 1);
      expect(page.nextCursor, '2');
      expect(page.items, hasLength(3));
      final item = page.items.first;
      expect(item.id, builtin ? 'sakugabooru:1' : 'custom:gallery:1');
      expect(item.pageUrl, endsWith('/post/show/1'));
      expect(item.originSourceUrl, origin);
      expect(item.displayAuthorName, 'artist a');
      expect(item.authorRole, FeedAuthorRole.artist);
      expect(item.title, 'hero b · story c');
      expect(item.tags, ['sky', 'studio_c', 'artist_a', 'hero_b', 'story_c']);
      final circle = page.items[1];
      expect(circle.displayAuthorName, 'studio c');
      expect(circle.authorRole, FeedAuthorRole.circle);
      expect(circle.title, 'story c');
      expect(page.items.last.displayAuthorName, isEmpty);
      expect(page.items.last.title, 'Illustration Book #42');
      final last = await source.fetchPage(cursor: page.nextCursor);
      expect(count, 2);
      expect(last.nextCursor, isNull);
      expect(last.items.single.authorRole, FeedAuthorRole.unknown);
      expect(last.items.single.authorName, isEmpty);
      expect(last.items.single.title, isNull);
    });
  }

  test('v2 缺分类不猜，响应主结构损坏不视为合法空页', () {
    expect(decodeMoebooruPosts({'posts': [], 'tags': []})!.tagTypes, isEmpty);
    expect(decodeMoebooruPosts({'posts': []})!.tagTypes, isEmpty);
    expect(decodeMoebooruPosts({'posts': false}), isNull);
    expect(decodeMoebooruPosts({'tags': {}}), isNull);
    expect(decodeMoebooruPosts(null), isNull);
  });

  test('内置和自定义 Danbooru 区分角色、作品、原帖和站内作品页', () {
    const origin = 'http://works.example.test/art/48';
    final raw = [
      {
        ..._post(6, 'sky', source: origin),
        'tag_string_artist': 'artist_1',
        'tag_string_character': 'hero_one hero_two',
        'tag_string_copyright': 'story_3',
      },
    ];
    for (final item in [
      parseDanbooruPosts(raw).single,
      parseCustomDanbooruPosts(raw,
              config: _config.copyWith(type: CustomSourceType.danbooru))
          .single,
    ]) {
      expect(item.title, 'hero one · story 3');
      expect(item.authorRole, FeedAuthorRole.artist);
      expect(item.displayAuthorName, 'artist 1');
      expect(item.pageUrl, endsWith('/posts/6'));
      expect(item.originSourceUrl, origin);
      expect(item.mediaUrl, 'https://img.example.test/6.jpg');
      final rated = item.withRatingEvidence(
        rating: ContentRating.sensitive,
        pixivXRestrict: null,
        hasExplicitAdultRating: false,
      );
      expect(rated.originSourceUrl, origin);
      expect(rated.authorRole, FeedAuthorRole.artist);
      expect(rated.pageUrl, item.pageUrl);
      expect(rated.title, item.title);
    }
    final same = parseDanbooruPosts([
      _post(6, 'sky', source: 'https://danbooru.donmai.us/posts/6'),
    ]).single;
    expect(same.originSourceUrl, isNull);
    expect(same.title, isNull);
  });

  test('Gelbooru 不冒用上传者，不拼属性，不把域名和链接当标题', () {
    final config = _config.copyWith(type: CustomSourceType.gelbooru);
    for (final value in [
      'www.example.test/album',
      'example.com/123',
      '//example.com/1',
      'source: https://example.test/post/1',
      'https://example.test/post/1',
      'http://127.0.0.1/a',
      'javascript:alert(0)',
      'data:text/plain,abc',
      'unknown',
      'N/A',
      'token=fixture',
      'Cookie: fixture',
      '',
    ]) {
      final item = parseCustomGelbooruPosts([
        _post(7, 'cloud sky forest lake', source: value),
      ], config: config)
          .single;
      expect(item.title, isNull, reason: value);
      expect(item.authorRole, FeedAuthorRole.unknown);
      expect(item.displayAuthorName, isEmpty);
      expect(item.originSourceUrl,
          value == 'https://example.test/post/1' ? value : isNull);
    }
    final magazine = parseCustomGelbooruPosts([
      _post(8, 'sky', source: '月刊画集 Vol. 8'),
    ], config: config)
        .single;
    expect(magazine.title, '月刊画集 Vol. 8');
    expect(magazine.originSourceUrl, isNull);
  });

  test('旧作者占位仅在对应来源隐藏，保留真实同名作者和原始值', () {
    FeedItem make(SourceId source, String name) => FeedItem(
          id: 'item',
          source: source,
          kind: MediaKind.image,
          rating: ContentRating.general,
          mediaUrl: '',
          pageUrl: '',
          authorName: name,
          tags: const [],
          publishedAt: DateTime.utc(2026),
        );
    for (final source in [SourceId.hanime, SourceId.hanimeBookmarks]) {
      final item = make(source, 'Hanime1');
      expect(item.displayAuthorName, isEmpty);
      expect(item.authorRole, FeedAuthorRole.unknown);
      expect(item.authorName, 'Hanime1');
    }
    expect(make(SourceId.browser, '未知作者').displayAuthorName, isEmpty);
    expect(make(SourceId.custom, '未知作者').displayAuthorName, '未知作者');
    expect(make(SourceId.bluesky, 'Hanime1').displayAuthorName, 'Hanime1');
  });

  test('头像按来源限制初始主机和路径，不信任其他 CDN 或签名地址', () {
    for (final provider in AvatarSource.values) {
      expect(provider.read('https://img.example.test/avatar.jpg'), isNull);
      expect(provider.read('https://img.wixmp.com/avatars/icon.jpg'), isNull);
      expect(provider.read(null), isNull);
    }
    expect(
        AvatarSource.x.read('https://pbs.twimg.com/media/avatar.jpg'), isNull);
    expect(
        AvatarSource.x
            .read('https://pbs.twimg.com.example.test/profile_images/1/a.jpg'),
        isNull);
    expect(
        AvatarSource.bluesky
            .read('https://pbs.twimg.com/profile_images/1/a.jpg'),
        isNull);
    expect(
        AvatarSource.deviantArt
            .read('https://a.deviantart.net/avatars/a/b/icon.jpg?key=abc'),
        isNull);
    expect(
        AvatarSource.deviantArt
            .read('https://a.deviantart.net/avatars/a/b/icon.jpg?1?2'),
        isNull);
  });

  test('头像和原作地址拒绝畸形、凭据、临时签名和内网主机', () {
    for (final value in [
      null,
      false,
      123,
      'file:///a',
      'http://localhost/a',
      'http://service.local/a',
      'https://home.lan/a',
      'https://192.168.0.1/a',
      'https://127.1/a',
      'https://0x7f.0x0.0x0.0x1/a',
      'http://[::1]/a',
      'https://name@example.test/a',
      'https://@example.test/a',
      'https://-bad.example.test/a',
      'https://example.test:81/a',
      'https://example.test/a#frag',
      'https://example.test/a?foo=1',
      'https://example.test/secret/a',
      'https://example.test/%74oken/a',
      'https://example.test/%2574oken/a',
      'https://example.test/%0a',
      'https://example.test/%ff',
      'https://example.test/%xx',
      r'https://example.test\a',
      'https://example.test/a\nb',
    ]) {
      expect(publicMetadataUrl(value, allowHttp: true), isNull,
          reason: '$value');
    }
    const plaintext = 'http://example.test/art/42';
    expect(publicMetadataUrl(plaintext), isNull);
    expect(publicMetadataUrl(plaintext, allowHttp: true), plaintext);
    expect(publicMetadataUrl('https://example.test/p.png'),
        'https://example.test/p.png');
  });

  test('Danbooru 解析真实 media_asset.duration；缺失时保持 null，且在元数据合并中保留', () {
    final items = parseDanbooruPosts([
      {
        'id': 501,
        'file_ext': 'mp4',
        'rating': 'g',
        'file_url': 'https://cdn.donmai.us/original/501.mp4',
        'preview_file_url': 'https://cdn.donmai.us/180x180/501.jpg',
        'media_asset': {'duration': 185.6},
      },
      {
        'id': 502,
        'file_ext': 'webm',
        'rating': 'g',
        'file_url': 'https://cdn.donmai.us/original/502.webm',
        'preview_file_url': 'https://cdn.donmai.us/180x180/502.jpg',
      },
      {
        'id': 503,
        'file_ext': 'png',
        'rating': 'g',
        'file_url': 'https://cdn.donmai.us/original/503.png',
        'media_asset': {'duration': 10},
      },
    ]);

    expect(items[0].durationSeconds, 186);
    expect(items[1].durationSeconds, isNull);
    expect(items[2].durationSeconds, isNull);

    final withoutDuration = FeedItem(
      id: items[0].id,
      source: items[0].source,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: items[0].mediaUrl,
      pageUrl: items[0].pageUrl,
      authorName: '',
      tags: const ['a'],
      publishedAt: items[0].publishedAt,
    );
    final merged = withoutDuration.fillMissingMetadata(items[0]);
    expect(merged.durationSeconds, 186);
    final rated = merged.withRatingEvidence(
      rating: ContentRating.sensitive,
      pixivXRestrict: null,
      hasExplicitAdultRating: false,
    );
    expect(rated.durationSeconds, 186);
    final dupMerged = withoutDuration.mergeSourceDuplicate(items[0]);
    expect(dupMerged.durationSeconds, 186);
  });
}
