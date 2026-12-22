import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'booru_metadata.dart';
import 'booru_refresh_pager.dart';
import 'feed_source.dart';
import 'managed_http_feed_source.dart';

const _videoExts = {'mp4', 'webm', 'mov', 'm4v'};
const _imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp'};

/// Sakugabooru 适配器：二次元原画/作画视频与关键帧站，使用公开 Moebooru JSON 接口。
///
/// 免登录读取，原生提供高清 MP4/WebM 视频、预览缩略图、宽高、分级和完整标签。
class SakugabooruFeedSource extends FeedSource with ManagedHttpFeedSource {
  SakugabooruFeedSource({
    this.tags = '',
    this.limit = 25,
    this.host = 'www.sakugabooru.com',
    http.Client? client,
    bool rotatePageOnRefresh = false,
    DateTime Function()? clock,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _refreshPager =
            rotatePageOnRefresh ? BooruRefreshPager(clock: clock) : null;

  /// 可选标签过滤（空格分隔）；留空则返回最新作画视频与条目。
  final String tags;
  final int limit;
  final String host;
  final http.Client _client;
  final bool _ownsClient;
  final BooruRefreshPager? _refreshPager;

  @override
  void closeOwnedResources() {
    if (_ownsClient) _client.close();
  }

  @override
  SourceId get id => SourceId.sakugabooru;

  @override
  String get displayName => 'Sakugabooru';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.aggregate,
        paginationMode: SourcePaginationMode.pageNumber,
        supportsRemoteTagSearch: true,
        trustsRemoteTagAliases: true,
        supportsExcludeTags: true,
        supportsVideoMedia: true,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (disposed) return const FeedPage(items: []);
    final generation = beginRequest();
    final pager = _refreshPager;
    final page = pager != null
        ? pager.resolvePage(cursor)
        : (int.tryParse(cursor ?? '') ?? 1);
    final result = await _fetchSinglePage(page, generation);
    if (result == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    if (cursor == null && pager != null && page > 1 && result.items.isEmpty) {
      final fallback = await _fetchSinglePage(1, generation);
      if (fallback == null || !isRequestCurrent(generation)) {
        return const FeedPage(items: []);
      }
      pager.recordPage(1, hasNextPage: fallback.nextCursor != null);
      return fallback;
    }
    pager?.recordPage(page, hasNextPage: result.nextCursor != null);
    return result;
  }

  Future<FeedPage?> _fetchSinglePage(int page, int generation) async {
    final params = <String, String>{
      'api_version': '2',
      'include_tags': '1',
      'limit': '$limit',
      'page': '$page',
      if (tags.trim().isNotEmpty) 'tags': tags.trim(),
    };
    final uri = Uri.https(host, '/post.json', params);
    final http.Response? response;
    try {
      response = await sendRequest(
        _client,
        generation,
        (abort) => http.AbortableRequest('GET', uri, abortTrigger: abort)
          ..headers.addAll(const {
            'Accept': 'application/json',
            'User-Agent': 'hako/0.1 (personal anime archive)',
          }),
      );
    } on TimeoutException {
      if (!isRequestCurrent(generation)) return null;
      throw const FeedSourceException(
        'Sakugabooru 连接超时，请稍后重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!isRequestCurrent(generation)) return null;
      throw const FeedSourceException(
        'Sakugabooru 连接失败，请检查网络后重试。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response == null || !isRequestCurrent(generation)) {
      return null;
    }

    if (response.statusCode != 200) {
      throw FeedSourceException(
        'Sakugabooru 返回 HTTP ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }

    try {
      final decoded = decodeMoebooruPosts(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      if (decoded == null) {
        throw const FeedSourceException(
          'Sakugabooru 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }

      final items = parseSakugabooruPosts(
        decoded.posts,
        host: host,
        tagTypes: decoded.tagTypes,
      );
      if (!isRequestCurrent(generation)) return null;
      final nextCursor = decoded.posts.length >= limit ? '${page + 1}' : null;
      return FeedPage(items: items, nextCursor: nextCursor);
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'Sakugabooru 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'Sakugabooru 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }
}

/// 将 Sakugabooru `/post.json` 的数组解析为统一 [FeedItem]。
List<FeedItem> parseSakugabooruPosts(
  List<dynamic> rawPosts, {
  Map<String, String> tagTypes = const {},
  String host = 'www.sakugabooru.com',
}) {
  final items = <FeedItem>[];
  for (final raw in rawPosts) {
    if (raw is! Map<String, dynamic>) continue;
    final id = raw['id'];
    final fileUrl = _normalizeUrl(raw['file_url']);
    if (id == null || fileUrl == null) continue;

    final ext = _extOf(raw['file_ext'], fileUrl);
    final MediaKind kind;
    if (_videoExts.contains(ext)) {
      kind = MediaKind.video;
    } else if (_imageExts.contains(ext)) {
      kind = MediaKind.image;
    } else {
      continue;
    }

    final previewUrl =
        _normalizeUrl(raw['preview_url']) ?? _normalizeUrl(raw['sample_url']);
    final tags = _splitTags(raw['tags']);
    final pageUrl = 'https://$host/post/show/$id';
    final metadata = booruMetadata(
      raw,
      tags,
      pageUrl: pageUrl,
      tagTypes: tagTypes,
    );

    final rating = _parseRating(raw['rating']);
    final published = parseFlexiblePublishedDate(raw['created_at']);

    items.add(
      FeedItem(
        id: 'sakugabooru:$id',
        source: SourceId.sakugabooru,
        kind: kind,
        rating: rating,
        hasExplicitAdultRating: rating == ContentRating.adult,
        mediaUrl: fileUrl,
        thumbnailUrl: previewUrl ?? (kind == MediaKind.image ? fileUrl : null),
        pageUrl: pageUrl,
        originSourceUrl: metadata.originSourceUrl,
        authorName: metadata.authorName,
        authorRole: metadata.authorRole,
        title: metadata.title,
        tags: tags,
        publishedAt: published.date ?? DateTime.now().toUtc(),
        hasVerifiedPublishedAt: published.date != null,
        publishedAtDateOnly: published.dateOnly,
        width: _positiveInt(raw['width']),
        height: _positiveInt(raw['height']),
        durationSeconds:
            kind == MediaKind.video ? _parseVideoDuration(raw) : null,
      ),
    );
  }
  return items;
}

ContentRating _parseRating(Object? raw) => switch (raw?.toString()) {
      's' => ContentRating.general,
      'q' => ContentRating.sensitive,
      'e' => ContentRating.adult,
      _ => ContentRating.sensitive,
    };

List<String> _splitTags(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return const [];
  return raw
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
}

String? _normalizeUrl(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.startsWith('//')) return 'https:$s';
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  return null;
}

String _extOf(Object? extField, String url) {
  if (extField is String && extField.trim().isNotEmpty) {
    return extField.trim().toLowerCase();
  }
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) return '';
  return path.substring(dot + 1);
}

int? _positiveInt(Object? value) {
  if (value is num && value > 0) return value.toInt();
  return null;
}

int? _parseVideoDuration(Map<String, dynamic> raw) {
  final mediaAsset = raw['media_asset'];
  return parseDurationSecondsText(raw['duration']) ??
      (mediaAsset is Map
          ? parseDurationSecondsText(mediaAsset['duration'])
          : null);
}
