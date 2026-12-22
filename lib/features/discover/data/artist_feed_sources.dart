import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../shared/bounded_http.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'artist_profile_parser.dart';
import 'content_rules.dart';
import 'feed_source.dart';
import 'managed_http_feed_source.dart';
import 'metadata_url.dart';
import 'pixiv_feed_sources.dart'
    show parsePixivIllustMap, pixivResponseFailure, pixivUserId;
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
class XArtistFeedSource extends FeedSource with ManagedHttpFeedSource {
  XArtistFeedSource({
    required this.artist,
    this.xCookie = '',
    this.mirrorHost = '',
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final FollowedArtist artist;
  final String xCookie;
  final String mirrorHost;
  final http.Client _client;
  final bool _ownsClient;

  @override
  void closeOwnedResources() {
    if (_ownsClient) _client.close();
  }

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
    if (disposed) return const FeedPage(items: []);
    // 单次分页即可拉取最新一页作者动态。
    if (cursor != null && cursor.isNotEmpty) {
      return const FeedPage(items: []);
    }
    final generation = beginRequest();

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
        final items = await _fetchViaSession(generation);
        if (items == null || !isRequestCurrent(generation)) {
          return const FeedPage(items: []);
        }
        return FeedPage(items: items);
      } on FeedSourceException catch (e) {
        if (!isRequestCurrent(generation)) return const FeedPage(items: []);
        sessionError = e;
      } catch (_) {
        if (!isRequestCurrent(generation)) return const FeedPage(items: []);
        sessionError = const FeedSourceException('X 会话拉取失败，请稍后重试。');
      }
    }

    if (!isRequestCurrent(generation)) return const FeedPage(items: []);
    if (mirrorUri != null) {
      return _fetchViaMirror(mirrorUri, generation);
    }

