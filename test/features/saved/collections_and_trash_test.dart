import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/collections_page.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/saved/trash_page.dart';

FeedItem _item(
  String name, {
  MediaKind kind = MediaKind.image,
  List<String> tags = const ['anime'],
}) {
  return FeedItem(
    id: 'test:$name',
    source: SourceId.bluesky,
    kind: kind,
    rating: ContentRating.general,
    mediaUrl: 'https://example.test/$name.jpg',
    pageUrl: 'https://example.test/posts/$name',
    authorName: name,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 9),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<(Directory, SavedRepository)> _openWidgetRepo(
  WidgetTester tester,
) async {
  final pair = await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('collections_ui_test_');
    final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    return (dir, repo);
  });
  return pair!;
}

class _DelayedRepo extends SavedRepository {
  _DelayedRepo({required super.database, required super.filesDirectory});
  final pending = Completer<void>();
  @override
  Future<void> addItemsToCollections(
      Set<int> itemIds, Set<int> collectionIds) async {
    await pending.future;
    await super.addItemsToCollections(itemIds, collectionIds);
  }
}

void main() {
  group('收藏夹与回收站数据层', () {
    late Directory tempDir;
    late Directory filesDir;
    late SavedDatabase db;
    late SavedRepository repo;

    setUp(() async {
      tempDir =
          await Directory.systemTemp.createTemp('collections_trash_test_');
      filesDir = Directory(p.join(tempDir.path, 'files'))..createSync();
      db = SavedDatabase(NativeDatabase.memory());
      repo = SavedRepository(database: db, filesDirectory: filesDir);
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('收藏夹增删改查、作品多对多归类、删除收藏夹保留作品', () async {
      await repo.save(
        item: _item('A'),
        bytes: Uint8List.fromList(utf8.encode('a')),
      );
      await repo.save(
        item: _item('B'),
        bytes: Uint8List.fromList(utf8.encode('b')),
      );
      final rows = await db.watchActive().first;
      final itemA = rows.firstWhere((r) => r.authorName == 'A');
      final itemB = rows.firstWhere((r) => r.authorName == 'B');

      final favId = await db.createCollection('最爱');
      final refId = await db.createCollection('参考');
      await expectLater(db.createCollection('最爱'), throwsArgumentError);

      await db.setItemCollections(itemA.id, {favId, refId});
      await db.setItemCollections(itemB.id, {refId});

      expect(await db.getCollectionIdsForItem(itemA.id), {favId, refId});
      expect(
        (await db.watchActive(collectionId: favId).first)
            .map((e) => e.authorName),
        ['A'],
      );
      expect(
        (await db.watchActive(collectionId: refId).first)
            .map((e) => e.authorName)
            .toSet(),
        {'A', 'B'},
      );

      await db.renameCollection(favId, '精选');
      final summaries = await db.watchCollectionsWithCount().first;
      expect(summaries.first.collection.name, '精选');
      expect(summaries.first.itemCount, 1);
      expect(summaries.last.itemCount, 2);

      await db.deleteCollection(favId);
      expect(await db.watchActive().first, hasLength(2));
    });

    test('未分类同时监听作品与关联：删最后一个归属、删夹、回收及恢复', () async {
      await repo.save(item: _item('A'), bytes: Uint8List.fromList([1]));
      await repo.save(item: _item('B'), bytes: Uint8List.fromList([2]));
      final rows = await db.watchActive().first;
      final a = rows.last;
      final b = rows.first;
      final folder = await db.createCollection('测试');
      final events = StreamIterator(repo
          .watchUncategorized()
          .map((rows) => rows.map((row) => row.id).join(','))
          .distinct());
      addTearDown(events.cancel);
      Future<void> next(List<int> ids) async {
        expect(await events.moveNext().timeout(const Duration(seconds: 4)),
            isTrue);
        expect(events.current, ids.join(','));
      }

      await next([b.id, a.id]);
      await repo.addItemsToCollections({a.id}, {folder});
      await next([b.id]);
      await repo.setItemCollections(a.id, {});
      await next([b.id, a.id]);
      await repo.addItemsToCollections({a.id, b.id}, {folder});
      await next([]);
      await db.deleteCollection(folder);
      await next([b.id, a.id]);
      await repo.moveItemsToTrash({a.id, b.id});
      await next([]);
      await repo.restoreFromTrash(a);
      await next([a.id]);
    });

    test('重复批量追加保持旧归属，软删不删关联，恢复后重新计数', () async {
      await repo.save(item: _item('A'), bytes: Uint8List.fromList([1]));
      await repo.save(item: _item('B'), bytes: Uint8List.fromList([2]));
      final rows = await db.watchActive().first;
      final a = rows.first;
      final b = rows.last;
      final x = await db.createCollection('X');
      final y = await db.createCollection('Y');
      await repo.setItemCollections(a.id, {x});
      await repo.addItemsToCollections({a.id, b.id}, {y});
      await repo.addItemsToCollections({a.id, b.id}, {y});
      expect(await db.getCollectionIdsForItem(a.id), {x, y});
      expect(await db.getCollectionIdsForItem(b.id), {y});
      Future<List<int>> counts() async =>
          (await db.watchCollectionsWithCount().first)
              .map((c) => c.itemCount)
              .toList();
      expect(await counts(), [1, 2]);
      await repo.moveItemsToTrash({a.id, b.id});
      expect(await counts(), [0, 0]);
      expect(await db.getCollectionIdsForItem(a.id), {x, y});
      expect(await db.watchDeleted().first, hasLength(2));
      await repo.restoreFromTrash(a);
      expect(await counts(), [1, 1]);
      expect(await db.getCollectionIdsForItem(a.id), {x, y});
      expect(await repo.watchUncategorized().first, isEmpty);
      expect((await repo.checkStorage()).mediaFileCount, 2);
    });

    test('批量追加和单条替换遇到无效收藏夹，回滚先前变更，不更新最近', () async {
      await repo.save(item: _item('A'), bytes: Uint8List.fromList([1]));
      final id = (await db.watchActive().first).single.id;
      final x = await db.createCollection('X');
      final y = await db.createCollection('Y');
      await repo.setItemCollections(id, {x});
      final missing = await db.createCollection('删掉');
      await db.deleteCollection(missing);
      for (final save in [
        () => repo.addItemsToCollections({id}, {x, y, missing}),
        () => repo.setItemCollections(id, {y, missing}),
      ]) {
        await expectLater(save(), throwsFormatException);
        expect(await db.getCollectionIdsForItem(id), {x});
        final current = await db.watchCollectionsWithCount().first;
        expect(repo.recentCollections.recent(current).single.collection.id, x);
      }
    });

    test('第二批选择失效，整批归类、软删都回滚', () async {
      final now = DateTime.now();
      await db.batch((batch) {
        for (var i = 0; i < 400; i++) {
          batch.insert(
              db.savedItems,
              SavedItemsCompanion.insert(
                sha256: i.toRadixString(16).padLeft(64, '0'),
                pageUrl: 'https://test.example.org/post/$i',
                source: SourceId.custom.name,
                mediaUrl: 'https://test.example.org/$i.jpg',
                authorName: 'Test',
                kind: MediaKind.image.name,
                rating: ContentRating.general.name,
                tags: '[]',
                savedAt: now,
              ));
        }
      });
      final x = await db.createCollection('X');
      final stale = {
        for (final row in await db.watchActive().first) row.id,
        -1
      };
      expect(stale, hasLength(401));
      await expectLater(
          repo.addItemsToCollections(stale, {x}), throwsFormatException);
      expect(await db.watchActive(collectionId: x).first, isEmpty);
      expect(
          repo.recentCollections
              .recent(await db.watchCollectionsWithCount().first),
          isEmpty);
      await expectLater(repo.moveItemsToTrash(stale), throwsFormatException);
      expect(await db.watchDeleted().first, isEmpty);
      expect(await repo.watchUncategorized().first, hasLength(400));
    });

    test('回收站软删除、恢复、彻底删除磁盘文件与清空回收站', () async {
      await repo.save(
        item: _item('V', kind: MediaKind.video),
        bytes: Uint8List.fromList(utf8.encode('video-data')),
      );
      await repo.save(
        item: _item('P'),
        bytes: Uint8List.fromList(utf8.encode('pic-data')),
      );
      final rows = await db.watchActive().first;
      final video = rows.firstWhere((r) => r.authorName == 'V');
      final pic = rows.firstWhere((r) => r.authorName == 'P');
      await File(repo.thumbnailPathOf(video)).writeAsBytes([1, 2, 3]);

      final favId = await db.createCollection('视频集');
      await db.setItemCollections(video.id, {favId});

      await repo.moveToTrash(video);
      expect((await db.watchActive().first).map((e) => e.authorName), ['P']);
      expect((await db.watchDeleted().first).map((e) => e.authorName), ['V']);
      expect((await db.watchCollectionsWithCount().first).single.itemCount, 0);
      expect(File(repo.filePathOf(video)).existsSync(), isTrue);

      await repo.restoreFromTrash(video);
      expect(await db.watchActive().first, hasLength(2));
      expect((await db.watchCollectionsWithCount().first).single.itemCount, 1);

      await repo.moveToTrash(video);
      await repo.deletePermanently(video);
      expect(await db.watchDeleted().first, isEmpty);
      expect(File(repo.filePathOf(video)).existsSync(), isFalse);
      expect(File(repo.thumbnailPathOf(video)).existsSync(), isFalse);

      await repo.moveToTrash(pic);
      final removed = await repo.emptyTrash();
      expect(removed, 1);
      expect(await db.watchDeleted().first, isEmpty);
      expect(File(repo.filePathOf(pic)).existsSync(), isFalse);
    });
  });

  group('收藏夹与回收站界面层', () {
    testWidgets('归类确认写入期间不能返回或点遮罩误取消', (tester) async {
      final (dir, base) = await _openWidgetRepo(tester);
      final db = base.database;
      final repo =
          _DelayedRepo(database: db, filesDirectory: base.filesDirectory);
      final (row, id) = (await tester.runAsync(() async {
        await repo.save(item: _item('foo'), bytes: Uint8List.fromList([1]));
        return (
          (await db.watchActive().first).single,
          await db.createCollection('A')
        );
      }))!;
      bool? confirmed;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Builder(
        builder: (context) => TextButton(
            onPressed: () async {
              confirmed = await showCollectionPickerSheet(context,
                  repository: repo,
                  itemIds: {row.id},
                  mode: CollectionPickerMode.append,
                  canAccess: () => true);
            },
            child: const Text('编辑')),
      ))));
      await tester.tap(find.text('编辑'));
      await _settle(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('A'));
      await tester.pump();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(24, 24));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(confirmed, isNull);
      expect(find.text('处理中…'), findsOneWidget);
      repo.pending.complete();
      await _settle(tester);
      await tester.pumpAndSettle();
      expect(confirmed, true);
      expect(await tester.runAsync(() => db.getCollectionIdsForItem(row.id)),
          {id});
      await tester.pumpWidget(const SizedBox());
      await _settle(tester);
      await tester.runAsync(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
    });

    testWidgets('收藏夹选择器 6/7 门槛、跨搜索选择、MRU 与取消', (tester) async {
      final (dir, repo) = await _openWidgetRepo(tester);
      final db = repo.database;
      final (ids, row) = (await tester.runAsync(() async {
        await repo.save(item: _item('foo'), bytes: Uint8List.fromList([1, 2]));
        final row = (await db.watchActive().first).single;
        final ids = [
          for (var i = 1; i <= 6; i++) await db.createCollection('夹$i')
        ];
        await repo.setItemCollections(row.id, {ids.first});
        return (ids, row);
      }))!;
      var access = true;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Builder(
        builder: (context) => TextButton(
            onPressed: () => showCollectionPickerSheet(context,
                repository: repo,
                itemIds: {row.id},
                mode: CollectionPickerMode.edit,
                canAccess: () => access),
            child: const Text('编辑')),
      ))));
      Future<void> open() async {
        await tester.tap(find.text('编辑'));
        await _settle(tester);
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.byType(TextField), findsNothing);
      expect(tester.getTopLeft(find.text('夹1')).dy,
          lessThan(tester.getTopLeft(find.text('夹6')).dy));
      await tester.tap(find.text('夹2'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => db.getCollectionIdsForItem(row.id)),
          {ids.first});
      expect(
          repo.recentCollections
              .recent((await tester
                  .runAsync(() => db.watchCollectionsWithCount().first))!)
              .map((c) => c.collection.id),
          [ids.first]);
      final seventh =
          (await tester.runAsync(() => db.createCollection('Seven')))!;
      await open();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'seVen');
      await tester.pumpAndSettle();
      expect(find.text('夹1'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.text('Seven'));
      await tester.pump();
      access = false;
      await tester.tap(find.text('完成'));
      await _settle(tester);
      expect(find.textContaining('作品状态已变化'), findsOneWidget);
      expect(await tester.runAsync(() => db.getCollectionIdsForItem(row.id)),
          {ids.first});
      access = true;
      await tester.tap(find.text('完成'));
      await _settle(tester);
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => db.getCollectionIdsForItem(row.id)),
          {ids.first, seventh});
      await open();
      expect(tester.getTopLeft(find.text('Seven')).dy,
          lessThan(tester.getTopLeft(find.text('夹1')).dy));
      await tester.tap(find.text('Seven'));
      await tester.tap(find.text('夹1'));
      await tester.tap(find.text('完成'));
      await _settle(tester);
      await tester.pumpAndSettle();
      expect(await tester.runAsync(() => db.getCollectionIdsForItem(row.id)),
          isEmpty);
      await tester.runAsync(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
    });

    testWidgets('已保存页详情支持移入回收站并撤销恢复', (tester) async {
      final (dir, repo) = await _openWidgetRepo(tester);
      await tester.runAsync(() async {
        await repo.save(
          item: _item('画师一'),
          bytes: Uint8List.fromList(utf8.encode('pic-1')),
        );
      });

      await tester.pumpWidget(MaterialApp(home: SavedPage(repository: repo)));
      await _settle(tester);
      expect(find.text('画师一'), findsOneWidget);

      await tester.tap(find.text('画师一'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await _settle(tester);
      // 详情作者名与收藏卡片一致，等待弹窗退场后再检查收藏列表。
      await tester.pumpAndSettle();

      expect(find.text('画师一'), findsNothing);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await _settle(tester);
      // 推进时钟让 SnackBar 定时收起，避免测试结束时残留未完成计时器。
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('画师一'), findsOneWidget);

      await tester.runAsync(() async {
        await repo.database.close();
        await dir.delete(recursive: true);
      });
    });

    testWidgets('CollectionsPage 可新建收藏夹，TrashPage 可恢复已删作品', (tester) async {
      final (dir, repo) = await _openWidgetRepo(tester);
      await tester.runAsync(() async {
        await repo.save(
          item: _item('待恢复'),
          bytes: Uint8List.fromList(utf8.encode('restore-me')),
        );
        final row = (await repo.database.watchActive().first).single;
        await repo.moveToTrash(row);
      });

      await tester.pumpWidget(MaterialApp(home: TrashPage(repository: repo)));
      await _settle(tester);
      expect(find.text('待恢复'), findsOneWidget);

      await tester.tap(find.byTooltip('恢复'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(find.textContaining('回收站是空的'), findsOneWidget);

      await tester
          .pumpWidget(MaterialApp(home: CollectionsPage(repository: repo)));
      await _settle(tester);
      await tester.tap(find.text('新建收藏夹'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '灵感集');
      await tester.tap(find.text('创建'));
      await _settle(tester);

      expect(find.text('灵感集'), findsOneWidget);

      await tester.runAsync(() async {
        await repo.database.close();
        await dir.delete(recursive: true);
      });
    });

    testWidgets('详情移入回收站后若命中屏蔽词，撤销被拒绝并保持在回收站', (tester) async {
      final (dir, repo) = await _openWidgetRepo(tester);
      final blocked = CustomBlockedTagsStore.memory();
      addTearDown(blocked.dispose);
      await tester.runAsync(() async {
        await repo.save(
          item: _item('待拦截画师', tags: const ['blue sky']),
          bytes: Uint8List.fromList(utf8.encode('undo-blocked')),
        );
      });

      await tester.pumpWidget(MaterialApp(
        home: SavedPage(repository: repo, customBlockedTagsStore: blocked),
      ));
      await _settle(tester);
      await tester.tap(find.text('待拦截画师'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await _settle(tester);
      await tester.pumpAndSettle();

      await blocked.add('#blue_sky');
      await tester.tap(find.text('撤销'));
      await _settle(tester);
      await tester.pumpAndSettle();
      expect(find.text('这条内容命中当前屏蔽词，解除屏蔽后可恢复。'), findsOneWidget);
      expect(
        await tester.runAsync(() => repo.database.watchActive().first),
        isEmpty,
      );
      expect(await tester.runAsync(repo.database.getDeleted), hasLength(1));

      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() async {
        await repo.database.close();
        await dir.delete(recursive: true);
      });
    });

    testWidgets('TrashPage 对黑名单和个人屏蔽显示匿名占位，禁止恢复但保留彻底删除', (tester) async {
      final (dir, repo) = await _openWidgetRepo(tester);
      final blocked = CustomBlockedTagsStore.memory(initial: ['secret_tag']);
      addTearDown(blocked.dispose);
      final (perm, custom, folder) = (await tester.runAsync(() async {
        await repo.save(
          item: _item('敏感作者A', tags: const ['#REAL_PERSON']),
          bytes: Uint8List.fromList(utf8.encode('perm')),
        );
        await repo.save(
          item: _item('隐藏作者B', tags: const ['secret tag']),
          bytes: Uint8List.fromList(utf8.encode('custom')),
        );
        final rows = await repo.database.watchActive().first;
        final perm = rows.singleWhere((r) => r.authorName == '敏感作者A');
        final custom = rows.singleWhere((r) => r.authorName == '隐藏作者B');
        final folder = await repo.database.createCollection('保留夹');
        await repo.setItemCollections(custom.id, {folder});
        await repo.moveToTrash(perm);
        await repo.moveToTrash(custom);
        return (perm, custom, folder);
      }))!;

      await tester.pumpWidget(MaterialApp(
        home: TrashPage(repository: repo, customBlockedTagsStore: blocked),
      ));
      await _settle(tester);

      expect(find.text('已屏蔽的记录'), findsOneWidget);
      expect(find.text('命中永久规则，不可恢复'), findsOneWidget);
      expect(find.text('已隐藏的记录'), findsOneWidget);
      expect(find.text('命中屏蔽词，解除后可恢复'), findsOneWidget);
      expect(find.text('敏感作者A'), findsNothing);
      expect(find.text('隐藏作者B'), findsNothing);
      expect(find.textContaining('Bluesky'), findsNothing);
      expect(find.byType(Image), findsNothing);
      for (final button in tester.widgetList<IconButton>(
        find.widgetWithIcon(IconButton, Icons.restore),
      )) {
        expect(button.onPressed, isNull);
      }

      // 彻底删除仍可清理永久黑名单条目和磁盘文件。
      final permCard = find
          .ancestor(
            of: find.text('已屏蔽的记录'),
            matching: find.byType(DecoratedBox),
          )
          .first;
      await tester.tap(
        find.descendant(
          of: permCard,
          matching: find.byTooltip('彻底删除'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('彻底删除').last);
      await _settle(tester);
      expect(File(repo.filePathOf(perm)).existsSync(), isFalse);
      expect(File(repo.filePathOf(custom)).existsSync(), isTrue);

      // 解除个人屏蔽词后重新显示并可恢复，保留原 ID 与收藏夹。
      await blocked.remove('secret_tag');
      await _settle(tester);
      expect(find.text('隐藏作者B'), findsOneWidget);
      await tester.tap(find.byTooltip('恢复'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 5));
      final restored =
          (await tester.runAsync(() => repo.database.watchActive().first))!
              .single;
      expect(restored.id, custom.id);
      expect(
        await tester
            .runAsync(() => repo.database.getCollectionIdsForItem(custom.id)),
        {folder},
      );

      await tester.runAsync(() async {
        await repo.database.close();
        await dir.delete(recursive: true);
      });
    });

    testWidgets('CollectionsPage 点击收藏夹可回调或跳回 SavedPage 自动选中', (tester) async {
      final (dir, repo) = await _openWidgetRepo(tester);
      final (colA, colB) = (await tester.runAsync(() async {
        await repo.save(
          item: _item('作者A'),
          bytes: Uint8List.fromList(utf8.encode('col-a')),
        );
        await repo.save(
          item: _item('作者B'),
          bytes: Uint8List.fromList(utf8.encode('col-b')),
        );
        final rows = await repo.database.watchActive().first;
        final itemA = rows.singleWhere((r) => r.authorName == '作者A');
        final itemB = rows.singleWhere((r) => r.authorName == '作者B');
        final colA = await repo.database.createCollection('精选A');
        final colB = await repo.database.createCollection('精选B');
        await repo.setItemCollections(itemA.id, {colA});
        await repo.setItemCollections(itemB.id, {colB});
        return (colA, colB);
      }))!;

      int? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: CollectionsPage(
            repository: repo,
            onSelectCollection: (id) => tapped = id,
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('精选B'));
      await tester.pump();
      expect(tapped, colB);

      await tester.pumpWidget(MaterialApp(home: SavedPage(repository: repo)));
      await _settle(tester);
      expect(find.text('作者A'), findsOneWidget);
      expect(find.text('作者B'), findsOneWidget);

      await tester.tap(find.text('收藏夹'));
      await _settle(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('精选A'));
      await _settle(tester);
      await tester.pumpAndSettle();

      expect(find.byType(CollectionsPage), findsNothing);
      expect(find.text('作者A'), findsOneWidget);
      expect(find.text('作者B'), findsNothing);
      expect(colA, isNot(colB));

      await tester.runAsync(() async {
        await repo.database.close();
        await dir.delete(recursive: true);
      });
    });
  });
}
