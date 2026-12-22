import 'dart:async';
import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../../../shared/bounded_http.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'artist_feed_sources.dart' show extractCookieValue;
import 'feed_source.dart';
import 'managed_http_feed_source.dart';
import 'metadata_url.dart';
import 'pixiv_http_bridge.dart';
import 'pixiv_original_resolver.dart' show pixivOriginalUrl;
import 'pixiv_webview_fetcher.dart';

/// Pixiv 排行榜周期。
enum PixivRankingMode {
  daily('今日榜', 'daily', 'daily_r18'),
  weekly('本周榜', 'weekly', 'weekly_r18');

  const PixivRankingMode(this.label, this.apiMode, this.r18ApiMode);

  final String label;
  final String apiMode;
  final String r18ApiMode;

  static PixivRankingMode fromName(Object? raw) {
    if (raw is String) {
      for (final mode in values) {
        if (mode.name == raw) return mode;
      }
    }
    return daily;
  }
}

/// 解析 Pixiv 图片缩略图地址里的高清 master 地址（不是原图）：
/// `https://i.pximg.net/c/360x360_70/img-master/.../123_p0_square1200.jpg`
/// -> `https://i.pximg.net/img-master/.../123_p0_master1200.jpg`
String pixivMasterUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return url;
  url = url.replaceFirst(RegExp(r'/c/[^/]+/'), '/');
  url = url.replaceAll('_square1200.', '_master1200.');
  url = url.replaceAll('_custom1200.', '_master1200.');
  return url;
}

/// Pick an original only when the source response supplies its full URL.
String? pixivProvidedOriginal(Map raw) {
  final urls = raw['urls'];
  return pixivOriginalUrl(urls is Map ? urls['original'] : null) ??
      pixivOriginalUrl(raw['originalUrl']) ??
      pixivOriginalUrl(raw['original_url']) ??
      pixivOriginalUrl(raw['url']);
}

/// Pixiv 榜单和 AJAX 作品条目使用不同的头像字段。
String? pixivAuthorAvatarUrl(Map raw) =>
    AvatarSource.pixiv.read(raw['profileImageUrl']) ??
    AvatarSource.pixiv.read(raw['profile_img']);

int? pixivWorkPageCount(Map raw) => _asPositiveInt(
      raw['pageCount'] ?? raw['illust_page_count'] ?? raw['page_count'],
    );

/// 一页 Pixiv 解析结果；[hasNext] 为空时由调用方按条目数判断。
class PixivParsedPage {
  const PixivParsedPage({required this.items, this.hasNext});

  final List<FeedItem> items;
  final bool? hasNext;
}

PixivHttpBridge _createBridge(http.Client? client, PixivHttpBridge? bridge) =>
    bridge ??
    PixivHttpBridge(client: client, defaultWebViewFetch: defaultPixivWebFetch);

/// 401 是登录态失效，403 更像风控或需要人工验证，两者的下一步操作不同。
FeedSourceException pixivResponseFailure(
  PixivHttpResponse response, {
  required String label,
}) {
  if (response.isUnauthorized) {
    return const FeedSourceException(
      'Pixiv 登录态已失效，请在内置网页重新登录并同步。',
      httpStatus: 401,
      failureKind: FeedFailureKind.authExpired,
    );
  }
  if (response.isForbidden) {
    return const FeedSourceException(
      'Pixiv 拒绝访问（可能触发风控或需在内置网页完成验证）。',
      httpStatus: 403,
      failureKind: FeedFailureKind.accessDenied,
    );
  }
  return FeedSourceException(
    '$label返回 HTTP ${response.statusCode}',
    httpStatus: response.statusCode,
  );
}

/// Pixiv 排行榜：`ranking.php?format=json`，支持今日榜 / 本周榜，
/// 可选择同时拉取对应的 R-18 榜（条目会被标记为成人内容，默认被顶栏 NSFW 隐藏）。
class PixivRankingFeedSource extends FeedSource with ManagedHttpFeedSource {
  PixivRankingFeedSource({
    this.mode = PixivRankingMode.daily,
    this.includeR18 = false,
    this.pixivCookie = '',
    this.limit = 50,
    http.Client? client,
    PixivHttpBridge? bridge,
  })  : _ownsBridge = bridge == null,
        _bridge = _createBridge(client, bridge);

  final PixivRankingMode mode;
  final bool includeR18;
  final String pixivCookie;
  final int limit;
  final PixivHttpBridge _bridge;
  final bool _ownsBridge;

