import 'dart:async';

import 'package:flutter/foundation.dart';

import 'data/content_rules.dart';
import 'data/feed_source.dart';
import 'data/feed_diagnostic_log.dart';
import 'data/online_feed_nsfw.dart';
import 'model/feed_item.dart';
import 'model/source_capabilities.dart';
import 'source_request_queue.dart';

/// 合并多个频道的结果，并独立跟踪各频道的请求、分页和错误。
class FeedController extends ChangeNotifier {
  FeedController({
    required List<FeedSource> sources,
    this.rules = const ContentRules(),
    bool preserveSingleSourceOrder = false,
    this.onDispose,
    this.diagnosticLog,
    this.diagnosticContext = FeedDiagnosticContext.discover,
    this.diagnosticFilter,
    CustomBlockedTagsStore? customBlockedTagsStore,
    SourceRequestQueue? requestQueue,
  })  : preserveSingleSourceOrder = preserveSingleSourceOrder ||
            (sources.length == 1 &&
                sources.single.capabilities.requiresSourceOrder),
        sources = List.unmodifiable(sources),
        _requestQueue = requestQueue ?? SourceRequestQueue(),
        _customBlockedTagsStore = customBlockedTagsStore {
    for (final source in sources) {
      _feeds.putIfAbsent(source.key, () => _SourceFeed(source));
    }
    contentBlockPreferences.addListener(notifyListeners);
    _customBlockedTagsStore?.addListener(notifyListeners);
    unawaited(_customBlockedTagsStore?.load());
  }

  final SourceRequestQueue _requestQueue;
  final List<FeedSource> sources;
  final ContentRules rules;
  final bool preserveSingleSourceOrder;
  final VoidCallback? onDispose;
  final FeedDiagnosticLog? diagnosticLog;
  final FeedDiagnosticContext diagnosticContext;
  final NsfwFilter Function()? diagnosticFilter;
  bool get _preserveSourceOrder =>
      preserveSingleSourceOrder && sources.length == 1;
  final CustomBlockedTagsStore? _customBlockedTagsStore;
  final Map<String, _SourceFeed> _feeds = {};
  final Map<String, Set<String>> _sourceKeysByItemId = {};
  final Map<String, Map<String, String>> _tagsByItemId = {};
  final Map<String, _RatingEvidence> _ratingsByItemId = {};
  final Set<String> _permanentlyBlockedItemIds = {};
  List<FeedItem> _mergedItems = const [];
  Future<void>? _refreshing;
  _StagedRefresh? _stagedRefresh;
  // A fresh review may tighten protection even while its display is pending.
  // Keep the evidence across cancellation until an authoritative replacement.
  final Map<String, Map<String, String>> _stagedTags = {};
  final Map<String, _RatingEvidence> _stagedRatings = {};
  int _nextArrival = 0;
  bool _disposed = false;

  /// 默认安全列表（隐藏成人内容，保留通过屏蔽规则的全年龄和敏感条目）。
  List<FeedItem> get items => itemsFor(NsfwFilter.sfwOnly);

  /// 所有通过屏蔽规则的条目（含成人内容）。
  List<FeedItem> get allAllowedItems => List.unmodifiable(
        _mergedItems.map(_withStagedRating).where(_allowsDisplay),
      );

  /// 同一作品在已加载频道中的标签并集。
  ///
  /// Pixiv 关注流通常只有原文标签，而全站标签搜索会附带译名。
  /// 全局去重保留先到记录，筛选与安全规则都使用标签并集。
  List<String> tagsFor(FeedItem item) => List.unmodifiable(_matchTagsFor(item));

  Iterable<String> _matchTagsFor(FeedItem item) =>
      _tagsByItemId[item.id]?.values ?? item.tags;

  Iterable<String> _safetyTagsFor(FeedItem item) sync* {
    yield* _matchTagsFor(item);
    yield* _stagedTags[item.id]?.values ?? const [];
  }

  FeedItem _withStagedRating(FeedItem item) {
    final staged = _stagedRatings[item.id];
    if (staged == null) return item;
    return (_RatingEvidence()
          ..mergeItem(item)
          ..merge(staged))
        .applyTo(item);
  }

