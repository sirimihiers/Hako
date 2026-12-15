import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'content_rules.dart';
import 'feed_source.dart';
import 'metadata_url.dart';

/// Bluesky 适配器：读取你指定的画师最近的图片和视频帖子。
///
/// 使用公开的 AppView 接口 app.bsky.feed.getAuthorFeed，不需要登录。
/// 目前只取每位画师的第一页，翻页留到后续版本。
class BlueskyFeedSource extends FeedSource {
  BlueskyFeedSource({
    required this.handles,
    http.Client? client,
    this.host = 'public.api.bsky.app',
  }) : _client = client ?? http.Client();

  /// 要关注的画师 handle，例如 `artist.bsky.social`。
  final List<String> handles;
  final String host;
  final http.Client _client;

  @override
  SourceId get id => SourceId.bluesky;

  @override
  String get displayName => 'Bluesky';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        presentation: SourcePresentation.social,
        supportsVideoMedia: true,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (handles.isEmpty) {
      throw const FeedSourceException(
        '还没有添加 Bluesky 画师',
        notConfigured: true,
      );
    }

    // 只取第一页，cursor 暂不使用。单个画师失败不影响其他人，全部失败才报错。
    final errors = <FeedSourceException>[];
    final results = await Future.wait(
      handles.map((handle) async {
        try {
          return await _fetchAuthor(handle);
        } on FeedSourceException catch (e) {
          errors.add(e);
        } catch (e) {
          errors.add(FeedSourceException('Bluesky 读取 $handle 失败：$e'));
        }
        return const <FeedItem>[];
      }),
    );
    if (errors.length == handles.length) throw errors.first;

    final items = [for (final list in results) ...list]
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return FeedPage(items: items);
  }

  Future<List<FeedItem>> _fetchAuthor(String handle) async {
    final uri = Uri.https(host, '/xrpc/app.bsky.feed.getAuthorFeed', {
      'actor': handle,
      'limit': '25',
      'filter': 'posts_with_media',
    });
    final http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: {'Accept': 'application/json'},
      );
    } on TimeoutException catch (e) {
      throw FeedSourceException(
        'Bluesky 读取 $handle 失败：$e',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (e) {
      throw FeedSourceException(
        'Bluesky 读取 $handle 失败：$e',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response.statusCode != 200) {
      throw FeedSourceException(
        'Bluesky 读取 $handle 返回 ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FeedSourceException(
          'Bluesky 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      return parseAuthorFeed(decoded);
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'Bluesky 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    } on TypeError {
      throw const FeedSourceException(
        'Bluesky 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }
}

/// 把 getAuthorFeed 的返回值转成统一条目。只保留带图片或视频的帖子。
List<FeedItem> parseAuthorFeed(Map<String, dynamic> json) {
  final feed = json['feed'] as List<dynamic>? ?? const [];
  final items = <FeedItem>[];
  for (final entry in feed) {
    final post = (entry as Map<String, dynamic>)['post'];
    if (post is! Map<String, dynamic>) continue;
    final item = _parsePost(post);
    if (item != null) items.add(item);
  }
  return items;
}

/// 成人标签：整体按成人处理，发现页不显示。
const _adultLabels = {'porn', '!hide'};

/// 敏感标签：缩略图默认模糊。
const _sensitiveLabels = {'sexual', 'nudity', 'graphic-media', '!warn'};

FeedItem? _parsePost(Map<String, dynamic> post) {
  final uri = post['uri'] as String?;
  final author = post['author'] as Map<String, dynamic>?;
  final embed = post['embed'] as Map<String, dynamic>?;
  final record =
      post['record'] as Map<String, dynamic>? ?? const <String, dynamic>{};
  if (uri == null || author == null || embed == null) return null;

  final media = _mediaFrom(embed);
  if (media == null) return null;

  final handle = author['handle'] as String? ?? '';
  final rkey = uri.split('/').last;
  final text = record['text'] as String? ?? '';
  final declaredTags =
      (record['tags'] as List<dynamic>?)?.whereType<String>() ??
          const <String>[];
  final displayName = (author['displayName'] as String?)?.trim();
  final createdAt = DateTime.tryParse(record['createdAt'] as String? ?? '');

  final labels = _ratingLabels(post['labels']);
  return FeedItem(
    id: 'bluesky:$uri',
    source: SourceId.bluesky,
    kind: media.kind,
    rating: _ratingFrom(labels),
    hasExplicitAdultRating:
        labels.contains('porn') && !labels.contains('!hide'),
    mediaUrl: media.mediaUrl,
    thumbnailUrl: media.thumbnailUrl,
    pageUrl: 'https://bsky.app/profile/$handle/post/$rkey',
    authorAvatarUrl: AvatarSource.bluesky.read(author['avatar']),
    authorName:
        (displayName == null || displayName.isEmpty) ? handle : displayName,
    tags: {...declaredTags, ...ContentRules.hashtagsIn(text)}.toList(),
    publishedAt:
        createdAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    width: media.width,
    height: media.height,
  );
}

class _Media {
  const _Media({
    required this.kind,
    required this.mediaUrl,
    this.thumbnailUrl,
    this.width,
    this.height,
  });

  final MediaKind kind;
  final String mediaUrl;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
}

_Media? _mediaFrom(Map<String, dynamic> embed) {
  final type = embed[r'$type'] as String?;

  if (type == 'app.bsky.embed.recordWithMedia#view') {
    final inner = embed['media'];
    return inner is Map<String, dynamic> ? _mediaFrom(inner) : null;
  }

  if (type == 'app.bsky.embed.images#view') {
    final images = embed['images'] as List<dynamic>? ?? const [];
    if (images.isEmpty) return null;
    final image = images.first as Map<String, dynamic>;
    final fullsize = image['fullsize'] as String?;
    if (fullsize == null) return null;
    final ratio = image['aspectRatio'] as Map<String, dynamic>?;
    return _Media(
      kind: MediaKind.image,
      mediaUrl: fullsize,
      thumbnailUrl: image['thumb'] as String?,
      width: (ratio?['width'] as num?)?.toInt(),
      height: (ratio?['height'] as num?)?.toInt(),
    );
  }

  if (type == 'app.bsky.embed.video#view') {
    final playlist = embed['playlist'] as String?;
    if (playlist == null) return null;
    final ratio = embed['aspectRatio'] as Map<String, dynamic>?;
    return _Media(
      kind: MediaKind.video,
      mediaUrl: playlist,
      thumbnailUrl: embed['thumbnail'] as String?,
      width: (ratio?['width'] as num?)?.toInt(),
      height: (ratio?['height'] as num?)?.toInt(),
    );
  }

  return null;
}

Set<String> _ratingLabels(Object? labels) {
  final values = <String>{};
  if (labels is List) {
    for (final label in labels) {
      if (label is Map && label['val'] is String) {
        values.add(label['val'] as String);
      }
    }
  }
  return values;
}

ContentRating _ratingFrom(Set<String> values) {
  if (values.any(_adultLabels.contains)) return ContentRating.adult;
  if (values.any(_sensitiveLabels.contains)) return ContentRating.sensitive;
  return ContentRating.general;
}
