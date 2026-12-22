part of 'saved_repository.dart';

/// Portable byte format: signature, big-endian JSON length, manifest SHA-256,
/// UTF-8 manifest, then original media in manifest order. No extracted paths,
/// compression, source configuration, session fields or arbitrary URLs.
const _backupSignature = 'HAKOBK01';
const _referenceBackupSignature = 'HAKOBK02';
const maxSavedBackupBytes = 2 * 1024 * 1024 * 1024;
const _maxManifestBytes = 16 * 1024 * 1024;
const _maxItems = 20000;
const _maxCollections = 5000;
const _maxReferences = 100000;
const _ioBlockBytes = 256 * 1024;
const _manifestVersion = 1;

/// 导入恢复时如何处理已存在的作品。
enum BackupConflictStrategy {
  /// 保留本地记录，只补缺失的文件（默认，兼容旧行为）。
  skipExisting,

  /// 保留本地文件和收藏夹关系，用备份里的标签 / 作者 / 分级等元数据覆盖。
  overwriteMetadata,

  /// 只补完全不存在的新作品；已存在的作品连缺失文件都不修复。
  onlyMissing,
}

/// 恢复前摘要：导入前让用户明确知道会新增什么、跳过什么、占用多少空间。
class SavedBackupPreview {
  const SavedBackupPreview({
    required this.localOriginals,
    required this.onlineReferences,
    required this.collections,
    required this.conflicts,
    required this.totalBytes,
  });

  /// 备份里的本地原文件数量。
  final int localOriginals;

  /// 备份里的在线引用数量。
  final int onlineReferences;

  /// 备份里的收藏夹数量。
  final int collections;

  /// 与本地库冲突（同哈希或同地址）的作品数量。
  final int conflicts;

  /// 所有原文件的字节总数；在线引用不占空间。
  final int totalBytes;

  int get totalItems => localOriginals + onlineReferences;

  /// 预计新增数量，不小于 0。
  int get newItems => totalItems > conflicts ? totalItems - conflicts : 0;
}

/// 可读的备份失败原因；消息不含路径、私有地址或凭据。
class SavedBackupException implements Exception {
  const SavedBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

final _backupHash = RegExp(r'^[0-9a-f]{64}$');
final _bookmarkId = RegExp(r'^[1-9][0-9]{0,17}$');

class SavedBackupPreferences {
  const SavedBackupPreferences({
    this.hanimeBookmarks = const [],
    this.blockedTags = const [],
    this.blur = false,
    this.blockHeavy = false,
    this.blockGuro = false,
    this.blockedGroups = const [],
    this.videoHeight,
  });

  final List<String> hanimeBookmarks, blockedTags, blockedGroups;

  /// True requests protection to be enabled; false never disables it.
  final bool blur, blockHeavy, blockGuro;
  final int? videoHeight;

  List<ContentBlockGroup> get contentBlockGroups => [
        for (final key in blockedGroups)
          if (ContentBlockGroup.fromKey(key) case final group?) group,
      ];

  Map<String, Object?> _toJson() => {
        'hanimeBookmarks':
            hanimeBookmarks.where(_bookmarkId.hasMatch).toSet().toList(),
        'blockedTags': [
          for (final tag in blockedTags.toSet())
            if (_safeLabel(tag, 512)) tag,
        ],
        'blur': blur,
        'blockHeavy': blockHeavy,
        'blockGuro': blockGuro,
        'blockedGroups': [
          for (final key in blockedGroups.toSet())
            if (ContentBlockGroup.fromKey(key) != null) key,
        ],
        'videoHeight': videoHeight,
      };

