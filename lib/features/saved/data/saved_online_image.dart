part of 'saved_repository.dart';

final _transientUrlPath = RegExp(
  r'(?:^|[/;])(?:token|secret|credential|session|signed|signature|auth[_-]?key)(?:[/=;]|$)',
  caseSensitive: false,
);

/// A saved remote URL must be reusable without queries, credentials, private
/// names or opaque session links. Never write raw signed CDN URLs to this store.
String? reusableOnlineImageLink(String? value) {
  if (value == null ||
      value.length > 2048 ||
      _unsafeText.hasMatch(value) ||
      value.contains(r'\')) {
    return null;
  }
  // Validate raw authority before Uri normalizes escapes or parses a large port.
  if (!RegExp(r'^https://[a-z0-9.-]+(?::443)?/', caseSensitive: false)
      .hasMatch(value.trim())) {
    return null;
  }
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path.isEmpty ||
      !RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$')
          .hasMatch(uri.host) ||
      !RegExp(r'[a-z]').hasMatch(uri.host.split('.').last) ||
      const {'localhost', 'local', 'lan', 'internal', 'invalid', 'onion'}
          .contains(uri.host.split('.').last)) {
    return null;
  }
  try {
    final path = Uri.decodeComponent(uri.path);
    if (_unsafeText.hasMatch(path) ||
        path.contains('%') ||
        path.contains(r'\') ||
        _credentialText.hasMatch(path) ||
        _transientUrlPath.hasMatch(path)) {
      return null;
    }
  } on FormatException {
    return null;
  }
  return uri.toString();
}

// Only the exact public work route produced by the custom Gelbooru adapter.
// Do not relax media, auth, or portable backup URL validation for this.
String? reusableOnlineWorkPage(String? value) {
  final ordinary = reusableOnlineImageLink(value);
  if (ordinary != null || value == null || value.length > 2048) return ordinary;
  final match = RegExp(
    r'^(https://[a-zA-Z0-9.-]+/index\.php)\?page=post&s=view&id=([1-9][0-9]{0,17})$',
  ).firstMatch(value);
  if (match == null) return null;
  final path = reusableOnlineImageLink(match.group(1));
  return path == null ? null : '$path?page=post&s=view&id=${match.group(2)}';
}

String _onlineReferenceKey(String hash) => 'https://reference.invalid/$hash';

String? _pixivWorkKey(String? page) {
  if (page == null) return null;
  final uri = Uri.parse(page);
  if (uri.host != 'www.pixiv.net' && uri.host != 'pixiv.net') return null;
  return RegExp(r'^/(?:[a-z]{2}/)?artworks/([1-9][0-9]{0,17})$')
      .firstMatch(uri.path)
      ?.group(1);
}

/// Only a canonical work page identifies a saved Pixiv work. A custom source
/// can have any display name, including “Pixiv”.
String? savedPixivWorkId(SavedItem item) {
  if (item.isOnlineReference != true ||
      item.kind != MediaKind.image.name ||
      item.source != SourceId.custom.name) {
    return null;
  }
  return _pixivWorkKey(reusableOnlineImageLink(item.pageUrl));
}

enum BookmarkStatus { added, existing, trashed, restored }

/// Only a successful, active receipt can be passed to the collection editor.
class BookmarkResult {
  const BookmarkResult(this.itemId, this.status);
  final int itemId;
  final BookmarkStatus status;
  bool get active => status != BookmarkStatus.trashed;
}

/// Static reasons only; never show storage exceptions, URLs or tag values.
enum BookmarkProblem {
  blocked('这条内容未通过屏蔽规则检查，不能收藏。'),
  invalid('没有可长期打开的作品地址，未收藏。'),
  restricted('作品分级已变化，不能直接恢复或归类。'),
  stale('收藏记录已变更，请重试。');

  const BookmarkProblem(this.message);
  final String message;
}

class BookmarkFailure extends FormatException {
  BookmarkFailure(this.problem) : super(problem.message);
  final BookmarkProblem problem;
}

bool _pixivCover(String url, String id) =>
    _portableMedia(url).isNotEmpty &&
    Uri.parse(url).pathSegments.last.split('.').first == '${id}_p0';

// This is display data only. A shared or mismatched thumbnail must not
// fetch media from a different work, even when not used for deduplication.
String? _pixivPreview(String? url, String id) {
  if (url == null) return null;
  final uri = Uri.parse(url);
  if (uri.host != 'i.pximg.net' ||
      !RegExp(
        r'^/(?:c/[A-Za-z0-9_-]+/)?(?:img-master|custom-thumb)/img/[0-9]{4}(?:/[0-9]{2}){5}/([1-9][0-9]{0,17})_p0_(?:master|square|custom)[0-9]{1,5}\.(?:jpg|jpeg|png|webp)$',
      ).allMatches(uri.path).any((match) => match.group(1) == id)) {
    return null;
  }
  return url;
}

/// The saved tab can be mounted offstage in an IndexedStack. Older records
/// can contain an original in the thumbnail field; don't request it implicitly.
String? savedOnlinePreviewUrl(SavedItem item) {
  if (item.isOnlineReference != true) return null;
  final preview = reusableOnlineImageLink(item.onlinePreviewUrl);
  if (preview == null ||
      preview == reusableOnlineImageLink(item.onlineImageUrl) ||
      preview == reusableOnlineImageLink(item.mediaUrl)) {
    return null;
  }
  final id = _pixivWorkKey(reusableOnlineImageLink(item.pageUrl));
  if (id != null) return _pixivPreview(preview, id);
  return _portableMedia(preview).isEmpty ? preview : null;
}

extension SavedOnlineImages on SavedRepository {
  /// Cold saves do not resolve or guess an original URL. Query only plausible
  /// local covers and require the stored work page AND the actual p0 filename.
  Future<SavedItem?> _offlinePixivCover(String id) async {
    final rows = await (database.select(database.savedItems)
          ..where((row) =>
              row.kind.equals(MediaKind.image.name) &
              row.mediaUrl
                  .like('https://i.pximg.net/img-original/img/%/${id}_p0.%'))
          ..orderBy([
            (row) => OrderingTerm.asc(row.deletedAt),
            (row) => OrderingTerm.desc(row.id)
          ]))
        .get();
    for (final row in rows) {
      if (row.isOnlineReference != true &&
          _pixivWorkKey(reusableOnlineImageLink(row.pageUrl)) == id &&
          _pixivCover(row.mediaUrl, id)) {
        return row;
      }
    }
    return null;
  }

  /// Save a reference only. No HTTP client, byte reads or media file creation.
  Future<BookmarkResult> bookmarkImage(
    FeedItem item, {
    String? knownOriginalUrl,
    bool Function()? canAccess,
    Iterable<String> blockedTags = const [],
    Iterable<String> Function()? currentBlockedTags,
    Iterable<String> Function()? currentTags,
    int? restoreItemId,
  }) {
    // Preserve the union used by the live safety checks, including tag
    // translations learned through another channel while the sheet was open.
    Set<String> checkAccess([SavedItem? row, Set<String>? written]) {
      final evidence = {...item.tags, ...?currentTags?.call()};
      final denied = [...blockedTags, ...?currentBlockedTags?.call()];
      bool blocked(String tag) => ContentRules.isBlockedByAny(tag, denied);
      if (item.kind != MediaKind.image ||
          item.source == SourceId.hanime ||
          item.source == SourceId.hanimeBookmarks ||
          evidence.any(blocked) ||
          canAccess?.call() == false) {
        throw BookmarkFailure(BookmarkProblem.blocked);
      }
      if (written != null && !written.containsAll(evidence)) {
        throw BookmarkFailure(BookmarkProblem.stale);
      }
      if (row == null) return evidence;
      // A prior offline copy or backup can carry tags not in today's feed.
      Object? tags;
      try {
        tags = jsonDecode(row.tags);
      } on FormatException {
        throw BookmarkFailure(BookmarkProblem.blocked);
      }
      if (row.kind != MediaKind.image.name ||
          row.source == SourceId.hanime.name ||
          row.source == SourceId.hanimeBookmarks.name ||
          tags is! List ||
          tags.any((tag) => tag is! String || blocked(tag))) {
        throw BookmarkFailure(BookmarkProblem.blocked);
      }
      final prior = ContentRating.values.asNameMap()[row.rating];
      if (prior == null || prior.index < item.rating.index) {
        throw BookmarkFailure(BookmarkProblem.restricted);
      }
      return {...tags.cast<String>(), ...evidence};
    }

    return _withLibraryLock(() async {
      checkAccess();
      final page = item.source == SourceId.custom
          ? reusableOnlineWorkPage(item.pageUrl)
          : reusableOnlineImageLink(item.pageUrl);
      final pixivId = _pixivWorkKey(page);
      if ((pixivId != null || item.id.startsWith('pixiv:')) &&
          (pixivId == null ||
              item.source != SourceId.custom ||
              item.id != 'pixiv:$pixivId')) {
        // A custom display name or foreign adapter must not alias a real work.
        throw BookmarkFailure(BookmarkProblem.invalid);
      }
      final media = reusableOnlineImageLink(item.mediaUrl);
      var original = reusableOnlineImageLink(knownOriginalUrl) ?? media;
      var preview = reusableOnlineImageLink(item.thumbnailUrl);
      if (pixivId != null) {
        for (final url in {original, media}.whereType<String>()) {
          final uri = Uri.parse(url);
          if (uri.host == 'i.pximg.net' &&
              uri.path.startsWith('/img-original/') &&
              !_pixivCover(url, pixivId)) {
            throw BookmarkFailure(BookmarkProblem.invalid);
          }
        }
        if (original == null || !_pixivCover(original, pixivId)) {
          // A master image is a preview, never a file identity.
          preview = _pixivPreview(preview, pixivId) ??
              _pixivPreview(original, pixivId);
          original = null;
        } else {
          preview = _pixivPreview(preview, pixivId);
        }
      }
      if (preview == original || (pixivId == null && preview == media)) {
        preview = null;
      }
      if (page == null && original == null) {
        throw BookmarkFailure(BookmarkProblem.invalid);
      }
      final stablePage =
          pixivId == null ? page : 'https://www.pixiv.net/artworks/$pixivId';
      final identity = pixivId != null
          ? 'pixiv:$pixivId'
          : original == null
              ? 'page:$stablePage'
              : 'media:$original';
      final key = sha256
          .convert(utf8.encode('hako:image-reference:v1:$identity'))
          .toString();
      return database.transaction(() async {
        var row = await _findByHash(key);
        // Do not treat a shared thumbnail (or a multi-file page) as proof
        // of an offline copy. Pixiv requires the actual local cover.
        if (row == null && pixivId != null) {
          row = await _offlinePixivCover(pixivId);
        } else if (row == null && original != null) {
          row = await database.findByMediaUrl(original);
        }
        if (restoreItemId != null && row?.id != restoreItemId) {
          // Re-run identity resolution after confirmation, not a blind restore
          // or a fresh insert if this row was deleted in the meantime.
          throw BookmarkFailure(BookmarkProblem.stale);
        }
        final evidence = checkAccess(row);
        if (row != null) {
          if (row.deletedAt == null) {
            return BookmarkResult(row.id, BookmarkStatus.existing);
          }
          if (restoreItemId == null) {
            return BookmarkResult(row.id, BookmarkStatus.trashed);
          }
          // Keep the exact ID, local file and memberships. Never promote a
          // legacy or ambiguous rating into a confirmed explicit rating.
          final restoredId = row.id;
          final confirmed = matchesSavedRating(row, NsfwFilter.nsfwOnly);
          final updated = await (database.update(database.savedItems)
                ..where((entry) =>
                    entry.id.equals(restoredId) & entry.deletedAt.isNotNull()))
              .write(SavedItemsCompanion(
            deletedAt: const Value(null),
            tags: Value(jsonEncode(evidence.toList())),
            isR18Confirmed: Value(confirmed &&
                item.pixivXRestrict != 2 &&
                !evidence.any(ContentRules.isR18GTag)),
            pageCount: (item.pixivPageCount ?? 0) > 1
                ? Value(item.pixivPageCount)
                : const Value.absent(),
          ));
          if (updated != 1) throw BookmarkFailure(BookmarkProblem.stale);
          checkAccess(row, evidence);
          return BookmarkResult(row.id, BookmarkStatus.restored);
        }
        final id = await database.insertItem(SavedItemsCompanion.insert(
          sha256: key,
          pageUrl: stablePage ?? '',
          source: item.source.name,
          mediaUrl: _onlineReferenceKey(key),
          authorName: item.displayAuthorName,
          kind: MediaKind.image.name,
          rating: item.rating.name,
          isR18Confirmed:
              Value(NsfwFilter.nsfwOnly.matchesItem(item, tags: evidence)),
          isOnlineReference: const Value(true),
          onlineImageUrl: Value(original),
          onlinePreviewUrl: Value(preview),
          width: Value(item.width),
          height: Value(item.height),
          pageCount: Value(
            (item.pixivPageCount ?? 0) > 1 ? item.pixivPageCount : null,
          ),
          tags: jsonEncode(evidence.toList()),
          savedAt: DateTime.now(),
        ));
        // A rule change while SQLite was writing must abort this transaction.
        checkAccess(null, evidence);
        return BookmarkResult(id, BookmarkStatus.added);
      });
    });
  }
}