  @override
  void closeOwnedResources() {
    if (_ownsBridge) _bridge.dispose();
  }

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:ranking:${mode.name}:${includeR18 ? 'r18' : 'sfw'}';

  @override
  String get displayName => 'Pixiv 排行榜';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        requiresSourceOrder: true,
        paginationMode: SourcePaginationMode.pageNumber,
        remoteSortKind: SourceRemoteSortKind.pixivRankingMode,
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsLazyOriginalResolution: true,
        requiresMediaReferer: true,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    final generation = beginRequest();
    final page = int.tryParse(cursor ?? '') ?? 1;
    final items = <FeedItem>[];
    var hasNext = false;
    FeedSourceException? firstError;

    final modes = <String>[mode.apiMode, if (includeR18) mode.r18ApiMode];
    for (final apiMode in modes) {
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
      try {
        final parsed = await _fetchMode(apiMode, page, generation);
        if (parsed == null || !isRequestCurrent(generation)) {
          return const FeedPage(items: []);
        }
        items.addAll(parsed.items);
        if (parsed.items.length >= limit) hasNext = true;
      } on FeedSourceException catch (error) {
        if (!isRequestCurrent(generation)) return const FeedPage(items: []);
        firstError ??= error;
      }
    }

    if (!isRequestCurrent(generation)) return const FeedPage(items: []);
    if (items.isEmpty && firstError != null) throw firstError;
    return FeedPage(
      items: _dedupe(items),
      nextCursor: hasNext ? '${page + 1}' : null,
    );
  }

  Future<PixivParsedPage?> _fetchMode(
    String apiMode,
    int page,
    int generation,
  ) async {
    final path = '/ranking.php'
        '?mode=$apiMode&content=illust&format=json&p=$page';
    final response = await _request(path, generation);
    if (response == null || !isRequestCurrent(generation)) return null;
    return _parseWithGuard(() {
      final decoded = _decodeMap(response.body);
      final items = parsePixivRankingJson(
        decoded,
        includeR18: apiMode.contains('r18'),
      );
      return PixivParsedPage(items: items);
    });
  }

  Future<PixivHttpResponse?> _request(String path, int generation) {
    return trackAbort((abort) async {
      final PixivHttpResponse response;
      try {
        response = await _bridge
            .get(
              path,
              cookie: pixivCookie,
              stillNeeded: () => isRequestCurrent(generation),
              abortTrigger: abort.future,
            )
            .timeout(boundedHttpTimeout);
      } on http.RequestAbortedException {
        return null;
      } on TimeoutException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 排行榜超时，请稍后重试。',
          failureKind: FeedFailureKind.timeout,
        );
      } catch (_) {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 排行榜失败，请检查网络后重试。',
          failureKind: FeedFailureKind.network,
        );
      }
      if (!isRequestCurrent(generation)) return null;
      if (!response.isOk) {
        throw pixivResponseFailure(response, label: 'Pixiv 排行榜');
      }
      return response;
    });
  }
}

/// Pixiv 已关注画师的最新动态：`/ajax/follow_latest/illust`，支持分页。
class PixivFollowLatestFeedSource extends FeedSource
    with ManagedHttpFeedSource {
  PixivFollowLatestFeedSource({
    required this.pixivCookie,
    this.pageSize = 30,
    http.Client? client,
    PixivHttpBridge? bridge,
  })  : _ownsBridge = bridge == null,
        _bridge = _createBridge(client, bridge);

  final String pixivCookie;
  final int pageSize;
  final PixivHttpBridge _bridge;
  final bool _ownsBridge;

  @override
  void closeOwnedResources() {
    if (_ownsBridge) _bridge.dispose();
  }

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:follow_latest';

  @override
  String get displayName => 'Pixiv 关注动态';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.pageNumber,
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsLazyOriginalResolution: true,
        requiresMediaReferer: true,
      );

  bool get _hasSession => extractCookieValue(pixivCookie, 'phpsessid') != null;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    final generation = beginRequest();
    if (!_hasSession) {
      throw const FeedSourceException(
        'Pixiv 关注动态需要先在内置网页登录 Pixiv 并同步登录态。',
        notConfigured: true,
      );
    }
    final page = int.tryParse(cursor ?? '') ?? 1;
    final path = '/ajax/follow_latest/illust'
        '?p=$page&mode=all&lang=zh';
    final PixivHttpResponse? response = await trackAbort((abort) async {
      try {
        return await _bridge
            .get(
              path,
              cookie: pixivCookie,
              stillNeeded: () => isRequestCurrent(generation),
              abortTrigger: abort.future,
            )
            .timeout(boundedHttpTimeout);
      } on http.RequestAbortedException {
        return null;
      } on TimeoutException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 关注动态超时，请稍后重试。',
          failureKind: FeedFailureKind.timeout,
        );
      } catch (_) {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 关注动态失败，请检查网络后重试。',
          failureKind: FeedFailureKind.network,
        );
      }
    });
    if (response == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    if (!response.isOk) {
      throw pixivResponseFailure(response, label: 'Pixiv 关注动态');
    }

    final parsed = _parseWithGuard(
      () => parsePixivFollowLatestJson(_decodeMap(response.body)),
    );
    if (!isRequestCurrent(generation)) return const FeedPage(items: []);
    final hasNext =
        parsed.hasNext ?? (parsed.items.length >= pageSize && page < 50);
    return FeedPage(
      items: _dedupe(parsed.items),
      nextCursor: hasNext ? '${page + 1}' : null,
    );
  }
}

