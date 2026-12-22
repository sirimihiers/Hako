import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../shared/reusable_links.dart';
import '../../discover/data/content_rules.dart';
import '../../discover/model/feed_item.dart';
import 'saved_database.dart';
import 'saved_rating_filter.dart'
    show SavedAccessBlockReason, matchesSavedRating, savedItemBlockReason;

export 'saved_rating_filter.dart' show SavedAccessBlockReason;
export '../../../shared/reusable_links.dart'
    show reusableOnlineImageLink, reusableOnlineWorkPage;

part 'recent_collections.dart';
part 'saved_backup.dart';
part 'saved_online_image.dart';

/// 从回收站恢复被内容安全规则或状态校验拒绝时抛出的受控异常。
class RestoreFromTrashFailure extends FormatException {
  const RestoreFromTrashFailure(this.reason, super.message);

  final SavedAccessBlockReason? reason;

  static String messageFor(SavedAccessBlockReason reason) => switch (reason) {
        SavedAccessBlockReason.loadingRules => '屏蔽规则尚未加载完成，暂不能恢复。',
        SavedAccessBlockReason.untrustedTags => '作品标签记录异常，无法确认是否允许恢复。',
        SavedAccessBlockReason.permanentBlacklist => '这条内容命中永久屏蔽规则，不能恢复。',
        SavedAccessBlockReason.customBlockedTag => '这条内容命中当前屏蔽词，解除屏蔽后可恢复。',
      };
}

enum SaveOutcome {
  /// 新保存了一条记录（仅离线保存还写入文件）。
  saved,

  /// 同一网址或同一内容已经在收藏库里，没有做任何改动。
  alreadySaved,
}

/// 本地收藏文件统计。数据库记录含回收站，空间以实际文件字节数计算。
class SavedStorageReport {
  const SavedStorageReport({
    required this.activeItemCount,
    required this.trashedItemCount,
    required this.missingMediaCount,
    required this.mediaFileCount,
    required this.thumbnailFileCount,
    required this.orphanFileCount,
    required this.mediaBytes,
    required this.thumbnailBytes,
    required this.orphanBytes,
    this.onlineReferenceCount = 0,
  });

  final int activeItemCount;
  final int trashedItemCount;
  final int missingMediaCount;
  final int mediaFileCount;
  final int thumbnailFileCount;
  final int orphanFileCount;
  final int mediaBytes;
  final int thumbnailBytes;
  final int orphanBytes;
  final int onlineReferenceCount;

  int get totalFileCount =>
      mediaFileCount + thumbnailFileCount + orphanFileCount;
  int get totalBytes => mediaBytes + thumbnailBytes + orphanBytes;
}

/// 收藏库：把内容文件按 SHA-256 写进目录，并在数据库里记一行。
class SavedRepository {
  SavedRepository({
    required this.database,
    required this.filesDirectory,
    RecentCollections? recentCollections,
  }) : recentCollections = recentCollections ?? RecentCollections();

  final RecentCollections recentCollections;

  static final _pendingByDirectory = <String, Future<void>>{};
  static final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  final SavedDatabase database;

  /// 收藏文件所在目录。放在 app 自己的数据目录里，不进系统相册。
  final Directory filesDirectory;

  /// 保存一个条目的原始字节。
  Future<SaveOutcome> save({
    required FeedItem item,
    required Uint8List bytes,
    void Function()? checkAccess,
  }) {
    return _save(
      item: item,
      hash: sha256.convert(bytes).toString(),
      bytes: bytes,
      checkAccess: checkAccess,
    );
  }

  /// 保存一个已经下载好的文件（视频）。文件会被移动进收藏目录，不会再复制一份。
  /// [hash] 是这个文件的 SHA-256，由下载时边写边算得到。
  ///
  /// 同一地址或同一内容已经在收藏库里时，不做任何改动，并删除传入的临时文件。
  /// [thumbnail] 是缩略图的图片数据，存在视频文件旁边；没有就不存。
  Future<SaveOutcome> saveFile({
    required FeedItem item,
    required File file,
    required String hash,
    Uint8List? thumbnail,
    void Function()? checkAccess,
  }) async {
    if (!_sha256Pattern.hasMatch(hash)) {
      throw ArgumentError.value(hash, 'hash', '必须是小写 SHA-256');
    }
    if (p.isWithin(_directoryKey, file.absolute.path)) {
      throw ArgumentError('待保存的临时文件必须位于收藏目录之外');
    }
    return _save(
      item: item,
      hash: hash,
      source: file,
      thumbnail: thumbnail,
      checkAccess: checkAccess,
    );
  }

