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
/// 订阅聚合保留每位画师的第一页，独立作者页使用已核验的 DID 逐页读取。
class BlueskyFeedSource extends FeedSource {
  BlueskyFeedSource({
    required this.handles,
    http.Client? client,
    this.host = 'public.api.bsky.app',
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _authorDid = null;

  BlueskyFeedSource.forAuthor({
    required String did,
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _authorDid = did,
        handles = [did],
        host = 'public.api.bsky.app';

  /// 要关注的画师 handle，例如 `artist.bsky.social`。
  final List<String> handles;
  final String host;
  final http.Client _client;
  final bool _ownsClient;
  final String? _authorDid;
  final _seenCursors = <String>{};
  int _generation = 0;
  bool _disposed = false;

  @override
  String get key =>
      _authorDid == null ? super.key : 'bluesky:artist:$_authorDid';

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    if (_ownsClient) _client.close();
  }

  @override
  SourceId get id => SourceId.bluesky;

  @override
  String get displayName => 'Bluesky';

  @override
  SourceCapabilities get capabilities => SourceCapabilities(
        paginationMode: _authorDid == null
            ? SourcePaginationMode.none
            : SourcePaginationMode.cursor,
        presentation: SourcePresentation.social,
        supportsVideoMedia: true,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (_disposed) return const FeedPage(items: []);
    final did = _authorDid;
    if (did != null) {
      if (!isBlueskyDid(did)) {
        throw const FeedSourceException('无法确认 Bluesky 作者身份。',
            notConfigured: true);
      }
      final first = cursor == null || cursor.isEmpty;
      if (first) {
        _generation++;
        _seenCursors.clear();
      }
      final generation = _generation;
      final page = await _fetchAuthor(did, cursor: cursor);
      if (generation != _generation) return const FeedPage(items: []);
      final next = page.nextCursor;
      if (!first) _seenCursors.add(cursor);
      return FeedPage(
        items: page.items,
        nextCursor: _seenCursors.contains(next) ? null : next,
      );
    }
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
          return (await _fetchAuthor(handle)).items;
        } on FeedSourceException catch (e) {
          errors.add(e);
        } catch (_) {
          errors.add(const FeedSourceException('Bluesky 读取失败。'));
        }
        return const <FeedItem>[];
      }),
    );
    if (errors.length == handles.length) throw errors.first;

    final items = [for (final list in results) ...list]
      ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
    return FeedPage(items: items);
  }

  Future<FeedPage> _fetchAuthor(String handle, {String? cursor}) async {
    final uri = Uri.https(host, '/xrpc/app.bsky.feed.getAuthorFeed', {
      'actor': handle,
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      'limit': '25',
      'filter': 'posts_with_media',
    });
    final http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw const FeedSourceException(
        '读取 Bluesky 作品超时，请重试。',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      throw const FeedSourceException(
        '无法连接 Bluesky，请检查网络。',
        failureKind: FeedFailureKind.network,
      );
    }
    if (response.statusCode != 200) {
      throw FeedSourceException(
        'Bluesky 返回 HTTP ${response.statusCode}',
        httpStatus: response.statusCode,
      );
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic> || decoded['feed'] is! List) {
        throw const FeedSourceException(
          'Bluesky 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      final next = decoded['cursor'];
      final items = parseAuthorFeed(decoded);
      return FeedPage(
        items: _authorDid == null
            ? items
            : items.where((item) => item.authorId == _authorDid).toList(),
        nextCursor: next is String && next.trim().isNotEmpty ? next : null,
      );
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

final _didPattern = RegExp(r'^did:(?:plc:[a-z0-9]+|web:[A-Za-z0-9.-]+)$');

bool isBlueskyDid(String value) =>
    value.length <= 2048 && _didPattern.hasMatch(value);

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

  final did = author['did'];
  final handle = author['handle'] as String? ?? '';
  final rkey = uri.split('/').last;
  final text = record['text'] as String? ?? '';
  final declaredTags =
      (record['tags'] as List<dynamic>?)?.whereType<String>() ??
          const <String>[];
  final displayName = (author['displayName'] as String?)?.trim();
  final published = parseFlexiblePublishedDate(record['createdAt']);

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
    authorId: did is String &&
            isBlueskyDid(did) &&
            rkey.isNotEmpty &&
            uri == 'at://$did/app.bsky.feed.post/$rkey'
        ? did
        : null,
    description: text.trim().isEmpty ? null : text.trim(),
    authorAvatarUrl: AvatarSource.bluesky.read(author['avatar']),
    authorName:
        (displayName == null || displayName.isEmpty) ? handle : displayName,
    tags: {...declaredTags, ...ContentRules.hashtagsIn(text)}.toList(),
    publishedAt:
        published.date ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    hasVerifiedPublishedAt: published.date != null,
    publishedAtDateOnly: published.dateOnly,
    width: media.width,
    height: media.height,
    durationSeconds: media.durationSeconds,
  );
}

class _Media {
  const _Media({
    required this.kind,
    required this.mediaUrl,
    this.thumbnailUrl,
    this.width,
    this.height,
    this.durationSeconds,
  });

  final MediaKind kind;
  final String mediaUrl;
  final String? thumbnailUrl;
  final int? width;
  final int? height;
  final int? durationSeconds;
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
      durationSeconds: parseDurationSecondsText(embed['duration']),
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
