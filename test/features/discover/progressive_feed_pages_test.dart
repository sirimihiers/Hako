import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/search/search_page.dart';

class _ControlledSource extends FeedSource {
  _ControlledSource(this.id);

  @override
  final SourceId id;

  final requests = <Completer<FeedPage>>[];

  @override
  Future<FeedPage> fetchPage({String? cursor}) {
    final response = Completer<FeedPage>();
    requests.add(response);
    return response.future;
  }
}

FeedItem _item(
  String author,
  SourceId source,
  List<String> tags, {
  ContentRating rating = ContentRating.general,
}) =>
    FeedItem(
      id: 'fixture:one',
      source: source,
      kind: MediaKind.image,
      rating: rating,
      mediaUrl: 'https://fixture.invalid/one.png',
      pageUrl: 'https://fixture.invalid/one',
      authorName: author,
      tags: tags,
      publishedAt: DateTime.utc(2026),
    );

void main() {
  testWidgets('发现先展示已返回的来源，并单独重试失败来源', (tester) async {
    final fast = _ControlledSource(SourceId.danbooru);
    final slow = _ControlledSource(SourceId.sakugabooru);
    final failed = _ControlledSource(SourceId.bluesky);
    final controller = FeedController(sources: [fast, slow, failed]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: DiscoverPage(controller: controller)),
    );

    fast.requests.single.complete(
      FeedPage(items: [
        _item('已返回的作者', fast.id, ['original'])
      ]),
    );
    failed.requests.single.completeError(
      const FeedSourceException('fixture-sensitive-error'),
    );
    await tester.pump();
    expect(find.text('已返回的作者'), findsOneWidget);
    expect(find.text('Bluesky 加载失败'), findsOneWidget);
    expect(find.textContaining('fixture-sensitive-error'), findsNothing);
    expect(slow.requests.single.isCompleted, isFalse);

    await tester.tap(find.byTooltip('重试 Bluesky'));
    await tester.pump();
    expect(find.text('Bluesky 正在重试…'), findsOneWidget);
    expect(fast.requests, hasLength(1));
    expect(slow.requests, hasLength(1));
    expect(failed.requests, hasLength(2));

    failed.requests.last.complete(const FeedPage(items: []));
    slow.requests.single.complete(const FeedPage(items: []));
    await tester.pumpAndSettle();
    expect(find.byTooltip('重试 Bluesky'), findsNothing);
    expect(find.text('已返回的作者'), findsOneWidget);
  });

  testWidgets('筛选重试时持续显示已返回结果，自定义屏蔽增删即时生效', (tester) async {
    final tags = CustomBlockedTagsStore.memory();
    addTearDown(tags.dispose);
    final fast = _ControlledSource(SourceId.danbooru);
    final failed = _ControlledSource(SourceId.sakugabooru);
    final repository = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory.systemTemp,
    );
    addTearDown(repository.database.close);
    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        customBlockedTagsStore: tags,
        onlineSourcesBuilder: (_) => [fast, failed],
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'original');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    fast.requests.single.complete(
      FeedPage(items: [
        _item('筛选作者', fast.id, ['original', 'fixture-tag'])
      ]),
    );
    failed.requests.single.completeError(StateError('fixture-sensitive-error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ONLINE // 1 ITEMS'), findsOneWidget);
    expect(find.textContaining('fixture-sensitive-error'), findsNothing);

    await tester.tap(find.byTooltip('重试 Sakugabooru'));
    await tester.pump();
    expect(find.text('Sakugabooru 正在重试…'), findsOneWidget);
    expect(find.textContaining('ONLINE // 1 ITEMS'), findsOneWidget);
    expect(fast.requests, hasLength(1));
    expect(failed.requests, hasLength(2));

    await tags.add('fixture-tag');
    await tester.pump();
    expect(find.textContaining('ONLINE // 0 ITEMS'), findsOneWidget);
    await tags.remove('fixture-tag');
    await tester.pump();
    expect(find.textContaining('ONLINE // 1 ITEMS'), findsOneWidget);
    failed.requests.last.complete(const FeedPage(items: []));
    await tester.pumpAndSettle();
    expect(find.byTooltip('重试 Sakugabooru'), findsNothing);
  });

  for (final lateRating in [ContentRating.general, ContentRating.adult]) {
    final learnsBlockedTag = lateRating == ContentRating.general;
    testWidgets('打开详情后晚到的${learnsBlockedTag ? '屏蔽标签' : '成人分级'}隐藏作品和操作',
        (tester) async {
      final tags = CustomBlockedTagsStore.memory(initial: ['fixture-tag']);
      addTearDown(tags.dispose);
      final fast = _ControlledSource(SourceId.danbooru);
      final slow = _ControlledSource(SourceId.sakugabooru);
      final controller = FeedController(
        sources: [fast, slow],
        customBlockedTagsStore: tags,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        home: DiscoverPage(
          controller: controller,
          customBlockedTagsStore: tags,
        ),
      ));
      fast.requests.single.complete(
        FeedPage(items: [
          _item('作品作者', fast.id, ['original'])
        ]),
      );
      await tester.pump();
      await tester.tap(find.text('作品作者'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('收藏图片'), findsOneWidget);
      expect(find.text('下载原图'), findsOneWidget);

      slow.requests.single.complete(
        FeedPage(items: [
          _item(
            '作品作者',
            slow.id,
            [learnsBlockedTag ? 'fixture-tag' : 'original'],
            rating: lateRating,
          ),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('此作品已被屏蔽。'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(BottomSheet), matching: find.text('作品作者')),
          findsNothing);
      expect(find.text('收藏图片'), findsNothing);
      expect(find.text('下载原图'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('此作品已被屏蔽。'), findsNothing);
      expect(find.text('作品作者'), findsNothing);
    });
  }
}