/// Pixiv 首页推荐 / 热门插画：`/ajax/top/illust?mode=all`。
class PixivTopFeedSource extends FeedSource with ManagedHttpFeedSource {
  PixivTopFeedSource({
    this.pixivCookie = '',
    http.Client? client,
    PixivHttpBridge? bridge,
  })  : _ownsBridge = bridge == null,
        _bridge = _createBridge(client, bridge);

  final String pixivCookie;
  final PixivHttpBridge _bridge;
  final bool _ownsBridge;

  @override
  void closeOwnedResources() {
    if (_ownsBridge) _bridge.dispose();
  }

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:top';

  @override
  String get displayName => 'Pixiv 热门推荐';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.none,
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsLazyOriginalResolution: true,
        requiresMediaReferer: true,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    if (cursor != null && cursor.isNotEmpty) {
      return const FeedPage(items: []);
    }
    final generation = beginRequest();
    final PixivHttpResponse? response = await trackAbort((abort) async {
      try {
        return await _bridge
            .get(
              '/ajax/top/illust?mode=all&lang=zh',
              cookie: pixivCookie,
              stillNeeded: () => isRequestCurrent(generation),
              abortTrigger: abort.future,
            )
            .timeout(boundedHttpTimeout);
      } on http.RequestAbortedException {
        return null;
      } on TimeoutException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 热门推荐超时，请稍后重试。',
          failureKind: FeedFailureKind.timeout,
        );
      } catch (_) {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 热门推荐失败，请检查网络后重试。',
          failureKind: FeedFailureKind.network,
        );
      }
    });
    if (response == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    if (!response.isOk) {
      throw pixivResponseFailure(response, label: 'Pixiv 热门推荐');
    }
    final items =
        _parseWithGuard(() => parsePixivTopJson(_decodeMap(response.body)));
    if (!isRequestCurrent(generation)) return const FeedPage(items: []);
    return FeedPage(items: _dedupe(items));
  }
}

/// Pixiv 在线标签搜索：`/ajax/search/artworks/<word>`，按最新排序，支持分页。
class PixivTagSearchFeedSource extends FeedSource with ManagedHttpFeedSource {
  PixivTagSearchFeedSource({
    required this.word,
    required this.pixivCookie,
    this.pageSize = 30,
    http.Client? client,
    PixivHttpBridge? bridge,
  })  : _ownsBridge = bridge == null,
        _bridge = _createBridge(client, bridge);

  final String word;
  final String pixivCookie;
  final int pageSize;
  final PixivHttpBridge _bridge;
  final bool _ownsBridge;

  @override
  void closeOwnedResources() {
    if (_ownsBridge) _bridge.dispose();
  }

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:tag_search:$word';

