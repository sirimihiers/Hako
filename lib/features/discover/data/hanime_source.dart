import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:cronet_http/cronet_http.dart';
import 'package:http/http.dart' as http;

import '../../../shared/media_headers.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'booru_refresh_pager.dart';
import 'feed_source.dart';
import 'hanime_browse_options.dart';
import 'hanime_feed_cache.dart';
import 'hanime_feed_failure.dart';
import 'hanime_parser.dart';

String? _headerValue(Map<String, String> headers, String lowerName) {
  final direct = headers[lowerName];
  if (direct != null) return direct;
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == lowerName) return entry.value;
  }
  return null;
}

Future<bool> _readChallengeCheck(Stream<List<int>> stream) async {
  const maxBytes = 512 * 1024;
  final bytes = BytesBuilder(copy: false);
  final completer = Completer<bool>();
  StreamSubscription<List<int>>? sub;
  Timer? timer;
  var settled = false;

  void finish(bool result) {
    if (settled) return;
    settled = true;
    timer?.cancel();
    unawaited(sub?.cancel().catchError((Object _) {}) ?? Future<void>.value());
    if (!completer.isCompleted) completer.complete(result);
  }

  timer = Timer(const Duration(seconds: 5), () => finish(false));
  sub = stream.listen(
    (chunk) {
      final remaining = maxBytes - bytes.length;
      if (remaining <= 0) {
        finish(isHanimeChallengePage(
          utf8.decode(bytes.takeBytes(), allowMalformed: true),
        ));
        return;
      }
      if (chunk.length >= remaining) {
        bytes.add(chunk.sublist(0, remaining));
        finish(isHanimeChallengePage(
          utf8.decode(bytes.takeBytes(), allowMalformed: true),
        ));
      } else {
        bytes.add(chunk);
      }
    },
    onDone: () {
      if (settled) return;
      final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      finish(isHanimeChallengePage(text));
    },
    onError: (Object _) => finish(false),
    cancelOnError: true,
  );
  if (settled) {
    unawaited(sub.cancel().catchError((Object _) {}));
  }
  return completer.future;
}

/// 只读取公开 HTML。拒绝登录跳转、验证页与非 HTML 响应，不导入站点会话。
Future<String> _read(http.Client client, Uri url) async {
  try {
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers
          .addAll({'Accept': 'text/html', 'User-Agent': hakoBrowserUserAgent});
    final response =
        await client.send(request).timeout(const Duration(seconds: 12));
    final status = response.statusCode;
    if (status != 200) {
      if (url.path == '/watch' && (status == 404 || status == 410)) {
        await response.stream.listen(null).cancel();
        return ''; // 单条下架不影响同批其他作品。
      }
      if (status == 429) {
        await response.stream.listen(null).cancel();
        throw HanimeFeedFailure(HanimeFeedFailureKind.rateLimited,
            httpStatus: status);
      }
      if (status == 403 || status == 503 || status == 401) {
        final mitigated = _headerValue(response.headers, 'cf-mitigated')
                ?.toLowerCase()
                .contains('challenge') ==
            true;
        if (mitigated) {
          await response.stream.listen(null).cancel();
          throw HanimeFeedFailure(
            HanimeFeedFailureKind.verificationRequired,
            httpStatus: status,
          );
        }
        final type = _headerValue(response.headers, 'content-type')
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        final isReadableText = type == null ||
            type.isEmpty ||
            type == 'text/html' ||
            type == 'application/xhtml+xml' ||
            type == 'text/plain';
        if ((status == 403 || status == 503) && isReadableText) {
          final isChallenge = await _readChallengeCheck(response.stream);
          if (isChallenge) {
            throw HanimeFeedFailure(
              HanimeFeedFailureKind.verificationRequired,
              httpStatus: status,
            );
          }
        } else {
          await response.stream.listen(null).cancel();
        }
      } else {
        await response.stream.listen(null).cancel();
      }
      if (status == 403 || status == 401 || (status >= 300 && status < 400)) {
        throw HanimeFeedFailure(HanimeFeedFailureKind.accessDenied,
            httpStatus: status);
      }
      throw HanimeFeedFailure(HanimeFeedFailureKind.pageUnavailable,
          httpStatus: status);
    }
    final type =
        response.headers['content-type']?.split(';').first.trim().toLowerCase();
    if (type != null &&
        type != 'text/html' &&
        type != 'application/xhtml+xml' &&
        type != 'text/plain') {
      await response.stream.listen(null).cancel();
      throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk
        in response.stream.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > 4 * 1024 * 1024) {
        throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  } on TimeoutException {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.timeout);
  } on NetworkException catch (error) {
    // Cronet's public Dart wrapper exposes the Android error code but not the
    // Java constant.  ERROR_INTERNET_DISCONNECTED is 2 in Cronet's stable
    // NetworkException API; all other Cronet network errors are transport
    // failures (TLS/proxy/handshake), not proof that the device is offline.
    final kind = error.errorCode == 2
        ? HanimeFeedFailureKind.offline
        : HanimeFeedFailureKind.transport;
    throw HanimeFeedFailure(kind);
  } on HandshakeException {
    // HandshakeException is a TlsException subtype on Dart IO.
    throw const HanimeFeedFailure(HanimeFeedFailureKind.transport);
  } on TlsException {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.transport);
  } on SocketException {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.offline);
  } on http.ClientException {
    // Cronet can surface non-NetworkException ClientExceptions for transport
    // setup/read failures. Keep these distinct from device-offline errors.
    throw const HanimeFeedFailure(HanimeFeedFailureKind.transport);
  }
}