  /// 详情打开后来源或屏蔽设置也可能变化，执行保存前重新检查黑名单。
  bool canAccessItem(
    FeedItem item, {
    Iterable<String> additionalTags = const [],
  }) {
    if (_customBlockedTagsStore?.loaded == false ||
        _permanentlyBlockedItemIds.contains(item.id)) {
      return false;
    }
    if (item.pluginAccess != null && !item.pluginAccess!.active) {
      return false;
    }
    return !_safetyTagsFor(item).any(_isBlockedTag) &&
        !item.tags.any(_isBlockedTag) &&
        !additionalTags.any(_isBlockedTag);
  }

  bool _isBlockedTag(String tag) =>
      rules.isBlocked(tag) ||
      (_customBlockedTagsStore?.blocksTag(tag) ?? false);

  /// 供榜内元标签与排除条件复核，不允许暂存证据使旧作品提前命中新条件。
  ({FeedItem published, Iterable<String> reviewedTags})? pendingReviewFor(
      FeedItem item) {
    if (!_stagedRatings.containsKey(item.id)) return null;
    final published = _ratingsByItemId[item.id];
    if (published == null) return null;
    return (
      published: published.applyTo(item),
      reviewedTags: _safetyTagsFor(item)
    );
  }

  /// 已经打开的作品详情可读取此时已知的最严格分级。
  FeedItem itemWithCurrentRating(FeedItem item) =>
      _withStagedRating(_withPublishedRating(item));

  FeedItem _withPublishedRating(FeedItem item) {
    final current = _ratingsByItemId[item.id];
    if (current == null) return item;
    final evidence = _RatingEvidence()
      ..merge(current)
      ..mergeItem(item);
    return evidence.applyTo(item);
  }

  bool _matchesDisplayFilter(
    FeedItem item,
    NsfwFilter filter, {
    Iterable<String> additionalTags = const [],
  }) {
    final publishedTags = additionalTags.isEmpty
        ? _matchTagsFor(item)
        : [..._matchTagsFor(item), ...additionalTags];
    if (_stagedRatings[item.id] == null) {
      return contentBlockPreferences.value.allows(item, tags: publishedTags) &&
          matchesOnlineFeedNsfw(filter, item, tags: publishedTags);
    }
    final current = _withStagedRating(item);
    final tags = [..._safetyTagsFor(item), ...additionalTags];
    // A pending review can withdraw visibility, never grant it early.
    // 详情页可能传回已经叠加暂存分级的 item，发布态必须从原始证据恢复。
    final published = _ratingsByItemId[item.id]?.applyTo(item) ?? item;
    return matchesOnlineFeedNsfw(filter, published, tags: publishedTags) &&
        contentBlockPreferences.value.allows(published, tags: publishedTags) &&
        contentBlockPreferences.value.allows(current, tags: tags) &&
        matchesOnlineFeedNsfw(filter, current, tags: tags);
  }

  bool canDisplayItem(
    FeedItem item,
    NsfwFilter filter, {
    Iterable<String> additionalTags = const [],
  }) {
    if (!canAccessItem(item, additionalTags: additionalTags)) return false;
    return _matchesDisplayFilter(
      _withPublishedRating(item),
      filter,
      additionalTags: additionalTags,
    );
  }

  bool _allowsDisplay(FeedItem item) =>
      canAccessItem(item) &&
      contentBlockPreferences.value.allows(item, tags: _safetyTagsFor(item));

  /// 按当前 NSFW 筛选模式返回可见条目。
  List<FeedItem> itemsFor(NsfwFilter filter) => List.unmodifiable(
        _mergedItems
            .where((item) =>
                canAccessItem(item) && _matchesDisplayFilter(item, filter))
            .map(_withStagedRating),
      );

  /// 按指定的 [FeedSource.key] 集合返回各频道自己的条目。
  List<FeedItem> itemsForSourceKeys(
    Set<String> sourceKeys,
    NsfwFilter filter, {
    bool preserveOrder = false,
  }) {
    final seen = <String>{};
    final collected = <FeedItem>[];
    for (final key in sourceKeys) {
      final sourceItems = _feeds[key]?.items.values;
      if (sourceItems == null) continue;
      for (final record in sourceItems) {
        final item = _withStagedRating(record.displayItem);
        if (canAccessItem(item) &&
            _matchesDisplayFilter(record.displayItem, filter) &&
            seen.add(item.id)) {
          collected.add(item);
        }
      }
    }
    final singleRank = sourceKeys.length == 1 &&
        _feeds[sourceKeys.single]?.source.capabilities.requiresSourceOrder ==
            true;
    if (!preserveOrder && !singleRank && !_preserveSourceOrder) {
      collected.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    }
    return List.unmodifiable(collected);
  }

