import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/search/search_page.dart';

enum _Fault { unauthorized, forbidden, server, timeout, malformed }

FeedSourceException _faultException(_Fault fault) => switch (fault) {
      _Fault.unauthorized => const FeedSourceException(
          'Danbooru 返回 HTTP 401',
          httpStatus: 401,
        ),
      _Fault.forbidden => const FeedSourceException(
          'Danbooru 返回 HTTP 403',
          httpStatus: 403,
        ),
      _Fault.server => const FeedSourceException(
          'Danbooru 返回 HTTP 500',
          httpStatus: 500,
        ),
      _Fault.timeout => const FeedSourceException(
          'Danbooru 连接失败',
          failureKind: FeedFailureKind.timeout,
        ),
      _Fault.malformed => const FeedSourceException(
          'Danbooru 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        ),
    };

FeedItem _healthyOnlineItem() => FeedItem(
      id: 'sakugabooru:healthy',
      source: SourceId.sakugabooru,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: 'https://assets.example.test/healthy.webm',
      pageUrl: 'https://sakuga.example.test/post/show/healthy',
      authorName: '健康来源作者',
      tags: const ['fixture'],
      publishedAt: DateTime.utc(2026, 1, 1),
    );

FeedItem _flakyOnlineItem() => FeedItem(
      id: 'danbooru:401',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://assets.example.test/401.jpg',
      pageUrl: 'https://danbooru.example.test/posts/401',
      authorName: '故障来源作者',
      tags: const ['fixture'],
      publishedAt: DateTime.utc(2026, 1, 2),
    );

FeedItem _localItem() => FeedItem(
      id: 'bluesky:local',
      source: SourceId.bluesky,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://cdn.example.test/local.jpg',
      pageUrl: 'https://bsky.app/profile/local/post/1',
      authorName: '本地收藏作者',
      tags: const ['local_fixture'],
      publishedAt: DateTime.utc(2026, 1, 3),
    );

class _FlakySource extends FeedSource {
  _FlakySource({required this.fault, required this.items});

  final _Fault fault;
  final List<FeedItem> items;
  bool failing = true;

  @override
  SourceId get id => SourceId.danbooru;

  @override
  String get displayName => 'Danbooru';

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (failing) {
      failing = false;
      throw _faultException(fault);
    }
    return FeedPage(items: items);
  }
}

class _HealthySource extends FeedSource {
  _HealthySource(this.items);

  final List<FeedItem> items;

  @override
  SourceId get id => SourceId.sakugabooru;

  @override
  String get displayName => 'Sakugabooru';

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

Future<SavedRepository> _openRepository(
  WidgetTester tester,
  List<FeedItem> items,
) async {
  final repository = await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('search_failure_test_');
    final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    for (var i = 0; i < items.length; i++) {
      await repo.save(
        item: items[i],
        bytes: Uint8List.fromList(utf8.encode('failure-content-$i')),
      );
    }
    return repo;
  });
  return repository!;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  for (final fault in _Fault.values) {
    testWidgets('在线 ${fault.name} 故障时健康来源可用、可重试且本地库不受影响', (tester) async {
      final repository = await _openRepository(tester, [_localItem()]);
      final faulty = _FlakySource(fault: fault, items: [_flakyOnlineItem()]);
      final healthy = _HealthySource([_healthyOnlineItem()]);

      await tester.pumpWidget(
        MaterialApp(
          home: SearchPage(
            repository: repository,
            onlineSourcesBuilder: (_) => [faulty, healthy],
          ),
        ),
      );
      await _settle(tester);

      await tester.enterText(find.byType(TextField), 'fixture');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await _settle(tester);

      final status = switch (fault) {
        _Fault.unauthorized => '登录态已失效',
        _Fault.forbidden => '访问受限或需验证',
        _Fault.server => '服务暂不可用',
        _Fault.timeout => '请求超时',
        _Fault.malformed => '数据解析异常',
      };
      // 健康来源照常展示；故障来源有自己的错误行与重试入口。
      expect(find.text('健康来源作者'), findsOneWidget);
      expect(find.text('Danbooru $status'), findsOneWidget);
      expect(find.byTooltip('重试 Danbooru'), findsOneWidget);

      // 单源重试只恢复故障来源。
      await tester.tap(find.byTooltip('重试 Danbooru'));
      await _settle(tester);
      expect(find.text('故障来源作者'), findsOneWidget);
      expect(find.text('健康来源作者'), findsOneWidget);
      expect(find.text('Danbooru $status'), findsNothing);

      // 切到收藏库：本地搜索、来源筛选和详情完全不受在线故障影响。
      await tester.tap(find.text('收藏库'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'local_fixture');
      await tester.pumpAndSettle();
      expect(find.text('本地收藏作者').last, findsOneWidget);

      await tester.tap(find.text('Bluesky'));
      await tester.pumpAndSettle();
      expect(find.text('本地收藏作者').last, findsOneWidget);

      await tester.tap(find.text('本地收藏作者'));
      await tester.pumpAndSettle();
      expect(find.text('本地收藏作者').last, findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      await tester.runAsync(() => repository.database.close());
    });
  }
}