  factory SavedBackupPreferences._decode(Object? input) {
    final map = _object(
      input,
      const {
        'hanimeBookmarks',
        'blockedTags',
        'blur',
        'blockHeavy',
        'blockGuro',
        'videoHeight',
      },
      optional: const {'blockedGroups'},
    );
    final bookmarks = _strings(map['hanimeBookmarks'], _maxItems, 18);
    if (bookmarks.any((id) => !_bookmarkId.hasMatch(id))) _invalid();
    final tags = _strings(map['blockedTags'], _maxItems, 512);
    final groups = map.containsKey('blockedGroups')
        ? _strings(map['blockedGroups'], 64, 64)
            .where((key) => ContentBlockGroup.fromKey(key) != null)
            .toSet()
            .toList()
        : const <String>[];
    return SavedBackupPreferences(
      hanimeBookmarks: List.unmodifiable(bookmarks.toSet()),
      blockedTags: List.unmodifiable(tags.toSet()),
      blur: _boolean(map['blur']),
      blockHeavy: _boolean(map['blockHeavy']),
      blockGuro: _boolean(map['blockGuro']),
      blockedGroups: List.unmodifiable(groups),
      videoHeight: map['videoHeight'] == null
          ? null
          : _integer(map['videoHeight'], 8640, min: 1),
    );
  }
}

class SavedBackupExport {
  const SavedBackupExport(this.items, this.omittedItems);
  final int items, omittedItems;
}

/// Immutable manifest plus private staged files; the user-selected document is
/// no longer consulted after preflight. Caller must always discard it.
class PreparedSavedBackup {
  PreparedSavedBackup._(this._owner, this._stage, this._manifest, this.preview);

  final String _owner;
  final Directory _stage;
  final _BackupManifest _manifest;
  bool _done = false;
  bool _applying = false;

  /// 导入前的摘要：数量、冲突与总大小。
  final SavedBackupPreview preview;

  int get items => _manifest.items.length;
  int get collections => _manifest.collections.length;
  int get originalsBytes => _manifest.items.fold(0, (sum, v) => sum + v.size);
  SavedBackupPreferences get preferences => _manifest.preferences;

  Future<void> discard() async {
    if (_applying) throw StateError('Restore in progress');
    _done = true;
    try {
      await _stage.delete(recursive: true);
    } on FileSystemException {
      // Already removed by a previous cleanup; staging is private.
    }
  }
}

class SavedBackupMerge {
  const SavedBackupMerge({
    required this.addedItems,
    required this.skippedItems,
    required this.repairedFiles,
    required this.addedCollections,
    this.updatedItems = 0,
  });

  final int addedItems, skippedItems, repairedFiles, addedCollections;

