import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';

/// 一个真实来源适配器的可复用契约用例。
///
/// 夹具全部为合成数据：不使用真实 Cookie、用户 ID、私网地址或站点正文。
class FeedSourceContractCase {
  FeedSourceContractCase({
    required this.name,
    required this.build,
    required this.successResponder,
    this.idPrefix,
    this.expectedItemCount = 1,
    this.paginates = false,
    this.expectsSecondListRequest = true,
    this.isSecondPageRequest,
    this.isListRequest,
    this.expectMediaUrl = true,
    this.malformedBody = '{"fixture":"private-contract-token"',
    this.malformedContentType = 'application/json',
    this.privateMarkers = const [
      'private-contract-token',
      'contract-secret',
      '127.0.0.1:7890',
    ],
    this.failureStatusCodes = const [401, 403, 429, 500, 503],
  });

  final String name;

  /// 只用注入的 [http.Client] 构造适配器，禁止真实网络。
  final FeedSource Function(http.Client client) build;

  /// 成功响应；同一用例的全部第一页/后续页请求都走这里。
  final FutureOr<http.Response> Function(http.Request request) successResponder;

  /// 条目标识前缀，例如 `danbooru:`。
  final String? idPrefix;
  final int expectedItemCount;
  final bool paginates;

  /// 部分来源（Hanime1）用页内偏移游标，第二页复用同一候选页而不重复请求。
  final bool expectsSecondListRequest;

  /// 第二页请求的额外断言（如 `page=2` / `offset=12`）。
  final bool Function(Uri uri)? isSecondPageRequest;

  /// 计入分页序号的请求；默认排除 OAuth token 等预备请求。
  final bool Function(Uri uri)? isListRequest;

  /// Hanime1 的 `mediaUrl` 在播放前为空。
  final bool expectMediaUrl;

  final String malformedBody;
  final String malformedContentType;
  final List<String> privateMarkers;
  final List<int> failureStatusCodes;

  bool countsAsListRequest(Uri uri) => isListRequest?.call(uri) ?? true;
}

/// 运行一个适配器的完整离线契约：
/// 成功页、401/403/429/500/503、超时、连接异常、畸形响应、分页游标与脱敏边界。
void runFeedSourceContract(FeedSourceContractCase contractCase) {
  group('FeedSource 契约 · ${contractCase.name}', () {
    test('成功页解析、条目不重复且分页游标可继续', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) {
        requests.add(request);
        return Future.sync(() => contractCase.successResponder(request));
      });
      addTearDown(client.close);
      final source = contractCase.build(client);

      final page = await source.fetchPage();
      _validatePage(contractCase, source, page);
      expect(page.items, hasLength(contractCase.expectedItemCount));

      if (contractCase.paginates) {
        expect(page.nextCursor, isNotNull);
        final cursor = page.nextCursor!;
        expect(cursor, isNot(contains('http')));
        for (final marker in contractCase.privateMarkers) {
          expect(cursor, isNot(contains(marker)));
        }
        final firstListRequests = requests
            .where((request) => contractCase.countsAsListRequest(request.url))
            .toList();
        expect(firstListRequests, hasLength(1));

        final second = await source.fetchPage(cursor: cursor);
        expect(second.items, isNotEmpty);
        final listRequests = requests
            .where((request) => contractCase.countsAsListRequest(request.url))
            .toList();
        if (contractCase.expectsSecondListRequest) {
          expect(listRequests, hasLength(2));
        } else {
          expect(listRequests, isNotEmpty);
        }
        final secondUri = listRequests.last.url;
        if (contractCase.isSecondPageRequest != null) {
          expect(
            contractCase.isSecondPageRequest!(secondUri),
            isTrue,
            reason: '第二页请求应携带游标：$secondUri',
          );
        }
      } else {
        expect(page.nextCursor, isNull);
      }
    });

    for (final status in contractCase.failureStatusCodes) {
      test('HTTP $status 归类为可诊断失败且不泄露响应正文', () async {
        final client = MockClient((_) async => http.Response(
              contractCase.privateMarkers.join(' '),
              status,
              headers: {'content-type': 'text/plain'},
            ));
        addTearDown(client.close);
        final source = contractCase.build(client);

        await expectLater(
          source.fetchPage(),
          throwsA(
            isA<FeedSourceException>()
                .having((error) => error.kind, 'kind', _kindFor(status))
                .having((error) => error.httpStatus, 'httpStatus', status)
                .having(
                  (error) => error.message,
                  'message',
                  _withoutPrivateMarkers(contractCase.privateMarkers),
                ),
          ),
        );
        for (final marker in contractCase.privateMarkers) {
          expect(source.key, isNot(contains(marker)));
          expect(source.displayName, isNot(contains(marker)));
        }
      });
    }

    test('超时归类为 timeout，连接异常归类为 network 且不泄露原始异常与私网标识', () async {
      const injected = '127.0.0.1:7890 private-contract-token';
      final markers = {...contractCase.privateMarkers, '127.0.0.1:7890'};
      final timeoutSource = contractCase.build(
        MockClient((_) => throw TimeoutException(injected)),
      );
      await expectLater(
        timeoutSource.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((error) => error.kind, 'kind', FeedFailureKind.timeout)
              .having(
                (error) => error.message,
                'message',
                _withoutPrivateMarkers(markers),
              ),
        ),
      );

      final connectionSource = contractCase.build(
        MockClient((_) => throw http.ClientException(injected)),
      );
      await expectLater(
        connectionSource.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((error) => error.kind, 'kind', FeedFailureKind.network)
              .having(
                (error) => error.message,
                'message',
                _withoutPrivateMarkers(markers),
              ),
        ),
      );
    });

    test('畸形 JSON/HTML 归类为 parseError 且不泄露正文', () async {
      final client = MockClient((_) async => http.Response(
            contractCase.malformedBody,
            200,
            headers: {'content-type': contractCase.malformedContentType},
          ));
      addTearDown(client.close);
      final source = contractCase.build(client);

      await expectLater(
        source.fetchPage(),
        throwsA(
          isA<FeedSourceException>()
              .having((error) => error.kind, 'kind', FeedFailureKind.parseError)
              .having(
                (error) => error.message,
                'message',
                _withoutPrivateMarkers(contractCase.privateMarkers),
              ),
        ),
      );
    });

    test('成功结果不携带合成凭据或私网标识', () async {
      final client = MockClient((request) async {
        final response = await Future.sync(
          () => contractCase.successResponder(request),
        );
        return response;
      });
      addTearDown(client.close);
      final source = contractCase.build(client);
      final page = await source.fetchPage();
      for (final item in page.items) {
        for (final value in _itemStrings(item)) {
          for (final marker in contractCase.privateMarkers) {
            expect(value, isNot(contains(marker)));
          }
        }
      }
    });

    test('cancelActiveRequests 幂等且取消后同一实例仍可拉取', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) {
        requests.add(request);
        return Future.sync(() => contractCase.successResponder(request));
      });
      addTearDown(client.close);
      final source = contractCase.build(client);

      source.cancelActiveRequests();
      source.cancelActiveRequests();

      final page = await source.fetchPage();
      _validatePage(contractCase, source, page);
      expect(page.items, hasLength(contractCase.expectedItemCount));
      expect(requests, isNotEmpty);
    });

    test('dispose 幂等且释放后 fetchPage 不再发起请求', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return Future.sync(() => contractCase.successResponder(request));
      });
      addTearDown(client.close);
      final source = contractCase.build(client);

      source.dispose();
      source.dispose();

      final page = await source.fetchPage();
      expect(page.items, isEmpty);
      expect(requests, 0);
    });
  });
}

