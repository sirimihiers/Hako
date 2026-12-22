import 'package:drift/drift.dart';

part 'saved_database.g.dart';

/// 收藏库里的一条记录。文件按 SHA-256 命名保存；同一图片地址或同一内容只保存一次。
class SavedItems extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// 本地文件内容的 SHA-256，或在线引用的独立身份摘要。
  TextColumn get sha256 => text().unique()();

  /// 原帖或原作品的网页地址。同一作品可能有多张图，所以这一列不唯一。
  TextColumn get pageUrl => text()();

  /// 来源（SourceId 的名字），例如 bluesky、deviantArt、danbooru、sakugabooru、browser。
  TextColumn get source => text()();

  /// 原始文件地址；仅在线收藏使用不会发请求的内部引用地址。
  TextColumn get mediaUrl => text().unique()();

  /// true 仅表示在线收藏，不关联收藏原始文件；旧记录为 null。
  BoolColumn get isOnlineReference => boolean().nullable()();
  TextColumn get onlineImageUrl => text().nullable()();
  TextColumn get onlinePreviewUrl => text().nullable()();

  TextColumn get authorName => text()();

  /// 图片或视频（MediaKind 的名字）。
  TextColumn get kind => text()();

  /// 分级（ContentRating 的名字）。
  TextColumn get rating => text()();

  /// 仅 R-18 的单作品分级证据；null 表示旧版本未记录证据。
  BoolColumn get isR18Confirmed => boolean().nullable()();

  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();

  /// 视频时长（秒）；仅当来源或播放记录提供正数时长时保存。
  IntColumn get durationSeconds => integer().nullable()();

  /// 多图作品的总页数（如 Pixiv 多图）；单图或未知时为 null。
  IntColumn get pageCount => integer().nullable()();

  /// 标签，以 JSON 数组的形式保存。
  TextColumn get tags => text()();

  DateTimeColumn get savedAt => dateTime()();

  /// 软删除时间。不为空表示在回收站中。
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// 用户自定义的收藏夹。
class Collections extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// 收藏夹名称，非空且唯一。
  TextColumn get name => text().unique()();

  DateTimeColumn get createdAt => dateTime()();
}