  /// `overwriteMetadata` 策略下更新了元数据的已有作品数量。
  final int updatedItems;
}

extension SavedRepositoryBackup on SavedRepository {
  Future<SavedBackupExport> exportPortableBackup(
    File destination,
    SavedBackupPreferences preferences,
  ) =>
      _withLibraryLock(() async {
        final path = p.normalize(destination.absolute.path);
        if (p.isWithin(_directoryKey, path) || p.equals(_directoryKey, path)) {
          throw ArgumentError('备份文件不能写入收藏目录');
        }
        // The destination is a newly allocated app-private temporary filename.
        if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const FileSystemException('备份临时文件已存在');
        }
        final db = database;
        final (rows, groups, links) = await db.transaction(() async {
          return (
            await (db.select(db.savedItems)
                  ..where((t) => t.deletedAt.isNull())
                  ..orderBy([(t) => OrderingTerm.asc(t.id)])
                  ..limit(_maxItems + 1))
                .get(),
            await (db.select(db.collections)..limit(_maxCollections + 1)).get(),
            await (db.select(db.collectionItems)..limit(_maxReferences + 1))
                .get(),
          );
        });
        if (rows.length > _maxItems ||
            groups.length > _maxCollections ||
            links.length > _maxReferences) {
          throw const FormatException('收藏库超过此版本的备份数量限制');
        }
        final items = <_BackupItem>[];
        final hashByRowId = <int, String>{};
        for (final item in rows) {
          try {
            if (!_backupHash.hasMatch(item.sha256)) continue;
            final reference = item.isOnlineReference == true;
            final input = File(filePathOf(item));
            if (!reference &&
                await FileSystemEntity.type(input.path, followLinks: false) !=
                    FileSystemEntityType.file) {
              continue;
            }
            final page = _portablePage(item.pageUrl);
            final preview = reference
                ? _portablePreview(item.onlinePreviewUrl ?? '', page: page)
                : '';
            final duration = item.kind == MediaKind.video.name &&
                    (item.durationSeconds ?? 0) > 0 &&
                    item.durationSeconds! <= 864000
                ? item.durationSeconds
                : null;
            final pageCount = item.kind == MediaKind.image.name &&
                    (item.pageCount ?? 0) > 0 &&
                    item.pageCount! <= 10000
                ? item.pageCount
                : null;
            final candidate = _BackupItem._decode({
              'sha256': item.sha256,
              'size': reference ? 0 : await input.length(),
              'source': item.source,
              'kind': item.kind,
              'rating': item.rating,
              'r18': item.isR18Confirmed,
              'tags': jsonDecode(item.tags),
              'author': _safeLabel(item.authorName, 512) ? item.authorName : '',
              'page': page,
              'media': _portableMedia(
                  reference ? item.onlineImageUrl ?? '' : item.mediaUrl),
              'width': item.width,
              'height': item.height,
              'savedAt': item.savedAt.millisecondsSinceEpoch,
              if (preview.isNotEmpty) 'preview': preview,
              if (duration != null) 'duration': duration,
              if (pageCount != null) 'pageCount': pageCount,
            }, allowReferences: reference);
            if (!_passesBackupRules(candidate, preferences.blockedTags)) {
              continue;
            }
            items.add(candidate);
            hashByRowId[item.id] = candidate.hash;
          } on FormatException {
            // Corrupt or out-of-policy record; do not make an unusable backup.
          } on FileSystemException {
            // Missing local media is counted and clearly reported.
          }
        }
        final hashesByCollection = <int, List<String>>{};
        for (final link in links) {
          final hash = hashByRowId[link.itemId];
          if (hash != null) {
            (hashesByCollection[link.collectionId] ??= []).add(hash);
          }
        }
        final manifest = _BackupManifest(
          items,
          [
            for (final group in groups)
              if (_safeLabel(group.name, 512) && group.name.trim().isNotEmpty)
                _BackupCollection(
                  group.name,
                  group.createdAt,
                  hashesByCollection[group.id] ?? [],
                ),
          ],
          preferences,
        );
        final record = manifest._toJson();
        // Validate export against the same strict contract before exposing it.
        final hasReference = items.any((item) => item.isReference);
        _BackupManifest._decode(record, allowReferences: hasReference);
        final signature =
            hasReference ? _referenceBackupSignature : _backupSignature;
        final json = utf8.encode(jsonEncode(record));
        final total = _backupSignature.length +
            4 +
            32 +
            json.length +
            items.fold<int>(0, (size, item) => size + item.size);
        if (json.length > _maxManifestBytes || total > maxSavedBackupBytes) {
          throw const FormatException('备份超过 2 GiB 或清单大小限制');
        }
        await destination.create(exclusive: true);
        try {
          final output = await destination.open(mode: FileMode.writeOnly);
          try {
            await output.writeFrom(ascii.encode(signature));
            final length = ByteData(4)..setUint32(0, json.length);
            await output.writeFrom(length.buffer.asUint8List());
            await output.writeFrom(sha256.convert(json).bytes);
            await output.writeFrom(json);
            for (final item in items) {
              if (item.isReference) continue;
              final input =
                  await File(p.join(filesDirectory.path, item.hash)).open();
              try {
                await _copyOriginal(input, output, item);
                if (await input.readByte() != -1) _invalid();
              } finally {
                await input.close();
              }
            }
            await output.flush();
          } finally {
            await output.close();
          }
        } catch (error) {
          await _discardTemp(destination);
          if (error is FileSystemException) {
            throw SavedBackupException(_readableFileSystemError(error));
          }
          rethrow;
        }
        return SavedBackupExport(items.length, rows.length - items.length);
      });

