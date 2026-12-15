import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'artist_profile_parser.dart';
import 'content_rules.dart';
import 'feed_source.dart';
import 'metadata_url.dart';
import 'pixiv_feed_sources.dart'
    show
        pixivAuthorAvatarUrl,
        pixivContentRating,
        pixivHasConfirmedR18,
        pixivMasterUrl,
        pixivProvidedOriginal,
        pixivWorkPageCount,
        pixivWorkRestriction;
import 'pixiv_http_bridge.dart';
import 'pixiv_webview_fetcher.dart';

const _userAgent = 'hako/0.1 (personal anime archive)';

/// 将用户填写的 RSSHub / Nitter 镜像域名规范化并拼出对应 X 作者的 RSS 地址。
///
/// 支持三种常见写法：
/// 1. 包含 `{handle}` 占位符的完整模板（如 `https://rsshub.example/twitter/user/{handle}`）；
/// 2. 路径含 `rsshub` 或域名含 `rsshub` 的实例（自动拼 `/twitter/user/<handle>`）；
/// 3. 默认按 Nitter 实例规则拼 `/<handle>/rss`。
Uri? buildXMirrorFeedUri(String mirrorInput, String handle) {
  final raw = mirrorInput.trim();
  final cleanHandle = handle.trim().replaceFirst(RegExp(r'^@+'), '');
  if (raw.isEmpty || cleanHandle.isEmpty) return null;

  if (raw.contains('{handle}')) {
    final filled = raw.replaceAll('{handle}', Uri.encodeComponent(cleanHandle));
    final candidate = filled.contains('://') ? filled : 'https://$filled';
    final uri = Uri.tryParse(candidate);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      return uri;
    }
    return null;
  }

  final candidate = raw.contains('://') ? raw : 'https://$raw';
  final base = Uri.tryParse(candidate);
  if (base == null ||
      (base.scheme != 'http' && base.scheme != 'https') ||
      base.host.isEmpty) {
    return null;
  }

  final basePath = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  final lower = raw.toLowerCase();
  final String nextPath;
  if (lower.contains('rsshub') || basePath.endsWith('/twitter/user')) {
    nextPath = basePath.endsWith('/twitter/user')
        ? '$basePath/$cleanHandle'
        : '$basePath/twitter/user/$cleanHandle';
  } else {
    nextPath = '$basePath/$cleanHandle/rss';
  }
  return base.replace(path: nextPath, query: null, fragment: null);
}

