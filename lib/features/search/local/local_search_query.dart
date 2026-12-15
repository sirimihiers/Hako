import 'dart:convert';

import '../../discover/discover_tag_query.dart';

/// 本地收藏库的查询文本解析：
/// 普通词做关键词匹配，`#tag` 精确包含、`-#tag` 精确排除，
/// 含空格或转义的标签用双引号包裹（JSON 字符串转义）。
class LocalSearchQuery {
  LocalSearchQuery(this.keywords, this.tags);

  factory LocalSearchQuery.parse(String text) {
    final keywords = <String>[];
    final includes = <String>[];
    final excludes = <String>[];
    final tokens = RegExp(r'(-?#)("(?:\\.|[^"\\])*"|\S+)|(\S+)');
    for (final match in tokens.allMatches(text)) {
      final prefix = match.group(1);
      if (prefix == null) {
        keywords.add(match.group(3)!);
        continue;
      }
      final encoded = match.group(2)!;
      String tag = encoded;
      if (encoded.startsWith('"') && encoded.endsWith('"')) {
        try {
          tag = jsonDecode(encoded) as String;
        } on FormatException {
          tag = encoded;
        }
      }
      if (tag.isNotEmpty) {
        (prefix == '-#' ? excludes : includes).add(tag);
      }
    }
    return LocalSearchQuery(
      keywords,
      DiscoverTagQuery(includeTags: includes, excludeTags: excludes),
    );
  }

  final List<String> keywords;
  final DiscoverTagQuery tags;

  /// 把标签条件写回查询框文本，保留原有关键词与引号转义。
  String withTags(DiscoverTagQuery query) {
    String token(String tag) =>
        RegExp(r'[\s"\\]').hasMatch(tag) ? jsonEncode(tag) : tag;
    return [
      ...keywords,
      for (final tag in query.includeTags) '#${token(tag)}',
      for (final tag in query.excludeTags) '-#${token(tag)}',
    ].join(' ');
  }
}