  @override
  String get displayName => 'Pixiv 标签搜索';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.pageNumber,
        supportsRemoteTagSearch: true,
        trustsRemoteTagAliases: false,
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsLazyOriginalResolution: true,
        requiresMediaReferer: true,
      );

  bool get _hasSession => extractCookieValue(pixivCookie, 'phpsessid') != null;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    final query = word.trim();
    if (query.isEmpty) return const FeedPage(items: []);
    final generation = beginRequest();
    if (!_hasSession) {
      throw const FeedSourceException(
        'Pixiv 标签搜索需要先在内置网页登录 Pixiv 并同步登录态。',
        notConfigured: true,
      );
    }

    final page = int.tryParse(cursor ?? '') ?? 1;
    final encoded = Uri.encodeComponent(query);
    final path = '/ajax/search/artworks/$encoded'
        '?word=$encoded&order=date_d&mode=all&p=$page&s_mode=s_tag_full&lang=zh';
    final PixivHttpResponse? response = await trackAbort((abort) async {
      try {
        return await _bridge
            .get(
              path,
              cookie: pixivCookie,
              stillNeeded: () => isRequestCurrent(generation),
              abortTrigger: abort.future,
            )
            .timeout(boundedHttpTimeout);
      } on http.RequestAbortedException {
        return null;
      } on TimeoutException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 标签搜索超时，请稍后重试。',
          failureKind: FeedFailureKind.timeout,
        );
      } catch (_) {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 Pixiv 标签搜索失败，请检查网络后重试。',
          failureKind: FeedFailureKind.network,
        );
      }
    });
    if (response == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    if (!response.isOk) {
      throw pixivResponseFailure(response, label: 'Pixiv 标签搜索');
    }

    final parsed = _parseWithGuard(
      () => parsePixivTagSearchJson(_decodeMap(response.body)),
    );
    if (!isRequestCurrent(generation)) return const FeedPage(items: []);
    final hasNext =
        parsed.hasNext ?? (parsed.items.length >= pageSize && page < 50);
    return FeedPage(
      items: _dedupe(parsed.items),
      nextCursor: hasNext ? '${page + 1}' : null,
    );
  }
}

/// 解析 `ranking.php?format=json` 的 `contents` 列表。
List<FeedItem> parsePixivRankingJson(
  Object? decoded, {
  bool includeR18 = false,
}) {
  if (decoded is! Map) return const [];
  final contents = decoded['contents'];
  if (contents is! List) return const [];
  final items = <FeedItem>[];
  for (final raw in contents) {
    if (raw is! Map) continue;
    final item = parsePixivIllustMap(
      raw,
      sourceLabel: 'Pixiv 榜单',
      forceAdult: includeR18 ? true : null,
    );
    if (item != null) items.add(item);
  }
  return items;
}

/// 解析 `/ajax/follow_latest/illust`。
PixivParsedPage parsePixivFollowLatestJson(Object? decoded) {
  if (decoded is! Map) return const PixivParsedPage(items: []);
  final body = decoded['body'];
  if (body is! Map) return const PixivParsedPage(items: []);
  final thumbnails = body['thumbnails'];
  final list = thumbnails is Map ? thumbnails['illust'] : null;
  if (list is! List) return const PixivParsedPage(items: []);
  final items = _parseIllustList(list, sourceLabel: 'Pixiv 关注');
  final page = body['page'];
  bool? hasNext;
  if (page is Map && page['isLastPage'] is bool) {
    hasNext = !(page['isLastPage'] as bool);
  }
  return PixivParsedPage(items: items, hasNext: hasNext);
}

/// 解析 `/ajax/top/illust`。
List<FeedItem> parsePixivTopJson(Object? decoded) {
  if (decoded is! Map) return const [];
  final body = decoded['body'];
  if (body is! Map) return const [];
  final direct = body['illust'];
  if (direct is List) {
    return _parseIllustList(direct, sourceLabel: 'Pixiv 热门');
  }
  final thumbnails = body['thumbnails'];
  final nested = thumbnails is Map ? thumbnails['illust'] : null;
  if (nested is List) {
    return _parseIllustList(nested, sourceLabel: 'Pixiv 热门');
  }
  return const [];
}

/// 解析 `/ajax/search/artworks/<word>`。
PixivParsedPage parsePixivTagSearchJson(Object? decoded) {
  if (decoded is! Map) return const PixivParsedPage(items: []);
  final body = decoded['body'];
  if (body is! Map) return const PixivParsedPage(items: []);
  final board = body['illustManga'];
  if (board is! Map) return const PixivParsedPage(items: []);
  final data = board['data'];
  if (data is! List) return const PixivParsedPage(items: []);
  final translations = body['tagTranslation'];
  final items = _parseIllustList(
    data,
    sourceLabel: 'Pixiv 标签',
    tagTranslations: translations is Map ? translations : const {},
  );
  bool? hasNext;
  if (board['lastPage'] is bool) {
    hasNext = !(board['lastPage'] as bool);
  }
  return PixivParsedPage(items: items, hasNext: hasNext);
}

String? pixivUserId(Object? raw) {
  if (raw is! String && raw is! int) return null;
  final value = raw.toString().trim();
  return RegExp(r'^[1-9][0-9]*$').hasMatch(value) ? value : null;
}