  /// 返回当前保有该作品的所有 [FeedSource.key]。
  Set<String> sourceKeysForItem(String itemId) =>
      Set.unmodifiable(_sourceKeysByItemId[itemId] ?? const <String>{});

  bool get isLoading => _feeds.values.any((feed) => feed.active != null);

  FeedAvailability? availabilityForSource(String key) =>
      _feeds[key]?.availability;

  bool isSourceLoading(String key) => _feeds[key]?.active != null;

  SourceStatus statusForSource(String key) {
    final feed = _feeds[key];
    if (feed == null) {
      return SourceStatus(sourceKey: key, health: SourceHealthStatus.idle);
    }
    final loading = feed.active != null;
    final failure = feed.failure;
    final itemCount = feed.items.length;
    final hasMore = _canLoadMore(feed);
    if (loading) {
      return SourceStatus(
        sourceKey: key,
        health: SourceHealthStatus.loading,
        isLoading: true,
        hasMore: hasMore,
        itemCount: itemCount,
        failureKind: failure?.error.kind,
        httpStatus: failure?.error.httpStatus,
        errorMessage: failure?.error.message,
        retryable: failure?.error.isRetryable ?? true,
      );
    }
    if (failure != null) {
      return SourceStatus(
        sourceKey: key,
        health: failure.error.healthStatus,
        hasMore: hasMore,
        itemCount: itemCount,
        failureKind: failure.error.kind,
        httpStatus: failure.error.httpStatus,
        errorMessage: failure.error.message,
        retryable: failure.error.isRetryable,
      );
    }
    if (feed.availability == FeedAvailability.incomplete) {
      return SourceStatus(
        sourceKey: key,
        health: SourceHealthStatus.degraded,
        hasMore: hasMore,
        itemCount: itemCount,
      );
    }
    if (feed.hasLoaded) {
      return SourceStatus(
        sourceKey: key,
        health: SourceHealthStatus.healthy,
        hasMore: hasMore,
        itemCount: itemCount,
      );
    }
    return SourceStatus(
      sourceKey: key,
      health: SourceHealthStatus.idle,
      hasMore: hasMore,
      itemCount: itemCount,
    );
  }

  Map<String, FeedSourceException> get errors => Map.unmodifiable({
        for (final entry in _feeds.entries)
          if (entry.value.failure case final failure?) entry.key: failure.error,
      });

  /// 失败的频道由 [retrySource] 单独恢复，其他频道可继续翻页。
  bool get hasMore => hasMoreForSources();

  bool hasMoreForSources([Set<String>? sourceKeys]) =>
      _stagedRefresh == null &&
      _feeds.entries.any((entry) =>
          (sourceKeys == null || sourceKeys.contains(entry.key)) &&
          _canLoadMore(entry.value));

  /// A staged refresh temporarily owns the source cursors. In particular,
  /// a Hanime first page can advance/reset the adapter's internal union session.
  bool get hasStagedRefresh => _stagedRefresh != null;

  bool get hasStagedRefreshPages => _stagedRefresh?.pages.isNotEmpty ?? false;

  bool stagedContainsNewItem(
    NsfwFilter filter,
    bool Function(FeedSource source, FeedItem item) matches,
  ) {
    final batch = _stagedRefresh;
    if (batch == null || !batch.finished) return false;
    return batch.pages.entries.any((entry) => entry.value.items.any(
          (item) =>
              !_sourceKeysByItemId.containsKey(item.id) &&
              canDisplayItem(item, filter) &&
              matches(entry.key.source, item),
        ));
  }

  /// Discover alone uses this path. Wait for older pagination requests rather
  /// than overlapping requests on stateful adapters. The first pages are
  /// fetched in parallel, but only a subsequent commit publishes them together.
  Future<void> stageRefresh() async {
    if (_disposed || _stagedRefresh != null) return;
    final batch = _stagedRefresh = _StagedRefresh();
    final previousRequests = [
      for (final feed in _feeds.values)
        if (feed.active case final active?) active.completion.future,
    ];
    if (previousRequests.isNotEmpty) await Future.wait(previousRequests);
    if (_disposed || _stagedRefresh != batch) return;
    await _loadPages(
      {for (final feed in _feeds.values) feed: null},
      batch: batch,
    );
    if (!_disposed && _stagedRefresh == batch) batch.finished = true;
  }

