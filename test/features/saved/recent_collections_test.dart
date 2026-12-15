import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:path/path.dart' as p;

FeedItem _art(int id) => FeedItem(
      id: 'test:$id',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://images.example.org/$id.jpg',
      pageUrl: 'https://danbooru.donmai.us/posts/$id',
      authorName: 'Fixture',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026, 12),
    );

void main() {
  late Directory dir;
  late File preferences;
  late SavedRepository repo;
  late int a;
  late int b;
  late int c;
  late SavedItem first;
  late SavedItem second;

  Future<List<CollectionSummary>> summaries() =>
      repo.database.watchCollectionsWithCount().first;
  Future<List<String>> recent() async => repo.recentCollections
      .recent(await summaries())
      .map((row) => row.collection.name)
      .toList();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hako-recent-test-');
    preferences = File(p.join(dir.path, RecentCollections.fileName));
    repo = await openSavedRepository(dir);
    a = await repo.database.createCollection('A');
    b = await repo.database.createCollection('B');
    c = await repo.database.createCollection('C');
    for (final id in [1, 2]) {
      await repo.save(item: _art(id), bytes: Uint8List.fromList([id]));
    }
    final rows = await repo.database.watchActive().first;
    first = rows.first;
    second = rows.last;
  });

  tearDown(() async {
    await repo.database.close();
    await dir.delete(recursive: true);
  });

  test('批量确认只更新一次；重复使用置顶，取消、移除和空选择不重排', () async {
    await repo.recentCollections.load();
    var notifications = 0;
    repo.recentCollections.addListener(() => notifications++);
    expect(await recent(), isEmpty);
    expect(await preferences.exists(), isFalse);
    final both = {first.id, second.id};
    await repo.addItemsToCollections(both, {a, b});
    expect(notifications, 1);
    expect(await recent(), ['A', 'B']);
    await repo.addItemsToCollections(both, {c});
    expect(await recent(), ['C', 'A', 'B']);
    await repo.addItemsToCollections(both, {b});
    expect(await recent(), ['B', 'C', 'A']);
    expect(notifications, 3);
    await repo.setItemCollections(first.id, {a, c});
    await repo.setItemCollections(second.id, {});
    await repo.addItemsToCollections({}, {c});
    await repo.addItemsToCollections(both, {});
    await repo.moveItemsToTrash({});
    expect(await recent(), ['B', 'C', 'A']);
    expect(await repo.database.getCollectionIdsForItem(first.id), {a, c});
    expect(await repo.database.getCollectionIdsForItem(second.id), isEmpty);
    expect(notifications, 3);
    await repo.setItemCollections(second.id, {a});
    expect(await recent(), ['A', 'B', 'C']);
    expect(notifications, 4);
    expect(jsonDecode(await preferences.readAsString()), [a, b, c]);
  });

  test('按 ID 跨重启保留，改名不变位，删除不显示，最近以外沿用库顺序', () async {
    await repo.setItemCollections(first.id, {b});
    await repo.setItemCollections(second.id, {c});
    await repo.database.close();
    repo = await openSavedRepository(dir);
    await repo.recentCollections.load();
    expect(await recent(), ['C', 'B']);
    await repo.database.renameCollection(b, '新名称');
    expect(await recent(), ['C', '新名称']);
    await repo.database.deleteCollection(c);
    await repo.database.createCollection('C');
    expect(await recent(), ['新名称']);
    final ordered = repo.recentCollections.ordered(await summaries());
    expect(ordered.map((row) => row.collection.name), ['新名称', 'A', 'C']);
  });

  test('回收站中的旧选择不能归类；失败不更新内存或磁盘且不改原归属', () async {
    await repo.setItemCollections(first.id, {a});
    await repo.moveItemsToTrash({first.id});
    await expectLater(repo.addItemsToCollections({second.id, first.id}, {b}),
        throwsFormatException);
    await expectLater(
        repo.setItemCollections(first.id, {c}), throwsFormatException);
    expect(await repo.database.getCollectionIdsForItem(first.id), {a});
    expect(await repo.database.getCollectionIdsForItem(second.id), isEmpty);
    expect(await recent(), ['A']);
    expect(jsonDecode(await preferences.readAsString()), [a]);
  });

  test('并发确认串行合并，调用后清空 UI 选择不会污染目标', () async {
    final ids = {first.id, second.id};
    final targets = {c};
    final writes = [
      repo.addItemsToCollections(ids, {a}),
      repo.addItemsToCollections(ids, {b}),
      repo.addItemsToCollections(ids, targets),
    ];
    ids.clear();
    targets.clear();
    await Future.wait(writes);
    expect(await recent(), ['C', 'B', 'A']);
    expect(jsonDecode(await preferences.readAsString()), [c, b, a]);
    for (final row in [first, second]) {
      expect(await repo.database.getCollectionIdsForItem(row.id), {a, b, c});
    }
  });

  test('空库恢复只带归属，不带最近使用偏好', () async {
    await repo.addItemsToCollections({first.id}, {b});
    final archive = File(p.join(dir.path, 'test.hakobak'));
    await repo.exportPortableBackup(archive, const SavedBackupPreferences());
    expect(await recent(), ['B']);
    await repo.database.close();
    repo = await openSavedRepository(Directory(p.join(dir.path, 'other')));
    final prepared = await repo.preparePortableBackup(archive);
    final result = await repo.mergePortableBackup(prepared);
    expect(result.addedItems, 2);
    final current = await summaries();
    expect(current.singleWhere((e) => e.collection.name == 'B').itemCount, 1);
    await repo.recentCollections.load();
    expect(await recent(), isEmpty);
    expect(jsonDecode(await preferences.readAsString()), [b]);
  });

  test('偏好损坏不影响已归类作品，偏好写失败不误报事务失败', () async {
    await preferences.writeAsString('{invalid');
    await repo.recentCollections.load();
    expect(repo.recentCollections.persistenceFailed, isTrue);
    expect(await recent(), isEmpty);
    await repo.setItemCollections(first.id, {a});
    expect(repo.recentCollections.persistenceFailed, isFalse);
    expect(await recent(), ['A']);

    final blocked = File(p.join(dir.path, 'not-a-folder'));
    await blocked.writeAsString('untouched');
    final unavailable = RecentCollections(
      resolveFile: () async => File(p.join(blocked.path, 'recent.json')),
    );
    final other = SavedRepository(
        database: repo.database,
        filesDirectory: repo.filesDirectory,
        recentCollections: unavailable);
    await other.addItemsToCollections({first.id}, {b});
    expect(await repo.database.getCollectionIdsForItem(first.id), {a, b});
    expect(unavailable.persistenceFailed, isTrue);
    expect(unavailable.recent(await summaries()).single.collection.id, b);
    expect(await blocked.readAsString(), 'untouched');
  });
}
