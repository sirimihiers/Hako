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
import 'feed_source.dart';
import 'hanime_browse_options.dart';
import 'hanime_feed_cache.dart';
import 'hanime_feed_failure.dart';
import 'hanime_parser.dart';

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
      await response.stream.listen(null).cancel();
      if (url.path == '/watch' && (status == 404 || status == 410)) {
        return ''; // 单条下架不影响同批其他作品。
      }
      if (status == 429) {
        throw HanimeFeedFailure(HanimeFeedFailureKind.rateLimited, httpStatus: status);
      }
      if (status == 403 || status == 401 || (status >= 300 && status < 400)) {
        throw HanimeFeedFailure(HanimeFeedFailureKind.accessDenied, httpStatus: status);
      }
      throw HanimeFeedFailure(HanimeFeedFailureKind.pageUnavailable, httpStatus: status);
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
  } on http.ClientException {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.connection);
  } on SocketException {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.connection);
  } on HandshakeException {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.connection);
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
  if (item.source != SourceId.hanime ||
      id == null ||
      item.id != 'hanime:$id' ||
      !eligibleHanimeTags(item.tags)) {
    return null;
  }
  final transport = client ?? _newHanimeClient();
  try {
    final body = await _read(transport, hanimeWatchUri(id));
    return parseHanimeDetailWithQualities(body, id, playback: true);
  } on HanimeFeedFailure catch (error) {
    final detailFailure = error.atDetails();
    throw FeedSourceException('Hanime1 ${detailFailure.displayMessage}');
  } finally {
    if (client == null) transport.close();
  }
}