  void applyStagedRefresh() {
    final batch = _stagedRefresh;
    if (_disposed || batch == null || !batch.finished) return;
    _stagedRefresh = null;
    for (final entry in batch.pages.entries) {
      _acceptPage(entry.key, entry.value, cursor: null);
    }
    for (final entry in batch.failures.entries) {
      entry.key.failure = entry.value;
    }
    _rebuildMergedItems();
    notifyListeners();
  }

  void discardStagedRefresh() {
    final batch = _stagedRefresh;
    if (_disposed || batch == null) return;
    _stagedRefresh = null;
    for (final feed in batch.started) {
      if (feed.active?.batch == batch) {
        final active = feed.active;
        feed.active = null;
        active?.scheduled?.cancel();
      }
      // A canceled replacement may have changed opaque source cursor state.
      // The existing cards remain valid; another first-page fetch gets a fresh cursor.
      feed.nextCursor = null;
      feed.failure = null;
    }
    notifyListeners();
  }

  void _recordStagedReview(_SourceFeed feed, FeedPage page) {
    for (final item in page.items) {
      final review = feed.pending.putIfAbsent(item.id, _Review.new);
      _mergeTags(review.tags, item.tags);
      review.ratings.mergeItem(item);
      if (item.tags.any(ContentRules.isBlockedTag)) {
        _permanentlyBlockedItemIds.add(item.id);
      }
    }
    _mergeDetached(feed.pending, page.detachedEvidence);
    _rebuildPendingReviews();
  }

  void _mergeDetached(
      Map<String, _Review> target, List<FeedSafetyEvidence> rows) {
    for (final row in rows) {
      final review = target.putIfAbsent(row.itemId, _Review.new);
      _mergeTags(review.tags, row.tags);
      review.ratings._merge(row.rating, null, row.hasExplicitAdultRating);
      if (row.tags.any(ContentRules.isBlockedTag)) {
        _permanentlyBlockedItemIds.add(row.itemId);
      }
    }
  }

  // 待应用的证据可以立即收紧保护。取消或局部失败不撤销已经看到的证据；
  // 仅同一来源成功替换第一页时清理，避免其他频道的成功错清失败源。
  void _rebuildPendingReviews() {
    _stagedTags.clear();
    _stagedRatings.clear();
    for (final feed in _feeds.values) {
      for (final entry in feed.pending.entries) {
        _mergeTags(_stagedTags.putIfAbsent(entry.key, () => {}),
            entry.value.tags.values);
        _stagedRatings
            .putIfAbsent(entry.key, _RatingEvidence.new)
            .merge(entry.value.ratings);
      }
    }
  }

  bool _canLoadMore(_SourceFeed feed) =>
      feed.nextCursor != null && feed.failure == null;

  /// 所有来源都缺少配置（或者没有来源），界面应引导用户去配置。
  bool get needsConfiguration => _feeds.values.every(
        (feed) => feed.failure?.error.notConfigured ?? false,
      );

  /// 返回控制器当前合并后的作品记录（含跨页/跨频道收紧后的原图与插件下载许可）；
  /// 若许可未收紧或当前未收录该 ID，则原样返回 [item]。
  FeedItem itemWithCurrentAccess(FeedItem item) {
    var verifiedOriginal = item.hasVerifiedOriginal;
    var access = item.pluginAccess;
    for (final feed in _feeds.values) {
      final record = feed.items[item.id];
      if (record == null) continue;
      final current = record.displayItem;
      verifiedOriginal = verifiedOriginal && current.hasVerifiedOriginal;
      access = FeedItem.tightenPluginAccess(
        access,
        current.pluginAccess,
        allowSave: verifiedOriginal,
        allowBookmark: item.rating == ContentRating.general &&
            current.rating == ContentRating.general,
      );
    }
    return item.withRestrictedAccess(
      hasVerifiedOriginal: verifiedOriginal,
      pluginAccess: access,
    );
  }