  Future<PreparedSavedBackup> preparePortableBackup(File source) async {
    Directory? stage;
    try {
      await tempDirectory.create(recursive: true);
      stage = await tempDirectory.createTemp('backup-restore-');
      final size = await source.length();
      if (size > maxSavedBackupBytes) _invalid('备份超过 2 GiB');
      final input = await source.open();
      try {
        final signature = ascii.decode(
          await input.read(_backupSignature.length),
          allowInvalid: true,
        );
        if (signature != _backupSignature &&
            signature != _referenceBackupSignature) {
          _invalid('不是受支持的 Hako 备份版本');
        }
        final lengthBytes = await input.read(4);
        if (lengthBytes.length != 4) _invalid();
        final length = ByteData.sublistView(lengthBytes).getUint32(0);
        if (length < 2 || length > _maxManifestBytes) _invalid();
        final digest = await input.read(32);
        final manifestBytes = await input.read(length);
        if (manifestBytes.length != length ||
            !_sameBytes(sha256.convert(manifestBytes).bytes, digest)) {
          _invalid('备份清单校验失败');
        }
        final manifest = _BackupManifest._decode(
          jsonDecode(utf8.decode(manifestBytes)),
          allowReferences: signature == _referenceBackupSignature,
        );
        final expectedSize = _backupSignature.length +
            4 +
            32 +
            length +
            manifest.items.fold<int>(0, (sum, item) => sum + item.size);
        if (expectedSize > maxSavedBackupBytes || expectedSize != size) {
          _invalid('备份文件大小与清单不符');
        }
        for (final item in manifest.items) {
          if (item.isReference) continue;
          final output = await File(p.join(stage.path, item.hash))
              .open(mode: FileMode.writeOnly);
          try {
            await _copyOriginal(input, output, item);
            await output.flush();
          } finally {
            await output.close();
          }
        }
        if (await input.readByte() != -1) _invalid();
        final preview = await _previewFor(manifest);
        return PreparedSavedBackup._(_directoryKey, stage, manifest, preview);
      } finally {
        await input.close();
      }
    } catch (error) {
      if (stage != null) await _discardTemp(stage, recursive: true);
      if (error is FileSystemException) {
        throw SavedBackupException(_readableFileSystemError(error));
      }
      rethrow;
    }
  }

  /// 恢复前摘要：数量、冲突与总大小都在导入前算好。
  Future<SavedBackupPreview> _previewFor(_BackupManifest manifest) async {
    final table = database.savedItems;
    final rows = await (database.selectOnly(table)
          ..addColumns([table.sha256, table.mediaUrl]))
        .get();
    final hashes = {
      for (final row in rows)
        if (row.read(table.sha256) case final hash?) hash,
    };
    final urls = {
      for (final row in rows)
        if (row.read(table.mediaUrl) case final url?) url,
    };
    var conflicts = 0;
    for (final item in manifest.items) {
      final url = _resolvedUrl(item);
      if (hashes.contains(item.hash) ||
          (!item.isReference && urls.contains(url))) {
        conflicts++;
      }
    }
    return SavedBackupPreview(
      localOriginals: manifest.items.where((item) => !item.isReference).length,
      onlineReferences:
          manifest.items.where((item) => item.isReference).length,
      collections: manifest.collections.length,
      conflicts: conflicts,
      totalBytes: manifest.items.fold<int>(0, (sum, item) => sum + item.size),
    );
  }