  Future<SaveOutcome> _save({
    required FeedItem item,
    required String hash,
    Uint8List? bytes,
    File? source,
    Uint8List? thumbnail,
    void Function()? checkAccess,
  }) {
    return _withLibraryLock(() async {
      Directory? staging;
      final created = <File>[];
      try {
        if (await _isDuplicate(item, hash)) {
          await _discardTemp(source);
          return SaveOutcome.alreadySaved;
        }

        final mediaTarget = File(p.join(filesDirectory.path, hash));
        final thumbTarget = File('${mediaTarget.path}.thumb');
        final mediaExists = await _regularFileExists(mediaTarget);
        if (mediaExists &&
            (await sha256.bind(mediaTarget.openRead()).first).toString() !=
                hash) {
          throw FileSystemException('收藏目录中的已有文件与内容校验值不符', mediaTarget.path);
        }

        File? stagedMedia;
        File? stagedThumbnail;
        final needsThumbnail =
            thumbnail != null && !await _regularFileExists(thumbTarget);
        if ((!mediaExists && bytes != null) || needsThumbnail) {
          await tempDirectory.create(recursive: true);
          staging = await tempDirectory.createTemp('save-');
        }
        if (!mediaExists) {
          if (source != null) {
            if (!await _regularFileExists(source)) {
              throw FileSystemException('找不到待保存的临时文件', source.path);
            }
            stagedMedia = source;
          } else {
            stagedMedia = await File(p.join(staging!.path, 'media'))
                .writeAsBytes(bytes!, flush: true);
          }
        }
        if (needsThumbnail) {
          stagedThumbnail = await File(p.join(staging!.path, 'thumbnail'))
              .writeAsBytes(thumbnail, flush: true);
        }

        final outcome = await database.transaction(() async {
          if (await _isDuplicate(item, hash)) return SaveOutcome.alreadySaved;
          checkAccess?.call();
          await _publish(mediaTarget, stagedMedia, created);
          if (thumbnail != null) {
            await _publish(thumbTarget, stagedThumbnail, created);
          }
          await _insert(item, hash);
          checkAccess?.call();
          return SaveOutcome.saved;
        });
        if (!created.contains(mediaTarget)) await _discardTemp(source);
        return outcome;
      } catch (_) {
        await _rollbackFiles(hash, created);
        rethrow;
      } finally {
        await _discardTemp(staging, recursive: true);
      }
    });
  }

  String get _directoryKey => p.normalize(filesDirectory.absolute.path);

  /// 串行协调同一目录的保存、删除与检查，避免看到发布了一半的文件。
  Future<T> _withLibraryLock<T>(Future<T> Function() action) async {
    final key = _directoryKey;
    final previous = _pendingByDirectory[key];
    final completion = Completer<void>();
    _pendingByDirectory[key] = completion.future;
    await previous;
    try {
      return await action();
    } finally {
      if (_pendingByDirectory[key] == completion.future) {
        _pendingByDirectory.remove(key);
      }
      completion.complete();
    }
  }

  Future<bool> _isDuplicate(FeedItem item, String hash) async {
    return await database.findExisting(mediaUrl: item.mediaUrl, sha256: hash) !=
        null;
  }

  Future<SavedItem?> _findByHash(String hash) {
    return (database.select(database.savedItems)
          ..where((t) => t.sha256.equals(hash)))
        .getSingleOrNull();
  }