  /// 刷新各频道的第一页。各频道成功后才替换自己的旧内容。
  Future<void> refresh() {
    if (_disposed || _stagedRefresh != null) return Future.value();
    if (_refreshing case final active?) return active;

    final completion = Completer<void>();
    _refreshing = completion.future;
    completion.complete(
      _loadPages({for (final feed in _feeds.values) feed: null})
          .whenComplete(() => _refreshing = null),
    );
    return completion.future;
  }

  /// 加载还有下一页的频道，频道结果独立发布。
  Future<void> loadMore() => loadMoreForSources();

  Future<void> loadMoreForSources([Set<String>? sourceKeys]) => _loadPages({
        for (final entry in _feeds.entries)
          if (_stagedRefresh == null &&
              (sourceKeys == null || sourceKeys.contains(entry.key)) &&
              _canLoadMore(entry.value) &&
              (entry.value.active == null ||
                  entry.value.active?.cursor != null))
            entry.value: entry.value.nextCursor,
      });

  /// 仅重试指定频道失败的请求，保留刷新或翻页的原意。
  Future<void> retrySource(String key) {
    final feed = _feeds[key];
    final failure = feed?.failure;
    if (_stagedRefresh != null || feed == null || failure == null) {
      return Future.value();
    }
    if (feed.active case final active?) return active.completion.future;
    return _loadPages({feed: failure.cursor}, retry: true);
  }

  Future<void> _loadPages(
    Map<_SourceFeed, String?> requestedCursors, {
    _StagedRefresh? batch,
    bool retry = false,
  }) async {
    if (_disposed) return;
    final started = <_SourceFeed, _PageRequest>{};
    final pending = <Future<void>>[];
    for (final entry in requestedCursors.entries) {
      final feed = entry.key;
      final cursor = entry.value;
      final active = feed.active;
      if (active != null && active.cursor == cursor) {
        pending.add(active.completion.future);
        continue;
      }
      active?.scheduled?.cancel();
      final request = _PageRequest(cursor, batch);
      batch?.started.add(feed);
      feed.active = request;
      started[feed] = request;
      pending.add(request.completion.future);
    }
    if (started.isNotEmpty) {
      notifyListeners();
      for (final entry in started.entries) {
        unawaited(_loadSource(entry.key, entry.value, retry: retry));
      }
    }
    await Future.wait(pending);
  }