  Future<SavedBackupMerge> mergePortableBackup(
    PreparedSavedBackup prepared, {
    List<String> currentBlockedTags = const [],
    BackupConflictStrategy strategy = BackupConflictStrategy.skipExisting,
  }) {
    if (prepared._owner != _directoryKey ||
        prepared._done ||
        prepared._applying) {
      throw StateError('备份预览已失效');
    }
    prepared._applying = true;
    return _withLibraryLock(() async {
      final created = <File>[];
      try {
        await filesDirectory.create(recursive: true);
        final denied = {
          ...currentBlockedTags,
          ...prepared.preferences.blockedTags,
        }.map(ContentRules.normalizeCustomTag).toSet();
        // 在进入 SQLite 写事务前完成已有本地文件的流式校验，缩短写锁持有时间。
        final verifiedExistingFiles = <String>{};
        for (final item in prepared._manifest.items) {
          if (item.isReference || !_passesBackupRules(item, denied)) continue;
          final preExisting = await _findByHash(item.hash);
          final urlMatch = await database.findByMediaUrl(_resolvedUrl(item));
          final urlTakenByOther =
              urlMatch != null && urlMatch.id != preExisting?.id;
          if (strategy == BackupConflictStrategy.onlyMissing) {
            if (preExisting != null || urlTakenByOther) continue;
          } else if (preExisting?.deletedAt != null ||
              preExisting?.isOnlineReference == true ||
              urlTakenByOther) {
            continue;
          }
          final target = File(p.join(filesDirectory.path, item.hash));
          if (!await _regularFileExists(target)) continue;
          if ((await sha256.bind(target.openRead()).first).toString() !=
              item.hash) {
            throw const FormatException('现有收藏文件校验失败，未覆盖任何文件');
          }
          verifiedExistingFiles.add(item.hash);
        }
        return await database.transaction(() async {
          var added = 0,
              skipped = 0,
              repaired = 0,
              collectionsAdded = 0,
              updated = 0;
          final importedIds = <String, int>{};
          for (final item in prepared._manifest.items) {
            if (!_passesBackupRules(item, denied)) {
              skipped++;
              continue;
            }
            final existing = await _findByHash(item.hash);
            if (item.isReference) {
              if (existing == null) {
                importedIds[item.hash] = await database.insertItem(
                  item._companion(_onlineReferenceKey(item.hash)),
                );
                added++;
                continue;
              }
              if (existing.deletedAt != null) {
                skipped++;
                continue;
              }
              importedIds[item.hash] = existing.id;
              if (strategy == BackupConflictStrategy.overwriteMetadata) {
                await _overwriteMetadata(existing.id, item);
                updated++;
              } else {
                skipped++;
              }
              continue;
            }
            final url = _resolvedUrl(item);
            final urlMatch = await database.findByMediaUrl(url);
            final urlTakenByOther =
                urlMatch != null && urlMatch.id != existing?.id;
            if (strategy == BackupConflictStrategy.onlyMissing) {
              if (existing != null || urlTakenByOther) {
                skipped++;
                continue;
              }
            } else if (existing?.deletedAt != null ||
                existing?.isOnlineReference == true ||
                urlTakenByOther) {
              skipped++;
              continue;
            }
            final target = File(p.join(filesDirectory.path, item.hash));
            final existed = await _regularFileExists(target);
            if (existed && !verifiedExistingFiles.contains(item.hash)) {
              throw const FormatException('现有收藏文件校验失败，未覆盖任何文件');
            }
            await _publish(
              target,
              File(p.join(prepared._stage.path, item.hash)),
              created,
            );
            if (existing != null) {
              if (!existed) repaired++;
              importedIds[item.hash] = existing.id;
              if (strategy == BackupConflictStrategy.overwriteMetadata) {
                await _overwriteMetadata(existing.id, item);
                updated++;
              } else {
                skipped++;
              }
            } else {
              importedIds[item.hash] = await database.insertItem(
                item._companion(url),
              );
              added++;
            }
          }
          for (final group in prepared._manifest.collections) {
            final db = database;
            final existing = await (db.select(db.collections)
                  ..where((t) => t.name.equals(group.name)))
                .getSingleOrNull();
            final int collectionId;
            if (existing != null) {
              collectionId = existing.id;
            } else {
              collectionId = await db.into(db.collections).insert(
                  CollectionsCompanion.insert(
                      name: group.name, createdAt: group.createdAt));
              collectionsAdded++;
            }
            for (final hash in group.hashes) {
              final id = importedIds[hash];
              if (id != null) {
                await db.into(db.collectionItems).insert(
                      CollectionItemsCompanion.insert(
                          itemId: id,
                          collectionId: collectionId,
                          addedAt: DateTime.now()),
                      mode: InsertMode.insertOrIgnore,
                    );
              }
            }
          }
          return SavedBackupMerge(
            addedItems: added,
            skippedItems: skipped,
            repairedFiles: repaired,
            addedCollections: collectionsAdded,
            updatedItems: updated,
          );
        });
      } catch (error) {
        // A failed Drift transaction has rolled back before cleanup.
        for (final target in created.reversed) {
          await _discardTemp(target);
        }
        if (error is FileSystemException) {
          throw SavedBackupException(_readableFileSystemError(error));
        }
        rethrow;
      } finally {
        prepared._applying = false;
        await prepared.discard();
      }
    });
  }

  /// 只覆盖可再生的展示元数据；不改地址、文件与收藏夹关系。
  Future<void> _overwriteMetadata(int id, _BackupItem item) {
    return (database.update(database.savedItems)
          ..where((t) => t.id.equals(id)))
        .write(SavedItemsCompanion(
      authorName: Value(item.author),
      rating: Value(item.rating),
      tags: Value(jsonEncode(item.tags)),
      width: Value(item.width),
      height: Value(item.height),
      isR18Confirmed: Value(item.r18),
      onlinePreviewUrl: item.isReference && item.preview != null
          ? Value(item.preview)
          : const Value.absent(),
      durationSeconds:
          item.duration != null ? Value(item.duration) : const Value.absent(),
      pageCount:
          item.pageCount != null ? Value(item.pageCount) : const Value.absent(),
    ));
  }

