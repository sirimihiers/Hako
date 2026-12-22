import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../shared/media_headers.dart';
import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'booru_metadata.dart';
import 'booru_refresh_pager.dart';
import 'feed_source.dart';
import 'managed_http_feed_source.dart';

const _videoExts = {'mp4', 'webm', 'mov', 'm4v'};
const _imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp'};

/// Native post orders documented by Danbooru's Help:Cheatsheet.
enum DanbooruTagSort {
  favorites('收藏数（站内）', 'favcount'),
  upvotes('赞成票（站内）', 'upvotes'),
  score('净评分（站内）', 'score'),
  newest('最新（站内）', 'id_desc'),
  oldest('最早（站内）', 'id_asc');

  const DanbooruTagSort(this.label, this.order);
  final String label;
  final String order;

  /// The order metatag counts against Danbooru's anonymous two-tag limit.
  /// Only add it to one plain positive tag; leave manual metatags and complex
  /// queries untouched, especially existing order expressions.
  static bool supportsTags(String tags) {
    final value = tags.trim();
    return value.isNotEmpty &&
        !value.startsWith('-') &&
        !value.startsWith('~') &&
        value.toLowerCase() != 'or' &&
        value.toLowerCase() != 'and' &&
        !RegExp(r'[\s:()]').hasMatch(value);
  }
}

/// Danbooru 适配器：二次元插画与动图视频站，使用公开 `/posts.json` 接口。
///
/// 免登录读取（匿名查询最多支持 2 个标签），原生支持 mp4/webm 视频、完整标签与四级分级。
class DanbooruFeedSource extends FeedSource with ManagedHttpFeedSource {
  DanbooruFeedSource({
    this.tags = '',
    this.limit = 25,
    this.host = 'danbooru.donmai.us',
    http.Client? client,
    DanbooruTagSort? searchOrder,
    bool rotatePageOnRefresh = false,
    DateTime Function()? clock,
  })  : searchOrder = DanbooruTagSort.supportsTags(tags) ? searchOrder : null,
        _client = client ?? http.Client(),
        _ownsClient = client == null,
        _refreshPager = rotatePageOnRefresh &&
                !(DanbooruTagSort.supportsTags(tags) && searchOrder != null)
            ? BooruRefreshPager(clock: clock)
            : null;

  /// 可选搜索标签（空格分隔）；留空返回最新作品。
  final String tags;
  final int limit;
  final String host;
  final http.Client _client;
  final bool _ownsClient;
  final DanbooruTagSort? searchOrder;
  final BooruRefreshPager? _refreshPager;

  @override
  void closeOwnedResources() {
    if (_ownsClient) _client.close();
  }

  DanbooruFeedSource withSearchOrder(DanbooruTagSort sort) =>
      DanbooruFeedSource(
        tags: tags,
        limit: limit,
        host: host,
        // 自建客户端由派生实例各自持有独立生命周期；仅外部注入客户端共享。
        client: _ownsClient ? null : _client,
        searchOrder: sort,
      );

  @override
  SourceId get id => SourceId.danbooru;

  @override
  String get displayName => 'Danbooru';

