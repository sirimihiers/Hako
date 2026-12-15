import '../model/feed_item.dart';
import 'metadata_url.dart';

/// Moebooru v2 返回 {posts: [...], tags: {标签名: 分类名}}。
/// 旧版直接返回帖子数组。缺少分类时不猜数字分类，也不补发请求。
({List<dynamic> posts, Map<String, String> tagTypes})? decodeMoebooruPosts(
  Object? data,
) {
  if (data is List) return (posts: data, tagTypes: const <String, String>{});
  if (data is! Map || data['posts'] is! List) return null;
  final tags = data['tags'];
  final types = <String, String>{};
  if (tags is Map) {
    for (final entry in tags.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is String && value is String) {
        types[key] = value.trim().toLowerCase();
      }
    }
  }
  return (posts: data['posts'] as List, tagTypes: types);
}

final _linkLike = RegExp(
  r'(?:https?:|www\.|//|[a-z][a-z0-9+.-]*://|(?:javascript|data|mailto|file):|'
  r'(?:[\w-]+\.)+[a-z]{2,}(?=[:/?#\s]|$)|(?:\d+\.){3}\d+[:/])',
  caseSensitive: false,
);
final _unsafe = RegExp(r'[\x00-\x1f\x7f\\\u202a-\u202e\u2066-\u2069]');

final _sensitive = RegExp(
  r'auth_token|phpsessid|bearer\s+|authorization\s*:|cookie\s*:|'
  r'(?:token|password|secret|signature|api[_-]?key|ct0)\s*=',
  caseSensitive: false,
);

String? _displayText(Object? value) {
  if (value is! String || value.length > 256 || _unsafe.hasMatch(value)) {
    return null;
  }
  final text = value.trim();
  if (text.isEmpty ||
      _linkLike.hasMatch(text) ||
      _sensitive.hasMatch(text) ||
      const {'unknown', 'n/a', 'none', 'null', '未知', '不明', '-'}
          .contains(text.toLowerCase())) {
    return null;
  }
  return text;
}

/// 只读取当前作品的已分类标签，绝不将上传者、站名或属性标签当作署名和标题。
({
  String authorName,
  FeedAuthorRole authorRole,
  String? title,
  String? originSourceUrl,
}) booruMetadata(
  Map<String, dynamic> raw,
  List<String> tags, {
  required String pageUrl,
  Map<String, String> tagTypes = const {},
}) {
  String? first(String category) {
    final values = raw['tag_string_$category'];
    final candidates = [
      if (values is String) ...values.split(RegExp(r'\s+')),
      for (final tag in tags)
        if (tagTypes[tag] == category) tag,
    ];
    for (final candidate in candidates) {
      final label = _displayText(candidate.replaceAll('_', ' '));
      if (label != null) return label;
    }
    return null;
  }

  final artist = first('artist');
  final circle = artist == null ? first('circle') : null;
  final parts = {first('character'), first('copyright')}.whereType<String>();
  final source = raw['source'];
  final origin = publicMetadataUrl(source, allowHttp: true);
  return (
    authorName: artist ?? circle ?? '',
    authorRole: artist != null
        ? FeedAuthorRole.artist
        : circle != null
            ? FeedAuthorRole.circle
            : FeedAuthorRole.unknown,
    title: parts.isEmpty ? _displayText(source) : parts.join(' · '),
    originSourceUrl: origin == pageUrl ? null : origin,
  );
}