  /// 没有可移植原地址时按哈希构造内部地址，和导出端一致。
  String _resolvedUrl(_BackupItem item) => item.media.isEmpty
      ? 'https://backup.invalid/original/${item.hash}'
      : item.media;
}

/// 磁盘空间、权限等 IO 失败转成可显示的提示，不泄露具体路径。
String _readableFileSystemError(FileSystemException error) {
  final code = error.osError?.errorCode;
  if (code == 28) return '存储空间不足，备份未完成。请清理空间后重试。';
  if (code == 1 || code == 5 || code == 13) {
    return '没有读写备份目录的权限，请检查系统权限后重试。';
  }
  return '读写备份文件失败，请检查可用空间和文件权限后重试。';
}

class _BackupManifest {
  const _BackupManifest(this.items, this.collections, this.preferences);
  final List<_BackupItem> items;
  final List<_BackupCollection> collections;
  final SavedBackupPreferences preferences;

  Map<String, Object?> _toJson() => {
        'version': _manifestVersion,
        'items': [for (final item in items) item._toJson()],
        'collections': [for (final group in collections) group._toJson()],
        'preferences': preferences._toJson(),
      };

  factory _BackupManifest._decode(
    Object? input, {
    required bool allowReferences,
  }) {
    final map = _object(
      input,
      const {'version', 'items', 'collections', 'preferences'},
    );
    if (_integer(map['version'], 1000, min: 1) != _manifestVersion) {
      _invalid('备份清单版本不受支持');
    }
    final items = _array(map['items'], _maxItems)
        .map((value) =>
            _BackupItem._decode(value, allowReferences: allowReferences))
        .toList();
    final hashes = {for (final item in items) item.hash};
    final media = {
      for (final item in items)
        if (!item.isReference && item.media.isNotEmpty) item.media
    };
    if (hashes.length != items.length ||
        media.length !=
            items
                .where((item) => !item.isReference && item.media.isNotEmpty)
                .length) {
      _invalid('备份含有重复媒体');
    }
    final groups = _array(map['collections'], _maxCollections)
        .map(_BackupCollection._decode)
        .toList();
    if ({for (final group in groups) group.name}.length != groups.length ||
        groups.fold<int>(0, (s, g) => s + g.hashes.length) > _maxReferences ||
        groups.any((g) => !hashes.containsAll(g.hashes))) {
      _invalid('收藏夹引用无效');
    }
    return _BackupManifest(
      items,
      groups,
      SavedBackupPreferences._decode(map['preferences']),
    );
  }
}

class _BackupCollection {
  const _BackupCollection(this.name, this.createdAt, this.hashes);
  final String name;
  final DateTime createdAt;
  final List<String> hashes;

  Map<String, Object?> _toJson() => {
        'name': name,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'hashes': hashes,
      };

  factory _BackupCollection._decode(Object? input) {
    final map = _object(input, const {'name', 'createdAt', 'hashes'});
    final name = _string(map['name'], 512);
    if (name.trim().isEmpty || name.trim() != name) _invalid();
    final hashes = _strings(map['hashes'], _maxItems, 64);
    if (hashes.toSet().length != hashes.length ||
        hashes.any((hash) => !_backupHash.hasMatch(hash))) {
      _invalid();
    }
    return _BackupCollection(name, _date(map['createdAt']), hashes);
  }
}

class _BackupItem {
  const _BackupItem({
    required this.hash,
    required this.size,
    required this.source,
    required this.kind,
    required this.rating,
    required this.r18,
    required this.tags,
    required this.author,
    required this.page,
    required this.media,
    required this.width,
    required this.height,
    required this.savedAt,
    this.preview,
    this.duration,
    this.pageCount,
  });

  final String hash, source, kind, rating, author, page, media;
  final String? preview;
  final int size;
  final bool? r18;
  final List<String> tags;
  final int? width, height, duration, pageCount;
  final DateTime savedAt;

