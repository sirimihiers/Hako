import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';

FeedItem _item({
  String pageUrl = 'https://bsky.app/profile/artist/post/1',
  String mediaUrl = 'https://cdn.example.test/full.jpg',
  List<String> tags = const ['anime'],
}) {
  return FeedItem(
    id: 'bluesky:$mediaUrl',
    source: SourceId.bluesky,
    kind: MediaKind.image,
    rating: ContentRating.sensitive,
    mediaUrl: mediaUrl,
    pageUrl: pageUrl,
    authorName: '画师甲',
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 8),
    width: 1200,
    height: 1600,
  );
}

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  late Directory tempDir;
  late Directory filesDir;
  late SavedDatabase database;
  late SavedRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('saved_repo_test_');
    filesDir = Directory(p.join(tempDir.path, 'saved_files'))
      ..createSync(recursive: true);
    database = SavedDatabase(NativeDatabase.memory());
    repository = SavedRepository(database: database, filesDirectory: filesDir);
  });

  tearDown(() async {
    await database.close();
    await tempDir.delete(recursive: true);
  });

  test('保存图片：文件按 SHA-256 命名，记录字段完整', () async {
    final bytes = _bytes('image-one');

    final outcome = await repository.save(item: _item(), bytes: bytes);

    expect(outcome, SaveOutcome.saved);
    final hash = sha256.convert(bytes).toString();
    final file = File(p.join(filesDir.path, hash));
    expect(await file.readAsBytes(), bytes);

    final rows = await database.watchActive().first;
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.sha256, hash);
    expect(row.pageUrl, 'https://bsky.app/profile/artist/post/1');
    expect(row.source, 'bluesky');
    expect(row.kind, 'image');
    expect(row.rating, 'sensitive');
    expect(row.authorName, '画师甲');
    expect(row.width, 1200);
    expect(row.height, 1600);
    expect(jsonDecode(row.tags), ['anime']);
    expect(row.deletedAt, isNull);
    expect(repository.filePathOf(row), file.path);
  });

  test('同一图片地址或同一内容不会重复保存', () async {
    final bytes = _bytes('image-one');
    await repository.save(item: _item(), bytes: bytes);

    // 内容相同，图片地址不同：只留一份。
    final sameContent = await repository.save(
      item: _item(
        pageUrl: 'https://bsky.app/profile/other/post/2',
        mediaUrl: 'https://cdn.example.test/other.jpg',
      ),
      bytes: bytes,
    );
    // 图片地址相同，内容不同：只留一条记录。
    final sameMediaUrl = await repository.save(
      item: _item(),
      bytes: _bytes('image-two'),
    );

    expect(sameContent, SaveOutcome.alreadySaved);
    expect(sameMediaUrl, SaveOutcome.alreadySaved);
    expect(await database.watchActive().first, hasLength(1));
    expect(filesDir.listSync(), hasLength(1));
  });

  test('同一地址或内容并发保存时只留下首条记录及其文件', () async {
    final bytes = _bytes('shared');
    final download =
        await File(p.join(tempDir.path, 'download.part')).writeAsBytes(bytes);
    final secondRepository = SavedRepository(
      database: database,
      filesDirectory: filesDir,
    );

    final results = await Future.wait([
      repository.save(item: _item(), bytes: bytes),
      secondRepository.save(item: _item(), bytes: _bytes('same-url')),
      secondRepository.saveFile(
        item: _item(mediaUrl: 'https://cdn.example.test/other.jpg'),
        file: download,
        hash: sha256.convert(bytes).toString(),
      ),
    ]);

    expect(results, [
      SaveOutcome.saved,
      SaveOutcome.alreadySaved,
      SaveOutcome.alreadySaved,
    ]);
    expect(await database.watchActive().first, hasLength(1));
    expect(
      (await filesDir.list().single).path,
      endsWith(sha256.convert(bytes).toString()),
    );
    expect(await download.exists(), isFalse);
  });

  test('数据库插入失败回滚本次文件，并保留同名的已有文件', () async {
    await database.customStatement('''
      CREATE TRIGGER reject_saved_insert BEFORE INSERT ON saved_items
      BEGIN SELECT RAISE(ABORT, 'injected insert failure'); END
    ''');
    final bytes = _bytes('video');
    final thumbnail = _bytes('thumbnail');
    final hash = sha256.convert(bytes).toString();
    final mediaPath = p.join(filesDir.path, hash);
    final target = File(mediaPath);
    final targetThumb = File('$mediaPath.thumb');

    Future<SaveOutcome> attempt(String name) async {
      final download =
          await File(p.join(tempDir.path, name)).writeAsBytes(bytes);
      return repository.saveFile(
        item: _item(),
        file: download,
        hash: hash,
        thumbnail: thumbnail,
      );
    }

    await expectLater(attempt('first.part'), throwsException);
    expect(await filesDir.list().toList(), isEmpty);
    expect(await repository.tempDirectory.list().toList(), isEmpty);
    expect(await database.watchActive().first, isEmpty);

    await target.writeAsBytes(bytes);
    await targetThumb.writeAsString('old thumbnail');
    await expectLater(attempt('second.part'), throwsException);
    expect(await target.readAsBytes(), bytes);
    expect(await targetThumb.readAsString(), 'old thumbnail');
    expect(await File(p.join(tempDir.path, 'second.part')).exists(), isTrue);

    await database.customStatement('DROP TRIGGER reject_saved_insert');
    expect(await attempt('retry.part'), SaveOutcome.saved);
    expect(await database.watchActive().first, hasLength(1));
    expect(await targetThumb.readAsString(), 'old thumbnail');
  });

  test('已有媒体校验失败或缩略图路径冲突时保留已有文件', () async {
    final bytes = _bytes('complete media');
    final hash = sha256.convert(bytes).toString();
    final target =
        await File(p.join(filesDir.path, hash)).writeAsString('incomplete');

    await expectLater(
      repository.save(item: _item(), bytes: bytes),
      throwsA(isA<FileSystemException>()),
    );
    expect(await target.readAsString(), 'incomplete');
    await target.delete();

    final thumbDirectory = await Directory('${target.path}.thumb').create();
    final download =
        await File(p.join(tempDir.path, 'download.part')).writeAsBytes(bytes);
    await expectLater(
      repository.saveFile(
        item: _item(),
        file: download,
        hash: hash,
        thumbnail: _bytes('thumbnail'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await target.exists(), isFalse);
    expect(await thumbDirectory.exists(), isTrue);
    expect(await download.readAsBytes(), bytes);
    expect(await database.watchActive().first, isEmpty);
  });

  test('只读检查包含回收站并按文件来源统计字节', () async {
    await repository.save(item: _item(), bytes: _bytes('missing'));
    final active = (await database.watchActive().first).single;
    final activePath = repository.filePathOf(active);
    await File(activePath).delete();
    await repository.save(
      item: _item(mediaUrl: 'https://cdn.example.test/trashed.jpg'),
      bytes: _bytes('trashed'),
    );
    final trashed = (await database.watchActive().first)
        .singleWhere((item) => item.id != active.id);
    await repository.moveToTrash(trashed);
    final thumbPath = repository.thumbnailPathOf(trashed);
    await File(thumbPath).writeAsString('thumb');
    final orphan = await File(p.join(filesDir.path, 'orphan.thumb'))
        .writeAsString('orphan');

    final report = await repository.checkStorage();

    expect(report.activeItemCount, 1);
    expect(report.trashedItemCount, 1);
    expect(report.missingMediaCount, 1);
    expect(report.mediaFileCount, 1);
    expect(report.thumbnailFileCount, 1);
    expect(report.orphanFileCount, 1);
    expect(report.totalFileCount, 3);
    expect(report.mediaBytes, 7);
    expect(report.thumbnailBytes, 5);
    expect(report.orphanBytes, 6);
    expect(report.totalBytes, 18);
    expect(await orphan.readAsString(), 'orphan');
    expect(await File(thumbPath).readAsString(), 'thumb');
    expect(await File(activePath).exists(), isFalse);
    expect(await database.getDeleted(), hasLength(1));
  });

  test('重试永久删除不会误删已重新收藏的同内容文件', () async {
    final bytes = _bytes('resaved media');
    await repository.save(item: _item(), bytes: bytes);
    final previous = (await database.watchActive().first).single;
    await repository.deletePermanently(previous);

    await repository.save(item: _item(), bytes: bytes);
    await repository.deletePermanently(previous);

    final current = (await database.watchActive().first).single;
    expect(current.id, isNot(previous.id));
    expect(await File(repository.filePathOf(current)).readAsBytes(), bytes);
  });

  test('同一作品的不同图片可以分别保存', () async {
    final first = await repository.save(
      item: _item(mediaUrl: 'https://cdn.example.test/p0.jpg'),
      bytes: _bytes('page-0'),
    );
    final second = await repository.save(
      item: _item(mediaUrl: 'https://cdn.example.test/p1.jpg'),
      bytes: _bytes('page-1'),
    );

    expect(first, SaveOutcome.saved);
    expect(second, SaveOutcome.saved);
    final rows = await database.watchActive().first;
    expect(rows, hasLength(2));
    expect(rows.map((row) => row.pageUrl).toSet(), {
      'https://bsky.app/profile/artist/post/1',
    });
  });

  test('列表流随保存更新，并按保存时间从新到旧排列', () async {
    final stream = database.watchActive();

    await repository.save(
      item: _item(
        pageUrl: 'https://bsky.app/profile/a/post/1',
        mediaUrl: 'https://cdn.example.test/a1.jpg',
      ),
      bytes: _bytes('first'),
    );
    await repository.save(
      item: _item(
        pageUrl: 'https://bsky.app/profile/a/post/2',
        mediaUrl: 'https://cdn.example.test/a2.jpg',
      ),
      bytes: _bytes('second'),
    );

    final latest = await stream.firstWhere((rows) => rows.length == 2);
    expect(latest.map((row) => row.pageUrl), [
      'https://bsky.app/profile/a/post/2',
      'https://bsky.app/profile/a/post/1',
    ]);
  });

  test('restoreFromTrash 在锁内复核数据库真实记录并拒绝违规或未就绪恢复', () async {
    await repository.save(
      item: _item(tags: const ['blue sky']),
      bytes: _bytes('restore-check'),
    );
    final stale = (await database.watchActive().first).single;
    final folder = await database.createCollection('保持归属');
    await repository.setItemCollections(stale.id, {folder});
    await repository.moveToTrash(stale);

    final unloaded = CustomBlockedTagsStore(
      resolveFile: () async => File(p.join(tempDir.path, 'missing.json')),
    );
    addTearDown(unloaded.dispose);
    await expectLater(
      repository.restoreFromTrash(stale, blockedTagsStore: unloaded),
      throwsA(isA<RestoreFromTrashFailure>().having(
        (error) => error.reason,
        'reason',
        SavedAccessBlockReason.loadingRules,
      )),
    );

    final blocked = CustomBlockedTagsStore.memory(initial: ['blue_sky']);
    addTearDown(blocked.dispose);
    await expectLater(
      repository.restoreFromTrash(stale, blockedTagsStore: blocked),
      throwsA(isA<RestoreFromTrashFailure>().having(
        (error) => error.reason,
        'reason',
        SavedAccessBlockReason.customBlockedTag,
      )),
    );
    await expectLater(
      repository.restoreFromTrash(stale, blockedTags: const ['#BLUE__SKY']),
      throwsA(isA<RestoreFromTrashFailure>().having(
        (error) => error.reason,
        'reason',
        SavedAccessBlockReason.customBlockedTag,
      )),
    );

    // 传入旧的干净内存对象，数据库里已被改为黑名单或损坏标签。
    await (database.update(database.savedItems)
          ..where((t) => t.id.equals(stale.id)))
        .write(const SavedItemsCompanion(tags: Value('["#REAL_PERSON"]')));
    await expectLater(
      repository.restoreFromTrash(stale),
      throwsA(isA<RestoreFromTrashFailure>().having(
        (error) => error.reason,
        'reason',
        SavedAccessBlockReason.permanentBlacklist,
      )),
    );

    await (database.update(database.savedItems)
          ..where((t) => t.id.equals(stale.id)))
        .write(const SavedItemsCompanion(tags: Value('not-json')));
    await expectLater(
      repository.restoreFromTrash(stale),
      throwsA(isA<RestoreFromTrashFailure>().having(
        (error) => error.reason,
        'reason',
        SavedAccessBlockReason.untrustedTags,
      )),
    );
    expect((await database.getDeleted()).single.id, stale.id);

    await (database.update(database.savedItems)
          ..where((t) => t.id.equals(stale.id)))
        .write(const SavedItemsCompanion(tags: Value('["blue sky"]')));
    await blocked.remove('blue_sky');
    await repository.restoreFromTrash(stale, blockedTagsStore: blocked);
    final restored = (await database.watchActive().first).single;
    expect(restored.id, stale.id);
    expect(await database.getCollectionIdsForItem(stale.id), {folder});

    await repository.deletePermanently(restored);
    await expectLater(
      repository.restoreFromTrash(stale),
      throwsA(isA<RestoreFromTrashFailure>()),
    );
  });
}