  Future<void> _loadSource(_SourceFeed feed, _PageRequest request, {required bool retry}) async {
    final stopwatch = diagnosticLog == null ? null : (Stopwatch()..start());
    final operation = '${diagnosticContext.label} · ${retry ? '重试' : request.cursor == null ? '第一页' : '下一页'}';
    void record(String status,
        {int? count, int? code, bool failure = false, FeedDiagnosticLevel? level}) {
      if (stopwatch == null) return;
      diagnosticLog!.add(FeedDiagnosticEntry(
        time: DateTime.now(),
        sourceLabel: FeedDiagnosticLog.sourceName(feed.source),
        operation: operation,
        statusLabel: status,
        elapsedMs: stopwatch.elapsedMilliseconds,
        itemCount: count,
        httpStatus: code != null && code >= 100 && code <= 599 ? code : null,
        isFailure: failure,
        level: level,
      ));
    }
    try {
      if (_disposed || feed.active != request) return;
      final scheduled = request.scheduled = _requestQueue.schedule(
        feed.source.requestSiteKey,
        () => feed.source.fetchPage(cursor: request.cursor),
        abort: feed.source.cancelActiveRequests,
      );
      final page = await scheduled.result;
      if (_disposed || feed.active != request) return;
      final batch = request.batch;
      if (batch != null) {
        if (_stagedRefresh != batch) return;
        batch.pages[feed] = page;
        _recordStagedReview(feed, page);
      } else {
        _acceptPage(feed, page, cursor: request.cursor);
        _rebuildMergedItems();
      }
      if (page.partialFailure case final failure?) {
        record(FeedDiagnosticLog.failureLabel(failure),
            code: failure.httpStatus, count: page.items.length, failure: true);
      } else if (diagnosticLog != null) {
        final filter = diagnosticFilter?.call() ?? NsfwFilter.sfwOnly;
        final status = switch (page.availability) {
          FeedAvailability.incomplete => '仅获得部分结果',
          FeedAvailability.upstreamEmpty when page.items.isEmpty => '站点返回空列表',
          FeedAvailability.candidates when page.items.isEmpty => '有候选，但本页没有可展示作品',
          _ when page.items.isEmpty => '本页没有返回可用作品',
          _ when !page.items.any((item) => canDisplayItem(
              item, filter, additionalTags: item.tags)) => '本页作品被内容分级或屏蔽规则过滤',
          _ => '已取得结果',
        };
        final warning = page.availability == FeedAvailability.incomplete ||
            (page.items.isEmpty &&
                page.availability != FeedAvailability.upstreamEmpty);
        record(status,
            count: page.items.length,
            level: warning ? FeedDiagnosticLevel.warning : null);
      }
    } on SourceRequestCancelled {
      // Cancelation is not a site failure.
    } catch (error) {
      if (_disposed || feed.active != request) return;
      final failure = _SourceFailure(
        request.cursor,
        error is FeedSourceException
            ? error
            : FeedSourceException(
                error is TimeoutException
                    ? '${feed.source.id.label} 连接超时，请稍后重试。'
                    : '${feed.source.id.label} 读取失败，请稍后重试。',
                failureKind:
                    error is TimeoutException ? FeedFailureKind.timeout : null,
              ),
      );
      final batch = request.batch;
      if (batch != null) {
        if (_stagedRefresh != batch) return;
        batch.failures[feed] = failure;
      } else {
        feed.failure = failure;
      }
      record(
        FeedDiagnosticLog.failureLabel(error, fallback: switch (error) {
          TimeoutException() => '连接超时',
          FormatException() => '响应格式异常',
          _ => null,
        }),
        code: error is FeedSourceException ? error.httpStatus : null,
        failure: true,
        level: error is FeedSourceException &&
                error.kind == FeedFailureKind.rateLimited
            ? FeedDiagnosticLevel.warning
            : null,
      );
    } finally {
      request.completion.complete();
      if (!_disposed && feed.active == request) {
        feed.active = null;
        notifyListeners();
      }
    }
  }

  void _acceptPage(_SourceFeed feed, FeedPage page, {required String? cursor}) {
    final failure = page.partialFailure;
    if (cursor == null && failure == null) {
      feed.items.clear();
      feed.detached.clear();
      feed.pending.clear();
      feed.availability = null;
    }
    _mergeDetached(feed.detached, page.detachedEvidence);
    final availability = page.availability;
    if (availability != null &&
        (feed.availability == null ||
            availability.index > feed.availability!.index)) {
      feed.availability = availability;
    }
    for (final item in page.items) {
      final existing = feed.items[item.id];
      final record = existing ??
          (feed.items[item.id] = _SourceItem(item, _nextArrival++));
      if (existing != null) {
        record.item = record.item.mergeDuplicateMetadataAndAccess(item);
      }
      _mergeTags(record.tags, item.tags);
      record.ratingEvidence.mergeItem(item);
      if (item.tags.any(ContentRules.isBlockedTag)) {
        _permanentlyBlockedItemIds.add(item.id);
      }
    }
    feed.nextCursor = page.nextCursor;
    feed.failure = failure == null ? null : _SourceFailure(cursor, failure);
    feed.hasLoaded = true;
  }