void _validatePage(
  FeedSourceContractCase contractCase,
  FeedSource source,
  FeedPage page,
) {
  expect(page.items, isNotEmpty);
  final ids = <String>{};
  for (final item in page.items) {
    expect(item.id, isNotEmpty);
    expect(ids.add(item.id), isTrue, reason: '条目 id 必须唯一：${item.id}');
    final prefix = contractCase.idPrefix;
    if (prefix != null) {
      expect(item.id, startsWith(prefix));
    }
    expect(item.pageUrl, startsWith('https://'));
    if (contractCase.expectMediaUrl) {
      expect(item.mediaUrl, isNotEmpty);
    }
    final aggregate = source.capabilities.presentation ==
            SourcePresentation.aggregate &&
        (item.source == SourceId.sakugabooru ||
            item.source == SourceId.danbooru ||
            (item.source == SourceId.custom && item.id.startsWith('custom:')));
    if (aggregate && item.authorRole == FeedAuthorRole.unknown) {
      expect(item.authorName, isEmpty);
      expect(item.displayAuthorName, isEmpty);
      expect(item.authorAvatarUrl, isNull);
    } else if (item.source == SourceId.hanime && item.authorName == 'Hanime1') {
      expect(item.authorRole, FeedAuthorRole.unknown);
      expect(item.displayAuthorName, isEmpty);
      expect(item.authorAvatarUrl, isNull);
    } else {
      expect(item.authorName, isNotEmpty);
      expect(item.displayAuthorName, isNotEmpty);
      if (aggregate) {
        expect(item.authorRole,
            anyOf(FeedAuthorRole.artist, FeedAuthorRole.circle));
      }
    }
    expect(item.tags, isNotEmpty);
    for (final tag in item.tags) {
      expect(tag, tag.trim());
      expect(tag, isNotEmpty);
    }
    expect(ContentRating.values, contains(item.rating));
    expect(MediaKind.values, contains(item.kind));
  }
}

Iterable<String> _itemStrings(FeedItem item) sync* {
  yield item.id;
  yield item.mediaUrl;
  yield item.pageUrl;
  yield item.authorName;
  yield item.authorAvatarUrl ?? '';
  yield item.originSourceUrl ?? '';
  yield item.title ?? '';
  yield item.thumbnailUrl ?? '';
  yield item.sourceLabelOverride ?? '';
  yield* item.tags;
}

FeedFailureKind _kindFor(int status) => switch (status) {
      401 => FeedFailureKind.authExpired,
      403 => FeedFailureKind.accessDenied,
      429 => FeedFailureKind.rateLimited,
      _ => FeedFailureKind.serverError,
    };

Matcher _withoutPrivateMarkers(Iterable<String> markers) => allOf([
      for (final marker in markers) isNot(contains(marker)),
      isNot(contains('127.0.0.1')),
      isNot(contains('private-contract-token')),
    ]);

/// 用例夹具统一使用 `example.test` 合成域名。
http.Response jsonResponse(Object body, {int status = 200}) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

http.Response htmlResponse(String body, {int status = 200}) => http.Response(
      body,
      status,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
