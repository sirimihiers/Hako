import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/booru_rankings.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/source_filter.dart';
import 'package:hako/features/discover/sources_store.dart';

const _y = CustomSourceConfig(
  id: 'y',
  name: 'Y',
  host: 'yande.re',
  tags: 'subscription_tag',
  type: CustomSourceType.moebooru,
);
const _prefs = SourcesPreferences(
  enableDanbooru: true,
  enableSakugabooru: true,
  danbooruTags: 'subscription_tag',
  sakugabooruTags: 'subscription_tag',
  customSources: [
    _y,
    CustomSourceConfig(
        id: 'k',
        name: 'K',
        host: 'konachan.net',
        type: CustomSourceType.moebooru),
  ],
);

Map<String, Object> _post(int id, String host) => {
      'id': id,
      'file_url': 'https://$host/data/$id.jpg',
      'file_ext': 'jpg',
      'rating': 's',
      'tags': 'fixture scenery',
      'tag_string': 'fixture scenery',
      'author': 'Not An Artist',
      'created_at': '2026-01-0${id % 8 + 1}T12:00:00Z',
    };

http.Response _json(Object body, {DateTime? now}) =>
    http.Response(jsonEncode(body), 200, headers: {
      'content-type': 'application/json',
      if (now != null) 'date': HttpDate.format(now),
    });

