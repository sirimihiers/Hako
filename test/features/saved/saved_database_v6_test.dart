import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';

Future<Set<String>> _indexNames(SavedDatabase db, String table) async {
  final rows = await db.customSelect("PRAGMA index_list('$table')").get();
  return {for (final row in rows) row.read<String>('name')};
}

void main() {
  test('全新建库为 v6 并自动创建 3 个关键索引', () async {
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final version = (await db.customSelect('PRAGMA user_version').getSingle())
        .read<int>('user_version');
    expect(version, 6);
    expect(
      await _indexNames(db, 'collection_items'),
      contains('idx_collection_items_item_id'),
    );
    expect(
      await _indexNames(db, 'saved_items'),
      containsAll(['idx_saved_items_active_order', 'idx_saved_items_page_url']),
    );
  });

  test('真实 v5 数据库升级至 v6 保留旧数据且幂等补建索引', () async {
    final dir = await Directory.systemTemp.createTemp('hako-v5-upgrade-');
    addTearDown(() => dir.delete(recursive: true));
    final dbFile = File(p.join(dir.path, 'saved.sqlite'));

    final first = SavedDatabase(NativeDatabase(
      dbFile,
      setup: (raw) => raw.execute('''
        CREATE TABLE saved_items (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          sha256 TEXT NOT NULL UNIQUE,
          page_url TEXT NOT NULL,
          source TEXT NOT NULL,
          media_url TEXT NOT NULL UNIQUE,
          is_online_reference INTEGER CHECK (is_online_reference IN (0, 1)),
          online_image_url TEXT,
          online_preview_url TEXT,
          author_name TEXT NOT NULL,
          kind TEXT NOT NULL,
          rating TEXT NOT NULL,
          is_r18_confirmed INTEGER CHECK (is_r18_confirmed IN (0, 1)),
          width INTEGER,
          height INTEGER,
          duration_seconds INTEGER,
          page_count INTEGER,
          tags TEXT NOT NULL,
          saved_at INTEGER NOT NULL,
          deleted_at INTEGER
        );
        CREATE TABLE collections (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL
        );
        CREATE TABLE collection_items (
          collection_id INTEGER NOT NULL REFERENCES collections (id) ON DELETE CASCADE,
          item_id INTEGER NOT NULL REFERENCES saved_items (id) ON DELETE CASCADE,
          added_at INTEGER NOT NULL,
          PRIMARY KEY (collection_id, item_id)
        );
        INSERT INTO saved_items VALUES (
          1, 'v5-hash', 'https://www.pixiv.net/artworks/42',
          'custom', 'https://reference.invalid/v5-hash',
          1, NULL, 'https://i.pximg.net/c/540x540_70/img-master/img/2026/12/01/00/00/00/42_p0_master1200.jpg',
          '画师', 'image', 'general', 0, 800, 600, NULL, 4, '["sky"]', 1797000000, NULL
        );
        PRAGMA user_version = 5;
      '''),
    ));

    final row = (await first.watchActive().first).single;
    expect(row.sha256, 'v5-hash');
    expect(row.pageCount, 4);
    expect(
      (await first.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version'),
      6,
    );
    expect(
      await _indexNames(first, 'collection_items'),
      contains('idx_collection_items_item_id'),
    );
    expect(
      await _indexNames(first, 'saved_items'),
      containsAll(['idx_saved_items_active_order', 'idx_saved_items_page_url']),
    );
    await first.close();

    // 二次打开已升级的 v6 库不报错且索引与数据完整。
    final reopened = SavedDatabase(NativeDatabase(dbFile));
    addTearDown(reopened.close);
    expect((await reopened.watchActive().first).single.sha256, 'v5-hash');
    expect(
      await _indexNames(reopened, 'collection_items'),
      contains('idx_collection_items_item_id'),
    );
  });

  test('cleanupStaleTempEntries 仅清理过期的指定前缀临时条目且保护收藏目录', () async {
    final dir = await Directory.systemTemp.createTemp('hako-temp-cleanup-');
    addTearDown(() => dir.delete(recursive: true));
    final filesDir = Directory(p.join(dir.path, 'saved_files'))
      ..createSync(recursive: true);
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    addTearDown(repo.database.close);

    // 临时目录不存在时安全返回 0。
    expect(await repo.cleanupStaleTempEntries(), 0);

    final tempDir = repo.tempDirectory..createSync(recursive: true);
    final oldTime = DateTime.now().subtract(const Duration(hours: 7));

    final staleRestoreFile =
        File(p.join(tempDir.path, 'backup-restore-old.tmp'))
          ..writeAsStringSync('stale')
          ..setLastModifiedSync(oldTime);
    final stalePickerFile = File(p.join(tempDir.path, 'backup-picker-old.tmp'))
      ..writeAsStringSync('stale')
      ..setLastModifiedSync(oldTime);
    final staleSaveFile = File(p.join(tempDir.path, 'save-old.tmp'))
      ..writeAsStringSync('stale')
      ..setLastModifiedSync(oldTime);
    final freshSaveFile = File(p.join(tempDir.path, 'save-fresh.tmp'))
      ..writeAsStringSync('fresh');
    final unknownOldFile = File(p.join(tempDir.path, 'keep-old.tmp'))
      ..writeAsStringSync('keep')
      ..setLastModifiedSync(oldTime);
    final protectedLibraryFile =
        File(p.join(filesDir.path, 'save-library-file'))
          ..writeAsStringSync('precious')
          ..setLastModifiedSync(oldTime);

    expect(await repo.cleanupStaleTempEntries(), 3);
    expect(staleRestoreFile.existsSync(), isFalse);
    expect(stalePickerFile.existsSync(), isFalse);
    expect(staleSaveFile.existsSync(), isFalse);
    expect(freshSaveFile.existsSync(), isTrue);
    expect(unknownOldFile.existsSync(), isTrue);
    expect(protectedLibraryFile.existsSync(), isTrue);

    final staleDir = Directory(p.join(tempDir.path, 'backup-restore-dir'))
      ..createSync();
    final keepDir = Directory(p.join(tempDir.path, 'other-dir'))..createSync();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final newerDir = Directory(p.join(tempDir.path, 'save-new-dir'))
      ..createSync();

    expect(
      await repo.cleanupStaleTempEntries(
        maxAge: const Duration(milliseconds: 80),
      ),
      greaterThanOrEqualTo(1),
    );
    expect(staleDir.existsSync(), isFalse);
    expect(keepDir.existsSync(), isTrue);
    expect(newerDir.existsSync(), isTrue);
    expect(protectedLibraryFile.existsSync(), isTrue);
  });

  test('cleanupStaleTempEntries 拒绝符号链接根目录，不误删外部目录文件', () async {
    final dir = await Directory.systemTemp.createTemp('hako-temp-symlink-');
    addTearDown(() => dir.delete(recursive: true));
    final filesDir = Directory(p.join(dir.path, 'saved_files'))
      ..createSync(recursive: true);
    final externalDir = Directory(p.join(dir.path, 'outside'))
      ..createSync(recursive: true);
    final oldTime = DateTime.now().subtract(const Duration(hours: 8));
    final externalSaveFile = File(p.join(externalDir.path, 'save-outside.tmp'))
      ..writeAsStringSync('keep')
      ..setLastModifiedSync(oldTime);
    final externalRestoreDir =
        Directory(p.join(externalDir.path, 'backup-restore-outside'))
          ..createSync();
    Link(p.join(dir.path, 'saved_tmp')).createSync(externalDir.path);

    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    addTearDown(repo.database.close);

    expect(
      await repo.cleanupStaleTempEntries(maxAge: Duration.zero),
      0,
    );
    expect(externalSaveFile.existsSync(), isTrue);
    expect(externalRestoreDir.existsSync(), isTrue);
  });

  test('v4 升级到 v6 时建索引失败会原子回滚，重新打开可干净升至 v6', () async {
    final dir = await Directory.systemTemp.createTemp('hako-v4-rollback-');
    addTearDown(() => dir.delete(recursive: true));
    final dbFile = File(p.join(dir.path, 'saved.sqlite'));

    // 先准备一个真实 v4 数据库（不含 duration_seconds、page_count 及 v6 索引）。
    final seed = NativeDatabase(
      dbFile,
      setup: (raw) => raw.execute('''
        CREATE TABLE saved_items (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          sha256 TEXT NOT NULL UNIQUE,
          page_url TEXT NOT NULL,
          source TEXT NOT NULL,
          media_url TEXT NOT NULL UNIQUE,
          is_online_reference INTEGER CHECK (is_online_reference IN (0, 1)),
          online_image_url TEXT,
          online_preview_url TEXT,
          author_name TEXT NOT NULL,
          kind TEXT NOT NULL,
          rating TEXT NOT NULL,
          is_r18_confirmed INTEGER CHECK (is_r18_confirmed IN (0, 1)),
          width INTEGER,
          height INTEGER,
          tags TEXT NOT NULL,
          saved_at INTEGER NOT NULL,
          deleted_at INTEGER
        );
        CREATE TABLE collections (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL
        );
        CREATE TABLE collection_items (
          collection_id INTEGER NOT NULL REFERENCES collections (id) ON DELETE CASCADE,
          item_id INTEGER NOT NULL REFERENCES saved_items (id) ON DELETE CASCADE,
          added_at INTEGER NOT NULL,
          PRIMARY KEY (collection_id, item_id)
        );
        INSERT INTO saved_items VALUES (
          1, 'v4-hash', 'https://www.pixiv.net/artworks/99',
          'custom', 'https://reference.invalid/v4-hash',
          1, NULL, NULL,
          '画师', 'image', 'general', 0, 800, 600, '["sky"]', 1797000000, NULL
        );
        PRAGMA user_version = 4;
      '''),
    );
    await seed.ensureOpen(_NoopQueryExecutorUser());
    await seed.close();

    // 首次升级：在建索引阶段注入故障，事务必须整体回滚（不残留半截列）。
    final failing = _FailOnCreateIndexSavedDatabase(NativeDatabase(dbFile));
    await expectLater(
      failing.customSelect('SELECT 1').get(),
      throwsA(isA<StateError>()),
    );
    await failing.close();

    // 第二次打开：模拟升级事务已提交、但 Drift 写 user_version 前崩溃（beforeOpen 抛错）。
    // 因升级事务内已原子写入 PRAGMA user_version = 6，重开不得重复加列。
    final failBeforeDriftVersion =
        _FailAfterUpgradeBeforeDriftVersionDatabase(NativeDatabase(dbFile));
    await expectLater(
      failBeforeDriftVersion.customSelect('SELECT 1').get(),
      throwsA(isA<StateError>()),
    );
    await failBeforeDriftVersion.close();

    // 再次正常打开：不得触发 duplicate column name，完整升至 v6 且保留旧记录与全部索引。
    final recovered = SavedDatabase(NativeDatabase(dbFile));
    addTearDown(recovered.close);
    final row = (await recovered.watchActive().first).single;
    expect(row.sha256, 'v4-hash');
    expect(row.durationSeconds, isNull);
    expect(row.pageCount, isNull);
    expect(
      (await recovered.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version'),
      6,
    );
    expect(
      await _indexNames(recovered, 'collection_items'),
      contains('idx_collection_items_item_id'),
    );
    expect(
      await _indexNames(recovered, 'saved_items'),
      containsAll(['idx_saved_items_active_order', 'idx_saved_items_page_url']),
    );
  });

  test('openSavedRepository 在底层数据库打开失败时立即抛错且不遗留坏实例，修复后可重开', () async {
    final dir = await Directory.systemTemp.createTemp('hako-open-fail-');
    addTearDown(() => dir.delete(recursive: true));
    // 用非法内容占据 saved.sqlite 使 SQLite 打开/建表立即失败。
    final corruptDb = File(p.join(dir.path, 'saved.sqlite'))
      ..writeAsStringSync('not a valid sqlite database file');

    await expectLater(
      openSavedRepository(dir),
      throwsA(anything),
    );

    corruptDb.deleteSync();
    final repo = await openSavedRepository(dir);
    addTearDown(repo.database.close);
    final version =
        (await repo.database.customSelect('PRAGMA user_version').getSingle())
            .read<int>('user_version');
    expect(version, 6);
  });
}

class _NoopQueryExecutorUser extends QueryExecutorUser {
  @override
  int get schemaVersion => 4;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

class _FailOnCreateIndexSavedDatabase extends SavedDatabase {
  _FailOnCreateIndexSavedDatabase(super.executor);

  @override
  Future<void> customStatement(String statement, [List<Object?>? args]) {
    if (statement.contains('CREATE INDEX')) {
      return Future<void>.error(StateError('injected index failure'));
    }
    return super.customStatement(statement, args);
  }
}

class _FailAfterUpgradeBeforeDriftVersionDatabase extends SavedDatabase {
  _FailAfterUpgradeBeforeDriftVersionDatabase(super.executor);

  @override
  MigrationStrategy get migration {
    final base = super.migration;
    return MigrationStrategy(
      onCreate: base.onCreate,
      onUpgrade: base.onUpgrade,
      beforeOpen: (details) async {
        await base.beforeOpen?.call(details);
        throw StateError('crash after upgrade commit before drift sets version');
      },
    );
  }
}
