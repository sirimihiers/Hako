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

/// 自定义 Booru 订阅源协议类型。
enum CustomSourceType {
  moebooru(
    'Moebooru',
    '/post.json',
    '兼容 Yande.re / Konachan / Sakugabooru 等站点',
  ),
  danbooru(
    'Danbooru',
    '/posts.json',
    '兼容 Danbooru / Safebooru 等站点',
  ),
  gelbooru(
    'Gelbooru',
    '/index.php?page=dapi&s=post&q=index&json=1',
    '兼容 Safebooru.org / Gelbooru 等站点',
  );

  const CustomSourceType(this.label, this.endpointHint, this.description);

  final String label;
  final String endpointHint;
  final String description;

  static CustomSourceType? tryFromName(Object? raw) {
    if (raw is! String) return null;
    for (final value in CustomSourceType.values) {
      if (value.name == raw) return value;
    }
    return null;
  }
}

/// 将用户输入的域名或完整 URL 规范化为可用于 HTTPS 请求的 host（可含端口）。
String normalizeCustomSourceHost(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final candidate = trimmed.contains('://') ? trimmed : 'https://$trimmed';
  final uri = Uri.tryParse(candidate);
  if (uri == null || uri.host.isEmpty) return '';
  final host = uri.host.toLowerCase();
  if (host.contains(' ') || !host.contains('.')) return '';
  return uri.hasPort ? '$host:${uri.port}' : host;
}

/// 手动添加的自定义 Booru 订阅源配置。
class CustomSourceConfig {
  const CustomSourceConfig({
    required this.id,
    required this.name,
    required this.type,
    required this.host,
    this.tags = '',
    this.enabled = true,
  });

  final String id;
  final String name;
  final CustomSourceType type;
  final String host;
  final String tags;
  final bool enabled;

  CustomSourceConfig copyWith({
    String? id,
    String? name,
    CustomSourceType? type,
    String? host,
    String? tags,
    bool? enabled,
  }) {
    return CustomSourceConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      host: host ?? this.host,
      tags: tags ?? this.tags,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'host': host,
        'tags': tags,
        'enabled': enabled,
      };

  static CustomSourceConfig? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String? ?? '').trim();
    final name = (raw['name'] as String? ?? '').trim();
    final host = normalizeCustomSourceHost(raw['host'] as String? ?? '');
    final type = CustomSourceType.tryFromName(raw['type']);
    if (id.isEmpty || name.isEmpty || host.isEmpty || type == null) return null;
    return CustomSourceConfig(
      id: id,
      name: name,
      type: type,
      host: host,
      tags: (raw['tags'] as String? ?? '').trim(),
      enabled: raw['enabled'] != false,
    );
  }

  factory CustomSourceConfig.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('无效的自定义订阅源配置');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomSourceConfig &&
          id == other.id &&
          name == other.name &&
          type == other.type &&
          host == other.host &&
          tags == other.tags &&
          enabled == other.enabled;

  @override
  int get hashCode => Object.hash(id, name, type, host, tags, enabled);
}

/// 添加自定义订阅源时提供的一键预设。
class CustomSourcePreset {
  const CustomSourcePreset({
    required this.name,
    required this.host,
    required this.type,
    this.defaultTags = '',
  });

  final String name;
  final String host;
  final CustomSourceType type;
  final String defaultTags;
}

const List<CustomSourcePreset> customSourcePresets = [
  CustomSourcePreset(
    name: 'Yande.re',
    host: 'yande.re',
    type: CustomSourceType.moebooru,
  ),
  CustomSourcePreset(
    name: 'Konachan',
    host: 'konachan.net',
    type: CustomSourceType.moebooru,
  ),
  CustomSourcePreset(
    name: 'Safebooru',
    host: 'safebooru.org',
    type: CustomSourceType.gelbooru,
  ),
];