  @override
  SourceCapabilities get capabilities => SourceCapabilities(
        presentation: SourcePresentation.aggregate,
        requiresSourceOrder: searchOrder != null,
        paginationMode: SourcePaginationMode.pageNumber,
        supportsRemoteTagSearch: true,
        trustsRemoteTagAliases: true,
        supportsExcludeTags: true,
        remoteSortKind: SourceRemoteSortKind.danbooruTagOrder,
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
    final query = searchOrder == null
        ? tags.trim()
        : '${tags.trim()} order:${searchOrder!.order}';
    final params = <String, String>{
      'limit': '$limit',
      'page': '$page',
      if (query.isNotEmpty) 'tags': query,
    };
    final uri = Uri.https(host, '/posts.json', params);
    final http.Response? response;
    try {
      response = await sendRequest(
        _client,
        generation,
        (abort) => http.AbortableRequest('GET', uri, abortTrigger: abort)
          ..headers.addAll(const {
            'Accept': 'application/json',
            'User-Agent': hakoUserAgent,
          }),
      );
    } on TimeoutException {
      if (!isRequestCurrent(generation)) return null;
      throw const FeedSourceException(
        'Danbooru 连接超时，请稍后重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!isRequestCurrent(generation)) return null;
      throw const FeedSourceException(
        'Danbooru 连接失败，请检查网络后重试。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response == null || !isRequestCurrent(generation)) {
      return null;
    }

    if (response.statusCode != 200) {
      throw FeedSourceException(
        'Danbooru 返回 HTTP ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List) {
        throw const FeedSourceException(
          'Danbooru 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }

      final items = parseDanbooruPosts(decoded, host: host);
      if (!isRequestCurrent(generation)) return null;
      final nextCursor = decoded.length >= limit ? '${page + 1}' : null;
      return FeedPage(items: items, nextCursor: nextCursor);
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'Danbooru 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'Danbooru 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }
}

/// 将 Danbooru `/posts.json` 的数组解析为统一 [FeedItem]。
List<FeedItem> parseDanbooruPosts(
  List<dynamic> rawPosts, {
  String host = 'danbooru.donmai.us',
}) {
  final items = <FeedItem>[];
  for (final raw in rawPosts) {
    if (raw is! Map<String, dynamic>) continue;
    final id = raw['id'];
    if (id == null) continue;

    final resolved = _resolveMedia(raw);
    if (resolved == null) continue;
    final (kind, mediaUrl, thumbUrl, hasVerifiedOriginal) = resolved;

    final tags = _splitTags(raw['tag_string']);
    final pageUrl = 'https://$host/posts/$id';
    final metadata = booruMetadata(
      raw,
      tags,
      pageUrl: pageUrl,
    );

    final rating = _parseRating(raw['rating']);
    final published = parseFlexiblePublishedDate(raw['created_at']);

    items.add(
      FeedItem(
        id: 'danbooru:$id',
        source: SourceId.danbooru,
        kind: kind,
        rating: rating,
        hasExplicitAdultRating: rating == ContentRating.adult,
        hasVerifiedOriginal: hasVerifiedOriginal,
        mediaUrl: mediaUrl,
        thumbnailUrl: thumbUrl,
        pageUrl: pageUrl,
        originSourceUrl: metadata.originSourceUrl,
        authorName: metadata.authorName,
        authorRole: metadata.authorRole,
        title: metadata.title,
        tags: tags,
        publishedAt: published.date ?? DateTime.now().toUtc(),
        hasVerifiedPublishedAt: published.date != null,
        publishedAtDateOnly: published.dateOnly,
        width: _positiveInt(raw['image_width']),
        height: _positiveInt(raw['image_height']),
        durationSeconds:
            kind == MediaKind.video ? _parseDurationSeconds(raw) : null,
      ),
    );
  }
  return items;
}

bool _danbooruDownloadAllowed(Map<String, dynamic> raw) =>
    raw['is_banned'] != true &&
    raw['is_deleted'] != true &&
    raw['is_flagged'] != true &&
    raw['downloadable'] != false &&
    raw['can_download'] != false;

/// 解析媒体类型、原文件/播放地址、缩略图以及是否存在已确认原图。
/// 兼容 mp4/webm 直链视频，以及 ugoira(zip) 在 `media_asset.variants` 里提供的 sample mp4。
(MediaKind, String, String?, bool)? _resolveMedia(Map<String, dynamic> raw) {
  final fileUrl = _httpUrl(raw['file_url']);
  final largeUrl = _httpUrl(raw['large_file_url']);
  final previewUrl = _httpUrl(raw['preview_file_url']);
  final ext = (raw['file_ext']?.toString() ?? '').toLowerCase();
  final downloadAllowed = _danbooruDownloadAllowed(raw);

  if (_videoExts.contains(ext) && fileUrl != null) {
    return (MediaKind.video, fileUrl, previewUrl ?? largeUrl, downloadAllowed);
  }

  // Ugoira 原始文件是 zip，如果 media_asset.variants 里有转码好的 mp4/webm 变体就直接按视频播。
  if (ext == 'zip') {
    final variantVideo = _findVideoVariant(raw['media_asset']);
    if (variantVideo != null) {
      return (
        MediaKind.video,
        variantVideo,
        previewUrl ?? largeUrl,
        downloadAllowed,
      );
    }
    return null;
  }

  final imageUrl = fileUrl ?? largeUrl;
  final hasVerifiedOriginal = fileUrl != null && downloadAllowed;
  if (_imageExts.contains(ext) && imageUrl != null) {
    return (
      MediaKind.image,
      imageUrl,
      largeUrl ?? previewUrl ?? imageUrl,
      hasVerifiedOriginal,
    );
  }

  // 缺 file_ext 但给了有效地址时，按路径后缀兜底判断。
  if (imageUrl != null) {
    final path = Uri.tryParse(imageUrl)?.path.toLowerCase() ?? '';
    if (_videoExts.any((e) => path.endsWith('.$e'))) {
      return (MediaKind.video, imageUrl, previewUrl, hasVerifiedOriginal);
    }
    if (_imageExts.any((e) => path.endsWith('.$e'))) {
      return (
        MediaKind.image,
        imageUrl,
        largeUrl ?? previewUrl ?? imageUrl,
        hasVerifiedOriginal,
      );
    }
  }
  return null;
}

String? _findVideoVariant(Object? mediaAsset) {
  if (mediaAsset is! Map<String, dynamic>) return null;
  final variants = mediaAsset['variants'];
  if (variants is! List) return null;
  for (final v in variants) {
    if (v is! Map<String, dynamic>) continue;
    final url = _httpUrl(v['url']);
    final ext = (v['file_ext']?.toString() ?? '').toLowerCase();
    if (url != null && _videoExts.contains(ext)) return url;
  }
  return null;
}

/// Danbooru 四级分级：g=全年龄，s/q=敏感，e=成人（NSFW）。
ContentRating _parseRating(Object? raw) => switch (raw?.toString()) {
      'g' => ContentRating.general,
      's' || 'q' => ContentRating.sensitive,
      'e' => ContentRating.adult,
      _ => ContentRating.sensitive,
    };

List<String> _splitTags(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return const [];
  return raw.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
}

String? _httpUrl(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  return null;
}

int? _positiveInt(Object? value) {
  if (value is num && value > 0) return value.toInt();
  return null;
}

int? _parseDurationSeconds(Map<String, dynamic> raw) {
  final mediaAsset = raw['media_asset'];
  return mediaAsset is Map
      ? parseDurationSecondsText(mediaAsset['duration'])
      : null;
}