    throw sessionError ??
        FeedSourceException('X 画师 @${artist.identifier} 暂时无法读取。');
  }

  Future<List<FeedItem>?> _fetchViaSession(int generation) {
    return trackAbort((abort) async {
      final ct0 = extractCookieValue(xCookie, 'ct0')!;
      final initialUri =
          Uri.https('x.com', '/i/api/1.1/statuses/user_timeline.json', {
        'screen_name': artist.identifier,
        'count': '30',
        'include_entities': 'true',
        'exclude_replies': 'true',
        'include_rts': 'false',
        'tweet_mode': 'extended',
      });
      final headers = {
        'Accept': 'application/json',
        'Cookie': xCookie,
        'x-csrf-token': ct0,
        'x-twitter-auth-type': 'OAuth2Session',
        'x-twitter-active-user': 'yes',
        'Referer': artist.profileUrl,
        'User-Agent': _userAgent,
      };
      late final http.StreamedResponse response;
      late final List<int> bodyBytes;
      try {
        var current = initialUri;
        var redirects = 0;
        while (true) {
          if (!isRequestCurrent(generation)) return null;
          final request =
              http.AbortableRequest('GET', current, abortTrigger: abort.future)
                ..followRedirects = false
                ..headers.addAll(headers);
          final streamed = await sendAbortable(
            _client,
            generation,
            abort,
            request,
            timeout: boundedHttpTimeout,
          );
          if (streamed == null) return null;
          final location = _headerValue(streamed.headers, 'location');
          if (_isRedirectStatus(streamed.statusCode) &&
              location != null &&
              location.isNotEmpty) {
            discardHttpResponse(streamed);
            if (++redirects > 3) {
              throw const FeedSourceException(
                'X 会话接口重定向次数过多，已拒绝。',
                failureKind: FeedFailureKind.accessDenied,
              );
            }
            final next = current.resolve(location);
            // 仅允许同源 https://x.com；绝不把 Cookie 或 x-csrf-token 发往其他域名。
            if (!_isSameXOrigin(next, initialUri)) {
              throw const FeedSourceException(
                'X 会话接口发生跨域跳转，已拒绝。',
                failureKind: FeedFailureKind.accessDenied,
              );
            }
            current = next;
            continue;
          }
          response = streamed;
          break;
        }

        if (response.statusCode == 401 || response.statusCode == 403) {
          discardHttpResponse(response);
          throw FeedSourceException(
            'X 登录态已失效，请在内置网页重新登录并同步。',
            httpStatus: response.statusCode,
            failureKind: response.statusCode == 401
                ? FeedFailureKind.authExpired
                : FeedFailureKind.accessDenied,
          );
        }
        if (response.statusCode != 200) {
          final status = response.statusCode;
          discardHttpResponse(response);
          throw FeedSourceException(
            'X 接口返回 HTTP $status',
            httpStatus: status,
          );
        }
        bodyBytes = await readBoundedHttpBytes(
          response,
          maxBytes: 4 * 1024 * 1024,
          chunkTimeout: boundedHttpTimeout,
          cancelTrigger: abort.future,
        );
      } on http.RequestAbortedException {
        return null;
      } on HttpBodyTooLargeException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          'X 接口响应超过大小限制，已取消读取。',
          failureKind: FeedFailureKind.parseError,
        );
      } on TimeoutException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 X 会话接口超时，请稍后重试。',
          failureKind: FeedFailureKind.timeout,
        );
      } on FeedSourceException {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        rethrow;
      } catch (_) {
        if (!abort.isCompleted) abort.complete();
        if (!isRequestCurrent(generation)) return null;
        throw const FeedSourceException(
          '连接 X 会话接口失败，请检查网络后重试。',
          failureKind: FeedFailureKind.network,
        );
      }
      if (!isRequestCurrent(generation)) return null;

      try {
        final decoded = jsonDecode(utf8.decode(bodyBytes));
        if (decoded is! List &&
            (decoded is! Map || decoded['tweets'] is! List)) {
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
    });
  }

  Future<FeedPage> _fetchViaMirror(Uri mirrorUri, int generation) async {
    final http.Response? response;
    try {
      response = await sendRequest(
        _client,
        generation,
        (abort) => http.AbortableRequest('GET', mirrorUri, abortTrigger: abort)
          ..headers.addAll({
            'Accept': 'application/rss+xml, application/xml, text/xml',
            'User-Agent': _userAgent,
          }),
      );
    } on TimeoutException {
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
      throw const FeedSourceException(
        '连接 X 镜像超时，请稍后重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
      throw const FeedSourceException(
        '连接 X 镜像失败，请检查网络后重试。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }

    if (response.statusCode != 200) {
      throw FeedSourceException(
        'X 镜像返回 HTTP ${response.statusCode}',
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
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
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
    final title = text.isEmpty ? null : text;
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
    final published = parseFlexiblePublishedDate(raw['created_at']);
    final publishedAt =
        published.date ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final pageUrl = 'https://x.com/$screenName/status/$tweetId';

    for (var i = 0; i < mediaList.length; i++) {
      final m = mediaList[i];
      if (m is! Map) continue;
      final type = (m['type'] as String? ?? 'photo').toLowerCase();
      final thumb = (m['media_url_https'] as String? ?? '').trim();
      String? mediaUrl;
      var kind = MediaKind.image;
      int? durationSeconds;
      if (type == 'video' || type == 'animated_gif') {
        kind = MediaKind.video;
        mediaUrl = _bestXVideoUrl(m['video_info']);
        durationSeconds = _parseXVideoDurationSeconds(m['video_info']);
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
          title: title,
          rawTitle: title,
          tags: tags,
          rating: sensitive ? ContentRating.sensitive : ContentRating.general,
          publishedAt: publishedAt,
          hasVerifiedPublishedAt: published.date != null,
          publishedAtDateOnly: published.dateOnly,
          width: width,
          height: height,
          durationSeconds: durationSeconds,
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

int? _parseXVideoDurationSeconds(Object? videoInfo) {
  if (videoInfo is! Map) return null;
  final millis = _asFiniteDouble(videoInfo['duration_millis']);
  if (millis != null && millis > 0) {
    return parseDurationSecondsText(millis / 1000.0);
  }
  return parseDurationSecondsText(videoInfo['duration']);
}

double? _asFiniteDouble(Object? raw) {
  if (raw is num) {
    final value = raw.toDouble();
    return value.isFinite ? value : null;
  }
  if (raw is String) {
    final value = double.tryParse(raw.trim());
    return value != null && value.isFinite ? value : null;
  }
  return null;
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
    final rawXmlTitle = _xmlTagText(block, 'title');
    final rawLink = _xmlTagText(block, 'link').isNotEmpty
        ? _xmlTagText(block, 'link')
        : _xmlAttr(block, 'link', 'href');
    final rawDesc = _xmlTagText(block, 'description').isNotEmpty
        ? _xmlTagText(block, 'description')
        : _xmlTagText(block, 'content');
    final pubDate = _xmlTagText(block, 'pubDate');
    final publishedText = _xmlTagText(block, 'published');
    final rawDate = pubDate.isNotEmpty
        ? pubDate
        : (publishedText.isNotEmpty
            ? publishedText
            : _xmlTagText(block, 'updated'));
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
      final isVid = url.toLowerCase().contains('.mp4') ||
          url.toLowerCase().contains('.m3u8');
      addMedia(url, isVid ? MediaKind.video : MediaKind.image);
    }

    if (mediaCandidates.isEmpty) continue;

    final titleText = _stripHtml(_unescapeXml(rawXmlTitle)).trim();
    final title = titleText.isNotEmpty ? titleText : null;
    final plainDesc = _stripHtml(decodedDesc).trim();
    final tags = <String>{
      ...ContentRules.hashtagsIn('$titleText $plainDesc'),
      artist.identifier,
    }.toList();
    final pageUrl = rawLink.startsWith('http') ? rawLink : artist.profileUrl;
    final idSeed = rawGuid.isNotEmpty ? rawGuid : '$pageUrl#$index';
    final published = parseFlexiblePublishedDate(rawDate);
    final publishedAt =
        published.date ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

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
          description:
              plainDesc.isEmpty || plainDesc == title ? null : plainDesc,
          title: title,
          rawTitle: title,
          tags: tags,
          rating: ContentRating.general,
          publishedAt: publishedAt,
          hasVerifiedPublishedAt: published.date != null,
          publishedAtDateOnly: published.dateOnly,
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
  })  : assert(limit > 0),
        _ownsBridge = bridge == null,
        _bridge = bridge ??
            PixivHttpBridge(
              client: client,
              defaultWebViewFetch: defaultPixivWebFetch,
            );

  final FollowedArtist artist;
  final String pixivCookie;
  final int limit;
  final PixivHttpBridge _bridge;
  final bool _ownsBridge;
  List<String>? _workIds;
  int _generation = 0;
  bool _disposed = false;
  final _activeAborts = <Completer<void>>{};

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:artist:${artist.id}';

  @override
  String get displayName => 'Pixiv 画师动态';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.offset,
        authKind: SourceAuthKind.inAppCookieSession,
        supportsInAppLoginRecovery: true,
        supportsLazyOriginalResolution: true,
        requiresMediaReferer: true,
      );

  static const _invalid = FeedSourceException(
    'Pixiv 返回格式异常',
    failureKind: FeedFailureKind.parseError,
  );

  @override
  void cancelActiveRequests() {
    _generation++;
    for (final abort in _activeAborts.toList()) {
      if (!abort.isCompleted) abort.complete();
    }
    _activeAborts.clear();
  }

  @override
  void invalidateCache() {
    cancelActiveRequests();
    _workIds = null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    invalidateCache();
    if (_ownsBridge) _bridge.close();
  }

  Future<Map?> _get(String suffix, int generation) async {
    if (!_isCurrent(generation)) return null;
    final abort = Completer<void>();
    _activeAborts.add(abort);
    final PixivHttpResponse response;
    try {
      response = await _bridge
          .get(
            '/ajax/user/${artist.identifier}/profile/$suffix',
            cookie: pixivCookie,
            referer: artist.profileUrl,
            stillNeeded: () => _isCurrent(generation),
            abortTrigger: abort.future,
          )
          .timeout(boundedHttpTimeout);
    } on http.RequestAbortedException {
      return null;
    } on TimeoutException {
      if (!abort.isCompleted) abort.complete();
      if (!_isCurrent(generation)) return null;
      throw const FeedSourceException(
        'Pixiv 画师作品读取超时，请重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!abort.isCompleted) abort.complete();
      if (!_isCurrent(generation)) return null;
      throw const FeedSourceException(
        '无法连接 Pixiv，请检查网络。',
        failureKind: FeedFailureKind.network,
      );
    } finally {
      _activeAborts.remove(abort);
    }
    if (!_isCurrent(generation)) return null;
    if (!response.isOk) {
      throw pixivResponseFailure(response, label: 'Pixiv 画师作品');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) throw _invalid;
    if (decoded['error'] == true) {
      final message = decoded['message'];
      if (message is String &&
          RegExp(r'登录|登入|ログイン|log\s*in|sign\s*in', caseSensitive: false)
              .hasMatch(message)) {
        throw const FeedSourceException(
          'Pixiv 登录态已失效，请在内置网页重新登录并同步。',
          failureKind: FeedFailureKind.authExpired,
        );
      }
      throw const FeedSourceException('Pixiv 暂时无法读取该画师作品。');
    }
    if (decoded['body'] is! Map) throw _invalid;
    return decoded;
  }

  /// 第一次请求固定作品 ID 快照，后续仅取相应切片。新增作品不会挤动旧游标。
  List<String> _readIds(Map profile) {
    final body = profile['body'] as Map;
    final ids = <String>{};
    if (!body.containsKey('illusts') && !body.containsKey('manga')) {
      throw _invalid;
    }
    for (final key in ['illusts', 'manga']) {
      if (!body.containsKey(key)) continue;
      final works = body[key];
      if (works is List && works.isEmpty) continue;
      if (works is! Map) throw _invalid;
      for (final id in works.keys) {
        if (id is! String || (int.tryParse(id) ?? 0) <= 0) throw _invalid;
        ids.add(id);
      }
    }
    return ids.toList()..sort((a, b) => int.parse(b).compareTo(int.parse(a)));
  }

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (_disposed) return const FeedPage(items: []);
    if (extractCookieValue(pixivCookie, 'phpsessid') == null) {
      throw const FeedSourceException(
        '需先在内置网页登录 Pixiv 并同步登录态。',
        notConfigured: true,
      );
    }
    if (pixivUserId(artist.identifier) == null || limit <= 0) throw _invalid;
    final first = cursor == null || cursor.isEmpty;
    final generation = first ? ++_generation : _generation;
    try {
      if (first) {
        final profile = await _get('all', generation);
        if (profile == null || !_isCurrent(generation)) {
          return const FeedPage(items: []);
        }
        _workIds = _readIds(profile);
      }
      final ids = _workIds;
      final offset = first ? 0 : int.tryParse(cursor);
      if (ids == null || offset == null || offset < 0 || offset > ids.length) {
        throw const FeedSourceException(
          '画师作品列表已更新，请刷新。',
          failureKind: FeedFailureKind.cursorExpired,
        );
      }
      if (offset == ids.length) return const FeedPage(items: []);
      final batch = ids.skip(offset).take(limit).toSet();
      final query = [
        for (final id in batch) 'ids[]=${Uri.encodeQueryComponent(id)}',
        'work_category=illustManga',
        'is_first_page=${first ? 1 : 0}',
      ].join('&');
      final works = await _get('illusts?$query', generation);
      if (works == null || !_isCurrent(generation)) {
        return const FeedPage(items: []);
      }
      final values = works['body']['works'];
      if (values is! Map && !(values is List && values.isEmpty)) throw _invalid;
      final items =
          parsePixivUserIllustsJson(works, artist: artist, requestedIds: batch);
      final next = offset + batch.length;
      return FeedPage(
          items: items, nextCursor: next < ids.length ? '$next' : null);
    } on FormatException {
      if (!_isCurrent(generation)) return const FeedPage(items: []);
      throw _invalid;
    } on TypeError {
      if (!_isCurrent(generation)) return const FeedPage(items: []);
      throw _invalid;
    }
  }
}

/// 只接收画师作品清单中请求过的条目，不把其他作者或额外推荐归到当前画师。
List<FeedItem> parsePixivUserIllustsJson(
  Object? decoded, {
  required FollowedArtist artist,
  Set<String>? requestedIds,
}) {
  final body = decoded is Map ? decoded['body'] : null;
  final works = body is Map ? body['works'] : null;
  if (works is! Map) return const [];

  final items = <FeedItem>[];
  for (final entry in works.entries) {
    if (requestedIds != null && !requestedIds.contains(entry.key)) continue;
    final raw = entry.value;
    if (raw is! Map) continue;
    final parsed = parsePixivIllustMap(
      raw,
      fallbackAuthor: artist.name,
      profileUserId: pixivUserId(artist.identifier),
    );
    if (parsed != null && parsed.id == 'pixiv:${entry.key}') items.add(parsed);
  }
  items.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
  return items;
}

String? _headerValue(Map<String, String> headers, String lowerName) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == lowerName) return entry.value;
  }
  return null;
}

bool _isRedirectStatus(int status) =>
    status == 301 ||
    status == 302 ||
    status == 303 ||
    status == 307 ||
    status == 308;

bool _isSameXOrigin(Uri target, Uri origin) {
  if (target.scheme.toLowerCase() != 'https' ||
      origin.scheme.toLowerCase() != 'https') {
    return false;
  }
  if (target.userInfo.isNotEmpty) return false;
  return target.host.toLowerCase() == 'x.com' &&
      origin.host.toLowerCase() == 'x.com' &&
      _effectivePort(target) == _effectivePort(origin);
}

int _effectivePort(Uri uri) {
  if (uri.hasPort) return uri.port;
  return uri.scheme.toLowerCase() == 'https' ? 443 : 80;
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

int? _asPositiveInt(Object? raw) {
  if (raw is int && raw > 0) return raw;
  if (raw is num && raw > 0) return raw.toInt();
  return null;
}