Future<HanimeDetail?> resolveHanimeVideo(FeedItem item,
    {http.Client? client}) async {
  final detail = await resolveHanimeVideoWithQualities(item, client: client);
  if (detail == null) return null;
  return (
    item: detail.item,
    streams: detail.streams.map((s) => s.uri).toList()
  );
}

Future<HanimeDetailWithQualities?> resolveHanimeVideoWithQualities(
  FeedItem item, {
  http.Client? client,
}) async {
  final id = hanimeVideoId(Uri.tryParse(item.pageUrl));
  if (!item.source.usesHanimePlayer ||
      id == null ||
      item.id != 'hanime:$id' ||
      !eligibleHanimeTags(item.tags)) {
    return null;
  }
  final transport = client ?? _newHanimeClient();
  try {
    final body = await _read(transport, hanimeWatchUri(id));
    final detail = parseHanimeDetailWithQualities(body, id, playback: true);
    if (detail == null) return null;
    return (
      item: detail.item.fillMissingMetadata(item),
      streams: detail.streams,
      genres: detail.genres,
    );
  } on HanimeFeedFailure catch (error) {
    throw error.atDetails();
  } finally {
    if (client == null) transport.close();
  }
}

bool _isBlockingHanimeDetailFailure(
  HanimeFeedFailureKind kind,
  int? httpStatus,
) =>
    _isSiteWideBlockingHanimeFailure(kind) ||
    (kind == HanimeFeedFailureKind.accessDenied && httpStatus == 403);

bool _isSiteWideBlockingHanimeFailure(HanimeFeedFailureKind kind) =>
    kind == HanimeFeedFailureKind.verificationRequired ||
    kind == HanimeFeedFailureKind.rateLimited;

/// Android 使用 Cronet，其他平台沿用原客户端。HTTP 403 本身无法确认拒绝原因。
http.Client _newHanimeClient() {
  if (Platform.isAndroid) {
    return CronetClient.fromCronetEngine(
      CronetEngine.build(
        cacheMode: CacheMode.memory,
        cacheMaxSize: 8 * 1024 * 1024,
        userAgent: hakoBrowserUserAgent,
      ),
      closeEngine: true,
    );
  }
  return http.Client();
}

class HanimeFeedSource extends FeedSource {
  HanimeFeedSource({
    http.Client? client,
    this.query = '',
    this.bookmarks,
    this.browseOptions,
    this.cache,
    this.detailConcurrency = 6,
    this.pageSize = 8,
    bool rotatePageOnRefresh = false,
    DateTime Function()? clock,
  })  : _client = client,
        _rotatePageOnRefresh = rotatePageOnRefresh,
        _refreshPager = rotatePageOnRefresh &&
                bookmarks == null &&
                !(browseOptions?.sort.isRanking ?? false) &&
                browseOptions?.isUnion != true
            ? BooruRefreshPager(startPage: 1, clock: clock)
            : null;

