import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:hako/features/discover/data/plugins/network/plugin_transport.dart';
import 'package:hako/features/discover/data/plugins/plugin_feed_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/source_request_queue.dart';

void main() {
  test('单条残缺不阻断下一页，保留安全证据且不设 partialFailure', () async {
    final manifest = _manifest();
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      if (cursor == 'p2') {
        return _ok(request, items: [_item('3')]);
      }
      return _ok(
        request,
        items: [
          _item('1'),
          _item('2', tags: null),
        ],
        next: 'p2',
      );
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      source.dispose();
      runtime.dispose();
    });

    final first = await source.fetchPage();

    expect(
        first.items.map((item) => item.id), [manifest.descriptor.workId('1')]);
    expect(first.availability, FeedAvailability.incomplete);
    expect(first.partialFailure, isNull);
    expect(first.nextCursor, 'p2');
    expect(
      first.detachedEvidence.map((row) => row.itemId),
      [
        manifest.descriptor.workId('1'),
        manifest.descriptor.workId('2'),
      ],
    );

    final second = await source.fetchPage(cursor: first.nextCursor);

    expect(
        second.items.map((item) => item.id), [manifest.descriptor.workId('3')]);
    expect(second.availability, FeedAvailability.candidates);
    expect(second.partialFailure, isNull);
    expect(second.nextCursor, isNull);
  });

  test('整页全部残缺保留安全证据且续页有界', () async {
    final manifest = _manifest();
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      final next = switch (cursor) {
        '' => 'p2',
        'p2' => 'p3',
        _ => 'p4',
      };
      return _ok(
        request,
        items: [
          _item('a', tags: null),
          _item('b', rating: null),
        ],
        next: next,
      );
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      source.dispose();
      runtime.dispose();
    });

    final first = await source.fetchPage();
    expect(first.items, isEmpty);
    expect(first.availability, FeedAvailability.incomplete);
    expect(first.partialFailure, isNull);
    expect(first.detachedEvidence, hasLength(2));
    expect(first.nextCursor, 'p2');

    final second = await source.fetchPage(cursor: first.nextCursor);
    expect(second.items, isEmpty);
    expect(second.availability, FeedAvailability.incomplete);
    expect(second.partialFailure, isNull);
    expect(second.detachedEvidence, hasLength(2));
    expect(second.nextCursor, isNull);
    expect(transport.requests, hasLength(2));

    // 刷新首页重新计数，仍然只允许有界续页。
    final refreshed = await source.fetchPage();
    expect(refreshed.nextCursor, 'p2');
    expect(transport.requests, hasLength(3));
  });

  test('首页刷新不会把旧分页游标误判为循环', () async {
    final manifest = _manifest();
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      return switch (cursor) {
        '' => _ok(request, items: [_item('1')], next: 'p1'),
        'p1' => _ok(request, items: [_item('2')], next: 'p2'),
        _ => _ok(request, items: [_item('3')]),
      };
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      source.dispose();
      runtime.dispose();
    });

    final first = await source.fetchPage();
    expect(first.nextCursor, 'p1');
    final second = await source.fetchPage(cursor: first.nextCursor);
    expect(second.nextCursor, 'p2');
    final third = await source.fetchPage(cursor: second.nextCursor);
    expect(third.nextCursor, isNull);

    final refreshed = await source.fetchPage();
    expect(refreshed.partialFailure, isNull);
    expect(refreshed.nextCursor, 'p1');
    final again = await source.fetchPage(cursor: refreshed.nextCursor);
    expect(again.partialFailure, isNull);
    expect(again.nextCursor, 'p2');
  });

  test('非首页整页解析失败保留旧结果，重试同一游标恢复且不误判循环', () async {
    final manifest = _manifest();
    var p2Attempts = 0;
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      if (cursor == '') {
        return _ok(request, items: [_item('1')], next: 'p2');
      }
      if (cursor == 'p2') {
        p2Attempts++;
        if (p2Attempts == 1) {
          return PluginResponse(request.uri, 200, utf8.encode('{bad json'));
        }
        return _ok(request, items: [_item('2')], next: 'p3');
      }
      return _ok(request, items: [_item('3')]);
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.items.map((item) => item.id),
        [manifest.descriptor.workId('1')]);
    expect(controller.hasMore, isTrue);

    await controller.loadMore();
    expect(controller.errors.keys, [source.key]);
    expect(controller.items.map((item) => item.id),
        [manifest.descriptor.workId('1')]);
    expect(controller.hasMore, isFalse);

    await controller.retrySource(source.key);
    expect(controller.errors, isEmpty);
    expect(controller.items.map((item) => item.id), [
      manifest.descriptor.workId('1'),
      manifest.descriptor.workId('2'),
    ]);
    expect(controller.hasMore, isTrue);

    await controller.loadMore();
    expect(controller.items.map((item) => item.id), [
      manifest.descriptor.workId('1'),
      manifest.descriptor.workId('2'),
      manifest.descriptor.workId('3'),
    ]);
    expect(
      transport.requests.map(_cursorOf),
      ['', 'p2', 'p2', 'p3'],
    );
  });

  test('非首页 HTTP 失败保留旧结果并可重试本页', () async {
    final manifest = _manifest();
    var p2Attempts = 0;
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      if (cursor == '') {
        return _ok(request, items: [_item('1')], next: 'p2');
      }
      p2Attempts++;
      if (p2Attempts == 1) {
        return PluginResponse(request.uri, 503, const []);
      }
      return _ok(request, items: [_item('2')]);
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    expect(controller.errors[source.key]?.httpStatus, 503);
    expect(controller.items.map((item) => item.id),
        [manifest.descriptor.workId('1')]);

    await controller.retrySource(source.key);
    expect(controller.errors, isEmpty);
    expect(controller.items.map((item) => item.id), [
      manifest.descriptor.workId('1'),
      manifest.descriptor.workId('2'),
    ]);
    expect(controller.hasMore, isFalse);
  });

  test('真实循环游标 p1 -> p2 -> p1 与 p1 -> p1 都会终止分页并提示原因', () async {
    final manifest = _manifest();
    final loopTransport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      return switch (cursor) {
        '' => _ok(request, items: [_item('1')], next: 'p1'),
        'p1' => _ok(request, items: [_item('2')], next: 'p2'),
        _ => _ok(request, items: [_item('3')], next: 'p1'),
      };
    });
    final loopRuntime = _runtime(manifest, loopTransport);
    final loopSource = PluginFeedSource(
      loopRuntime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      loopSource.dispose();
      loopRuntime.dispose();
    });

    final first = await loopSource.fetchPage();
    final second = await loopSource.fetchPage(cursor: first.nextCursor);
    final third = await loopSource.fetchPage(cursor: second.nextCursor);
    expect(third.nextCursor, isNull);
    expect(third.partialFailure, isNotNull);
    expect(third.partialFailure!.message, contains('游标'));
    expect(third.availability, FeedAvailability.incomplete);
    expect(
        third.items.map((item) => item.id), [manifest.descriptor.workId('3')]);

    final selfTransport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      return cursor == ''
          ? _ok(request, items: [_item('1')], next: 'p1')
          : _ok(request, items: [_item('2')], next: 'p1');
    });
    final selfRuntime = _runtime(manifest, selfTransport);
    final selfSource = PluginFeedSource(
      selfRuntime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      selfSource.dispose();
      selfRuntime.dispose();
    });

    final selfFirst = await selfSource.fetchPage();
    final selfSecond = await selfSource.fetchPage(cursor: selfFirst.nextCursor);
    expect(selfSecond.nextCursor, isNull);
    expect(selfSecond.partialFailure, isNotNull);
    expect(selfSecond.partialFailure!.message, contains('游标'));
  });

  test('协议不可信的下一页游标终止分页并明确提示原因', () async {
    final manifest = _manifest();
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      if (cursor == '') {
        return _ok(request, items: [_item('1')], next: 'p2');
      }
      return PluginResponse(
        request.uri,
        200,
        utf8.encode(jsonEncode({
          'items': [_item('2')],
          'next': {'bad': true},
        })),
      );
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    expect(controller.errors[source.key]?.message, contains('游标格式异常'));
    expect(controller.items.map((item) => item.id),
        [manifest.descriptor.workId('1')]);
    expect(controller.hasMore, isFalse);
  });

  test('取消后重试同一游标不误判循环', () async {
    final manifest = _manifest();
    var p1Attempts = 0;
    final started = Completer<void>();
    final gate = Completer<PluginResponse>();
    final transport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      if (cursor == '') {
        return _ok(request, items: [_item('1')], next: 'p1');
      }
      if (cursor == 'p1' && p1Attempts++ == 0) {
        if (!started.isCompleted) started.complete();
        token.addAbort(() {
          if (!gate.isCompleted) gate.completeError(const PluginCancelled());
        });
        return gate.future;
      }
      return _ok(request, items: [_item('2')], next: 'p2');
    });
    final runtime = _runtime(manifest, transport);
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      source.dispose();
      runtime.dispose();
    });

    final first = await source.fetchPage();
    expect(first.nextCursor, 'p1');

    final pending = source.fetchPage(cursor: first.nextCursor);
    final expectation = expectLater(pending, throwsA(isA<PluginCancelled>()));
    await started.future;
    source.cancelActiveRequests();
    await expectation;

    final retried = await source.fetchPage(cursor: first.nextCursor);
    expect(retried.partialFailure, isNull);
    expect(retried.nextCursor, 'p2');
    expect(retried.items.map((item) => item.id),
        [manifest.descriptor.workId('2')]);
  });

  test('一个插件失败时其他来源继续正常加载，失败源可单独重试', () async {
    final goodManifest = _manifest(
      id: 'org.example.good',
      base: 'https://good.example',
      name: 'Good',
    );
    final badManifest = _manifest(
      id: 'org.example.bad',
      base: 'https://bad.example',
      name: 'Bad',
    );
    final goodTransport = _TestTransport((request, token) {
      final cursor = _cursorOf(request);
      return cursor == ''
          ? _ok(request,
              items: [_item('1', base: 'https://good.example')], next: 'p1')
          : _ok(request, items: [_item('2', base: 'https://good.example')]);
    });
    var badFails = true;
    final badTransport = _TestTransport((request, token) {
      if (badFails) return PluginResponse(request.uri, 500, const []);
      return _ok(request, items: [_item('b1', base: 'https://bad.example')]);
    });
    final goodRuntime = _runtime(goodManifest, goodTransport);
    final badRuntime = _runtime(badManifest, badTransport);
    final goodSource = PluginFeedSource(
      goodRuntime,
      goodManifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final badSource = PluginFeedSource(
      badRuntime,
      badManifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [goodSource, badSource]);
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.errors.keys, [badSource.key]);
    expect(controller.errors[badSource.key]?.httpStatus, 500);
    expect(controller.items.map((item) => item.id),
        [goodManifest.descriptor.workId('1')]);
    expect(controller.hasMoreForSources({goodSource.key}), isTrue);
    expect(controller.statusForSource(goodSource.key).health,
        SourceHealthStatus.healthy);
    expect(controller.statusForSource(badSource.key).health,
        SourceHealthStatus.failing);

    await controller.loadMoreForSources({goodSource.key});
    expect(controller.items.map((item) => item.id), [
      goodManifest.descriptor.workId('1'),
      goodManifest.descriptor.workId('2'),
    ]);
    expect(controller.errors.keys, [badSource.key]);

    badFails = false;
    await controller.retrySource(badSource.key);
    expect(controller.errors, isEmpty);
    expect(
      controller.items.map((item) => item.id),
      contains(badManifest.descriptor.workId('b1')),
    );
    expect(
      controller.items.map((item) => item.id),
      containsAll([
        goodManifest.descriptor.workId('1'),
        goodManifest.descriptor.workId('2'),
      ]),
    );
  });
}

