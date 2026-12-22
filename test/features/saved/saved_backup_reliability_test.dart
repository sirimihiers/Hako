import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';

FeedItem _image(String name, {List<String> tags = const ['anime']}) => FeedItem(
      id: name,
      source: SourceId.bluesky,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://example.test/$name.jpg',
      pageUrl: 'https://example.test/$name',
      authorName: '画师-$name',
      tags: tags,
      publishedAt: DateTime.utc(2026, 12, 13),
      width: 1200,
      height: 1600,
    );

FeedItem _reference(String id) => FeedItem(
      id: 'pixiv:$id',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl:
          'https://i.pximg.net/c/360x360_70/img-master/img/2026/12/13/$id.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/$id',
      authorName: '引用画师',
      tags: const ['original'],
      publishedAt: DateTime.utc(2026, 12, 13),
    );

Uint8List _bytes(String raw) => Uint8List.fromList(utf8.encode(raw));

String _hashOf(String raw) => sha256.convert(_bytes(raw)).toString();

SavedItem _byBytes(List<SavedItem> items, String raw) =>
    items.firstWhere((item) => item.sha256 == _hashOf(raw));

List<String> _tagsOf(SavedItem item) =>
    (jsonDecode(item.tags) as List).cast<String>();

/// 翻转归档里第一个原文件的最后一个字节，模拟传输损坏 / 篡改。
Future<void> _tamperMedia(File archive) async {
  final bytes = await archive.readAsBytes();
  final length = ByteData.sublistView(bytes, 8, 12).getUint32(0);
  final mediaStart = 8 + 4 + 32 + length;
  final tampered = List<int>.of(bytes);
  tampered[mediaStart] ^= 0x01;
  await archive.writeAsBytes(tampered);
}

/// 解码并重写归档清单，保留原始签名与媒体字节，用于构造兼容与边界测试。
Future<void> _rewriteManifest(
  File source,
  File destination,
  void Function(Map<String, dynamic> manifest) mutate,
) async {
  final bytes = await source.readAsBytes();
  final length = ByteData.sublistView(bytes, 8, 12).getUint32(0);
  final manifest = jsonDecode(utf8.decode(bytes.sublist(44, 44 + length)))
      as Map<String, dynamic>;
  mutate(manifest);
  final encoded = utf8.encode(jsonEncode(manifest));
  final size = ByteData(4)..setUint32(0, encoded.length);
  await destination.writeAsBytes([
    ...bytes.take(8),
    ...size.buffer.asUint8List(),
    ...sha256.convert(encoded).bytes,
    ...encoded,
    ...bytes.skip(44 + length),
  ]);
}