/// 自定义 Booru 通用适配器：按配置协议访问 Moebooru / Danbooru / Gelbooru 接口。
class CustomBooruFeedSource extends FeedSource with ManagedHttpFeedSource {
  CustomBooruFeedSource({
    required this.config,
    String? tags,
    this.limit = 25,
    http.Client? client,
    bool rotatePageOnRefresh = false,
    DateTime Function()? clock,
  })  : tags = (tags ?? config.tags).trim(),
        _client = client ?? http.Client(),
        _ownsClient = client == null,
        _refreshPager = rotatePageOnRefresh
            ? BooruRefreshPager(
                startPage: config.type == CustomSourceType.gelbooru ? 0 : 1,
                clock: clock,
              )
            : null;

  final CustomSourceConfig config;
  final String tags;
  final int limit;
  final http.Client _client;
  final bool _ownsClient;
  final BooruRefreshPager? _refreshPager;

  @override
  void closeOwnedResources() {
    if (_ownsClient) _client.close();
  }

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'custom:${config.id}';

  @override
  String get requestSiteKey =>
      Uri.tryParse('https://${config.host}')?.host.replaceFirst(RegExp(r'^www\.'), '') ??
      super.requestSiteKey;

  @override
  String get displayName =>
      config.name.trim().isNotEmpty ? config.name.trim() : id.label;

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
    final host = normalizeCustomSourceHost(config.host);
    if (host.isEmpty) {
      throw FeedSourceException(
        '${config.name} 未配置有效的站点域名',
        notConfigured: true,
      );
    }
    final pager = _refreshPager;
    final startPage = config.type == CustomSourceType.gelbooru ? 0 : 1;
    final page = pager != null
        ? pager.resolvePage(cursor)
        : (int.tryParse(cursor ?? '') ?? startPage);
    final effectiveCursor = cursor ?? (pager != null ? '$page' : null);
    final result = await _fetchSinglePage(
      host: host,
      cursor: effectiveCursor,
      generation: generation,
    );
    if (result == null || !isRequestCurrent(generation)) {
      return const FeedPage(items: []);
    }
    if (cursor == null &&
        pager != null &&
        page > startPage &&
        result.items.isEmpty) {
      final fallback = await _fetchSinglePage(
        host: host,
        cursor: '$startPage',
        generation: generation,
      );
      if (fallback == null || !isRequestCurrent(generation)) {
        return const FeedPage(items: []);
      }
      pager.recordPage(startPage, hasNextPage: fallback.nextCursor != null);
      return fallback;
    }
    pager?.recordPage(page, hasNextPage: result.nextCursor != null);
    return result;
  }

  Future<FeedPage?> _fetchSinglePage({
    required String host,
    required String? cursor,
    required int generation,
  }) async {
    final uri = _buildRequestUri(host: host, cursor: cursor);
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
      throw FeedSourceException(
        '${config.name} 连接超时，请稍后重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      if (!isRequestCurrent(generation)) return null;
      throw FeedSourceException(
        '${config.name} 连接失败，请检查网络后重试。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response == null || !isRequestCurrent(generation)) {
      return null;
    }

    if (response.statusCode != 200) {
      throw FeedSourceException(
        '${config.name} 返回 HTTP ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }

    try {
      final bodyText = utf8.decode(response.bodyBytes).trim();
      if (bodyText.isEmpty && config.type == CustomSourceType.gelbooru) {
        return const FeedPage(items: []);
      }

      final decoded = jsonDecode(bodyText);
      final moe = config.type == CustomSourceType.moebooru
          ? decodeMoebooruPosts(decoded)
          : null;
      final rawPosts = moe?.posts ?? _extractPostList(decoded);
      if (rawPosts == null) {
        throw FeedSourceException(
          '${config.name} 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }

      final items = switch (config.type) {
        CustomSourceType.moebooru => parseCustomMoebooruPosts(
            rawPosts,
            tagTypes: moe?.tagTypes ?? const {},
            config: config,
            host: host,
          ),
        CustomSourceType.danbooru => parseCustomDanbooruPosts(
            rawPosts,
            config: config,
            host: host,
          ),
        CustomSourceType.gelbooru => parseCustomGelbooruPosts(
            rawPosts,
            config: config,
            host: host,
          ),
      };

      if (!isRequestCurrent(generation)) return null;
      final nextCursor = _nextCursor(cursor: cursor, rawCount: rawPosts.length);
      return FeedPage(items: items, nextCursor: nextCursor);
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw FeedSourceException(
        '${config.name} 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw FeedSourceException(
        '${config.name} 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }

  Uri _buildRequestUri({required String host, String? cursor}) =>
      buildCustomBooruRequest(
          host: host, type: config.type, limit: limit, tags: tags, cursor: cursor);

  List<dynamic>? _extractPostList(Object? decoded) {
    if (decoded is List) return decoded;
    if (config.type == CustomSourceType.gelbooru &&
        decoded is Map<String, dynamic>) {
      final post = decoded['post'];
      if (post == null) return const [];
      if (post is List) return post;
    }
    return null;
  }

  String? _nextCursor({required String? cursor, required int rawCount}) {
    if (rawCount < limit) return null;
    if (config.type == CustomSourceType.gelbooru) {
      final pid = int.tryParse(cursor ?? '') ?? 0;
      return '${pid + 1}';
    }
    final page = int.tryParse(cursor ?? '') ?? 1;
    return '${page + 1}';
  }
}

Uri buildCustomBooruRequest({
  required String host,
  required CustomSourceType type,
  required int limit,
  String tags = '',
  String? cursor,
}) {
  final normalizedTags = tags.trim();
  return switch (type) {
    CustomSourceType.moebooru => Uri.https(host, '/post.json', {
        'api_version': '2',
        'include_tags': '1',
        'limit': '$limit',
        'page': '${int.tryParse(cursor ?? '') ?? 1}',
        if (normalizedTags.isNotEmpty) 'tags': normalizedTags,
      }),
    CustomSourceType.danbooru => Uri.https(host, '/posts.json', {
        'limit': '$limit',
        'page': '${int.tryParse(cursor ?? '') ?? 1}',
        if (normalizedTags.isNotEmpty) 'tags': normalizedTags,
      }),
    CustomSourceType.gelbooru => Uri.https(host, '/index.php', {
        'page': 'dapi',
        's': 'post',
        'q': 'index',
        'json': '1',
        'limit': '$limit',
        'pid': '${int.tryParse(cursor ?? '') ?? 0}',
        if (normalizedTags.isNotEmpty) 'tags': normalizedTags,
      }),
};
  }


/// 解析 Moebooru `/post.json`（Yande.re / Konachan / Sakugabooru 等）。
List<FeedItem> parseCustomMoebooruPosts(
  List<dynamic> rawPosts, {
  Map<String, String> tagTypes = const {},
  required CustomSourceConfig config,
  String? host,
}) {
  final resolvedHost = host ?? normalizeCustomSourceHost(config.host);
  final items = <FeedItem>[];
  for (final raw in rawPosts) {
    if (raw is! Map<String, dynamic>) continue;
    final id = raw['id'];
    final rawFileUrl = _normalizeUrl(raw['file_url']);
    final fileUrl = rawFileUrl ??
        _normalizeUrl(raw['jpeg_url']) ??
        _normalizeUrl(raw['sample_url']);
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

    final sampleUrl = _normalizeUrl(raw['sample_url']);
    final previewUrl = _normalizeUrl(raw['preview_url']);
    final thumbnailUrl = kind == MediaKind.video
        ? (previewUrl ?? sampleUrl)
        : (sampleUrl ?? previewUrl ?? fileUrl);

    final tags = _splitTags(raw['tags']);
    final pageUrl = 'https://$resolvedHost/post/show/$id';
    final metadata = booruMetadata(
      raw,
      tags,
      pageUrl: pageUrl,
      tagTypes: tagTypes,
    );

    final rating = _parseMoebooruRating(raw['rating']);
    final published = parseFlexiblePublishedDate(raw['created_at']);

    items.add(
      FeedItem(
        id: 'custom:${config.id}:$id',
        source: SourceId.custom,
        sourceLabelOverride: config.name,
        kind: kind,
        rating: rating,
        hasExplicitAdultRating: rating == ContentRating.adult,
        hasVerifiedOriginal: rawFileUrl != null && _booruDownloadAllowed(raw),
        mediaUrl: fileUrl,
        thumbnailUrl: thumbnailUrl,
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

/// 解析 Danbooru `/posts.json`（Danbooru / Safebooru 等）。
List<FeedItem> parseCustomDanbooruPosts(
  List<dynamic> rawPosts, {
  required CustomSourceConfig config,
  String? host,
}) {
  final resolvedHost = host ?? normalizeCustomSourceHost(config.host);
  final items = <FeedItem>[];
  for (final raw in rawPosts) {
    if (raw is! Map<String, dynamic>) continue;
    final id = raw['id'];
    if (id == null) continue;

    final resolved = _resolveDanbooruMedia(raw);
    if (resolved == null) continue;
    final (kind, mediaUrl, thumbUrl, hasFileUrl) = resolved;

    final tags = _splitTags(raw['tag_string'] ?? raw['tags']);
    final pageUrl = 'https://$resolvedHost/posts/$id';
    final metadata = booruMetadata(
      raw,
      tags,
      pageUrl: pageUrl,
    );

    final rating = _parseDanbooruRating(raw['rating']);
    final published = parseFlexiblePublishedDate(raw['created_at']);

    items.add(
      FeedItem(
        id: 'custom:${config.id}:$id',
        source: SourceId.custom,
        sourceLabelOverride: config.name,
        kind: kind,
        rating: rating,
        hasExplicitAdultRating: rating == ContentRating.adult,
        hasVerifiedOriginal: hasFileUrl && _booruDownloadAllowed(raw),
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
        width: _positiveInt(raw['image_width'] ?? raw['width']),
        height: _positiveInt(raw['image_height'] ?? raw['height']),
        durationSeconds:
            kind == MediaKind.video ? _parseVideoDuration(raw) : null,
      ),
    );
  }
  return items;
}

/// 解析 Gelbooru / Safebooru.org `/index.php?page=dapi&s=post&q=index&json=1`。
List<FeedItem> parseCustomGelbooruPosts(
  List<dynamic> rawPosts, {
  required CustomSourceConfig config,
  String? host,
}) {
  final resolvedHost = host ?? normalizeCustomSourceHost(config.host);
  final items = <FeedItem>[];
  for (final raw in rawPosts) {
    if (raw is! Map<String, dynamic>) continue;
    final id = raw['id'];
    if (id == null) continue;

    final directory = _nonEmpty(raw['directory']?.toString());
    final imageName = _nonEmpty(raw['image']);
    final fileUrl = _normalizeUrl(raw['file_url']) ??
        (directory != null && imageName != null
            ? 'https://$resolvedHost/images/$directory/$imageName'
            : null);
    if (fileUrl == null) continue;

    final ext = _extOf(raw['file_ext'], fileUrl);
    final MediaKind kind;
    if (_videoExts.contains(ext)) {
      kind = MediaKind.video;
    } else if (_imageExts.contains(ext)) {
      kind = MediaKind.image;
    } else {
      continue;
    }

    final sampleUrl = _normalizeUrl(raw['sample_url']);
    final previewUrl = _normalizeUrl(raw['preview_url']);
    final thumbnailUrl = kind == MediaKind.video
        ? (previewUrl ?? sampleUrl)
        : (sampleUrl ?? previewUrl ?? fileUrl);

    final tags = _splitTags(raw['tags']);
    final pageUrl = 'https://$resolvedHost/index.php?page=post&s=view&id=$id';
    final metadata = booruMetadata(
      raw,
      tags,
      pageUrl: pageUrl,
    );

    final rating = _parseGelbooruRating(raw['rating']);
    final published = parseFlexiblePublishedDate(raw['created_at']);

    items.add(
      FeedItem(
        id: 'custom:${config.id}:$id',
        source: SourceId.custom,
        sourceLabelOverride: config.name,
        kind: kind,
        rating: rating,
        hasExplicitAdultRating: rating == ContentRating.adult,
        hasVerifiedOriginal: _booruDownloadAllowed(raw),
        mediaUrl: fileUrl,
        thumbnailUrl: thumbnailUrl,
        pageUrl: pageUrl,
        originSourceUrl: metadata.originSourceUrl,
        authorName: metadata.authorName,
        authorRole: metadata.authorRole,
        title: metadata.title,
        tags: tags,
        publishedAt: published.date ??
            parseFlexiblePublishedDate(raw['change']).date ??
            DateTime.now().toUtc(),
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

(MediaKind, String, String?, bool)? _resolveDanbooruMedia(
    Map<String, dynamic> raw) {
  final fileUrl = _normalizeUrl(raw['file_url']);
  final largeUrl = _normalizeUrl(raw['large_file_url']);
  final previewUrl = _normalizeUrl(raw['preview_file_url']);
  final ext = (raw['file_ext']?.toString() ?? '').toLowerCase();

  if (_videoExts.contains(ext) && fileUrl != null) {
    return (MediaKind.video, fileUrl, previewUrl ?? largeUrl, true);
  }

  if (ext == 'zip') {
    final variantVideo = _findVideoVariant(raw['media_asset']);
    if (variantVideo != null) {
      return (MediaKind.video, variantVideo, previewUrl ?? largeUrl, true);
    }
    return null;
  }

  final imageUrl = fileUrl ?? largeUrl;
  if (_imageExts.contains(ext) && imageUrl != null) {
    return (
      MediaKind.image,
      imageUrl,
      largeUrl ?? previewUrl ?? imageUrl,
      fileUrl != null,
    );
  }

  if (imageUrl != null) {
    final path = Uri.tryParse(imageUrl)?.path.toLowerCase() ?? '';
    if (_videoExts.any((e) => path.endsWith('.$e'))) {
      return (MediaKind.video, imageUrl, previewUrl, fileUrl != null);
    }
    if (_imageExts.any((e) => path.endsWith('.$e'))) {
      return (
        MediaKind.image,
        imageUrl,
        largeUrl ?? previewUrl ?? imageUrl,
        fileUrl != null,
      );
    }
  }
  return null;
}

bool _booruDownloadAllowed(Map<String, dynamic> raw) =>
    raw['is_banned'] != true &&
    raw['is_deleted'] != true &&
    raw['is_flagged'] != true &&
    raw['downloadable'] != false &&
    raw['can_download'] != false;

String? _findVideoVariant(Object? mediaAsset) {
  if (mediaAsset is! Map<String, dynamic>) return null;
  final variants = mediaAsset['variants'];
  if (variants is! List) return null;
  for (final v in variants) {
    if (v is! Map<String, dynamic>) continue;
    final url = _normalizeUrl(v['url']);
    final ext = (v['file_ext']?.toString() ?? '').toLowerCase();
    if (url != null && _videoExts.contains(ext)) return url;
  }
  return null;
}

ContentRating _parseMoebooruRating(Object? raw) =>
    switch (raw?.toString().toLowerCase().trim()) {
      's' || 'g' || 'safe' || 'general' => ContentRating.general,
      'q' || 'questionable' || 'sensitive' => ContentRating.sensitive,
      'e' || 'explicit' => ContentRating.adult,
      _ => ContentRating.sensitive,
    };

ContentRating _parseDanbooruRating(Object? raw) =>
    switch (raw?.toString().toLowerCase().trim()) {
      'g' || 'general' => ContentRating.general,
      's' || 'q' || 'sensitive' || 'questionable' => ContentRating.sensitive,
      'e' || 'explicit' => ContentRating.adult,
      _ => ContentRating.sensitive,
    };

ContentRating _parseGelbooruRating(Object? raw) =>
    switch (raw?.toString().toLowerCase().trim()) {
      'general' || 'safe' || 'g' || 's' => ContentRating.general,
      'sensitive' || 'questionable' || 'q' => ContentRating.sensitive,
      'explicit' || 'e' => ContentRating.adult,
      _ => ContentRating.sensitive,
    };

List<String> _splitTags(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return const [];
  return raw.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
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

String? _nonEmpty(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  return s.isEmpty ? null : s;
}

int? _positiveInt(Object? value) {
  if (value is num && value > 0) return value.toInt();
  if (value is String) {
    final parsed = int.tryParse(value.trim());
    if (parsed != null && parsed > 0) return parsed;
  }
  return null;
}

int? _parseVideoDuration(Map<String, dynamic> raw) {
  final mediaAsset = raw['media_asset'];
  return parseDurationSecondsText(raw['duration']) ??
      (mediaAsset is Map
          ? parseDurationSecondsText(mediaAsset['duration'])
          : null);
}