  final http.Client? _client;
  final String query;
  final List<String>? bookmarks;
  final HanimeBrowseOptions? browseOptions;
  final HanimeFeedCache? cache;
  final int detailConcurrency;
  final int pageSize;
  final bool _rotatePageOnRefresh;
  final BooruRefreshPager? _refreshPager;
  HanimeCardPage? _cards;
  int? _cardsPage;
  int _generation = 0;
  bool _disposed = false;
  final Set<_HanimeRequestToken> _activeRequests = {};
  Future<void> _unionTail = Future.value();
  final Set<http.Client> _ownedBrowseClients = {};
  final Map<
      String,
      ({
        int generation,
        Future<({HanimeDetailWithQualities? detail, bool unavailable})> future
      })> _inFlightDetails = {};
  late final List<HanimeFeedSource> _unionChildren = [
    for (final genre in browseOptions!.genres)
      HanimeFeedSource(
        client: _client,
        query: query,
        browseOptions:
            HanimeBrowseOptions(sort: browseOptions!.sort, genres: [genre]),
        cache: cache,
        detailConcurrency: min(detailConcurrency, 2),
        pageSize: min(pageSize, 2),
      ),
  ];

  /// A filter change uses a fresh feed so candidate pages cannot mix.
  HanimeFeedSource withBrowseOptions(HanimeBrowseOptions options,
          {String? queryOverride}) =>
      HanimeFeedSource(
        client: _client,
        query: queryOverride ?? query,
        bookmarks: bookmarks,
        browseOptions: options,
        cache: cache,
        detailConcurrency: detailConcurrency,
        pageSize: pageSize,
        rotatePageOnRefresh: _rotatePageOnRefresh,
      );

  bool get _isUnion => bookmarks == null && browseOptions?.isUnion == true;

  HanimeGenre get _genre =>
      bookmarks == null && browseOptions?.hasGenreFilter == true
          ? browseOptions!.genres.first
          : HanimeGenre.all;

  _HanimeRequestToken _beginRequest({bool newBrowse = false}) {
    if (newBrowse) _generation++;
    final token = _HanimeRequestToken(_generation);
    _activeRequests.add(token);
    return token;
  }

  void _endRequest(_HanimeRequestToken token) {
    _activeRequests.remove(token);
  }

  bool _isCancelled(_HanimeRequestToken token) => token.cancelled || _disposed;

  bool _isCurrent(_HanimeRequestToken token) =>
      !_isCancelled(token) && token.generation == _generation;

  @override
  void cancelActiveRequests() {
    _generation++;
    _inFlightDetails.clear();
    for (final token in _activeRequests.toList()) {
      token.cancel();
    }
    if (_isUnion) {
      for (final child in _unionChildren) {
        child.cancelActiveRequests();
      }
    }
    for (final client in _ownedBrowseClients.toList()) {
      client.close();
    }
    _ownedBrowseClients.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelActiveRequests();
  }

  void cancelBrowse() => cancelActiveRequests();

  @override
  void invalidateCache() {
    _generation++;
    _cards = null;
    _cardsPage = null;
    _inFlightDetails.clear();
    if (_isUnion) {
      for (final child in _unionChildren) {
        child.invalidateCache();
      }
    }
  }

  http.Client _openOwnedClient() {
    final client = _newHanimeClient();
    _ownedBrowseClients.add(client);
    return client;
  }

  void _closeOwnedClient(http.Client client) {
    if (_ownedBrowseClients.remove(client)) {
      client.close();
    }
  }

  @override
  SourceId get id =>
      bookmarks == null ? SourceId.hanime : SourceId.hanimeBookmarks;

  @override
  String get displayName => id.label;

