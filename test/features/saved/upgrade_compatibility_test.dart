import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/shared/app_lock_preference.dart';
import 'package:hako/shared/incognito_preference.dart';

void main() {
  test('真实 v1 数据库升级至 v6 时保留旧记录并补建索引', () async {
    final dir = await Directory.systemTemp.createTemp('hako-v1-upgrade-');
    addTearDown(() => dir.delete(recursive: true));
    final database = SavedDatabase(NativeDatabase(
      File('${dir.path}/saved.sqlite'),
      setup: (raw) => raw.execute('''
        CREATE TABLE saved_items (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          sha256 TEXT NOT NULL UNIQUE, page_url TEXT NOT NULL,
          source TEXT NOT NULL, media_url TEXT NOT NULL UNIQUE,
          author_name TEXT NOT NULL, kind TEXT NOT NULL, rating TEXT NOT NULL,
          width INTEGER, height INTEGER, tags TEXT NOT NULL,
          saved_at INTEGER NOT NULL, deleted_at INTEGER
        );
        INSERT INTO saved_items VALUES (1, 'old-file', 'https://example.test/1',
          'custom', 'https://example.test/image', '旧作者', 'image', 'general',
          640, 480, '["old"]', 1797000000, NULL);
        PRAGMA user_version = 1;
      '''),
    ));
    addTearDown(database.close);
    final item = (await database.watchActive().first).single;
    expect(item.sha256, 'old-file');
    expect(item.authorName, '旧作者');
    expect(item.tags, '["old"]');
    expect(item.isR18Confirmed, isNull);
    expect(item.isOnlineReference, isNull);
    expect(item.durationSeconds, isNull);
    expect(item.pageCount, isNull);
    expect(
        (await database.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version'),
        6);
    final tables = await database
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('collections','collection_items')",
        )
        .get();
    expect(tables, hasLength(2));
    final collectionIndexes = {
      for (final row in await database
          .customSelect("PRAGMA index_list('collection_items')")
          .get())
        row.read<String>('name'),
    };
    final savedIndexes = {
      for (final row in await database
          .customSelect("PRAGMA index_list('saved_items')")
          .get())
        row.read<String>('name'),
    };
    expect(collectionIndexes, contains('idx_collection_items_item_id'));
    expect(
      savedIndexes,
      containsAll(['idx_saved_items_active_order', 'idx_saved_items_page_url']),
    );
  });
  test('旧版缺少字段的偏好文件可以读取', () async {
    final dir = await Directory.systemTemp.createTemp('hako-old-prefs-');
    addTearDown(() => dir.delete(recursive: true));
    Future<File> fixture(String name, String contents) async =>
        File('${dir.path}/$name')..writeAsStringSync(contents);
    final historyFile = await fixture('history.json', '{"entries":[]}');
    final queueFile = await fixture('queue.json', '{"tasks":[]}');
    final lockFile = await fixture('lock.json', '{}');
    final incognitoFile = await fixture('incognito.txt', 'on');
    final history = BrowseHistoryStore(resolveFile: () async => historyFile);
    final downloads = DownloadManager(resolveFile: () async => queueFile);
    final lock = AppLockPreference(resolveFile: () async => lockFile);
    final incognito =
        IncognitoPreference(resolveFile: () async => incognitoFile);
    addTearDown(history.dispose);
    addTearDown(downloads.dispose);
    addTearDown(lock.dispose);
    addTearDown(incognito.dispose);
    await Future.wait(
        [history.load(), downloads.load(), lock.load(), incognito.load()]);
    expect(history.recordingEnabled, isTrue);
    expect(history.entries, isEmpty);
    expect(downloads.maxConcurrent, DownloadManager.defaultMaxConcurrent);
    expect(downloads.tasks, isEmpty);
    expect(lock.enabled, isFalse);
    expect(incognito.enabled, isTrue);
  });
}