/// Hanime1 由 Cloudflare 保护，dart:io 的 TLS 指纹会被直接 403。
/// Android 上改用 Cronet（Chromium 网络栈），其他平台沿用原客户端。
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
  }) : _client = client;

  final http.Client? _client;
  final String query;
  final List<String>? bookmarks;
  final HanimeBrowseOptions? browseOptions;
  final HanimeFeedCache? cache;
  final int detailConcurrency;
  final int pageSize;
  HanimeCardPage? _cards;
  int? _cardsPage;
  bool _browseCancelled = false;
  Future<void> _unionTail = Future.value();
  final Set<http.Client> _ownedBrowseClients = {};
  final Map<
      String,
      Future<({HanimeDetailWithQualities? detail, bool unavailable})>>
      _inFlightDetails = {};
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
      );

  bool get _isUnion => bookmarks == null && browseOptions?.isUnion == true;

  HanimeGenre get _genre =>
      bookmarks == null && browseOptions?.hasGenreFilter == true
          ? browseOptions!.genres.first
          : HanimeGenre.all;

  @override
  void cancelActiveRequests() {
    _browseCancelled = true;
    if (_isUnion) {
      for (final child in _unionChildren) {
        child.cancelActiveRequests();
      }
    }
    for (final client in _ownedBrowseClients) {
      client.close();
    }
    _ownedBrowseClients.clear();
  }

  void cancelBrowse() => cancelActiveRequests();

  @override
  void invalidateCache() {
    _cards = null;
    _cardsPage = null;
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
    if (_browseCancelled) return const FeedPage(items: []);
    if (_isUnion) return _queueUnion(cursor);
    final parts = (cursor ?? '1').split(':');
    final page = int.parse(parts.first);
    final offset = parts.length == 2 ? int.parse(parts.last) : 0;
    final client = _client ?? _openOwnedClient();
    try {
      await cache?.load();
      if (_browseCancelled) return const FeedPage(items: []);
      final saved = bookmarks;
      final index = saved != null
          ? (
              cards: <HanimeCard>[
                for (final id in saved.where(isHanimeId).toSet())
                  (id: id, title: null, thumbnailUrl: null, authorName: null),
              ],
              more: false,
            )
          : await _cardsFor(client, page, forceRefresh: cursor == null);
      if (_browseCancelled) return const FeedPage(items: []);
      final cards = index.cards;
      // 候选里混有真人/2.5D/黑名单内容，继续复核直到凑够目标条数；
      // 最多消耗三批候选，避免某一页全是不可展示内容时无限拉取。
      final items = <FeedItem>[];
      final failures = <HanimeFeedFailureKind>{};
      var cursorOffset = offset;
      final maxCandidates = pageSize * 3;
      while (cursorOffset < cards.length &&
          items.length < pageSize &&
          cursorOffset - offset < maxCandidates) {
        final batch = cards.skip(cursorOffset).take(pageSize).toList();
        if (batch.isEmpty) break;
        final verified =
            await _verifyCards(client, batch, trackAvailability: saved == null);
        items.addAll(verified.items);
        failures.addAll(verified.failures);
        if (_browseCancelled) return const FeedPage(items: []);
        cursorOffset += batch.length;
      }
      if (failures.isNotEmpty && items.isEmpty) {
        // Keep this exact cursor retryable; failed detail reads are not filtered
        // results. No candidate identifiers or raw response details are exposed.
        throw HanimeFeedFailure(
          failures.length == 1
              ? failures.single
              : HanimeFeedFailureKind.detailsUnavailable,
          stage: HanimeFeedStage.details,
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
      if (saved == null &&
          cache != null &&
          _genre == HanimeGenre.all &&
          next < cards.length) {
        // 后台把下一批也复核进缓存，滚动续页时可以直接命中。
        unawaited(_prefetch(cards.skip(next).take(pageSize).toList()));
      }
      return FeedPage(
        items: items,
        nextCursor: nextCursor,
        availability: saved != null
            ? null
            : failures.isNotEmpty
                ? FeedAvailability.incomplete
                : cards.isEmpty
                    ? FeedAvailability.upstreamEmpty
                    : FeedAvailability.candidates,
      );
    } finally {
      if (_client == null) _closeOwnedClient(client);
    }
  }

  Future<FeedPage> _queueUnion(String? cursor) {
    final next = _unionTail.then<FeedPage>((_) =>
        _browseCancelled ? const FeedPage(items: []) : _fetchUnion(cursor));
    // A refresh can replace an in-flight pagination receipt. Still serialize
    // the underlying category batches to share a single request budget.
    _unionTail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  /// Visit at most two categories per batch, taking turns across pagination.
  /// At most two detail calls are in flight, and only from one child at a time.
  Future<FeedPage> _fetchUnion(String? cursor) async {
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
    var successful = 0;
    var visited = 0;
    var nextStart = start;
    for (var step = 0; step < children.length && visited < 2; step++) {
      if (_browseCancelled) return const FeedPage(items: []);
      final i = (start + step) % children.length;
      if (cursors[i] == exhausted) continue;
      visited++;
      nextStart = (i + 1) % children.length;
      try {
        final page = await children[i].fetchPage(cursor: cursors[i]);
        if (_browseCancelled) return const FeedPage(items: []);
        successful++;
        // FeedController deduplicates by ID and merges rating/tag evidence.
        // Keep duplicate receipts here so stricter evidence is not discarded.
        items.addAll(page.items);
        final outcome = page.availability ?? FeedAvailability.candidates;
        if (outcome.index > availability.index) availability = outcome;
        next[i] = outcome == FeedAvailability.incomplete
            ? exhausted
            : page.nextCursor ?? exhausted;
      } on FeedSourceException catch (error) {
        if (_browseCancelled) return const FeedPage(items: []);
        firstFailure ??= error;
        availability = FeedAvailability.incomplete;
        // Keep other categories reachable; retry failed classes on refresh
        // rather than repeatedly attempting a broken category on scroll.
        next[i] = exhausted;
      }
    }
    final hasMore = next.any((value) => value != exhausted);
    if (successful == 0 && firstFailure != null && !hasMore) throw firstFailure;
    return FeedPage(
      items: items
        ..sort((a, b) {
          final date = b.publishedAt.compareTo(a.publishedAt);
          return date == 0 ? a.id.compareTo(b.id) : date;
        }),
      nextCursor:
          hasMore ? jsonEncode({'cursors': next, 'start': nextStart}) : null,
      availability: availability,
    );
  }

  Future<HanimeCardPage> _cardsFor(
    http.Client client,
    int page, {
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
    _cards = parsed;
    _cardsPage = page;
    return parsed;
  }

  Future<({HanimeDetailWithQualities? detail, bool unavailable})> _fetchDetail(
    http.Client client,
    String cardId,
  ) {
    final existing = _inFlightDetails[cardId];
    if (existing != null) return existing;
    late final Future<({HanimeDetailWithQualities? detail, bool unavailable})>
        future;
    future = () async {
      final body = await _read(client, hanimeWatchUri(cardId));
      if (_browseCancelled) {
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
    }().whenComplete(() {
      if (identical(_inFlightDetails[cardId], future)) {
        _inFlightDetails.remove(cardId);
      }
    });
    _inFlightDetails[cardId] = future;
    return future;
  }

  /// 先查缓存，再按 [detailConcurrency] 并发复核；结果按卡片顺序返回。
  Future<({List<FeedItem> items, Set<HanimeFeedFailureKind> failures})>
      _verifyCards(
    http.Client client,
    List<HanimeCard> cards, {
    bool trackAvailability = false,
  }) async {
    if (cards.isEmpty) {
      return (
        items: const <FeedItem>[],
        failures: const <HanimeFeedFailureKind>{}
      );
    }
    final results = List<FeedItem?>.filled(cards.length, null);
    final toCache = <({FeedItem item, Iterable<String>? genres})>[];
    final failures = <HanimeFeedFailureKind>{};
    var next = 0;
    Future<void> worker() async {
      while (!_browseCancelled) {
        final index = next++;
        if (index >= cards.length) return;
        final card = cards[index];
        final cached = cache?.read('hanime:${card.id}', genre: _genre);
        if (cached != null) {
          results[index] = cached;
          continue;
        }
        try {
          final fetched = await _fetchDetail(client, card.id);
          if (_browseCancelled) return;
          if (fetched.unavailable) {
            // 404/410 indicate an unavailable watch page, not a policy rejection.
            if (trackAvailability) {
              failures.add(HanimeFeedFailureKind.detailsUnavailable);
            }
            continue;
          }
          final detail = fetched.detail;
          if (detail != null) {
            toCache.add((item: detail.item, genres: detail.genres));
            if (_genre.matches(detail.genres)) {
              results[index] = detail.item;
            }
          }
        } on HanimeFeedFailure catch (failure) {
          if (trackAvailability) failures.add(failure.hanimeKind);
        } on Exception {
          if (trackAvailability) {
            failures.add(HanimeFeedFailureKind.detailsUnavailable);
          }
        }
      }
    }

    final workers = min(detailConcurrency, cards.length);
    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    if (toCache.isNotEmpty) {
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

  Future<void> _prefetch(List<HanimeCard> cards) async {
    if (cards.isEmpty || _browseCancelled) return;
    final client = _client ?? _openOwnedClient();
    try {
      await _verifyCards(client, cards);
    } finally {
      if (_client == null) _closeOwnedClient(client);
    }
  }
}