  Map<String, Object?> _toJson() => {
        'sha256': hash,
        'size': size,
        'source': source,
        'kind': kind,
        'rating': rating,
        'r18': r18,
        'tags': tags,
        'author': author,
        'page': page,
        'media': media,
        'width': width,
        'height': height,
        'savedAt': savedAt.millisecondsSinceEpoch,
        if (preview != null) 'preview': preview,
        if (duration != null) 'duration': duration,
        if (pageCount != null) 'pageCount': pageCount,
      };

  bool get isReference => size == 0;

  factory _BackupItem._decode(
    Object? input, {
    required bool allowReferences,
  }) {
    final map = _object(
      input,
      const {
        'sha256',
        'size',
        'source',
        'kind',
        'rating',
        'r18',
        'tags',
        'author',
        'page',
        'media',
        'width',
        'height',
        'savedAt',
      },
      optional: const {'preview', 'duration', 'pageCount'},
    );
    final hash = _string(map['sha256'], 64);
    if (!_backupHash.hasMatch(hash)) _invalid();
    final size = _integer(map['size'], maxSavedBackupBytes,
        min: allowReferences ? 0 : 1);
    final source = _string(map['source'], 64);
    final kind = _string(map['kind'], 16);
    final rating = _string(map['rating'], 16);
    final page = _string(map['page'], 2048);
    final media = _string(map['media'], 2048);
    final r18 = map['r18'] == null ? null : _boolean(map['r18']);
    final rawPreview = map['preview'];
    final preview = rawPreview == null ? null : _string(rawPreview, 2048);
    final duration = map['duration'] == null
        ? null
        : _integer(map['duration'], 864000, min: 1);
    final pageCount = map['pageCount'] == null
        ? null
        : _integer(map['pageCount'], 10000, min: 1);
    if (!SourceId.values.any((v) => v.name == source) ||
        !MediaKind.values.any((v) => v.name == kind) ||
        !ContentRating.values.any((v) => v.name == rating) ||
        (r18 == true && rating != ContentRating.adult.name) ||
        (size == 0 && (kind != MediaKind.image.name || page.isEmpty)) ||
        _portablePage(page) != page ||
        _portableMedia(media) != media ||
        (preview != null &&
            (size != 0 ||
                preview.isEmpty ||
                _portablePreview(preview, page: page) != preview)) ||
        (duration != null && kind != MediaKind.video.name) ||
        (pageCount != null && kind != MediaKind.image.name)) {
      _invalid();
    }
    return _BackupItem(
      hash: hash,
      size: size,
      source: source,
      kind: kind,
      rating: rating,
      r18: r18,
      tags: _strings(map['tags'], 512, 512),
      author: _string(map['author'], 512),
      page: page,
      media: media,
      width: map['width'] == null ? null : _integer(map['width'], 100000),
      height: map['height'] == null ? null : _integer(map['height'], 100000),
      savedAt: _date(map['savedAt']),
      preview: preview,
      duration: duration,
      pageCount: pageCount,
    );
  }

  SavedItemsCompanion _companion(String url) => SavedItemsCompanion.insert(
        sha256: hash,
        pageUrl: page,
        source: source,
        mediaUrl: url,
        isOnlineReference: Value(isReference ? true : null),
        onlineImageUrl: Value(isReference && media.isNotEmpty ? media : null),
        onlinePreviewUrl: Value(isReference ? preview : null),
        authorName: author,
        kind: kind,
        rating: rating,
        isR18Confirmed: Value(r18),
        width: Value(width),
        height: Value(height),
        durationSeconds: Value(duration),
        pageCount: Value(pageCount),
        tags: jsonEncode(tags),
        savedAt: savedAt,
      );
}

bool _passesBackupRules(_BackupItem item, Iterable<String> denied) {
  return item.source != SourceId.hanime.name &&
      item.source != SourceId.hanimeBookmarks.name &&
      (item.source != SourceId.browser.name ||
          item.tags.any((tag) => tag.trim().isNotEmpty)) &&
      !item.tags.any((tag) => ContentRules.isBlockedByAny(tag, denied));
}