String? _workDescription(Map raw, String? title) {
  final value =
      raw['description'] ?? raw['illustComment'] ?? raw['illust_comment'];
  if (value is! String || value.trim().isEmpty) return null;
  final fragment = html.parseFragment(value);
  for (final hidden in fragment.querySelectorAll('style, script')) {
    hidden.remove();
  }
  final text = fragment.text?.trim();
  return text == null || text.isEmpty || text == title ? null : text;
}

/// 把单条 Pixiv 插画 JSON 转成统一 [FeedItem]。
FeedItem? parsePixivIllustMap(
  Map raw, {
  String sourceLabel = 'Pixiv',
  String fallbackAuthor = '',
  String? profileUserId,
  bool? forceAdult,
  Map<dynamic, dynamic> tagTranslations = const {},
}) {
  final id = _asText(raw['illustId'] ?? raw['id'] ?? raw['illust_id']);
  if (id.isEmpty) return null;

  final illustType = _asInt(raw['illustType']) ?? _asInt(raw['illust_type']);
  // 动图（ugoira）需要解 zip 帧，这里按静态图收藏会坏掉，直接跳过。
  if (illustType == 2) return null;

  final rawUrl = _asText(
    raw['url'] ?? raw['thumb'] ?? raw['thumbnailUrl'] ?? raw['imageUrl'],
  );
  final original = pixivProvidedOriginal(raw);
  if (rawUrl.isEmpty && original == null) return null;

  final tags = _pixivTagsOf(raw, tagTranslations);
  final rating = pixivContentRating(raw, tags: tags, forceAdult: forceAdult);

  final titleText = _asText(raw['illustTitle'] ?? raw['title']);
  final title = titleText.isNotEmpty ? titleText : null;
  final userName = _asText(raw['userName'] ?? raw['user_name']);
  final published = _parsePixivPublishedDate(raw);
  final userId = pixivUserId(raw['userId'] ?? raw['user_id']);
  if (profileUserId != null &&
      (raw['userId'] != null || raw['user_id'] != null) &&
      userId != profileUserId) {
    return null;
  }

  return FeedItem(
    id: 'pixiv:$id',
    source: SourceId.custom,
    sourceLabelOverride: sourceLabel,
    pixivXRestrict: pixivWorkRestriction(raw),
    pixivPageCount: pixivWorkPageCount(raw),
    hasExplicitAdultRating: pixivHasConfirmedR18(raw, tags: tags),
    kind: MediaKind.image,
    rating: rating,
    mediaUrl: original ?? pixivMasterUrl(rawUrl),
    thumbnailUrl: rawUrl.isNotEmpty ? rawUrl : null,
    pageUrl: 'https://www.pixiv.net/artworks/$id',
    authorName: userName.isNotEmpty ? userName : fallbackAuthor,
    authorId: userId ?? profileUserId,
    authorAvatarUrl: pixivAuthorAvatarUrl(raw),
    description: _workDescription(raw, title),
    title: title,
    rawTitle: title,
    tags: tags,
    publishedAt:
        published.date ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    hasVerifiedPublishedAt: published.date != null,
    publishedAtDateOnly: published.dateOnly,
    width: _asPositiveInt(raw['width']),
    height: _asPositiveInt(raw['height']),
  );
}

/// The raw restriction is stronger than tags or ranking provenance.
int? pixivWorkRestriction(Map raw) =>
    _asInt(raw['xRestrict']) ?? _asInt(raw['xrestrict']);

/// Only a work-level R-18 signal qualifies for the strict feed. A generic
/// adult tag, safety level, or an R-18 ranking request are not sufficient.
bool pixivHasConfirmedR18(Map raw, {required List<String> tags}) {
  final tagsNormalized = tags.map((tag) => tag.trim().toLowerCase()).toSet();
  if (tagsNormalized.contains('r-18g') || tagsNormalized.contains('r18g')) {
    return false;
  }
  if (raw['xRestrict'] != null || raw['xrestrict'] != null) {
    return pixivWorkRestriction(raw) == 1;
  }
  return tagsNormalized.contains('r-18') || tagsNormalized.contains('r18');
}