  void _rebuildMergedItems() {
    _rebuildPendingReviews();
    _sourceKeysByItemId.clear();
    _tagsByItemId.clear();
    _ratingsByItemId.clear();
    final earliest = <String, _SourceItem>{};
    // 每次按已发布数据重建，避免刷新移除一个来源后还沿用它的署名。
    final metadata = <String, FeedItem>{};
    for (final entry in _feeds.entries) {
      for (final review in entry.value.detached.entries) {
        _mergeTags(_tagsByItemId.putIfAbsent(review.key, () => {}),
            review.value.tags.values);
        _ratingsByItemId
            .putIfAbsent(review.key, _RatingEvidence.new)
            .merge(review.value.ratings);
      }
      for (final record in entry.value.items.values) {
        final id = record.item.id;
        _sourceKeysByItemId.putIfAbsent(id, () => {}).add(entry.key);
        final tags = _tagsByItemId.putIfAbsent(id, () => {});
        for (final tag in record.tags.entries) {
          tags.putIfAbsent(tag.key, () => tag.value);
        }
        _ratingsByItemId
            .putIfAbsent(id, _RatingEvidence.new)
            .merge(record.ratingEvidence);
        final existing = earliest[id];
        if (existing != null) {
          final previous = metadata[id] ?? existing.item;
          metadata[id] = record.arrival < existing.arrival
              ? record.item.mergeDuplicateMetadataAndAccess(previous)
              : previous.mergeDuplicateMetadataAndAccess(record.item);
        }
        if (existing == null || record.arrival < existing.arrival) {
          earliest[id] = record;
        }
      }
    }
    for (final feed in _feeds.values) {
      for (final record in feed.items.values) {
        final id = record.item.id;
        final extra = metadata[id];
        final item = extra == null
            ? record.item
            : record.item.mergeDuplicateMetadataAndAccess(extra);
        record.displayItem = _ratingsByItemId[id]!.applyTo(item);
      }
    }
    final sorted = earliest.values.toList();
    if (!_preserveSourceOrder) {
      sorted.sort((a, b) {
        final byDate = b.item.publishedAt.compareTo(a.item.publishedAt);
        return byDate == 0 ? a.arrival.compareTo(b.arrival) : byDate;
      });
    }
    _mergedItems = [for (final record in sorted) record.displayItem];
  }

  void _mergeTags(Map<String, String> merged, Iterable<String> tags) {
    for (final tag in tags) {
      final trimmed = tag.trim();
      if (trimmed.isNotEmpty) {
        merged.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final feed in _feeds.values) {
      feed.active?.scheduled?.cancel(abort: false);
    }
    for (final source in sources) {
      source.dispose();
    }
    onDispose?.call();
    contentBlockPreferences.removeListener(notifyListeners);
    _customBlockedTagsStore?.removeListener(notifyListeners);
    super.dispose();
  }
}

class _SourceFeed {
  _SourceFeed(this.source);

  final FeedSource source;
  final Map<String, _SourceItem> items = {};
  final Map<String, _Review> detached = {};
  final Map<String, _Review> pending = {};
  String? nextCursor;
  FeedAvailability? availability;
  _PageRequest? active;
  _SourceFailure? failure;
  bool hasLoaded = false;
}

class _SourceItem {
  _SourceItem(this.item, this.arrival) : displayItem = item;

  FeedItem item;
  final int arrival;
  final Map<String, String> tags = {};
  final _RatingEvidence ratingEvidence = _RatingEvidence();
  FeedItem displayItem;
}

class _Review {
  final Map<String, String> tags = {};
  final _RatingEvidence ratings = _RatingEvidence();
}

class _RatingEvidence {
  ContentRating rating = ContentRating.general;
  int? pixivXRestrict;
  bool hasExplicitAdultRating = false;

  void mergeItem(FeedItem item) => _merge(
        item.rating,
        item.pixivXRestrict,
        item.hasExplicitAdultRating,
      );

  void merge(_RatingEvidence evidence) => _merge(
        evidence.rating,
        evidence.pixivXRestrict,
        evidence.hasExplicitAdultRating,
      );

  FeedItem applyTo(FeedItem item) => item.withRatingEvidence(
        rating: rating,
        pixivXRestrict: pixivXRestrict,
        hasExplicitAdultRating: hasExplicitAdultRating,
      );

  void _merge(ContentRating incoming, int? restrict, bool explicitAdult) {
    if (incoming.index > rating.index) rating = incoming;
    if (restrict != null && restrict > (pixivXRestrict ?? -1)) {
      pixivXRestrict = restrict;
    }
    if (pixivXRestrict == 2) rating = ContentRating.adult;
    hasExplicitAdultRating = hasExplicitAdultRating || explicitAdult;
  }
}

class _StagedRefresh {
  final started = <_SourceFeed>{};
  final pages = <_SourceFeed, FeedPage>{};
  final failures = <_SourceFeed, _SourceFailure>{};
  bool finished = false;
}

class _PageRequest {
  _PageRequest(this.cursor, this.batch);

  final String? cursor;
  final _StagedRefresh? batch;
  final Completer<void> completion = Completer<void>();
  SourceRequest<FeedPage>? scheduled;
}

class _SourceFailure {
  _SourceFailure(this.cursor, this.error);

  final String? cursor;
  final FeedSourceException error;
}