/// No arbitrary page paths, private hosts, fragments, userinfo or queries
/// are persisted. Keep only reconstructible public permalink shapes.
String _portablePage(String raw) {
  final uri = _publicUri(raw);
  if (uri == null) return '';
  final pattern = switch (uri.host) {
    'www.pixiv.net' || 'pixiv.net' => r'^/(?:en/)?artworks/([1-9][0-9]{0,17})$',
    'danbooru.donmai.us' ||
    'sakugabooru.com' ||
    'www.sakugabooru.com' =>
      r'^/posts?/([1-9][0-9]{0,17})$',
    _ => null,
  };
  return pattern != null && RegExp(pattern).hasMatch(uri.path)
      ? Uri.https(uri.host, uri.path).toString()
      : '';
}

/// Queries often carry signed CDN URLs. Only a tightly shaped public Pixiv
/// image origin is deliberately retained. Other media deduplicates by hash.
String _portableMedia(String raw) {
  final uri = _publicUri(raw);
  if (uri == null ||
      uri.host != 'i.pximg.net' ||
      Uri.https(uri.host, uri.path).toString() != raw) {
    return '';
  }
  return RegExp(
    r'^/img-original/img/[0-9]{4}(?:/[0-9]{2}){5}/[0-9]{1,18}_p[0-9]{1,6}\.(?:jpg|jpeg|png|gif|webp)$',
  ).hasMatch(uri.path)
      ? Uri.https(uri.host, uri.path).toString()
      : '';
}

/// Only retain tightly shaped public Pixiv preview URLs that match the
/// work page ID; never persist signed queries, private hosts or arbitrary URLs.
String _portablePreview(String raw, {required String page}) {
  if (raw.isEmpty) return '';
  final uri = _publicUri(raw);
  if (uri == null ||
      uri.host != 'i.pximg.net' ||
      Uri.https(uri.host, uri.path).toString() != raw ||
      reusableOnlineImageLink(raw) != raw) {
    return '';
  }
  final pixivId = _pixivWorkKey(_publicUri(page)?.toString());
  if (pixivId == null) return '';
  return _pixivPreview(raw, pixivId) ?? '';
}

Uri? _publicUri(String raw) {
  final uri = Uri.tryParse(raw);
  return uri != null &&
          uri.scheme == 'https' &&
          uri.userInfo.isEmpty &&
          uri.port == 443 &&
          !uri.hasQuery &&
          !uri.hasFragment
      ? uri
      : null;
}

Future<void> _copyOriginal(
  RandomAccessFile input,
  RandomAccessFile output,
  _BackupItem item,
) async {
  final hash = _BackupDigestSink();
  final digest = sha256.startChunkedConversion(hash);
  var remaining = item.size;
  while (remaining > 0) {
    final bytes = await input.read(
      remaining > _ioBlockBytes ? _ioBlockBytes : remaining,
    );
    if (bytes.isEmpty) _invalid('媒体文件不完整');
    remaining -= bytes.length;
    digest.add(bytes);
    await output.writeFrom(bytes);
  }
  digest.close();
  if (hash.result?.toString() != item.hash) _invalid('媒体校验失败');
}

class _BackupDigestSink implements Sink<Digest> {
  Digest? result;
  @override
  void add(Digest data) => result = data;
  @override
  void close() {}
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Never _invalid([String message = '备份数据不符合格式']) =>
    throw FormatException(message);

Map<String, Object?> _object(
  Object? value,
  Set<String> keys, {
  Set<String> optional = const {},
}) {
  if (value is! Map<String, Object?>) _invalid();
  for (final requiredKey in keys) {
    if (!value.containsKey(requiredKey)) _invalid();
  }
  for (final key in value.keys) {
    if (!keys.contains(key) && !optional.contains(key)) _invalid();
  }
  return value;
}

List<Object?> _array(Object? value, int max) {
  if (value is! List<Object?> || value.length > max) _invalid();
  return value;
}

bool _safeLabel(String value, int max) =>
    value.length <= max && !containsUnsafeLinkText(value);

String _string(Object? value, int max) {
  if (value is! String || !_safeLabel(value, max)) _invalid();
  return value;
}

List<String> _strings(Object? value, int max, int stringMax) =>
    _array(value, max).map((v) => _string(v, stringMax)).toList();

int _integer(Object? value, int max, {int min = 0}) {
  if (value is! int || value < min || value > max) _invalid();
  return value;
}

bool _boolean(Object? value) {
  if (value is! bool) _invalid();
  return value;
}

DateTime _date(Object? value) => DateTime.fromMillisecondsSinceEpoch(
      _integer(value, 4102444800000),
    );