  Future<bool> _regularFileExists(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type == FileSystemEntityType.file) return true;
    throw FileSystemException('收藏文件路径不是普通文件', file.path);
  }

  Future<void> _publish(File target, File? staged, List<File> created) async {
    if (await _regularFileExists(target)) return;
    if (staged == null) {
      throw FileSystemException('找不到待落盘的文件', target.path);
    }
    await staged.rename(target.path);
    created.add(target);
  }

  Future<void> _rollbackFiles(String hash, List<File> created) async {
    if (created.isEmpty) return;
    try {
      await database.transaction(() async {
        if (await _findByHash(hash) != null) return;
        for (final file in created.reversed) {
          await _discardTemp(file);
        }
      });
    } catch (_) {
      // 无法确认文件是否仍被引用时保留文件，由只读检查报告。
    }
  }

  Future<void> _discardTemp(
    FileSystemEntity? entity, {
    bool recursive = false,
  }) async {
    try {
      await entity?.delete(recursive: recursive);
    } on FileSystemException {
      // 文件可能已移走，清理失败也不覆盖保存结果。
    }
  }

  Future<void> _insert(FeedItem item, String hash) async {
    await database.insertItem(
      SavedItemsCompanion.insert(
        sha256: hash,
        pageUrl: item.pageUrl,
        source: item.source.name,
        mediaUrl: item.mediaUrl,
        authorName: item.authorName,
        kind: item.kind.name,
        rating: item.rating.name,
        isR18Confirmed: Value(NsfwFilter.nsfwOnly.matchesItem(item)),
        width: Value(item.width),
        height: Value(item.height),
        durationSeconds: Value(
          item.kind == MediaKind.video && (item.durationSeconds ?? 0) > 0
              ? item.durationSeconds
              : null,
        ),
        pageCount: Value(
          item.kind == MediaKind.image && (item.pixivPageCount ?? 0) > 1
              ? item.pixivPageCount
              : null,
        ),
        tags: jsonEncode(item.tags),
        savedAt: DateTime.now(),
      ),
    );
  }

  /// 这个地址的内容是否已经保存过。保存视频前先查，已保存就不用再下载。
  Future<bool> isSaved(String mediaUrl) async {
    return await database.findByMediaUrl(mediaUrl) != null;
  }

  /// 一条记录对应的本地文件路径。
  String filePathOf(SavedItem item) => p.join(filesDirectory.path, item.sha256);

  /// 视频缩略图的路径，和视频文件放在一起。不一定存在。
  String thumbnailPathOf(SavedItem item) => '${filePathOf(item)}.thumb';

  /// 下载视频时用的临时目录，和收藏目录在同一个上级目录下，
  /// 这样下载完成后可以直接移动文件，不用复制。
  Directory get tempDirectory =>
      Directory(p.join(filesDirectory.parent.path, 'saved_tmp'));

  static const _staleTempPrefixes = [
    'backup-restore-',
    'backup-picker-',
    'save-',
  ];

  /// 清理 [tempDirectory] 中超过 [maxAge] 的孤立临时条目。
  ///
  /// 仅删除明确前缀的临时文件或目录，忽略单个 IO 失败，绝不触碰收藏目录。
  Future<int> cleanupStaleTempEntries({
    Duration maxAge = const Duration(hours: 6),
  }) async {
    final tempDir = tempDirectory;
    final normalizedTemp = p.normalize(tempDir.absolute.path);
    final filesKey = _directoryKey;
    if (normalizedTemp == filesKey || p.isWithin(filesKey, normalizedTemp)) {
      return 0;
    }
    final cutoff = DateTime.now().subtract(maxAge);
    var removed = 0;
    try {
      // 必须先以 followLinks: false 确认根目录本身是真实目录（绝非符号链接）。
      final rootType =
          await FileSystemEntity.type(tempDir.path, followLinks: false);
      if (rootType != FileSystemEntityType.directory) return 0;
      final resolvedTemp =
          p.normalize(await tempDir.resolveSymbolicLinks());
      if (!await tempDir.parent.exists()) return 0;
      final resolvedParent =
          p.normalize(await tempDir.parent.resolveSymbolicLinks());
      final expectedTemp =
          p.normalize(p.join(resolvedParent, p.basename(normalizedTemp)));
      if (resolvedTemp != expectedTemp) return 0;
      final resolvedFiles = await filesDirectory.exists()
          ? p.normalize(await filesDirectory.resolveSymbolicLinks())
          : filesKey;
      if (resolvedTemp == resolvedFiles ||
          p.isWithin(resolvedFiles, resolvedTemp) ||
          p.isWithin(resolvedTemp, resolvedFiles)) {
        return 0;
      }
      await for (final entity in tempDir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (!_staleTempPrefixes.any(name.startsWith)) continue;
        final normalizedEntity = p.normalize(entity.absolute.path);
        if (normalizedEntity == filesKey ||
            p.isWithin(filesKey, normalizedEntity) ||
            !p.isWithin(normalizedTemp, normalizedEntity)) {
          continue;
        }
        try {
          final type =
              await FileSystemEntity.type(entity.path, followLinks: false);
          if (type != FileSystemEntityType.file &&
              type != FileSystemEntityType.directory) {
            continue;
          }
          final resolvedEntity =
              p.normalize(await entity.resolveSymbolicLinks());
          if (resolvedEntity == resolvedFiles ||
              p.isWithin(resolvedFiles, resolvedEntity) ||
              !p.isWithin(resolvedTemp, resolvedEntity)) {
            continue;
          }
          final stat = await entity.stat();
          if (stat.modified.isAfter(cutoff)) continue;
          await entity.delete(
              recursive: type == FileSystemEntityType.directory);
          removed++;
        } on FileSystemException {
          // 单个临时条目可能已被占用或移除，忽略并继续扫描。
        }
      }
    } on FileSystemException {
      // 临时目录不可读或并发移除时不阻断收藏库正常使用。
    }
    return removed;
  }

  /// 核对收藏目录的普通文件和数据库引用。缩略图可以缺省，检查不会修改文件。
  Future<SavedStorageReport> checkStorage() {
    return _withLibraryLock(() async {
      final table = database.savedItems;
      final items = await (database.selectOnly(table)
            ..addColumns(
                [table.sha256, table.deletedAt, table.isOnlineReference]))
          .get();
      final hashes = items
          .where((item) => item.read(table.isOnlineReference) != true)
          .map((item) => item.read(table.sha256)!)
          .toSet();
      final trashed =
          items.where((item) => item.read(table.deletedAt) != null).length;
      var mediaFileCount = 0;
      var thumbnailFileCount = 0;
      var orphanFileCount = 0;
      var mediaBytes = 0;
      var thumbnailBytes = 0;
      var orphanBytes = 0;

      if (await filesDirectory.exists()) {
        await for (final entity in filesDirectory.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          final stat = await entity.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          if (hashes.contains(name)) {
            mediaFileCount++;
            mediaBytes += stat.size;
          } else if (name.endsWith('.thumb') &&
              hashes
                  .contains(name.substring(0, name.length - '.thumb'.length))) {
            thumbnailFileCount++;
            thumbnailBytes += stat.size;
          } else {
            orphanFileCount++;
            orphanBytes += stat.size;
          }
        }
      }

      return SavedStorageReport(
        activeItemCount: items.length - trashed,
        trashedItemCount: trashed,
        missingMediaCount: hashes.length - mediaFileCount,
        mediaFileCount: mediaFileCount,
        thumbnailFileCount: thumbnailFileCount,
        orphanFileCount: orphanFileCount,
        mediaBytes: mediaBytes,
        thumbnailBytes: thumbnailBytes,
        orphanBytes: orphanBytes,
        onlineReferenceCount: items.length - hashes.length,
      );
    });
  }

  Stream<List<SavedItem>> watchUncategorized() => database.watchUncategorized();

  /// 单条编辑仅记录本次新增的归属，单纯移除不影响最近使用。
  Future<void> setItemCollections(int itemId, Set<int> collectionIds) {
    final selected = collectionIds.toSet();
    return _withLibraryLock(() async {
      final added = await database.setItemCollections(itemId, selected);
      await recentCollections._record(added);
    });
  }

  /// 快捷归类和批量操作只追加，已在目标收藏夹时也算一次明确使用。
  Future<void> addItemsToCollections(Set<int> itemIds, Set<int> collectionIds) {
    if (itemIds.isEmpty || collectionIds.isEmpty) return Future.value();
    final ids = itemIds.toSet();
    final targets = collectionIds.toSet();
    return _withLibraryLock(() async {
      await database.addItemsToCollections(ids, targets);
      await recentCollections._record(targets);
    });
  }

  Future<void> moveItemsToTrash(Set<int> itemIds) {
    if (itemIds.isEmpty) return Future.value();
    final ids = itemIds.toSet();
    return _withLibraryLock(() => database.moveItemsToTrash(ids));
  }

  /// 软删除进回收站（保留本地文件，支持撤销与恢复）。
  Future<void> moveToTrash(SavedItem item) =>
      _withLibraryLock(() => database.moveToTrash(item.id));

  /// 从回收站恢复。在目录锁内重新按 ID 读取真实记录并复核内容规则。
  Future<void> restoreFromTrash(
    SavedItem item, {
    CustomBlockedTagsStore? blockedTagsStore,
    Iterable<String> blockedTags = const [],
  }) =>
      _withLibraryLock(() => database.transaction(() async {
            final row = await (database.select(database.savedItems)
                  ..where((t) => t.id.equals(item.id)))
                .getSingleOrNull();
            if (row == null) {
              throw const RestoreFromTrashFailure(null, '回收站记录已不存在，请刷新后重试。');
            }
            if (row.deletedAt == null) return;
            final reason = savedItemBlockReason(
              row,
              blockedTagsStore: blockedTagsStore,
              blockedTags: blockedTags,
            );
            if (reason != null) {
              throw RestoreFromTrashFailure(
                reason,
                RestoreFromTrashFailure.messageFor(reason),
              );
            }
            await database.restoreFromTrash(row.id);
          }));

  /// 彻底删除一条记录，并清理对应的本地媒体文件和缩略图。
  Future<void> deletePermanently(SavedItem item) =>
      _withLibraryLock(() => _deletePermanently(item));

  Future<void> _deletePermanently(SavedItem item) async {
    await database.deleteItemById(item.id);
    if (item.isOnlineReference == true) return;
    await database.transaction(() async {
      if (await _findByHash(item.sha256) != null) return;
      await _deleteIfExists(File(filePathOf(item)));
      await _deleteIfExists(File(thumbnailPathOf(item)));
    });
  }

  /// 清空回收站：彻底删除所有软删除条目及其本地文件，返回清理数量。
  Future<int> emptyTrash() {
    return _withLibraryLock(() async {
      final deleted = await database.getDeleted();
      for (final item in deleted) {
        await _deletePermanently(item);
      }
      return deleted.length;
    });
  }

  Future<void> _deleteIfExists(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }
}