String _cursorOf(PluginRequest request) =>
    request.uri.queryParameters['cursor'] ?? '';

Map<String, Object?> _manifestJson({
  String id = 'org.example.pages',
  String name = 'Pages',
  String base = 'https://gallery.example',
}) =>
    {
      'schemaVersion': 1,
      'id': id,
      'name': name,
      'version': '1.0.0',
      'type': 'json',
      'baseUrl': base,
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        }
      ],
      'rules': {
        'browse': '/posts?cursor={cursor}',
        'items': 'items',
        'fields': {
          'id': 'id',
          'media': 'media',
          'tags': 'tags',
          'rating': 'rating',
        },
        'pagination': 'cursor',
        'next': 'next',
      },
    };

SourceManifest _manifest({
  String id = 'org.example.pages',
  String name = 'Pages',
  String base = 'https://gallery.example',
}) =>
    SourceManifest.fromBytes(
        utf8.encode(jsonEncode(_manifestJson(id: id, name: name, base: base))));

PluginRuntime _runtime(SourceManifest manifest, PluginTransport transport) =>
    PluginRuntime(manifest, SourceRequestQueue(), (_) => transport);

Map<String, Object?> _item(
  String id, {
  String base = 'https://gallery.example',
  Object? tags = const ['safe'],
  Object? rating = 'g',
}) =>
    {
      'id': id,
      'media': '$base/$id.jpg',
      'tags': tags,
      'rating': rating,
    };

PluginResponse _ok(
  PluginRequest request, {
  required List<Map<String, Object?>> items,
  Object? next,
}) {
  return PluginResponse(
    request.uri,
    200,
    utf8.encode(jsonEncode({
      'items': items,
      if (next != null) 'next': next,
    })),
  );
}

final class _TestTransport implements PluginTransport {
  _TestTransport(this.handler);

  final FutureOr<PluginResponse> Function(
    PluginRequest request,
    PluginCancellation token,
  ) handler;
  final requests = <PluginRequest>[];

  @override
  Future<PluginResponse> fetch(
    PluginRequest request,
    PluginCancellation token,
  ) async {
    requests.add(request);
    return handler(request, token);
  }
}