/// 收藏夹与已保存作品的多对多关联。
class CollectionItems extends Table {
  IntColumn get collectionId =>
      integer().references(Collections, #id, onDelete: KeyAction.cascade)();

  IntColumn get itemId =>
      integer().references(SavedItems, #id, onDelete: KeyAction.cascade)();

  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {collectionId, itemId};
}

/// 收藏夹及其内未删除作品的数量摘要。
class CollectionSummary {
  const CollectionSummary({required this.collection, required this.itemCount});

  final Collection collection;
  final int itemCount;
}

@DriftDatabase(tables: [SavedItems, Collections, CollectionItems])
class SavedDatabase extends _$SavedDatabase {
  SavedDatabase(super.executor);

  @override
  int get schemaVersion => 6;

  Future<void> _createIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_collection_items_item_id '
      'ON collection_items (item_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_saved_items_active_order '
      'ON saved_items (deleted_at, saved_at DESC, id DESC)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_saved_items_page_url '
      'ON saved_items (page_url)',
    );
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => transaction(() async {
          await m.createAll();
          await _createIndexes();
          // 将版本号与建表/索引纳入同一事务，避免提交后、Drift 写版本号前崩溃造成状态分裂。
          await customStatement('PRAGMA user_version = $schemaVersion');
        }),
        onUpgrade: (m, from, to) => transaction(() async {
          if (from < 2) {
            await m.createTable(collections);
            await m.createTable(collectionItems);
          }
          if (from < 3) {
            await m.addColumn(savedItems, savedItems.isR18Confirmed);
          }
          if (from < 4) {
            await m.addColumn(savedItems, savedItems.isOnlineReference);
            await m.addColumn(savedItems, savedItems.onlineImageUrl);
            await m.addColumn(savedItems, savedItems.onlinePreviewUrl);
          }
          if (from < 5) {
            await m.addColumn(savedItems, savedItems.durationSeconds);
            await m.addColumn(savedItems, savedItems.pageCount);
          }
          if (from < 6) {
            await _createIndexes();
          }
          await customStatement('PRAGMA user_version = $to');
        }),
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// 未删除的记录，按保存时间从新到旧；传 [collectionId] 时只返回该收藏夹里的未删除作品。
  Stream<List<SavedItem>> watchActive({int? collectionId}) {
    if (collectionId == null) {
      return (select(savedItems)
            ..where((t) => t.deletedAt.isNull())
            ..orderBy([
              (t) => OrderingTerm.desc(t.savedAt),
              (t) => OrderingTerm.desc(t.id),
            ]))
          .watch();
    }
    final query = select(savedItems).join([
      innerJoin(
        collectionItems,
        collectionItems.itemId.equalsExp(savedItems.id),
      ),
    ])
      ..where(
        savedItems.deletedAt.isNull() &
            collectionItems.collectionId.equals(collectionId),
      )
      ..orderBy([
        OrderingTerm.desc(savedItems.savedAt),
        OrderingTerm.desc(savedItems.id),
      ]);
    return query.watch().map(
          (rows) => [for (final row in rows) row.readTable(savedItems)],
        );
  }

  /// 同时监听作品和归属表；移除最后一项归属或删除收藏夹后立即可见。
  Stream<List<SavedItem>> watchUncategorized() {
    final query = select(savedItems).join([
      leftOuterJoin(
        collectionItems,
        collectionItems.itemId.equalsExp(savedItems.id),
        useColumns: false,
      ),
    ])
      ..where(savedItems.deletedAt.isNull() & collectionItems.itemId.isNull())
      ..orderBy([
        OrderingTerm.desc(savedItems.savedAt),
        OrderingTerm.desc(savedItems.id),
      ]);
    return query.watch().map(
          (rows) => [for (final row in rows) row.readTable(savedItems)],
        );
  }

  /// 回收站里的记录（已软删除），按删除时间从新到旧。
  Stream<List<SavedItem>> watchDeleted() {
    return (select(savedItems)
          ..where((t) => t.deletedAt.isNotNull())
          ..orderBy([
            (t) => OrderingTerm.desc(t.deletedAt),
            (t) => OrderingTerm.desc(t.id),
          ]))
        .watch();
  }

  Future<List<SavedItem>> getDeleted() {
    return (select(savedItems)..where((t) => t.deletedAt.isNotNull())).get();
  }

  /// 查找同一图片地址或同一内容的已有记录。
  Future<SavedItem?> findExisting({
    required String mediaUrl,
    required String sha256,
  }) {
    return (select(savedItems)
          ..where((t) => t.mediaUrl.equals(mediaUrl) | t.sha256.equals(sha256))
          ..limit(1))
        .getSingleOrNull();
  }

  /// 按原始文件地址查找。不过滤已删除的记录：这一列是唯一的，已删除的也占着这个地址。
  Future<SavedItem?> findByMediaUrl(String mediaUrl) {
    return (select(savedItems)..where((t) => t.mediaUrl.equals(mediaUrl)))
        .getSingleOrNull();
  }

  Future<int> insertItem(SavedItemsCompanion item) {
    return into(savedItems).insert(item);
  }

  /// 软删除进回收站。
  Future<void> moveToTrash(int itemId) async {
    await (update(savedItems)..where((t) => t.id.equals(itemId)))
        .write(SavedItemsCompanion(deletedAt: Value(DateTime.now())));
  }

  /// 整批软删除。选择已过期时不提交部分变更，保留原有收藏夹关联。
  Future<void> moveItemsToTrash(Set<int> itemIds) {
    final ids = itemIds.toList();
    return transaction(() async {
      final change = SavedItemsCompanion(deletedAt: Value(DateTime.now()));
      for (final chunk in _chunks(ids)) {
        final affected = await (update(savedItems)
              ..where((t) => t.id.isIn(chunk) & t.deletedAt.isNull()))
            .write(change);
        if (affected != chunk.length) throw _staleItems();
      }
    });
  }

  /// 从回收站恢复。
  Future<void> restoreFromTrash(int itemId) async {
    await (update(savedItems)..where((t) => t.id.equals(itemId)))
        .write(const SavedItemsCompanion(deletedAt: Value(null)));
  }

  /// 从数据库彻底删除一条记录（外键级联自动清理收藏夹关联）。
  Future<void> deleteItemById(int itemId) async {
    await (delete(savedItems)..where((t) => t.id.equals(itemId))).go();
  }

  /// 监听所有收藏夹及其内未删除作品的数量。
  Stream<List<CollectionSummary>> watchCollectionsWithCount() {
    final activeItemCount = savedItems.id.count(
      filter: savedItems.deletedAt.isNull(),
    );
    final query = select(collections).join([
      leftOuterJoin(
        collectionItems,
        collectionItems.collectionId.equalsExp(collections.id),
      ),
      leftOuterJoin(
        savedItems,
        savedItems.id.equalsExp(collectionItems.itemId),
      ),
    ])
      ..addColumns([activeItemCount])
      ..groupBy([collections.id])
      ..orderBy([
        OrderingTerm.asc(collections.createdAt),
        OrderingTerm.asc(collections.id),
      ]);

    return query.watch().map((rows) {
      return [
        for (final row in rows)
          CollectionSummary(
            collection: row.readTable(collections),
            itemCount: row.read(activeItemCount) ?? 0,
          ),
      ];
    });
  }

  /// 创建收藏夹；名称为空或已存在时抛出 [ArgumentError]。
  Future<int> createCollection(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) {
      throw ArgumentError('收藏夹名称不能为空');
    }
    final existing = await (select(collections)
          ..where((t) => t.name.equals(name))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) {
      throw ArgumentError('已存在同名收藏夹「$name」');
    }
    return into(collections).insert(
      CollectionsCompanion.insert(name: name, createdAt: DateTime.now()),
    );
  }