/// 从 Cookie 串中提取指定键的值（如 `ct0`、`auth_token`、`PHPSESSID`）。
String? extractCookieValue(String cookieHeader, String key) {
  final target = key.trim().toLowerCase();
  for (final part in cookieHeader.split(';')) {
    final idx = part.indexOf('=');
    if (idx <= 0) continue;
    final name = part.substring(0, idx).trim().toLowerCase();
    if (name == target) {
      final value = part.substring(idx + 1).trim();
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

/// X / Twitter 画师动态源：同时支持「复用内置网页登录态 Cookie」与「自定义 RSSHub / Nitter 实例」。
///
/// 两者都配置时优先尝试已同步的 X 登录态（失败自动回退到镜像 RSS）；
/// 仅配置镜像时直接拉取 RSS/Atom；两者均未配置时给出可操作的配置提示。
class XArtistFeedSource extends FeedSource {
  XArtistFeedSource({
    required this.artist,
    this.xCookie = '',
    this.mirrorHost = '',
    http.Client? client,
  }) : _client = client ?? http.Client();

  final FollowedArtist artist;
  final String xCookie;
  final String mirrorHost;
  final http.Client _client;

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'x:artist:${artist.id}';

  @override
  String get displayName => 'X 画师动态';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.none,
        authKind: SourceAuthKind.sessionOrMirror,
        supportsVideoMedia: true,
      );

  bool get _hasSession =>
      extractCookieValue(xCookie, 'auth_token') != null &&
      extractCookieValue(xCookie, 'ct0') != null;

  Uri? get _mirrorUri => buildXMirrorFeedUri(mirrorHost, artist.identifier);

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    // 单次分页即可拉取最新一页作者动态。
    if (cursor != null && cursor.isNotEmpty) {
      return const FeedPage(items: []);
    }

    final mirrorUri = _mirrorUri;
    if (!_hasSession && mirrorUri == null) {
      throw FeedSourceException(
        'X 画师 @${artist.identifier} 需先在「订阅源设置」同步内置网页 X 登录态，或填写 RSSHub / Nitter 实例域名。',
        notConfigured: true,
      );
    }

    FeedSourceException? sessionError;
    if (_hasSession) {
      try {
        final items = await _fetchViaSession();
        return FeedPage(items: items);
      } on FeedSourceException catch (e) {
        sessionError = e;
      } catch (e) {
        sessionError = FeedSourceException('X 会话拉取失败：$e');
      }
    }

    if (mirrorUri != null) {
      return _fetchViaMirror(mirrorUri);
    }

    throw sessionError ??
        FeedSourceException('X 画师 @${artist.identifier} 暂时无法读取。');
  }

  Future<List<FeedItem>> _fetchViaSession() async {
    final ct0 = extractCookieValue(xCookie, 'ct0')!;
    final uri = Uri.https('x.com', '/i/api/1.1/statuses/user_timeline.json', {
      'screen_name': artist.identifier,
      'count': '30',
      'include_entities': 'true',
      'exclude_replies': 'true',
      'include_rts': 'false',
      'tweet_mode': 'extended',
    });
    final http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: {
          'Accept': 'application/json',
          'Cookie': xCookie,
          'x-csrf-token': ct0,
          'x-twitter-auth-type': 'OAuth2Session',
          'x-twitter-active-user': 'yes',
          'Referer': artist.profileUrl,
          'User-Agent': _userAgent,
        },
      );
    } on TimeoutException catch (e) {
      throw FeedSourceException(
        '连接 X 会话接口失败：$e',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (e) {
      throw FeedSourceException(
        '连接 X 会话接口失败：$e',
        failureKind: FeedFailureKind.network,
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw FeedSourceException(
        'X 登录态已失效，请在内置网页重新登录并同步。',
        httpStatus: response.statusCode,
        failureKind: response.statusCode == 401
            ? FeedFailureKind.authExpired
            : FeedFailureKind.accessDenied,
      );
    }
    if (response.statusCode != 200) {
      throw FeedSourceException(
        'X 接口返回 HTTP ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List && (decoded is! Map || decoded['tweets'] is! List)) {
        throw const FeedSourceException(
          'X 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      return parseXSessionTimelineJson(decoded, artist: artist);
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'X 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'X 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }

  Future<FeedPage> _fetchViaMirror(Uri mirrorUri) async {
    final http.Response response;
    try {
      response = await _client.get(
        mirrorUri,
        headers: {
          'Accept': 'application/rss+xml, application/xml, text/xml',
          'User-Agent': _userAgent,
        },
      );
    } on TimeoutException catch (e) {
      throw FeedSourceException(
        '连接 X 镜像（${mirrorUri.host}）失败：$e',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (e) {
      throw FeedSourceException(
        '连接 X 镜像（${mirrorUri.host}）失败：$e',
        failureKind: FeedFailureKind.network,
      );
    }

    if (response.statusCode != 200) {
      throw FeedSourceException(
        'X 镜像（${mirrorUri.host}）返回 HTTP ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }

    try {
      final xml = utf8.decode(response.bodyBytes);
      final lower = xml.toLowerCase();
      if (!lower.contains('<rss') &&
          !lower.contains('<feed') &&
          !lower.contains('<rdf:rdf') &&
          !lower.contains('<channel') &&
          !lower.contains('<item') &&
          !lower.contains('<entry')) {
        throw const FeedSourceException(
          'X 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      final items = parseXRssFeed(xml, artist: artist);
      return FeedPage(items: items);
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'X 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'X 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }
}

/// 解析 X 登录态 JSON（兼容 1.1 user_timeline 数组与嵌套 `tweets` 列表）。
List<FeedItem> parseXSessionTimelineJson(
  Object? decoded, {
  required FollowedArtist artist,
}) {
  final List<dynamic> tweets;
  if (decoded is List) {
    tweets = decoded;
  } else if (decoded is Map && decoded['tweets'] is List) {
    tweets = decoded['tweets'] as List;
  } else {
    return const [];
  }

  final items = <FeedItem>[];
  for (final raw in tweets) {
    if (raw is! Map) continue;
    final tweetId = (raw['id_str'] ?? raw['id'] ?? '').toString().trim();
    if (tweetId.isEmpty) continue;

    final text = ((raw['full_text'] ?? raw['text']) as String? ?? '').trim();
    final user = raw['user'] is Map ? raw['user'] as Map : const {};
    final screenName =
        (user['screen_name'] as String?)?.trim().isNotEmpty == true
        ? (user['screen_name'] as String).trim()
        : artist.identifier;
    final authorName = (user['name'] as String?)?.trim().isNotEmpty == true
        ? (user['name'] as String).trim()
        : '@$screenName';

    final extended = raw['extended_entities'] is Map
        ? raw['extended_entities'] as Map
        : (raw['entities'] is Map ? raw['entities'] as Map : const {});
    final mediaList = extended['media'];
    if (mediaList is! List || mediaList.isEmpty) continue;

    final tags = <String>{
      ...ContentRules.hashtagsIn(text),
      screenName,
    }.toList();
    final sensitive = raw['possibly_sensitive'] == true;
    final publishedAt = _parseDate(raw['created_at'] as String?);
    final pageUrl = 'https://x.com/$screenName/status/$tweetId';

    for (var i = 0; i < mediaList.length; i++) {
      final m = mediaList[i];
      if (m is! Map) continue;
      final type = (m['type'] as String? ?? 'photo').toLowerCase();
      final thumb = (m['media_url_https'] as String? ?? '').trim();
      String? mediaUrl;
      var kind = MediaKind.image;
      if (type == 'video' || type == 'animated_gif') {
        kind = MediaKind.video;
        mediaUrl = _bestXVideoUrl(m['video_info']);
      } else if (thumb.isNotEmpty) {
        mediaUrl = thumb;
      }
      if (mediaUrl == null || mediaUrl.isEmpty) continue;

      final sizes = m['original_info'] is Map
          ? m['original_info'] as Map
          : (m['sizes'] is Map && (m['sizes'] as Map)['large'] is Map
                ? (m['sizes'] as Map)['large'] as Map
                : const {});
      final width = _asPositiveInt(sizes['width'] ?? sizes['w']);
      final height = _asPositiveInt(sizes['height'] ?? sizes['h']);

      items.add(
        FeedItem(
          id: 'x:$tweetId:$i',
          source: SourceId.custom,
          sourceLabelOverride: 'X · @$screenName',
          kind: kind,
          mediaUrl: mediaUrl,
          thumbnailUrl: thumb.isNotEmpty ? thumb : mediaUrl,
          pageUrl: pageUrl,
          authorName: authorName,
          authorAvatarUrl: AvatarSource.x.read(user['profile_image_url_https']),
          title: text.isEmpty ? null : text,
          tags: tags,
          rating: sensitive ? ContentRating.sensitive : ContentRating.general,
          publishedAt: publishedAt,
          width: width,
          height: height,
        ),
      );
    }
  }
  return items;
}

String? _bestXVideoUrl(Object? videoInfo) {
  if (videoInfo is! Map) return null;
  final variants = videoInfo['variants'];
  if (variants is! List) return null;
  String? bestUrl;
  var bestBitrate = -1;
  for (final v in variants) {
    if (v is! Map) continue;
    final contentType = (v['content_type'] as String? ?? '').toLowerCase();
    final url = (v['url'] as String? ?? '').trim();
    if (url.isEmpty) continue;
    if (contentType == 'video/mp4') {
      final bitrate = (v['bitrate'] as num?)?.toInt() ?? 0;
      if (bitrate >= bestBitrate) {
        bestBitrate = bitrate;
        bestUrl = url;
      }
    } else if (bestUrl == null && contentType.contains('mpegurl')) {
      bestUrl = url;
    }
  }
  return bestUrl;
}

/// 解析 RSSHub / Nitter 输出的 RSS 2.0 / Atom XML 中的图片与视频动态。
List<FeedItem> parseXRssFeed(String xml, {required FollowedArtist artist}) {
  final itemPattern = RegExp(
    r'<(?:item|entry)\b[^>]*>([\s\S]*?)</(?:item|entry)>',
    caseSensitive: false,
  );
  final imgPattern = RegExp(
    r'''<img\b[^>]*\bsrc=["']([^"']+)["']''',
    caseSensitive: false,
  );
  final videoPattern = RegExp(
    r'''<(?:video|source)\b[^>]*\bsrc=["']([^"']+)["']''',
    caseSensitive: false,
  );
  final enclosurePattern = RegExp(
    r'''<enclosure\b[^>]*\burl=["']([^"']+)["'][^>]*>''',
    caseSensitive: false,
  );

  final items = <FeedItem>[];
  var index = 0;
  for (final match in itemPattern.allMatches(xml)) {
    final block = match.group(1) ?? '';
    final rawTitle = _xmlTagText(block, 'title');
    final rawLink = _xmlTagText(block, 'link').isNotEmpty
        ? _xmlTagText(block, 'link')
        : _xmlAttr(block, 'link', 'href');
    final rawDesc = _xmlTagText(block, 'description').isNotEmpty
        ? _xmlTagText(block, 'description')
        : _xmlTagText(block, 'content');
    final rawDate = _xmlTagText(block, 'pubDate').isNotEmpty
        ? _xmlTagText(block, 'pubDate')
        : _xmlTagText(block, 'updated');
    final rawGuid = _xmlTagText(block, 'guid').isNotEmpty
        ? _xmlTagText(block, 'guid')
        : _xmlTagText(block, 'id');

    final decodedDesc = _unescapeXml(rawDesc);
    final mediaCandidates = <(String url, MediaKind kind)>[];
    final seenUrls = <String>{};

    void addMedia(String url, MediaKind kind) {
      final clean = _unescapeXml(url).trim();
      if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
        return;
      }
      if (seenUrls.add(clean)) {
        mediaCandidates.add((clean, kind));
      }
    }

    for (final m in videoPattern.allMatches(decodedDesc)) {
      addMedia(m.group(1) ?? '', MediaKind.video);
    }
    for (final m in imgPattern.allMatches(decodedDesc)) {
      addMedia(m.group(1) ?? '', MediaKind.image);
    }
    for (final m in enclosurePattern.allMatches(block)) {
      final url = m.group(1) ?? '';
      final isVid =
          url.toLowerCase().contains('.mp4') ||
          url.toLowerCase().contains('.m3u8');
      addMedia(url, isVid ? MediaKind.video : MediaKind.image);
    }

    if (mediaCandidates.isEmpty) continue;

    final title = _stripHtml(_unescapeXml(rawTitle)).trim();
    final plainDesc = _stripHtml(decodedDesc).trim();
    final tags = <String>{
      ...ContentRules.hashtagsIn('$title $plainDesc'),
      artist.identifier,
    }.toList();
    final pageUrl = rawLink.startsWith('http') ? rawLink : artist.profileUrl;
    final idSeed = rawGuid.isNotEmpty ? rawGuid : '$pageUrl#$index';
    final publishedAt = _parseDate(rawDate);

    for (var i = 0; i < mediaCandidates.length; i++) {
      final (mediaUrl, kind) = mediaCandidates[i];
      items.add(
        FeedItem(
          id: 'x-rss:$idSeed:$i',
          source: SourceId.custom,
          sourceLabelOverride: 'X · @${artist.identifier}',
          kind: kind,
          mediaUrl: mediaUrl,
          thumbnailUrl: kind == MediaKind.image ? mediaUrl : null,
          pageUrl: pageUrl,
          authorName: artist.name,
          title: title.isNotEmpty ? title : null,
          tags: tags,
          rating: ContentRating.general,
          publishedAt: publishedAt,
        ),
      );
    }
    index++;
  }
  return items;
}

/// Pixiv 画师动态源：复用从内置网页同步的 Pixiv Cookie（`PHPSESSID`）直接拉取画师最新插画。
class PixivArtistFeedSource extends FeedSource {
  PixivArtistFeedSource({
    required this.artist,
    required this.pixivCookie,
    this.limit = 20,
    http.Client? client,
    PixivHttpBridge? bridge,
  }) : _bridge =
           bridge ??
           PixivHttpBridge(
             client: client,
             defaultWebViewFetch: defaultPixivWebFetch,
           );

  final FollowedArtist artist;
  final String pixivCookie;
  final int limit;
  final PixivHttpBridge _bridge;

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:artist:${artist.id}';

  @override
  String get displayName => 'Pixiv 画师动态';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.none,
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsLazyOriginalResolution: true,
        requiresMediaReferer: true,
      );

  bool get _hasSession => extractCookieValue(pixivCookie, 'phpsessid') != null;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (cursor != null && cursor.isNotEmpty) {
      return const FeedPage(items: []);
    }
    if (!_hasSession) {
      throw FeedSourceException(
        'Pixiv 画师 #${artist.identifier} 需先在内置网页登录 Pixiv 并同步登录态。',
        notConfigured: true,
      );
    }

    final PixivHttpResponse profileRes;
    try {
      profileRes = await _bridge.get(
        '/ajax/user/${artist.identifier}/profile/all',
        cookie: pixivCookie,
        referer: artist.profileUrl,
      );
    } on TimeoutException catch (e) {
      throw FeedSourceException(
        '连接 Pixiv 失败：$e',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (e) {
      throw FeedSourceException(
        '连接 Pixiv 失败：$e',
        failureKind: FeedFailureKind.network,
      );
    }

    if (profileRes.isAuthFailure) {
      throw FeedSourceException(
        'Pixiv 登录态已失效，请在内置网页重新登录。',
        httpStatus: profileRes.statusCode,
        failureKind: profileRes.isUnauthorized
            ? FeedFailureKind.authExpired
            : FeedFailureKind.accessDenied,
      );
    }
    if (!profileRes.isOk) {
      throw FeedSourceException(
        'Pixiv 返回 HTTP ${profileRes.statusCode}',
        httpStatus: profileRes.statusCode,
      );
    }

    final Map<dynamic, dynamic> profileJson;
    try {
      final decoded = jsonDecode(profileRes.body);
      if (decoded is! Map) {
        throw const FeedSourceException(
          'Pixiv 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      profileJson = decoded;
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
    final body = profileJson['body'];
    final illustsMap = body is Map ? body['illusts'] : null;
    if (illustsMap is! Map || illustsMap.isEmpty) {
      return const FeedPage(items: []);
    }

    final ids = illustsMap.keys.map((k) => k.toString()).toList()
      ..sort((a, b) => (int.tryParse(b) ?? 0).compareTo(int.tryParse(a) ?? 0));
    final topIds = ids.take(limit).toList();

    final queryPairs = [
      for (final id in topIds) 'ids[]=${Uri.encodeQueryComponent(id)}',
      'work_category=illustManga',
      'is_first_page=1',
    ].join('&');

    final PixivHttpResponse illustsRes;
    try {
      illustsRes = await _bridge.get(
        '/ajax/user/${artist.identifier}/profile/illusts?$queryPairs',
        cookie: pixivCookie,
        referer: artist.profileUrl,
      );
    } on TimeoutException catch (e) {
      throw FeedSourceException(
        '读取 Pixiv 作品列表失败：$e',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (e) {
      throw FeedSourceException(
        '读取 Pixiv 作品列表失败：$e',
        failureKind: FeedFailureKind.network,
      );
    }
    if (illustsRes.isAuthFailure) {
      throw FeedSourceException(
        'Pixiv 登录态已失效，请在内置网页重新登录。',
        httpStatus: illustsRes.statusCode,
        failureKind: illustsRes.isUnauthorized
            ? FeedFailureKind.authExpired
            : FeedFailureKind.accessDenied,
      );
    }
    if (!illustsRes.isOk) {
      throw FeedSourceException(
        'Pixiv 作品接口返回 HTTP ${illustsRes.statusCode}',
        httpStatus: illustsRes.statusCode,
      );
    }

    try {
      final illustsJson = jsonDecode(illustsRes.body);
      if (illustsJson is! Map) {
        throw const FeedSourceException(
          'Pixiv 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      final items = parsePixivUserIllustsJson(illustsJson, artist: artist);
      return FeedPage(items: items);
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
}

/// 解析 Pixiv `/ajax/user/<id>/profile/illusts` 响应为 [FeedItem] 列表。
List<FeedItem> parsePixivUserIllustsJson(
  Object? decoded, {
  required FollowedArtist artist,
}) {
  final body = decoded is Map ? decoded['body'] : null;
  final works = body is Map ? body['works'] : null;
  if (works is! Map) return const [];

  final items = <FeedItem>[];
  for (final raw in works.values) {
    if (raw is! Map) continue;
    final id = (raw['id'] ?? '').toString().trim();
    final url = (raw['url'] as String? ?? '').trim();
    final original = pixivProvidedOriginal(raw);
    if (id.isEmpty || (url.isEmpty && original == null)) continue;

    final title = (raw['title'] as String? ?? '').trim();
    final userName = (raw['userName'] as String? ?? '').trim();
    final rawTags = raw['tags'];
    final tags = rawTags is List
        ? rawTags
              .whereType<String>()
              .map((t) => t.trim())
              .where((t) => t.isNotEmpty)
              .toList()
        : const <String>[];
    final rating = pixivContentRating(raw, tags: tags);

    items.add(
      FeedItem(
        id: 'pixiv:$id',
        source: SourceId.custom,
        sourceLabelOverride: 'Pixiv',
        pixivXRestrict: pixivWorkRestriction(raw),
        pixivPageCount: pixivWorkPageCount(raw),
        hasExplicitAdultRating: pixivHasConfirmedR18(raw, tags: tags),
        kind: MediaKind.image,
        mediaUrl: original ?? pixivMasterUrl(url),
        thumbnailUrl: url.isNotEmpty ? url : null,
        pageUrl: 'https://www.pixiv.net/artworks/$id',
        authorName: userName.isNotEmpty ? userName : artist.name,
        authorAvatarUrl: pixivAuthorAvatarUrl(raw),
        title: title.isNotEmpty ? title : null,
        tags: tags,
        rating: rating,
        publishedAt: _parseDate(raw['createDate'] as String?),
        width: _asPositiveInt(raw['width']),
        height: _asPositiveInt(raw['height']),
      ),
    );
  }
  items.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
  return items;
}

String _xmlTagText(String block, String tag) {
  final m = RegExp(
    '<$tag\\b[^>]*>([\\s\\S]*?)</$tag>',
    caseSensitive: false,
  ).firstMatch(block);
  if (m == null) return '';
  var text = m.group(1) ?? '';
  text = text.replaceAllMapped(
    RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>'),
    (match) => match.group(1) ?? '',
  );
  return text.trim();
}

String _xmlAttr(String block, String tag, String attr) {
  final m = RegExp(
    '<$tag\\b[^>]*\\b$attr=["\']([^"\']+)["\']',
    caseSensitive: false,
  ).firstMatch(block);
  return m?.group(1)?.trim() ?? '';
}

String _unescapeXml(String raw) => raw
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

String _stripHtml(String raw) => raw
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

DateTime _parseDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
  final iso = DateTime.tryParse(raw.trim());
  if (iso != null) return iso.toUtc();
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

int? _asPositiveInt(Object? raw) {
  if (raw is int && raw > 0) return raw;
  if (raw is num && raw > 0) return raw.toInt();
  return null;
}