/// 打开 app 自己的收藏库。数据库和收藏文件都放在 [appDataDirectory] 下面。
Future<SavedRepository> openSavedRepository(
  Directory appDataDirectory, {
  RecentCollections? recentCollections,
}) async {
  final filesDirectory =
      Directory(p.join(appDataDirectory.path, 'saved_files'));
  await filesDirectory.create(recursive: true);
  final database = SavedDatabase(
    NativeDatabase.createInBackground(
      File(p.join(appDataDirectory.path, 'saved.sqlite')),
    ),
  );
  try {
    // 立即触发底层连接与 schema 迁移，避免 createInBackground 把启动失败延迟到缓存之后。
    await database.customSelect('SELECT 1').get();
  } catch (_) {
    await database.close().catchError((Object _) {});
    rethrow;
  }
  final repository = SavedRepository(
    database: database,
    filesDirectory: filesDirectory,
    recentCollections: recentCollections ??
        RecentCollections(
            resolveFile: () async => File(
                p.join(appDataDirectory.path, RecentCollections.fileName))),
  );
  unawaited(
    repository.cleanupStaleTempEntries().then<void>(
          (_) {},
          onError: (Object _, StackTrace __) {},
        ),
  );
  return repository;
}

Future<SavedRepository>? _defaultRepository;

/// app 自己的收藏库。整个 app 只打开一次，已保存页和网页页共用同一个实例。
Future<SavedRepository> defaultSavedRepository() {
  final existing = _defaultRepository;
  if (existing != null) return existing;
  late final Future<SavedRepository> created;
  created = () async {
    final documents = await getApplicationDocumentsDirectory();
    return openSavedRepository(
      documents,
      recentCollections: RecentCollections(resolveFile: () async {
        final support = await getApplicationSupportDirectory();
        return File(p.join(support.path, RecentCollections.fileName));
      }),
    );
  }()
      .catchError((Object error, StackTrace stackTrace) {
    if (identical(_defaultRepository, created)) {
      _defaultRepository = null;
    }
    Error.throwWithStackTrace(error, stackTrace);
  });
  _defaultRepository = created;
  return created;
}