  @override
  SourceCapabilities get capabilities => bookmarks == null
      ? const SourceCapabilities(
          paginationMode: SourcePaginationMode.cursor,
          supportsIncrementalCache: true,
          supportsRemoteTagSearch: true,
          trustsRemoteTagAliases: true,
          remoteSortKind: SourceRemoteSortKind.hanimeSortAndRank,
          supportsCategoryFilter: true,
          supportsImageMedia: false,
          supportsVideoMedia: true,
          usesHanimePlayer: true,
          isOnlineOnly: true,
          supportsLocalSave: false,
          supportsOnlineBookmarks: true,
          supportsPartialAvailability: true,
        )
      : const SourceCapabilities(
          paginationMode: SourcePaginationMode.pageNumber,
          supportsIncrementalCache: true,
          supportsImageMedia: false,
          supportsVideoMedia: true,
          usesHanimePlayer: true,
          isOnlineOnly: true,
          supportsLocalSave: false,
        );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (_disposed) return const FeedPage(items: []);
    final token = _beginRequest(newBrowse: cursor == null);
    if (_isUnion) {
      if (cursor == null) {
        for (final child in _unionChildren) {
          child.cancelActiveRequests();
        }
      }
      return _queueUnion(cursor, token);
    }
    final client = _client ?? _openOwnedClient();
    try {
      final pager = _refreshPager;
      final parts = (cursor ?? '1').split(':');
      final page = cursor == null && pager != null
          ? pager.resolvePage(null)
          : int.parse(parts.first);
      final offset = cursor != null && parts.length == 2
          ? int.parse(parts.last)
          : 0;
      await cache?.load();
      if (!_isCurrent(token)) return const FeedPage(items: []);
      final saved = bookmarks;
      final index = saved != null
          ? (
              cards: <HanimeCard>[
                for (final id in saved.where(isHanimeId).toSet())
                  (
                    id: id,
                    title: null,
                    rawTitle: null,
                    localizedTitle: null,
                    thumbnailUrl: null,
                    authorName: null,
                    durationSeconds: null,
                    publishedAt: null,
                    hasVerifiedPublishedAt: false,
                    publishedAtDateOnly: false,
                  ),
              ],
              more: false,
            )
          : await _cardsFor(
              client,
              page,
              token: token,
              forceRefresh: cursor == null,
            );
      if (!_isCurrent(token)) return const FeedPage(items: []);
      final cards = index.cards;
      // 候选里混有真人/2.5D/黑名单内容，继续复核直到凑够目标条数；
      // 最多消耗三批候选，避免某一页全是不可展示内容时无限拉取。
      final items = <FeedItem>[];
      final failures = <(HanimeFeedFailureKind, int?)>{};
      var cursorOffset = offset;
      final maxCandidates = pageSize * 3;
      while (cursorOffset < cards.length &&
          items.length < pageSize &&
          cursorOffset - offset < maxCandidates) {
        final batch = cards.skip(cursorOffset).take(pageSize).toList();
        if (batch.isEmpty) break;
        final verified = await _verifyCards(
          client,
          batch,
          trackUnavailable: saved == null,
          trackFailures: true,
          token: token,
        );
        items.addAll(verified.items);
        failures.addAll(verified.failures);
        if (!_isCurrent(token)) return const FeedPage(items: []);
        cursorOffset += batch.length;
        if (failures.any((f) => _isSiteWideBlockingHanimeFailure(f.$1)) ||
            (items.isEmpty &&
                failures
                    .any((f) => _isBlockingHanimeDetailFailure(f.$1, f.$2)))) {
          break;
        }
      }
      if (failures.isNotEmpty && items.isEmpty) {
        // Keep this exact cursor retryable; failed detail reads are not filtered
        // results. No candidate identifiers or raw response details are exposed.
        final kinds = failures.map((f) => f.$1).toSet();
        if (kinds.length == 1) {
          final statuses = failures.map((f) => f.$2).whereType<int>().toSet();
          throw HanimeFeedFailure(
            kinds.single,
            httpStatus:
                failures.every((f) => f.$2 != null) && statuses.length == 1
                    ? statuses.single
                    : null,
            stage: HanimeFeedStage.details,
          );
        }
        throw const HanimeFeedFailure(
          HanimeFeedFailureKind.detailsUnavailable,
          stage: HanimeFeedStage.details,
        );
      }
      // 已有结果时也必须停止后台预取，保留原游标给用户手动重试。
      final blocked =
          failures.where((f) => _isSiteWideBlockingHanimeFailure(f.$1));
      if (blocked.isNotEmpty) {
        final kind =
            blocked.any((f) => f.$1 == HanimeFeedFailureKind.rateLimited)
                ? HanimeFeedFailureKind.rateLimited
                : HanimeFeedFailureKind.verificationRequired;
        final codes =
            blocked.where((f) => f.$1 == kind).map((f) => f.$2).toSet();
        return FeedPage(
          items: items,
          availability: FeedAvailability.incomplete,
          partialFailure: HanimeFeedFailure(kind,
              httpStatus: codes.length == 1 ? codes.single : null,
              stage: HanimeFeedStage.details),
        );
      }
      final next = cursorOffset;
      final nextCursor = saved != null
          ? (next < cards.length ? '$page:$next' : null)
          : next < cards.length
              ? '$page:$next'
              : index.more
                  ? '${page + 1}'
                  : null;
      if (pager != null && saved == null && failures.isEmpty) {
        pager.recordPage(page, hasNextPage: index.more);
      }
      if (saved == null &&
          cache != null &&
          _genre == HanimeGenre.all &&
          next < cards.length &&
          _isCurrent(token)) {
        // 后台把下一批也复核进缓存，滚动续页时可以直接命中；继承父代次防止旧请求写缓存。
        unawaited(_prefetch(
          cards.skip(next).take(pageSize).toList(),
          generation: token.generation,
        ));
      }
      return FeedPage(
        items: items,
        nextCursor: nextCursor,
        availability: saved != null
            ? (failures.isNotEmpty ? FeedAvailability.incomplete : null)
            : failures.isNotEmpty
                ? FeedAvailability.incomplete
                : cards.isEmpty
                    ? FeedAvailability.upstreamEmpty
                    : FeedAvailability.candidates,
      );
    } finally {
      _endRequest(token);
      if (_client == null) _closeOwnedClient(client);
    }
  }

  Future<FeedPage> _queueUnion(String? cursor, _HanimeRequestToken token) {
    final next = _unionTail.then<FeedPage>((_) => !_isCurrent(token)
        ? const FeedPage(items: [])
        : _fetchUnion(cursor, token));
    // A refresh can replace an in-flight pagination receipt. Still serialize
    // the underlying category batches to share a single request budget.
    _unionTail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next.whenComplete(() => _endRequest(token));
  }

  /// Visit at most two categories per batch, taking turns across pagination.
  /// At most two detail calls are in flight, and only from one child at a time.
  Future<FeedPage> _fetchUnion(
    String? cursor,
    _HanimeRequestToken token,
  ) async {
    if (!_isCurrent(token)) return const FeedPage(items: []);
    const exhausted = '-';
    final children = _unionChildren;
    final decoded = cursor == null ? null : jsonDecode(cursor) as Map;
    final cursors = decoded == null
        ? List<String?>.filled(children.length, null)
        : (decoded['cursors'] as List).cast<String?>();
    final start = decoded == null ? 0 : decoded['start'] as int;
    if (cursors.length != children.length ||
        start < 0 ||
        start >= children.length) {
      throw const HanimeFeedFailure(HanimeFeedFailureKind.cursorExpired);
    }
    final next = [...cursors];
    final items = <FeedItem>[];
    FeedAvailability availability = FeedAvailability.upstreamEmpty;
    FeedSourceException? firstFailure;
    HanimeFeedFailure? blocked;
    var successful = 0;
    var visited = 0;
    var nextStart = start;
    for (var step = 0; step < children.length && visited < 2; step++) {
      if (!_isCurrent(token)) return const FeedPage(items: []);
      final i = (start + step) % children.length;
      if (cursors[i] == exhausted) continue;
      visited++;
      nextStart = (i + 1) % children.length;
      try {
        final page = await children[i].fetchPage(cursor: cursors[i]);
        if (!_isCurrent(token)) return const FeedPage(items: []);
        successful++;
        // FeedController deduplicates by ID and merges rating/tag evidence.
        // Keep duplicate receipts here so stricter evidence is not discarded.
        items.addAll(page.items);
        if (page.partialFailure case final HanimeFeedFailure failure) {
          blocked = failure;
          availability = FeedAvailability.incomplete;
          break;
        }
        final outcome = page.availability ?? FeedAvailability.candidates;
        if (outcome.index > availability.index) availability = outcome;
        next[i] = outcome == FeedAvailability.incomplete
            ? exhausted
            : page.nextCursor ?? exhausted;
      } on FeedSourceException catch (error) {
        if (!_isCurrent(token)) return const FeedPage(items: []);
        if (error is HanimeFeedFailure &&
            _isSiteWideBlockingHanimeFailure(error.hanimeKind)) {
          if (items.isEmpty) rethrow;
          blocked = error;
          availability = FeedAvailability.incomplete;
          break;
        }
        firstFailure ??= error;
        availability = FeedAvailability.incomplete;
        // Keep other categories reachable; retry failed classes on refresh
        // rather than repeatedly attempting a broken category on scroll.
        next[i] = exhausted;
      }
    }
    if (!_isCurrent(token)) return const FeedPage(items: []);
    final hasMore = next.any((value) => value != exhausted);
    if (successful == 0 && firstFailure != null && !hasMore) {
      throw firstFailure;
    }
    return FeedPage(
      items: items
        ..sort((a, b) {
          final date = b.publishedAt.compareTo(a.publishedAt);
          return date == 0 ? a.id.compareTo(b.id) : date;
        }),
      partialFailure: blocked,
      nextCursor: blocked == null && hasMore
          ? jsonEncode({'cursors': next, 'start': nextStart})
          : null,
      availability: availability,
    );
  }

  Future<HanimeCardPage> _cardsFor(
    http.Client client,
    int page, {
    required _HanimeRequestToken token,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cards != null && _cardsPage == page) return _cards!;
    final word = query.trim();
    final genre = _genre.queryValue;
    final sort = browseOptions?.sort.queryValue ??
        (word.isEmpty ? HanimeSort.latest.queryValue : null);
    final url = Uri.https(hanimeHost, '/search', {
      'page': '$page',
      if (word.isNotEmpty) 'query': word,
      if (sort != null) 'sort': sort,
      if (genre != null) 'genre': genre,
    });
    final parsed = parseHanimeCards(await _read(client, url), page);
    // 迟到或被新请求取代的响应不能覆盖当前分页状态。
    if (_isCurrent(token)) {
      _cards = parsed;
      _cardsPage = page;
    }
    return parsed;
  }

  Future<({HanimeDetailWithQualities? detail, bool unavailable})> _fetchDetail(
    http.Client client,
    String cardId, {
    required _HanimeRequestToken token,
  }) {
    final existing = _inFlightDetails[cardId];
    if (existing != null &&
        existing.generation == token.generation &&
        _isCurrent(token) &&
        !_disposed &&
        existing.generation == _generation) {
      return existing.future;
    }
    late final Future<({HanimeDetailWithQualities? detail, bool unavailable})>
        future;
    future = () async {
      final body = await _read(client, hanimeWatchUri(cardId));
      if (_disposed || token.cancelled) {
        return (detail: null, unavailable: false);
      }
      if (body.isEmpty) {
        return (detail: null, unavailable: true);
      }
      final detail = parseHanimeDetailWithQualities(
        body,
        cardId,
        requireRecognizedWatchPage: true,
      );
      return (detail: detail, unavailable: false);
    }()
        .whenComplete(() {
      final entry = _inFlightDetails[cardId];
      if (entry != null && identical(entry.future, future)) {
        _inFlightDetails.remove(cardId);
      }
    });
    _inFlightDetails[cardId] = (generation: token.generation, future: future);
    return future;
  }

  FeedItem? _cardFallbackItem(HanimeCard card) {
    final hasTitle = card.title?.trim().isNotEmpty == true;
    final hasRawTitle = card.rawTitle?.trim().isNotEmpty == true;
    final hasLocalizedTitle = card.localizedTitle?.trim().isNotEmpty == true;
    final hasAuthor = card.authorName?.trim().isNotEmpty == true;
    final hasDuration =
        card.durationSeconds != null && card.durationSeconds! > 0;
    final hasVerifiedDate =
        card.hasVerifiedPublishedAt && card.publishedAt != null;
    if (!hasTitle &&
        !hasRawTitle &&
        !hasLocalizedTitle &&
        !hasAuthor &&
        !hasDuration &&
        !hasVerifiedDate) {
      return null;
    }
    return FeedItem(
      id: 'hanime:${card.id}',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: hanimeWatchUri(card.id).toString(),
      authorName: hasAuthor ? card.authorName!.trim() : 'Hanime1',
      title: card.title,
      rawTitle: card.rawTitle,
      localizedTitle: card.localizedTitle,
      thumbnailUrl: card.thumbnailUrl,
      tags: const <String>[],
      durationSeconds: hasDuration ? card.durationSeconds : null,
      publishedAt: hasVerifiedDate
          ? card.publishedAt!
          : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      hasVerifiedPublishedAt: hasVerifiedDate,
      publishedAtDateOnly: hasVerifiedDate && card.publishedAtDateOnly,
    );
  }

  FeedItem _mergeCardMetadata(FeedItem item, HanimeCard card) =>
      item.fillMissingMetadata(_cardFallbackItem(card));

  /// 先查缓存，再按 [detailConcurrency] 并发复核；结果按卡片顺序返回。
  Future<({List<FeedItem> items, Set<(HanimeFeedFailureKind, int?)> failures})>
      _verifyCards(
    http.Client client,
    List<HanimeCard> cards, {
    bool trackUnavailable = false,
    bool trackFailures = false,
    required _HanimeRequestToken token,
  }) async {
    if (cards.isEmpty) {
      return (
        items: const <FeedItem>[],
        failures: const <(HanimeFeedFailureKind, int?)>{}
      );
    }
    final results = List<FeedItem?>.filled(cards.length, null);
    final toCache = <({FeedItem item, Iterable<String>? genres})>[];
    final failures = <(HanimeFeedFailureKind, int?)>{};
    var next = 0;
    var blocked = false;
    Future<void> worker() async {
      while (_isCurrent(token) && !blocked) {
        final index = next++;
        if (index >= cards.length) return;
        final card = cards[index];
        final cached = cache?.read('hanime:${card.id}', genre: _genre);
        if (cached != null) {
          results[index] = _mergeCardMetadata(cached, card);
          continue;
        }
        try {
          final fetched = await _fetchDetail(client, card.id, token: token);
          if (!_isCurrent(token)) return;
          if (fetched.unavailable) {
            // 404/410 indicate an unavailable watch page, not a policy rejection.
            if (trackUnavailable) {
              failures.add((HanimeFeedFailureKind.detailsUnavailable, null));
            }
            continue;
          }
          final detail = fetched.detail;
          if (detail != null) {
            final item = _mergeCardMetadata(detail.item, card);
            toCache.add((item: item, genres: detail.genres));
            if (_genre.matches(detail.genres)) {
              results[index] = item;
            }
          }
        } on HanimeFeedFailure catch (failure) {
          if (!_isCurrent(token)) return;
          if (_isSiteWideBlockingHanimeFailure(failure.hanimeKind)) {
            blocked = true;
          }
          if (trackFailures) {
            failures.add((failure.hanimeKind, failure.httpStatus));
          }
        } on Exception {
          if (!_isCurrent(token)) return;
          if (trackFailures) {
            failures.add((HanimeFeedFailureKind.detailsUnavailable, null));
          }
        }
      }
    }

    final workers = min(detailConcurrency, cards.length);
    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    // 写缓存前再次复核令牌与代次，防止被取消的迟到请求污染缓存。
    if (toCache.isNotEmpty && _isCurrent(token)) {
      unawaited(cache?.writeAll(toCache));
    }
    return (
      items: [
        for (final item in results)
          if (item != null) item
      ],
      failures: failures,
    );
  }

  Future<void> _prefetch(
    List<HanimeCard> cards, {
    required int generation,
  }) async {
    if (cards.isEmpty || _disposed || generation != _generation) return;
    final token = _HanimeRequestToken(generation);
    _activeRequests.add(token);
    final client = _client ?? _openOwnedClient();
    try {
      await _verifyCards(client, cards, token: token);
    } finally {
      _endRequest(token);
      if (_client == null) _closeOwnedClient(client);
    }
  }
}

class _HanimeRequestToken {
  _HanimeRequestToken(this.generation);

  final int generation;
  bool cancelled = false;

  void cancel() => cancelled = true;
}