void main() {
  late Directory dir;
  late File archive;
  late SavedRepository source;

  SavedRepository repo(String name) => SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: Directory(p.join(dir.path, name, 'saved_files'))
          ..createSync(recursive: true),
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hako-backup-reliability-');
    archive = File(p.join(dir.path, 'Hako.hakobak'));
    source = repo('source');
    await source.save(item: _image('a'), bytes: _bytes('alpha-bytes'));
    await source.save(item: _image('b'), bytes: _bytes('beta-bytes'));
    await source.bookmarkImage(_reference('9001'));
    final items = await source.database.watchActive().first;
    final a = items.firstWhere((item) => item.mediaUrl.endsWith('/a.jpg'));
    final full = await source.database.createCollection('合集');
    await source.database.createCollection('空合集');
    await source.database.setItemCollections(a.id, {full});
    await source.exportPortableBackup(archive, const SavedBackupPreferences());
  });

  tearDown(() async {
    await source.database.close();
    await dir.delete(recursive: true);
  });

  test('空库恢复：摘要准确，原文件哈希、收藏夹与回收站逐项核对', () async {
    final target = repo('empty');
    addTearDown(target.database.close);

    final prepared = await target.preparePortableBackup(archive);
    final preview = prepared.preview;
    expect(preview.localOriginals, 2);
    expect(preview.onlineReferences, 1);
    expect(preview.collections, 2);
    expect(preview.conflicts, 0);
    expect(preview.newItems, 3);
    expect(preview.totalBytes, _bytes('alpha-bytes').length + _bytes('beta-bytes').length);

    final result = await target.mergePortableBackup(prepared);
    expect(result.addedItems, 3);
    expect(result.skippedItems, 0);
    expect(result.updatedItems, 0);
    expect(result.addedCollections, 2);

    final active = await target.database.watchActive().first;
    expect(active, hasLength(3));
    expect(await target.database.getDeleted(), isEmpty);

    for (final row in active.where((row) => row.isOnlineReference != true)) {
      final file = File(target.filePathOf(row));
      expect(await file.exists(), isTrue);
      expect(sha256.convert(await file.readAsBytes()).toString(), row.sha256);
    }

    final local = _byBytes(active, 'alpha-bytes');
    final collections = await target.database.watchCollectionsWithCount().first;
    final full = collections.firstWhere((entry) => entry.collection.name == '合集');
    expect(full.itemCount, 1);
    expect(await target.database.getCollectionIdsForItem(local.id), {full.collection.id});

    final reference = active.firstWhere((row) => row.isOnlineReference == true);
    expect(reference.onlineImageUrl, isNull);
    expect(reference.pageUrl, 'https://www.pixiv.net/artworks/9001');
  });

  group('冲突策略', () {
    late SavedRepository target;

    setUp(() async {
      target = repo('conflict');
      // 同哈希的本地记录，标签与备份不同。
      await target.save(item: _image('a', tags: const ['local-only']), bytes: _bytes('alpha-bytes'));
      // 回收站里另有一条不应被恢复的记录。
      await target.save(item: _image('trash'), bytes: _bytes('trashed-bytes'));
      final trashed = _byBytes(
        await target.database.watchActive().first,
        'trashed-bytes',
      );
      await target.moveToTrash(trashed);
    });

    tearDown(() async {
      await target.database.close();
    });

    test('skipExisting 保留本地记录并修复缺失文件，回收站不动', () async {
      final existing = _byBytes(
        await target.database.watchActive().first,
        'alpha-bytes',
      );
      await File(target.filePathOf(existing)).delete();

      final prepared = await target.preparePortableBackup(archive);
      expect(prepared.preview.conflicts, 1);
      expect(prepared.preview.newItems, 2);

      final result = await target.mergePortableBackup(prepared);
      expect(result.addedItems, 2);
      expect(result.skippedItems, 1);
      expect(result.repairedFiles, 1);
      expect(result.updatedItems, 0);

      final restored = _byBytes(
        await target.database.watchActive().first,
        'alpha-bytes',
      );
      expect(restored.id, existing.id);
      expect(_tagsOf(restored), ['local-only']);
      expect(await File(target.filePathOf(restored)).exists(), isTrue);
      expect(await target.database.getDeleted(), hasLength(1));
    });

    test('overwriteMetadata 只更新元数据，保留文件与收藏夹关系', () async {
      final existing = _byBytes(
        await target.database.watchActive().first,
        'alpha-bytes',
      );
      final col = await target.database.createCollection('本地合集');
      await target.database.setItemCollections(existing.id, {col});

      final result = await target.mergePortableBackup(
        await target.preparePortableBackup(archive),
        strategy: BackupConflictStrategy.overwriteMetadata,
      );
      expect(result.addedItems, 2);
      expect(result.updatedItems, 1);
      expect(result.skippedItems, 0);

      final updated = _byBytes(
        await target.database.watchActive().first,
        'alpha-bytes',
      );
      expect(updated.id, existing.id);
      expect(_tagsOf(updated), ['anime']);
      expect(updated.authorName, '画师-a');
      expect(await File(target.filePathOf(updated)).readAsString(), 'alpha-bytes');
      expect(
        await target.database.getCollectionIdsForItem(updated.id),
        contains(col),
      );
      expect(await target.database.getDeleted(), hasLength(1));
    });

    test('onlyMissing 只补新作品，已存在的缺失文件也不修复', () async {
      final existing = _byBytes(
        await target.database.watchActive().first,
        'alpha-bytes',
      );
      await File(target.filePathOf(existing)).delete();

      final result = await target.mergePortableBackup(
        await target.preparePortableBackup(archive),
        strategy: BackupConflictStrategy.onlyMissing,
      );
      expect(result.addedItems, 2);
      expect(result.skippedItems, 1);
      expect(result.repairedFiles, 0);
      expect(result.updatedItems, 0);
      expect(await File(target.filePathOf(existing)).exists(), isFalse);
      expect((await target.database.watchActive().first), hasLength(3));
    });
  });

  test('媒体 SHA-256 被篡改时中止导入，不污染现有数据库与文件目录', () async {
    final target = repo('tampered');
    addTearDown(target.database.close);
    await target.save(item: _image('keep'), bytes: _bytes('keep-bytes'));
    final before = await target.database.watchActive().first;
    final beforeFile = await File(target.filePathOf(before.single)).readAsBytes();

    await _tamperMedia(archive);
    await expectLater(
      target.preparePortableBackup(archive),
      throwsFormatException,
    );

    final after = await target.database.watchActive().first;
    expect(after, hasLength(1));
    expect(await File(target.filePathOf(after.single)).readAsBytes(), beforeFile);
    expect(await target.tempDirectory.list().toList(), isEmpty);
    expect(await target.database.getDeleted(), isEmpty);
  });

  test('清单版本或格式异常时拒绝导入', () async {
    final target = repo('bad-manifest');
    addTearDown(target.database.close);
    final bytes = await archive.readAsBytes();
    final length = ByteData.sublistView(bytes, 8, 12).getUint32(0);
    final manifest = jsonDecode(utf8.decode(bytes.sublist(44, 44 + length)))
        as Map<String, dynamic>;
    manifest['version'] = 99;
    final encoded = utf8.encode(jsonEncode(manifest));
    final size = ByteData(4)..setUint32(0, encoded.length);
    await archive.writeAsBytes([
      ...bytes.take(8),
      ...size.buffer.asUint8List(),
      ...sha256.convert(encoded).bytes,
      ...encoded,
      ...bytes.skip(44 + length),
    ]);

    await expectLater(
      target.preparePortableBackup(archive),
      throwsFormatException,
    );
    expect(await target.database.watchActive().first, isEmpty);
  });

  test('目录不可写 / 空间异常时转成可读错误，不产生半成品', () async {
    final blocker = File(p.join(dir.path, 'not-a-dir'))..writeAsStringSync('x');
    final target = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory(p.join(blocker.path, 'saved_files')),
    );
    addTearDown(target.database.close);

    await expectLater(
      target.preparePortableBackup(archive),
      throwsA(
        isA<SavedBackupException>().having(
          (error) => error.message,
          'message',
          isNotEmpty,
        ),
      ),
    );
    expect(await target.database.watchActive().first, isEmpty);
  });

  test('备份导出导入往返保留 preview / duration / pageCount，且旧版清单仍可正常导入', () async {
    const validPreview =
        'https://i.pximg.net/c/540x540_70/img-master/img/2026/12/01/00/00/00/9002_p0_master1200.jpg';
    final richSource = repo('rich-source');
    addTearDown(richSource.database.close);
    await richSource.save(
      item: FeedItem(
        id: 'video:1',
        source: SourceId.bluesky,
        kind: MediaKind.video,
        rating: ContentRating.general,
        mediaUrl: 'https://example.test/video-1.mp4',
        pageUrl: 'https://example.test/video-1',
        authorName: '视频画师',
        tags: const ['sakuga'],
        publishedAt: DateTime.utc(2026, 12, 13),
        durationSeconds: 185,
      ),
      bytes: _bytes('video-bytes'),
    );
    await richSource.bookmarkImage(
      FeedItem(
        id: 'pixiv:9002',
        source: SourceId.custom,
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: validPreview,
        pageUrl: 'https://www.pixiv.net/artworks/9002',
        authorName: '多图引用画师',
        tags: const ['original'],
        publishedAt: DateTime.utc(2026, 12, 13),
        pixivPageCount: 6,
      ),
    );
    final richArchive = File(p.join(dir.path, 'Rich.hakobak'));
    await richSource.exportPortableBackup(
      richArchive,
      const SavedBackupPreferences(),
    );

    final target = repo('rich-target');
    addTearDown(target.database.close);
    final merge = await target.mergePortableBackup(
      await target.preparePortableBackup(richArchive),
    );
    expect(merge.addedItems, 2);
    final active = await target.database.watchActive().first;
    final video = active.singleWhere((row) => row.kind == 'video');
    final ref = active.singleWhere((row) => row.isOnlineReference == true);
    expect(video.durationSeconds, 185);
    expect(ref.pageCount, 6);
    expect(ref.onlinePreviewUrl, validPreview);

    // 移除 3 个可选字段模拟旧版清单：应可正常导入，且覆盖元数据不清空已有可选值。
    final legacyArchive = File(p.join(dir.path, 'Legacy.hakobak'));
    await _rewriteManifest(richArchive, legacyArchive, (manifest) {
      for (final raw in manifest['items'] as List<dynamic>) {
        final item = raw as Map<String, dynamic>;
        item
          ..remove('preview')
          ..remove('duration')
          ..remove('pageCount');
      }
    });

    final legacyEmpty = repo('legacy-empty');
    addTearDown(legacyEmpty.database.close);
    final legacyMerge = await legacyEmpty.mergePortableBackup(
      await legacyEmpty.preparePortableBackup(legacyArchive),
    );
    expect(legacyMerge.addedItems, 2);
    final legacyItems = await legacyEmpty.database.watchActive().first;
    expect(
      legacyItems.singleWhere((row) => row.kind == 'video').durationSeconds,
      isNull,
    );
    final legacyRef =
        legacyItems.singleWhere((row) => row.isOnlineReference == true);
    expect(legacyRef.pageCount, isNull);
    expect(legacyRef.onlinePreviewUrl, isNull);

    final overwriteMerge = await target.mergePortableBackup(
      await target.preparePortableBackup(legacyArchive),
      strategy: BackupConflictStrategy.overwriteMetadata,
    );
    expect(overwriteMerge.updatedItems, 2);
    final preserved = await target.database.watchActive().first;
    expect(
      preserved.singleWhere((row) => row.kind == 'video').durationSeconds,
      185,
    );
    final preservedRef =
        preserved.singleWhere((row) => row.isOnlineReference == true);
    expect(preservedRef.pageCount, 6);
    expect(preservedRef.onlinePreviewUrl, validPreview);
  });

  test('非法 preview 在导出时安全剥离，在导入时严格拒收', () async {
    const queryPreview =
        'https://i.pximg.net/c/540x540_70/img-master/img/2026/12/01/00/00/00/9003_p0_master1200.jpg?token=secret';
    const privatePreview = 'https://127.0.0.1/preview.jpg';
    final unsafeSource = repo('unsafe-preview-source');
    addTearDown(unsafeSource.database.close);
    await unsafeSource.bookmarkImage(_reference('9003'));
    final unsafeRow = (await unsafeSource.database.watchActive().first).single;
    await (unsafeSource.database.update(unsafeSource.database.savedItems)
          ..where((t) => t.id.equals(unsafeRow.id)))
        .write(const SavedItemsCompanion(
      onlinePreviewUrl: Value(queryPreview),
    ));

    final cleanArchive = File(p.join(dir.path, 'Cleaned.hakobak'));
    await unsafeSource.exportPortableBackup(
      cleanArchive,
      const SavedBackupPreferences(),
    );
    final cleanTarget = repo('clean-target');
    addTearDown(cleanTarget.database.close);
    await cleanTarget.mergePortableBackup(
      await cleanTarget.preparePortableBackup(cleanArchive),
    );
    expect(
      (await cleanTarget.database.watchActive().first).single.onlinePreviewUrl,
      isNull,
    );

    for (final bad in [
      queryPreview,
      privatePreview,
      'http://i.pximg.net/c/540x540_70/img-master/img/2026/12/01/00/00/00/9003_p0_master1200.jpg',
      'https://i.pximg.net/c/540x540_70/img-master/img/2026/12/01/00/00/00/9999_p0_master1200.jpg',
    ]) {
      final badArchive = File(p.join(dir.path, 'BadPreview.hakobak'));
      await _rewriteManifest(cleanArchive, badArchive, (manifest) {
        final items = manifest['items'] as List<dynamic>;
        (items.single as Map<String, dynamic>)['preview'] = bad;
      });
      await expectLater(
        cleanTarget.preparePortableBackup(badArchive),
        throwsFormatException,
      );
    }
  });

  test('mergePortableBackup 在事务前校验现存损坏文件并整体拒绝，不写入部分记录', () async {
    final target = repo('corrupt-existing');
    addTearDown(target.database.close);
    // 备份包含 a、b 和引用；先写入 b 并损坏磁盘上的 b 文件。
    await target.save(item: _image('b'), bytes: _bytes('beta-bytes'));
    final existingB = _byBytes(
      await target.database.watchActive().first,
      'beta-bytes',
    );
    final bFile = File(target.filePathOf(existingB));
    await bFile.writeAsString('corrupted-local-content');

    final prepared = await target.preparePortableBackup(archive);
    await expectLater(
      target.mergePortableBackup(prepared),
      throwsFormatException,
    );

    // 事务启动前已拒绝，备份中的 a 与在线引用均未写入，损坏文件也未被覆盖。
    final active = await target.database.watchActive().first;
    expect(active, hasLength(1));
    expect(active.single.sha256, existingB.sha256);
    expect(await bFile.readAsString(), 'corrupted-local-content');
  });
}
