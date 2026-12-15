import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/booru_rankings.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/sakugabooru_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';

enum _FaultMode { unauthorized, forbidden, server, timeout, malformed }

FeedFailureKind _expectedKind(_FaultMode mode) => switch (mode) {
      _FaultMode.unauthorized => FeedFailureKind.authExpired,
      _FaultMode.forbidden => FeedFailureKind.accessDenied,
      _FaultMode.server => FeedFailureKind.serverError,
      _FaultMode.timeout => FeedFailureKind.timeout,
      _FaultMode.malformed => FeedFailureKind.parseError,
    };

http.Response _json(Object body, {int status = 200}) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

Map<String, Object?> _danbooruPost(int id) => {
      'id': id,
      'file_url': 'https://assets.example.test/$id.jpg',
      'file_ext': 'jpg',
      'rating': 'g',
      'tag_string': 'fixture',
      'tag_string_artist': 'Fault_Contract',
      'created_at': '2026-01-01T00:00:00.000Z',
    };

Map<String, Object?> _sakugaPost(int id) => {
      'id': id,
      'file_url': 'https://assets.example.test/$id.webm',
      'preview_url': 'https://assets.example.test/$id.jpg',
      'file_ext': 'webm',
      'rating': 's',
      'tags': 'fixture',
      'author': 'Healthy Sakuga',
      'created_at': 1767225600,
    };

Map<String, Object?> _blueskyFeed() => {
      'feed': [
        {
          'post': {
            'uri': 'at://did:plc:fixture/app.bsky.feed.post/healthy1',
            'author': {
              'handle': 'healthy.example.test',
              'displayName': 'Healthy Bluesky',
            },
            'record': {
              'text': '#fixture',
              'createdAt': '2026-01-01T00:00:00.000Z',
            },
            'embed': {
              r'$type': 'app.bsky.embed.images#view',
              'images': [
                {
                  'fullsize': 'https://cdn.example.test/healthy.jpg',
                  'thumb': 'https://cdn.example.test/healthy-thumb.jpg',
                },
              ],
            },
          },
        },
      ],
    };