ContentRating pixivContentRating(
  Map raw, {
  required List<String> tags,
  bool? forceAdult,
}) {
  final xRestrict = pixivWorkRestriction(raw) ?? 0;
  final safetyLevel = _asInt(raw['sl']) ?? 0;
  final content = raw['illust_content_type'];
  final sexual =
      content is Map && (content['sexual'] == true || content['sexual'] == 1);
  final lo = content is Map && (content['lo'] == true || content['lo'] == 1);

  final adult = forceAdult == true ||
      xRestrict >= 1 ||
      safetyLevel >= 6 ||
      tags.any(_isAdultTag);
  if (adult) return ContentRating.adult;
  if (lo ||
      sexual ||
      safetyLevel == 1 ||
      safetyLevel >= 4 ||
      tags.any((tag) => ['r-15', 'r15'].contains(tag.trim().toLowerCase()))) {
    return ContentRating.sensitive;
  }
  return ContentRating.general;
}

List<FeedItem> _parseIllustList(
  List<dynamic> raws, {
  required String sourceLabel,
  Map<dynamic, dynamic> tagTranslations = const {},
}) {
  final items = <FeedItem>[];
  for (final raw in raws) {
    if (raw is! Map) continue;
    final item = parsePixivIllustMap(
      raw,
      sourceLabel: sourceLabel,
      tagTranslations: tagTranslations,
    );
    if (item != null) items.add(item);
  }
  return items;
}

bool _isAdultTag(String tag) {
  final lower = tag.trim().toLowerCase();
  return lower == 'r-18' ||
      lower == 'r18' ||
      lower == 'r-18g' ||
      lower == 'r18g' ||
      lower == 'adult';
}

List<String> _pixivTagsOf(Map raw, Map<dynamic, dynamic> tagTranslations) {
  final result = <String>[];
  final seen = <String>{};
  void add(String raw) {
    final tag = raw.trim();
    if (tag.isEmpty) return;
    if (seen.add(tag.toLowerCase())) result.add(tag);
  }

  final tags = raw['tags'];
  if (tags is List) {
    for (final entry in tags) {
      if (entry is String) {
        add(entry);
      } else if (entry is Map) {
        final tag = _asText(entry['tag'] ?? entry['name']);
        if (tag.isNotEmpty) add(tag);
        final translation = entry['translation'];
        if (translation is Map) {
          final english = _asText(translation['en']);
          if (english.isNotEmpty) add(english);
        }
      }
    }
  } else if (tags is String) {
    for (final tag in tags.split(RegExp(r'[\s,]+'))) {
      add(tag);
    }
  }
  if (tagTranslations.isNotEmpty) {
    for (final tag in result.toList()) {
      final translation = tagTranslations[tag];
      if (translation is! Map) continue;
      for (final value in translation.values.whereType<String>()) {
        add(value);
      }
    }
  }
  return result;
}

String _asText(Object? raw) {
  if (raw == null) return '';
  return raw.toString().trim();
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

int? _asPositiveInt(Object? raw) {
  final value = _asInt(raw);
  if (value == null || value <= 0) return null;
  return value;
}

({DateTime? date, bool dateOnly}) _parsePixivPublishedDate(Map raw) {
  for (final candidate in [
    raw['createDate'],
    raw['create_date'],
    raw['date'],
  ]) {
    final parsed = parseFlexiblePublishedDate(candidate);
    if (parsed.date != null) return parsed;
  }
  return (date: null, dateOnly: false);
}

Map<dynamic, dynamic> _decodeMap(String body) {
  final decoded = _decode(body);
  if (decoded is! Map) {
    throw const FeedSourceException(
      'Pixiv 返回格式异常',
      failureKind: FeedFailureKind.parseError,
    );
  }
  return decoded;
}

Object? _decode(String body) {
  try {
    return jsonDecode(body);
  } catch (_) {
    throw const FeedSourceException(
      'Pixiv 返回格式异常',
      failureKind: FeedFailureKind.parseError,
    );
  }
}

T _parseWithGuard<T>(T Function() parser) {
  try {
    return parser();
  } on FeedSourceException {
    rethrow;
  } on FormatException {
    throw const FeedSourceException(
      'Pixiv 返回格式异常',
      failureKind: FeedFailureKind.parseError,
    );
  } on TypeError {
    throw const FeedSourceException(
      'Pixiv 返回格式异常',
      failureKind: FeedFailureKind.parseError,
    );
  }
}

List<FeedItem> _dedupe(List<FeedItem> items) {
  final ordered = <String, FeedItem>{};
  for (final item in items) {
    final previous = ordered[item.id];
    ordered[item.id] = previous?.mergeSourceDuplicate(item) ?? item;
  }
  return ordered.values.toList();
}
