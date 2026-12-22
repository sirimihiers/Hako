import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'feed_source.dart';
import 'managed_http_feed_source.dart';
import 'metadata_url.dart';

/// DeviantArt 适配器：读取一个标签下的公开作品，使用官方 API 的 client credentials 授权。
///
/// 需要先在 https://www.deviantart.com/developers/ 注册应用，拿到 Client ID 和 Client Secret。
/// 凭据通过编译参数传入，不写进代码或仓库，例如：
///
///   flutter run --dart-define=DEVIANTART_CLIENT_ID=xxx --dart-define=DEVIANTART_CLIENT_SECRET=yyy
///
/// 没有传入凭据时，这个来源会报 notConfigured，发现页会提示去配置。
class DeviantArtFeedSource extends FeedSource with ManagedHttpFeedSource {
  DeviantArtFeedSource({
    required this.tag,
    http.Client? client,
    this.clientId = const String.fromEnvironment('DEVIANTART_CLIENT_ID'),
    this.clientSecret =
        const String.fromEnvironment('DEVIANTART_CLIENT_SECRET'),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  /// 要浏览的标签，例如 `anime`。每个标签是一个来源。
  final String tag;
  final String clientId;
  final String clientSecret;
  final http.Client _client;
  final bool _ownsClient;

  String? _accessToken;
  DateTime _tokenExpiresAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void closeOwnedResources() {
    if (_ownsClient) _client.close();
  }

  @override
  SourceId get id => SourceId.deviantArt;

  @override
  String get key => 'deviantart:$tag';

  @override
  String get displayName => 'DeviantArt';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        paginationMode: SourcePaginationMode.offset,
        authKind: SourceAuthKind.oauthClientCredentials,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    final generation = beginRequest();
    if (clientId.isEmpty || clientSecret.isEmpty) {
      throw const FeedSourceException(
        '还没有配置 DeviantArt API 凭据',
        notConfigured: true,
      );
    }

    final token = await _token(generation);
    if (token == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final uri = Uri.https('www.deviantart.com', '/api/v1/oauth2/browse/tags', {
      'tag': tag,
      'offset': '$offset',
      'limit': '24',
      'mature_content': 'false',
    });
    final http.Response? response;
    try {
      response = await sendRequest(
        _client,
        generation,
        (abort) => http.AbortableRequest('GET', uri, abortTrigger: abort)
          ..headers['Authorization'] = 'Bearer $token',
      );
    } on TimeoutException {
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
      throw const FeedSourceException(
        'DeviantArt 连接超时，请稍后重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
      throw const FeedSourceException(
        'DeviantArt 连接失败，请检查网络后重试。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    if (response.statusCode == 401) {
      // 令牌失效，下次请求会重新授权。
      _accessToken = null;
    }
    if (response.statusCode != 200) {
      throw FeedSourceException(
        'DeviantArt 读取标签 $tag 返回 ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FeedSourceException(
          'DeviantArt 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      final hasMore = decoded['has_more'] == true;
      final nextOffset = (decoded['next_offset'] as num?)?.toInt();
      if (!isRequestCurrent(generation)) return const FeedPage(items: []);
      return FeedPage(
        items: parseBrowseResults(decoded, tag: tag),
        nextCursor: hasMore && nextOffset != null ? '$nextOffset' : null,
      );
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'DeviantArt 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'DeviantArt 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }

  /// 取得访问令牌；有效期内重复使用，不重复授权。
  Future<String?> _token(int generation) async {
    final cached = _accessToken;
    if (cached != null && DateTime.now().isBefore(_tokenExpiresAt)) {
      return cached;
    }

    final http.Response? response;
    try {
      response = await sendRequest(
        _client,
        generation,
        (abort) => http.AbortableRequest(
          'POST',
          Uri.https('www.deviantart.com', '/oauth2/token'),
          abortTrigger: abort,
        )..bodyFields = {
            'grant_type': 'client_credentials',
            'client_id': clientId,
            'client_secret': clientSecret,
          },
      );
    } on TimeoutException {
      if (!isRequestCurrent(generation)) return null;
      throw const FeedSourceException(
        'DeviantArt 连接超时，请稍后重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!isRequestCurrent(generation)) return null;
      throw const FeedSourceException(
        'DeviantArt 连接失败，请检查网络后重试。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response == null || !isRequestCurrent(generation)) return null;
    if (response.statusCode != 200) {
      throw FeedSourceException(
        'DeviantArt 授权失败（${response.statusCode}），请检查 API 凭据',
        httpStatus: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FeedSourceException(
          'DeviantArt 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      final token = decoded['access_token'] as String?;
      if (token == null) {
        throw const FeedSourceException(
          'DeviantArt 授权返回的内容不完整',
          failureKind: FeedFailureKind.parseError,
        );
      }
      if (!isRequestCurrent(generation)) return null;
      final lifetime = (decoded['expires_in'] as num?)?.toInt() ?? 3600;
      _accessToken = token;
      // 提前 60 秒过期，避免用到刚好失效的令牌。
      _tokenExpiresAt = DateTime.now().add(Duration(seconds: lifetime - 60));
      return token;
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'DeviantArt 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'DeviantArt 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }
}

/// 把 browse 接口的 results 转成统一条目。没有图片地址的作品（例如文字作品）跳过。
List<FeedItem> parseBrowseResults(
  Map<String, dynamic> json, {
  required String tag,
}) {
  final results = json['results'] as List<dynamic>? ?? const [];
  final items = <FeedItem>[];

  for (final raw in results) {
    if (raw is! Map<String, dynamic>) continue;
    final deviationId = raw['deviationid'] as String?;
    final content = raw['content'] as Map<String, dynamic>?;
    final src = content?['src'] as String?;
    if (deviationId == null || src == null) continue;

    final thumbs = raw['thumbs'] as List<dynamic>? ?? const [];
    final thumbnailUrl = thumbs.isEmpty
        ? null
        : (thumbs.first as Map<String, dynamic>)['src'] as String?;
    final author = raw['author'] as Map<String, dynamic>?;
    final published = parseFlexiblePublishedDate(raw['published_time']);
    final rawTitle = (raw['title'] as String?)?.trim();
    final title =
        (rawTitle == null || rawTitle.isEmpty) ? null : rawTitle;

    items.add(
      FeedItem(
        id: 'deviantart:$deviationId',
        source: SourceId.deviantArt,
        kind: MediaKind.image,
        // DeviantArt 只给出“成熟内容”标记，无法区分成人和敏感，统一按敏感处理（模糊显示）。
        rating: raw['is_mature'] == true
            ? ContentRating.sensitive
            : ContentRating.general,
        mediaUrl: src,
        thumbnailUrl: thumbnailUrl,
        pageUrl: raw['url'] as String? ?? 'https://www.deviantart.com',
        authorName: author?['username'] as String? ?? '',
        authorAvatarUrl: AvatarSource.deviantArt.read(author?['usericon']),
        tags: [tag],
        publishedAt: published.date ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        hasVerifiedPublishedAt: published.date != null,
        publishedAtDateOnly: published.dateOnly,
        title: title,
        rawTitle: title,
        width: (content?['width'] as num?)?.toInt(),
        height: (content?['height'] as num?)?.toInt(),
      ),
    );
  }
  return items;
}