void main() {
  test('榜单续页媒体缺失仍能撤销旧作品，不产生新卡或下一页循环', () async {
    const host = 'cdn.donmai.us';
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (requests.length == 1) {
        return _json([_post(1, host), _post(2, host)]);
      }
      return _json([
        {
          'id': 1,
          'tags': ['Real Person'],
          'rating': 's'
        },
        {'id': '2', 'tag_string': 'more_evidence', 'rating': 'e'},
      ]);
    });
    addTearDown(client.close);
    final board = BooruRankingFeedSource(_prefs.booruRankings.first,
        limit: 2, client: client);
    final controller = FeedController(sources: [board]);
    addTearDown(controller.dispose);
    await controller.refresh();
    final first = controller.items.first;
    expect(
        controller.items.map((item) => item.id), ['danbooru:1', 'danbooru:2']);
    await controller.loadMore();
    expect(controller.items, isEmpty);
    expect(controller.canAccessItem(first), isFalse);
    expect(controller.allAllowedItems.single.id, 'danbooru:2');
    expect(controller.allAllowedItems.single.rating, ContentRating.adult);
    expect(controller.tagsFor(controller.allAllowedItems.single),
        contains('more_evidence'));
    expect(controller.hasMore, isFalse);
    expect(requests.map((uri) => uri.queryParameters['page']), ['1', '2']);
  });

  test('默认最新、全来源与在线标签检索不出现榜单；只有显式选择才实例化', () {
    final client = MockClient((_) async => fail('不应联网'));
    addTearDown(client.close);
    final options =
        collectDiscoverSourceOptions(prefs: _prefs, includeBooruRankings: true);
    final rankings = options.where((o) => o.booruRanking != null);
    final keys = rankings.map((o) => o.key).toSet();
    expect(keys, hasLength(15));
    expect(keys.any((key) => key.contains('curated')), isFalse);
    expect(_prefs.buildBooruRankingSources(selectedKeys: {}), isEmpty);
    expect(
        _prefs.buildBooruRankingSources(selectedKeys: {'danbooru', 'unknown'}),
        isEmpty);
    final sources =
        _prefs.buildBooruRankingSources(selectedKeys: keys, client: client);
    expect(sources, hasLength(15));
    for (final source in sources) {
      final opt = options.singleWhere((o) => o.matchesFeedSource(source));
      expect(opt.key, source.key);
      expect(opt.booruRanking!.parentKey, source.ranking.parentKey);
      expect(opt.isRemoteTagSearchChannel, isFalse);
      expect(trustsRemoteTagSearch(source, tagQuery: 'fixture'), isFalse);
      expect(source.capabilities.presentation, SourcePresentation.aggregate);
      expect(source.capabilities.remoteSortKind,
          SourceRemoteSortKind.booruRanking);
      expect(source.capabilities.supportsRemoteTagSearch, isFalse);
      expect(source.capabilities.requiresSourceOrder, isTrue);
    }
    final latest = _prefs.buildSources(client: client);
    const regularKeys = {'danbooru', 'sakugabooru', 'custom:y', 'custom:k'};
    for (final list in [
      latest,
      _prefs.buildTagSearchSources('fixture', client: client),
      _prefs.buildDiscoverTagSources(
          tagQuery: 'fixture', pixivWord: 'fixture', client: client),
      _prefs.buildSelectedOnlineSearchSources('fixture',
          selectedMatches: (_) => true, client: client),
    ]) {
      expect(list.map((source) => source.key), unorderedEquals(regularKeys));
      expect(
          list.any(
              (source) => rankings.any((o) => o.matchesFeedSource(source))),
          isFalse);
    }
    expect(collectDiscoverSourceOptions(prefs: _prefs).map((o) => o.key),
        unorderedEquals(regularKeys));
    expect(
        collectOnlineTagSearchSourceOptions(
                prefs: _prefs, activeSources: sources)
            .any((o) => o.booruRanking != null),
        isFalse);
    expect(
        collectDiscoverSourceOptions(
            prefs: const SourcesPreferences(),
            activeSources: sources,
            includeBooruRankings: true),
        isEmpty);
  });

  test('禁用、错协议、同名仿冒、模糊域名、重复配置 ID 不注册；同域不同订阅保持独立', () {
    final prefs = SourcesPreferences(customSources: [
      _y.copyWith(id: 'disabled', enabled: false),
      _y.copyWith(id: 'https://private.example.test'),
      _y.copyWith(id: 'wrong', type: CustomSourceType.danbooru),
      _y.copyWith(id: 'other', host: 'konachan.com'),
      _y.copyWith(id: 'port', host: 'yande.re:8080'),
      _y.copyWith(id: 'fake', host: 'yande.re.example.test'),
      _y.copyWith(id: 'user', host: 'https://login@yande.re'),
      _y.copyWith(id: 'double'),
      _y.copyWith(id: 'double'),
      _y,
      _y.copyWith(id: 'y2'),
    ]);
    final boards = prefs.booruRankings;
    expect(boards, hasLength(8));
    expect(boards.map((b) => b.key).toSet(), hasLength(8));
    expect(boards.map((b) => b.parentKey).toSet(), {'custom:y', 'custom:y2'});
  });

  test('编辑同 ID 订阅的站点后，旧榜单选择不跟到新站', () {
    final old =
        const SourcesPreferences(customSources: [_y]).booruRankings.first;
    final next =
        SourcesPreferences(customSources: [_y.copyWith(host: 'konachan.net')]);
    expect(next.booruRankings.first.parentKey, old.parentKey);
    expect(next.buildBooruRankingSources(selectedKeys: {old.key}), isEmpty);
  });

  test('Danbooru 同页汇聚无媒体的安全证据，剔除不可信初始地址；同序整页不无限续翻', () async {
    const host = 'cdn.donmai.us';
    final blocked = ContentRules.blockedTags.first;
    final client = MockClient((_) async => _json([
          _post(1, host)..['file_url'] = 'https://internal.local/x.jpg',
          _post(2, host)
            ..['large_file_url'] = 'https://private-contract-token@$host/x.jpg'
            ..['preview_file_url'] =
                'https://$host/x.jpg?token=private-contract-token',
          _post(1, host)..['file_url'] = 'https://$host/original/valid.jpg',
          {'id': '2', 'tag_string': blocked, 'rating': 'e'},
          _post(3, host)..['file_url'] = 'https://$host.example.test/img.jpg',
          _post(4, host)..['file_url'] = 'http://$host/img.jpg',
          _post(5, host)
            ..['file_url'] =
                'https://$host/img.jpg?token=private-contract-token',
          _post(6, host)
            ..['file_url'] = 'https://private-contract-token@$host/x.jpg',
          _post(7, host)..['file_url'] = 'https://$host/session/secret/img.jpg',
          _post(8, host)
            ..['tags'] = ''
            ..['tag_string'] = '',
          _post(9, host)..['id'] = '3/../../private-contract-token',
          _post(10, host)..['id'] = 0,
          _post(11, host)
            ..['file_ext'] = 'zip'
            ..['media_asset'] = {
              'variants': [
                {
                  'file_ext': 'mp4',
                  'url': 'https://other.example.test/unsafe.mp4'
                },
                {'file_ext': 'mp4', 'url': 'https://$host/sample/valid.mp4'},
              ],
            },
        ]));
    addTearDown(client.close);
    final source = BooruRankingFeedSource(_prefs.booruRankings.first,
        limit: 13, client: client);
    final page = await source.fetchPage();
    expect(page.items.map((item) => item.id),
        ['danbooru:1', 'danbooru:2', 'danbooru:11']);
    expect(page.detachedEvidence.map((e) => e.itemId),
        [for (var i = 3; i <= 8; i++) 'danbooru:$i']);
    expect(page.items.first.mediaUrl, 'https://$host/original/valid.jpg');
    final second = page.items[1];
    expect(second.tags, contains(blocked));
    expect(second.hasExplicitAdultRating, isTrue);
    expect(second.thumbnailUrl, second.mediaUrl);
    expect(page.items.last.mediaUrl, 'https://$host/sample/valid.mp4');
    expect(page.nextCursor, isNotNull);
    expect(
        (await source.fetchPage(cursor: page.nextCursor)).nextCursor, isNull);
  });

  test('Moebooru 忽略未验证的跨站媒体和预览，保留无媒体重复行的标签与分级', () async {
    const host = 'files.yande.re';
    final client = MockClient((_) async => _json([
          _post(1, host)
            ..['file_url'] = '//assets.yande.re/data/1.jpg'
            ..['sample_url'] = 'https://private-contract-token@$host/sample.jpg'
            ..['preview_url'] = 'https://cdn.donmai.us/data/1.jpg',
          {
            'id': 1,
            'tags': ContentRules.blockedTags.first,
            'rating': 'explicit'
          },
          _post(2, 'konachan.net'),
          _post(3, host)
            ..['tags'] = ''
            ..['tag_string'] = '',
        ]));
    addTearDown(client.close);
    final board =
        const SourcesPreferences(customSources: [_y]).booruRankings.first;
    final page =
        await BooruRankingFeedSource(board, client: client).fetchPage();
    final item = page.items.single;
    expect(item.mediaUrl, 'https://assets.yande.re/data/1.jpg');
    expect(item.thumbnailUrl, item.mediaUrl);
    expect(item.tags, contains(ContentRules.blockedTags.first));
    expect(item.rating, ContentRating.adult);
    expect(item.authorName, isEmpty);
  });

  test('超过实际响应上限时脱敏拒绝，不把异常页当成功空榜', () async {
    final client = MockClient(
        (_) async => http.Response.bytes(Uint8List(8 * 1024 * 1024 + 1), 200));
    addTearDown(client.close);
    final source =
        BooruRankingFeedSource(_prefs.booruRankings.first, client: client);
    await expectLater(
        source.fetchPage(),
        throwsA(isA<FeedSourceException>()
            .having((e) => e.kind, 'kind', FeedFailureKind.parseError)
            .having((e) => e.message, 'message', contains('过大'))));
  });

  for (final board in _prefs.booruRankings) {
    test('${board.label}：请求路径、保序去重、分级证据与末页', () async {
      final requests = <Uri>[];
      final dan = board.sourceId == SourceId.danbooru;
      final host = dan
          ? 'cdn.donmai.us'
          : board.host == 'yande.re'
              ? 'files.yande.re'
              : board.host;
      final client = MockClient((request) async {
        requests.add(request.url);
        expect(request.url.host, board.host);
        expect(request.headers.containsKey('cookie'), isFalse);
        expect(request.url.queryParameters.containsKey('tags'), isFalse);
        return _json([
          _post(3, host),
          _post(1, host),
          _post(2, host),
          _post(3, host)
            ..['tags'] = ContentRules.blockedTags.first
            ..['tag_string'] = ContentRules.blockedTags.first
            ..['rating'] = 'e',
          {
            'id': 4,
            'rating': 'e',
            'tags': ['real person']
          },
          if (!dan)
            for (int i = 5; i <= 39; i++) _post(i, host),
        ]);
      });
      addTearDown(client.close);
      final source = BooruRankingFeedSource(board, client: client);
      final page = await source.fetchPage();
      final first = page.items.first;
      expect(page.items.take(3).map((item) => item.id), [
        for (final id in [3, 1, 2]) '${board.parentKey}:$id'
      ]);
      expect(
          first.tags, containsAll(['scenery', ContentRules.blockedTags.first]));
      expect(first.rating, ContentRating.adult);
      expect(first.authorName, isEmpty);
      expect(first.authorRole, FeedAuthorRole.unknown);
      expect(page.items.length, dan ? 3 : 38);
      expect(page.detachedEvidence.single.itemId, '${board.parentKey}:4');
      expect(page.detachedEvidence.single.tags, contains('real person'));
      expect(page.nextCursor, isNull);
      final firstUri = requests.single;
      if (dan) {
        expect(source.capabilities.paginationMode,
            SourcePaginationMode.pageNumber);
        expect(firstUri.path, '/explore/posts/popular.json');
        expect(firstUri.queryParameters,
            {'scale': board.mode.name, 'page': '1', 'limit': '25'});
      } else {
        expect(source.capabilities.paginationMode, SourcePaginationMode.none);
        if (board.mode == BooruRankingMode.recent) {
          expect(firstUri.path, '/post/popular_recent.json');
          expect(firstUri.queryParameters, {'period': '1d'});
        } else {
          expect(firstUri.path, '/post/popular_by_${board.mode.name}.json');
          expect(firstUri.hasQuery, isFalse);
        }
        for (final cursor in ['', '2', 'invalid']) {
          final end = await source.fetchPage(cursor: cursor);
          expect(end.items, isEmpty);
          expect(end.nextCursor, isNull);
        }
        expect(requests, hasLength(1));
        await source.fetchPage();
        expect(requests, hasLength(2));
      }
    });
  }

  test('日榜：按原始数量续页，跨月、夏令时及两次刷新不串日期', () async {
    final dates = <DateTime, String>{
      DateTime.utc(2026, 1, 1, 4, 55): '2025-12-31',
      DateTime.utc(2026, 3, 8, 4, 55): '2026-03-07',
      DateTime.utc(2026, 3, 9, 4, 5): '2026-03-09',
      DateTime.utc(2026, 11, 1, 4, 5): '2026-11-01',
      DateTime.utc(2026, 11, 2, 4, 55): '2026-11-01',
    };
    final covered = <String>[];
    int calls = 0;
    final client = MockClient((request) async {
      final params = request.url.queryParameters;
      if (params['page'] == '1') {
        expect(params['date'], isNull);
        return _json([
          {'id': 4}
        ], now: dates.keys.elementAt(calls++));
      }
      expect(params['page'], '2');
      covered.add(params['date']!);
      return _json([]);
    });
    addTearDown(client.close);
    final source = BooruRankingFeedSource(_prefs.booruRankings.first,
        limit: 1, client: client);
    final cursors = <String>[];
    for (final _ in dates.keys) {
      final page = await source.fetchPage();
      expect(page.items, isEmpty);
      expect(page.availability, FeedAvailability.candidates);
      cursors.add(page.nextCursor!);
    }
    for (final cursor in cursors) {
      final end = await source.fetchPage(cursor: cursor);
      expect(end.nextCursor, isNull);
      expect(end.availability, FeedAvailability.upstreamEmpty);
    }
    expect(covered, dates.values.toList());
    for (final cursor in [
      '2',
      'day:2026-02-30:2:123456789abcdef0',
      'week:2026-12-01:2:123456789abcdef0',
      'day:2026-12-01:1:123456789abcdef0'
    ]) {
      await expectLater(
          source.fetchPage(cursor: cursor),
          throwsA(isA<FeedSourceException>()
              .having((e) => e.kind, 'kind', FeedFailureKind.cursorExpired)));
    }
    expect(calls, dates.length);
    expect(covered, hasLength(dates.length));
  });

  test('取消在途榜单请求时即使客户端忽略 abortTrigger 也丢弃迟到成功结果与异常，并可恢复拉取', () async {
    final started1 = Completer<void>();
    final release1 = Completer<http.Response>();
    final started2 = Completer<void>();
    final release2 = Completer<http.Response>();
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) {
        if (!started1.isCompleted) started1.complete();
        return release1.future;
      }
      if (calls == 2) {
        if (!started2.isCompleted) started2.complete();
        return release2.future;
      }
      return _json([_post(7, 'cdn.donmai.us')]);
    });
    addTearDown(client.close);
    final source =
        BooruRankingFeedSource(_prefs.booruRankings.first, client: client);

    // 迟到成功响应被丢弃。
    final pendingOk = source.fetchPage();
    await started1.future;
    source.cancelActiveRequests();
    release1.complete(_json([_post(1, 'cdn.donmai.us')]));
    expect((await pendingOk).items, isEmpty);

    // 迟到网络异常被静默丢弃。
    final pendingErr = source.fetchPage();
    await started2.future;
    source.cancelActiveRequests();
    release2.completeError(http.ClientException('late error'));
    expect((await pendingErr).items, isEmpty);

    // 后续拉取仍可恢复。
    final recovered = await source.fetchPage();
    expect(recovered.items, hasLength(1));
  });

  test('榜单缓慢持续返回分片超过总时限时触发超时、触发 abort 并取消底层订阅', () async {
    var abortFired = false;
    var streamCancelled = false;
    Timer? trickle;
    final client = _RankingTrickleClient((request) async {
      if (request is http.AbortableRequest && request.abortTrigger != null) {
        unawaited(request.abortTrigger!.then((_) => abortFired = true));
      }
      final controller = StreamController<List<int>>(
        onCancel: () {
          streamCancelled = true;
          trickle?.cancel();
        },
      );
      controller.add(utf8.encode('['));
      trickle = Timer.periodic(const Duration(milliseconds: 12), (_) {
        if (!controller.isClosed) {
          controller.add(utf8.encode(' '));
        }
      });
      return http.StreamedResponse(controller.stream, 200);
    });
    addTearDown(() {
      trickle?.cancel();
      client.close();
    });
    final source = BooruRankingFeedSource(
      _prefs.booruRankings.first,
      client: client,
      requestTimeout: const Duration(milliseconds: 70),
    );

    await expectLater(
      source.fetchPage(),
      throwsA(
        isA<FeedSourceException>()
            .having((e) => e.kind, 'kind', FeedFailureKind.timeout),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(abortFired, isTrue);
    expect(streamCancelled, isTrue);
  });
}

class _RankingTrickleClient extends http.BaseClient {
  _RankingTrickleClient(this._handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest) _handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _handler(request);
}
