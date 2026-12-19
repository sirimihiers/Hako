import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../model/feed_item.dart';
import 'hanime_browse_options.dart';

/// 缓存已通过标签校验的 Hanime1 条目，避免每次刷新都重拉 watch 页。
///
/// 只存元数据和标签，不存视频地址；视频地址仍然在播放时现解析。
class HanimeFeedCache {
  HanimeFeedCache({
    Future<File> Function()? resolveFile,
    DateTime Function()? now,
    this.ttl = const Duration(hours: 12),
    this.maxEntries = 500,
  })  : _resolveFile = resolveFile,
        _now = now ?? DateTime.now;

  static final shared = HanimeFeedCache(resolveFile: () async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'hanime_feed_cache.json'));
  });

  final Future<File> Function()? _resolveFile;
  final DateTime Function() _now;
  final Duration ttl;
  final int maxEntries;

  final Map<String, FeedItem> _items = {};
  final Map<String, DateTime> _savedAt = {};
  final Map<String, Set<String>?> _genres = {};
  Future<void>? _loadFuture;
  Future<void> _pendingWrite = Future.value();
  bool _loaded = false;
  int _cacheGeneration = 0;

  Future<void> load() => _loadFuture ??= _load();

  FeedItem? read(String id, {HanimeGenre genre = HanimeGenre.all}) {
    final item = _items[id];
    final saved = _savedAt[id];
    if (item == null || saved == null) return null;
    if (_now().difference(saved) > ttl) {
      _remove(id);
      return null;
    }
    final genres = _genres[id];
    if (genre != HanimeGenre.all) {
      if (genres == null || !genre.matches(genres)) return null;
    }
    // 命中时刷新 LRU 位置。
    _items.remove(id);
    _items[id] = item;
    _savedAt.remove(id);
    _savedAt[id] = saved;
    _genres.remove(id);
    _genres[id] = genres;
    return item;
  }

  Future<void> write(FeedItem item, {Iterable<String>? genres}) =>
      writeAll([(item: item, genres: genres)]);

  Future<void> writeAll(
    Iterable<({FeedItem item, Iterable<String>? genres})> entries,
  ) {
    final now = _now();
    var wroteAny = false;
    for (final entry in entries) {
      wroteAny = true;
      final item = entry.item;
      final normalizedGenres =
          entry.genres == null ? null : Set<String>.unmodifiable(entry.genres!);
      _remove(item.id);
      _items[item.id] = item;
      _savedAt[item.id] = now;
      _genres[item.id] = normalizedGenres;
    }
    if (!wroteAny) return Future.value();
    _evictOverflow();
    _pendingWrite = _pendingWrite.then((_) => _flush());
    return _pendingWrite;
  }

  void _remove(String id) {
    _items.remove(id);
    _savedAt.remove(id);
    _genres.remove(id);
  }

  void _evictOverflow() {
    while (_items.length > maxEntries && _items.isNotEmpty) {
      _remove(_items.keys.first);
    }
  }

  /// Size of the cache's sole owned disk file, or null when unmeasurable.
  Future<int?> diskBytes() async {
    final resolver = _resolveFile;
    if (resolver == null) return 0;
    try {
      final file = await resolver();
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return 0;
      return type == FileSystemEntityType.file ? await file.length() : null;
    } catch (_) {
      return null;
    }
  }

  /// Drop in-memory metadata and remove only the owned JSON file. The delete
  /// is sequenced with writes, and an older load cannot restore the old rows.
  Future<void> clearStorage() {
    _cacheGeneration++;
    _loaded = true;
    _items.clear();
    _savedAt.clear();
    _genres.clear();
    final resolver = _resolveFile;
    if (resolver == null) return Future.value();
    final deletion = _pendingWrite.then((_) async {
      final file = await resolver();
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;
      if (type != FileSystemEntityType.file) {
        throw FileSystemException('Invalid metadata cache file');
      }
      await file.delete();
    });
    // Report an explicit deletion failure without breaking future cache writes.
    _pendingWrite = deletion.catchError((Object _) {});
    return deletion;
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final cacheGeneration = _cacheGeneration;
    final resolver = _resolveFile;
    if (resolver == null) return;
    try {
      final file = await resolver();
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.file) return;
      final decoded = jsonDecode(await file.readAsString());
      if (cacheGeneration != _cacheGeneration || decoded is! Map) return;
      final rawItems = decoded['items'];
      if (rawItems is! Map) return;
      for (final entry in rawItems.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final item = _decodeItem(entry.key.toString(), value);
        final savedAt = DateTime.tryParse(value['savedAt']?.toString() ?? '');
        if (item == null || savedAt == null) continue;
        if (_now().difference(savedAt) > ttl) continue;
        final rawGenres = value['genres'];
        final genres = rawGenres is List
            ? Set<String>.unmodifiable(rawGenres.map((g) => g.toString()))
            : null;
        _remove(item.id);
        _items[item.id] = item;
        _savedAt[item.id] = savedAt;
        _genres[item.id] = genres;
      }
      _evictOverflow();
    } catch (_) {
      // 缓存损坏或读不到时按空缓存处理。
    }
  }

  Future<void> _flush() async {
    final resolver = _resolveFile;
    if (resolver == null) return;
    try {
      final file = await resolver();
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.notFound) {
        return;
      }
      await file.parent.create(recursive: true);
      final data = <String, Object?>{
        'version': 1,
        'items': {
          for (final entry in _items.entries)
            if (_savedAt[entry.key] case final saved?)
              entry.key: {
                ..._encodeItem(entry.value),
                if (_genres[entry.key] case final genres?)
                  'genres': genres.toList(growable: false),
                'savedAt': saved.toIso8601String(),
              },
        },
      };
      await file.writeAsString(jsonEncode(data), flush: true);
    } catch (_) {
      // 忽略写入异常，内存缓存仍生效。
    }
  }

  Map<String, Object?> _encodeItem(FeedItem item) => {
        'title': item.title,
        'rawTitle': item.rawTitle,
        'description': item.description,
        'localizedTitle': item.localizedTitle,
        'pageUrl': item.pageUrl,
        'authorName': item.authorName,
        'thumbnailUrl': item.thumbnailUrl,
        'tags': item.tags,
        'publishedAt': item.publishedAt.toIso8601String(),
        'hasVerifiedPublishedAt': item.hasVerifiedPublishedAt,
        'publishedAtDateOnly': item.publishedAtDateOnly,
        'durationSeconds': item.durationSeconds,
        'width': item.width,
        'height': item.height,
        'rating': item.rating.name,
        'hasExplicitAdultRating': item.hasExplicitAdultRating,
      };

  FeedItem? _decodeItem(String id, Map value) {
    final pageUrl = value['pageUrl']?.toString() ?? '';
    if (!id.startsWith('hanime:') || pageUrl.isEmpty) return null;
    final tags = value['tags'];
    final rawRating = value['rating']?.toString();
    final rating = ContentRating.values.firstWhere(
      (entry) => entry.name == rawRating,
      orElse: () => ContentRating.adult,
    );
    final parsedPublishedAt =
        DateTime.tryParse(value['publishedAt']?.toString() ?? '');
    final publishedAt = parsedPublishedAt ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final hasVerifiedPublishedAt = value['hasVerifiedPublishedAt'] == true &&
        parsedPublishedAt != null &&
        parsedPublishedAt.millisecondsSinceEpoch > 0;
    final publishedAtDateOnly =
        hasVerifiedPublishedAt && value['publishedAtDateOnly'] == true;
    final durationSeconds = parseDurationSecondsText(value['durationSeconds']);
    return FeedItem(
      id: id,
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: rating,
      mediaUrl: '',
      pageUrl: pageUrl,
      authorName: value['authorName']?.toString() ?? 'Hanime1',
      title: value['title']?.toString(),
      rawTitle: value['rawTitle']?.toString(),
      description: value['description']?.toString(),
      localizedTitle: value['localizedTitle']?.toString(),
      thumbnailUrl: value['thumbnailUrl']?.toString(),
      tags: tags is List
          ? tags.map((tag) => tag.toString()).toList(growable: false)
          : const <String>[],
      publishedAt: publishedAt,
      hasVerifiedPublishedAt: hasVerifiedPublishedAt,
      publishedAtDateOnly: publishedAtDateOnly,
      durationSeconds: durationSeconds,
      width: value['width'] is int ? value['width'] as int : null,
      height: value['height'] is int ? value['height'] as int : null,
      hasExplicitAdultRating: value['hasExplicitAdultRating'] == true,
    );
  }
}