  /// 重命名收藏夹。
  Future<void> renameCollection(int id, String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) {
      throw ArgumentError('收藏夹名称不能为空');
    }
    final existing = await (select(collections)
          ..where((t) => t.name.equals(name) & t.id.isNotValue(id))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) {
      throw ArgumentError('已存在同名收藏夹「$name」');
    }
    await (update(collections)..where((t) => t.id.equals(id)))
        .write(CollectionsCompanion(name: Value(name)));
  }

  /// 删除收藏夹（只删收藏夹和关联关系，不删作品本身）。
  Future<void> deleteCollection(int id) async {
    await (delete(collections)..where((t) => t.id.equals(id))).go();
  }

  /// 查询某件作品当前所属的收藏夹 id 集合。
  Future<Set<int>> getCollectionIdsForItem(int itemId) async {
    final rows = await (select(collectionItems)
          ..where((t) => t.itemId.equals(itemId)))
        .get();
    return {for (final row in rows) row.collectionId};
  }

  /// 仅供单条完整编辑。只返回新加入的收藏夹，取消归属不算使用。
  Future<Set<int>> setItemCollections(int itemId, Set<int> collectionIds) {
    final selected = collectionIds.toSet();
    return transaction(() async {
      await _requireActive([itemId]);
      final previous = await getCollectionIdsForItem(itemId);
      final added = selected.difference(previous);
      for (final chunk in _chunks(previous.difference(selected).toList())) {
        await (delete(collectionItems)
              ..where(
                  (t) => t.itemId.equals(itemId) & t.collectionId.isIn(chunk)))
            .go();
      }
      await _requireCollections(added);
      await _append([itemId], added);
      return added;
    });
  }

  /// 仅追加归属，不覆盖其他收藏夹；联合主键使重复添加幂等。
  Future<void> addItemsToCollections(Set<int> itemIds, Set<int> collectionIds) {
    final ids = itemIds.toList();
    final targets = collectionIds.toSet();
    if (ids.isEmpty || targets.isEmpty) return Future.value();
    return transaction(() async {
      await _requireCollections(targets);
      for (final chunk in _chunks(ids)) {
        await _requireActive(chunk);
        await _append(chunk, targets);
      }
    });
  }

  // 兼容 SQLite 绑定参数上限较低的平台。
  Iterable<List<int>> _chunks(List<int> ids) sync* {
    const size = 400;
    for (var offset = 0; offset < ids.length; offset += size) {
      final end = offset + size;
      yield ids.sublist(offset, end < ids.length ? end : ids.length);
    }
  }

  FormatException _staleItems() => const FormatException('部分作品已不在收藏库，请重新选择。');

  Future<void> _requireActive(List<int> ids) async {
    final count = savedItems.id.count();
    final row = await (selectOnly(savedItems)
          ..addColumns([count])
          ..where(savedItems.id.isIn(ids) & savedItems.deletedAt.isNull()))
        .getSingle();
    if (row.read(count) != ids.length) throw _staleItems();
  }

  Future<void> _requireCollections(Set<int> ids) async {
    final count = collections.id.count();
    for (final chunk in _chunks(ids.toList())) {
      final row = await (selectOnly(collections)
            ..addColumns([count])
            ..where(collections.id.isIn(chunk)))
          .getSingle();
      if (row.read(count) != chunk.length) {
        throw const FormatException('部分收藏夹已不存在，请重新选择。');
      }
    }
  }

  Future<void> _append(List<int> itemIds, Set<int> collectionIds) async {
    if (collectionIds.isEmpty) return;
    final now = DateTime.now();
    await batch((batch) {
      for (final id in itemIds) {
        for (final cid in collectionIds) {
          batch.insert(
            collectionItems,
            CollectionItemsCompanion.insert(
              collectionId: cid,
              itemId: id,
              addedAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
        }
      }
    });
  }
}