void main() {
  test('同站最新和日榜、周榜独立重试，固定榜无续页，重复作品保留归属与安全证据', () async {
    Map<String, Object?> rankPost(int id) => _sakugaPost(id)
      ..['file_url'] = 'https://www.sakugabooru.com/data/$id.webm';
    final counts = <String, int>{};
    final client = MockClient((request) async {
      final path = request.url.path;
      final attempt =
          counts.update(path, (count) => count + 1, ifAbsent: () => 1);
      if (path == '/post/popular_by_week.json' && attempt == 1) {
        return _json({'error': 'private-contract-token'}, status: 429);
      }
      return _json([
        rankPost(410)
          ..['tags'] = path == '/post/popular_by_week.json'
              ? ContentRules.blockedTags.first
              : 'fixture',
        rankPost(411)
          ..['rating'] = path == '/post/popular_by_day.json' ? 'e' : 's',
        rankPost(412),
      ]);
    });
    addTearDown(client.close);
    final latest = SakugabooruFeedSource(client: client);
    final boards = BooruRanking.available(
        danbooru: false, sakugabooru: true, customSources: const []);
    BooruRankingFeedSource rank(BooruRankingMode mode) =>
        BooruRankingFeedSource(
            boards.singleWhere((board) => board.mode == mode),
            client: client);
    final day = rank(BooruRankingMode.day);
    final week = rank(BooruRankingMode.week);
    final controller = FeedController(sources: [latest, day, week]);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.errors.keys, [week.key]);
    expect(controller.errors[week.key]!.kind, FeedFailureKind.rateLimited);
    expect(controller.errors[week.key]!.message,
        isNot(contains('private-contract-token')));
    expect(controller.itemsFor(NsfwFilter.sfwOnly).map((item) => item.id),
        unorderedEquals(['sakugabooru:410', 'sakugabooru:412']));
    await controller.retrySource(week.key);
    await controller.loadMoreForSources({day.key, week.key});
    expect(controller.errors, isEmpty);
    final visible = controller.itemsFor(NsfwFilter.sfwOnly);
    expect(visible.single.id, 'sakugabooru:412');
    expect(controller.sourceKeysForItem(visible.single.id),
        {latest.key, day.key, week.key});
    expect(controller.itemsFor(NsfwFilter.includeNsfw).map((item) => item.id),
        isNot(contains('sakugabooru:410')));
    expect(counts, {
      '/post.json': 1,
      '/post/popular_by_day.json': 1,
      '/post/popular_by_week.json': 2,
    });
  });

  for (final mode in _FaultMode.values) {
    test('单源 ${mode.name} 故障不影响其他真实来源浏览、分页与单源重试', () async {
      _FaultMode? faultyMode = mode;
      final faultyRequests = <Uri>[];
      final faulty = DanbooruFeedSource(
        tags: 'fixture',
        limit: 1,
        client: MockClient((request) async {
          faultyRequests.add(request.url);
          return switch (faultyMode) {
            null => _json([_danbooruPost(401)]),
            _FaultMode.unauthorized =>
              http.Response('private-contract-token', 401),
            _FaultMode.forbidden =>
              http.Response('private-contract-token', 403),
            _FaultMode.server => http.Response('private-contract-token', 500),
            _FaultMode.timeout => throw TimeoutException('contract timeout'),
            _FaultMode.malformed =>
              http.Response('{"private":"private-contract-token"', 200),
          };
        }),
      );

      final sakugaRequests = <Uri>[];
      final sakuga = SakugabooruFeedSource(
        tags: 'fixture',
        limit: 1,
        client: MockClient((request) async {
          sakugaRequests.add(request.url);
          final page = request.url.queryParameters['page'];
          return _json([_sakugaPost(page == '2' ? 202 : 201)]);
        }),
      );

      final blueskyRequests = <Uri>[];
      final bluesky = BlueskyFeedSource(
        handles: const ['healthy.example.test'],
        client: MockClient((request) async {
          blueskyRequests.add(request.url);
          return _json(_blueskyFeed());
        }),
      );

      final controller = FeedController(sources: [faulty, sakuga, bluesky]);
      addTearDown(controller.dispose);

      await controller.refresh();

      final visible = controller.itemsFor(NsfwFilter.sfwOnly);
      expect(
        visible.map((item) => item.id),
        containsAll([
          'sakugabooru:201',
          'bluesky:at://did:plc:fixture/app.bsky.feed.post/healthy1',
        ]),
      );
      expect(visible.any((item) => item.id.startsWith('danbooru:')), isFalse);

      final failure = controller.errors[faulty.key]!;
      expect(failure.kind, _expectedKind(mode));
      expect(failure.message, isNot(contains('private-contract-token')));

      expect(controller.statusForSource(sakuga.key).health,
          SourceHealthStatus.healthy);
      expect(controller.statusForSource(bluesky.key).health,
          SourceHealthStatus.healthy);
      expect(controller.statusForSource(faulty.key).health,
          isNot(SourceHealthStatus.healthy));
      expect(sakugaRequests, hasLength(1));
      expect(blueskyRequests, hasLength(1));

      // 健康来源继续分页，故障来源不阻塞也不被清空。
      await controller.loadMoreForSources({sakuga.key});
      final afterMore = controller.itemsFor(NsfwFilter.sfwOnly);
      expect(afterMore.map((item) => item.id), contains('sakugabooru:202'));
      expect(
        afterMore.map((item) => item.id),
        contains(
          'bluesky:at://did:plc:fixture/app.bsky.feed.post/healthy1',
        ),
      );
      expect(controller.errors, contains(faulty.key));
      expect(blueskyRequests, hasLength(1));
      expect(sakugaRequests, hasLength(2));

      // 只重试故障来源：恢复后其余来源的条目与请求次数保持不变。
      faultyMode = null;
      final healthyBefore = controller.itemsFor(NsfwFilter.sfwOnly).length;
      await controller.retrySource(faulty.key);

      expect(controller.errors, isEmpty);
      final afterRetry = controller.itemsFor(NsfwFilter.sfwOnly);
      expect(afterRetry, hasLength(healthyBefore + 1));
      expect(afterRetry.map((item) => item.id), contains('danbooru:401'));
      expect(
        afterRetry
            .map((item) => item.id)
            .where((id) => id.startsWith('sakugabooru:')),
        containsAll(['sakugabooru:201', 'sakugabooru:202']),
      );
      expect(blueskyRequests, hasLength(1));
      expect(sakugaRequests, hasLength(2));
      expect(faultyRequests, hasLength(2));
      expect(controller.statusForSource(faulty.key).health,
          SourceHealthStatus.healthy);
    });
  }
}
