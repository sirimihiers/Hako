import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/data/hanime_feed_cache.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';

FeedItem _item(String id) => FeedItem(
      id: 'hanime:$id',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=$id',
      authorName: 'author',
      title: 'title $id',
      tags: const ['animation', 'MMD'],
      publishedAt: DateTime.utc(2026, 12, 1),
      width: 1280,
      height: 720,
    );

const _searchHtml = '''
<div class="content-padding-new">
  <div class="horizontal-card"><a href="/watch?v=123">Episode 123</a></div>
</div>
''';

const _watchHtml = '''
<html><head>
<link rel="canonical" href="https://hanime1.me/watch?v=123" />
<meta property="og:title" content="Episode 123" />
</head><body>
<div class="video-tags-wrapper">
  <div class="single-video-tag"><a href="/search?tags[]=animation">animation</a></div>
</div>
<div class="video-description-panel">
  <a href="/search?genre=2D動畫">2D動畫</a>
</div>
</body></html>
''';

const _adultWatchHtml = '''
<html><head>
<link rel="canonical" href="https://hanime1.me/watch?v=123" />
<meta property="og:title" content="Episode 123" />
</head><body>
<div class="video-tags-wrapper">
  <div class="single-video-tag"><a href="/search?tags[]=animation">animation</a></div>
</div>
<div class="video-description-panel">
  <a href="/search?genre=裏番">裏番</a>
</div>
</body></html>
''';

void main() {
  test('缓存写入后可跨实例读取，过期后失效', () async {
    final dir = await Directory.systemTemp.createTemp('hako_hanime_cache_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'hanime_feed_cache.json'));
    var now = DateTime(2026, 12, 12, 12);
    final cache = HanimeFeedCache(
      resolveFile: () async => file,
      now: () => now,
      ttl: const Duration(hours: 12),
    );
    await cache.load();
    await cache.write(_item('123'));
    expect(cache.read('hanime:123')?.title, 'title 123');

    final reloaded = HanimeFeedCache(
      resolveFile: () async => file,
      now: () => now,
      ttl: const Duration(hours: 12),
    );
    await reloaded.load();
    final restored = reloaded.read('hanime:123');
    expect(restored?.tags, containsAll(['animation', 'MMD']));
    expect(restored?.thumbnailUrl, isNull);

    now = now.add(const Duration(hours: 13));
    expect(reloaded.read('hanime:123'), isNull);
  });

  test('缓存文件损坏时按空缓存处理', () async {
    final dir = await Directory.systemTemp.createTemp('hako_hanime_cache_bad_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'hanime_feed_cache.json'));
    await file.writeAsString('{not json');

    final cache = HanimeFeedCache(resolveFile: () async => file);
    await cache.load();
    expect(cache.read('hanime:123'), isNull);
  });

  test('已缓存的条目不再请求 watch 页', () async {
    var watchRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/search') {
        return http.Response(_searchHtml, 200,
            headers: {'content-type': 'text/html; charset=utf-8'});
      }
      expect(request.url.path, '/watch');
      watchRequests++;
      return http.Response(_watchHtml, 200,
          headers: {'content-type': 'text/html; charset=utf-8'});
    });
    addTearDown(client.close);
    final cache = HanimeFeedCache();

    final first = HanimeFeedSource(client: client, cache: cache);
    final firstPage = await first.fetchPage();
    expect(firstPage.items, hasLength(1));
    expect(watchRequests, 1);

    final second = HanimeFeedSource(client: client, cache: cache);
    final secondPage = await second.fetchPage();
    expect(secondPage.items, hasLength(1));
    expect(secondPage.items.single.id, 'hanime:123');
    expect(watchRequests, 1);
  });

  test('磁盘缓存和在线书签在仅 NSFW 中显示，不产生作品 R18 证据', () async {
    final dir = await Directory.systemTemp.createTemp('hako_nsfw_cache_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'cache.json'));
    var watchRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/watch') watchRequests++;
      return http.Response(
        request.url.path == '/search' ? _searchHtml : _adultWatchHtml,
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    final response = await HanimeFeedSource(client: client).fetchPage();
    expect(response.items.single.hasExplicitAdultRating, isFalse);
    final seedCache = HanimeFeedCache(resolveFile: () async => file);
    await seedCache.write(response.items.single);
    final restored = HanimeFeedCache(resolveFile: () async => file);
    final regular = HanimeFeedSource(client: client, cache: restored);
    final bookmarked = HanimeFeedSource(
      client: client,
      cache: restored,
      bookmarks: const ['123'],
    );
    final customRules = CustomBlockedTagsStore.memory();
    addTearDown(customRules.dispose);
    final controller = FeedController(
      sources: [regular, bookmarked],
      customBlockedTagsStore: customRules,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(watchRequests, 1);
    expect(controller.items, isEmpty);
    final result = controller.itemsFor(NsfwFilter.nsfwOnly).single;
    expect(result.source, SourceId.hanime);
    expect(result.hasExplicitAdultRating, isFalse);
    expect(controller.canDisplayItem(result, NsfwFilter.nsfwOnly), isTrue);
    expect(
      controller.canDisplayItem(
        result,
        NsfwFilter.nsfwOnly,
        additionalTags: ['R18G'],
      ),
      isFalse,
    );
    expect(controller.itemsForSourceKeys(
      {bookmarked.key},
      NsfwFilter.nsfwOnly,
    ).single.id, result.id);
    await customRules.add('animation');
    expect(controller.itemsFor(NsfwFilter.nsfwOnly), isEmpty);
    expect(controller.canDisplayItem(result, NsfwFilter.nsfwOnly), isFalse);
  });

  test('列表失败仍按来源错误抛出', () async {
    final client = MockClient((_) async => http.Response('nope', 503));
    addTearDown(client.close);
    final source = HanimeFeedSource(client: client);
    await expectLater(source.fetchPage(), throwsA(isA<FeedSourceException>()));
  });
}
