import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:path/path.dart' as p;

void main() {
  test('v3 rows, originals and collection memberships survive v5 migration',
      () async {
    final sandbox = await Directory.systemTemp.createTemp('hako-v3-favorites-');
    addTearDown(() => sandbox.delete(recursive: true));
    final media = Directory(p.join(sandbox.path, 'saved_files'))..createSync();
    final original = File(p.join(media.path, 'existing-original'));
    await original.writeAsString('existing original');
    final file = File(p.join(sandbox.path, 'saved.sqlite'));
    final database = SavedDatabase(NativeDatabase(file, setup: (raw) {
      raw.execute('''
        CREATE TABLE saved_items (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          sha256 TEXT NOT NULL UNIQUE,
          page_url TEXT NOT NULL,
          source TEXT NOT NULL,
          media_url TEXT NOT NULL UNIQUE,
          author_name TEXT NOT NULL,
          kind TEXT NOT NULL,
          rating TEXT NOT NULL,
          width INTEGER,
          height INTEGER,
          tags TEXT NOT NULL,
          saved_at INTEGER NOT NULL,
          deleted_at INTEGER,
          is_r18_confirmed INTEGER CHECK(is_r18_confirmed IN (0, 1))
        );
        CREATE TABLE collections (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL
        );
        CREATE TABLE collection_items (
          collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
          item_id INTEGER NOT NULL REFERENCES saved_items(id) ON DELETE CASCADE,
          added_at INTEGER NOT NULL,
          PRIMARY KEY(collection_id, item_id)
        );
        INSERT INTO saved_items VALUES (
          10, 'existing-original', 'https://www.pixiv.net/artworks/12',
          'custom', 'https://example.test/image.png', 'test artist',
          'image', 'general', 640, 480, '["illustration"]',
          1797000001, NULL, 0
        );
        INSERT INTO collections VALUES (5, '已有收藏夹', 1797000000);
        INSERT INTO collection_items VALUES (5, 10, 1797000002);
        PRAGMA user_version = 3;
      ''');
    }));
    addTearDown(database.close);
    final repo = SavedRepository(database: database, filesDirectory: media);
    final rows = await database.watchActive(collectionId: 5).first;
    final old = rows.single;
    expect(old.id, 10);
    expect(old.isOnlineReference, isNull);
    expect(old.onlineImageUrl, isNull);
    expect(old.onlinePreviewUrl, isNull);
    expect(old.durationSeconds, isNull);
    expect(old.pageCount, isNull);
    expect(old.isR18Confirmed, isFalse);
    expect(
        await File(repo.filePathOf(old)).readAsString(), 'existing original');
    final version =
        await database.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), 6);
    final usage = await repo.checkStorage();
    expect(usage.onlineReferenceCount, 0);
    expect(usage.mediaFileCount, 1);
    expect(usage.missingMediaCount, 0);
  });
}
