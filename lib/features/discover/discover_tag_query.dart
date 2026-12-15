import 'package:flutter/foundation.dart' show setEquals;

import 'data/content_rules.dart';
import 'data/tag_synonyms.dart';
import 'model/feed_item.dart';

/// 发现页标签筛查条件：支持空格多选（AND）、`-tag` 排除、`~tag` / `OR` 布尔以及已支持的元标签。
class DiscoverTagQuery {
  const DiscoverTagQuery({
    this.includeTags = const [],
    this.excludeTags = const [],
    this.orGroups = const [],
  });

  factory DiscoverTagQuery.parse(String raw) {
    final include = <String>[];
    final exclude = <String>[];
    final orGroups = <List<String>>[];
    final tildeGroup = <String>[];
    final seenInclude = <String>{};
    final seenExclude = <String>{};

    final rawTokens =
        raw.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

    var i = 0;
    while (i < rawTokens.length) {
      final token = rawTokens[i];
      if (token.startsWith('-')) {
        final cleaned = _cleanTagToken(token.substring(1));
        if (cleaned.isNotEmpty && seenExclude.add(cleaned.toLowerCase())) {
          exclude.add(cleaned);
        }
        i++;
        continue;
      }
      if (token.startsWith('~')) {
        final cleaned = _cleanTagToken(token.substring(1));
        if (cleaned.isNotEmpty &&
            !tildeGroup.any((e) => e.toLowerCase() == cleaned.toLowerCase())) {
          tildeGroup.add(cleaned);
        }
        i++;
        continue;
      }

      // 处理 `a OR b`（可连续 `a OR b OR c`）布尔组合。
      if (i + 2 < rawTokens.length &&
          rawTokens[i + 1].toUpperCase() == 'OR' &&
          !rawTokens[i + 2].startsWith('-')) {
        final group = <String>[];
        final first = _cleanTagToken(token);
        if (first.isNotEmpty) group.add(first);
        while (i + 2 < rawTokens.length &&
            rawTokens[i + 1].toUpperCase() == 'OR' &&
            !rawTokens[i + 2].startsWith('-')) {
          final next = _cleanTagToken(rawTokens[i + 2]);
          if (next.isNotEmpty &&
              !group.any((e) => e.toLowerCase() == next.toLowerCase())) {
            group.add(next);
          }
          i += 2;
        }
        if (group.length >= 2) {
          orGroups.add(List.unmodifiable(group));
        } else if (group.length == 1 &&
            seenInclude.add(group.first.toLowerCase())) {
          include.add(group.first);
        }
        i++;
        continue;
      }

      final cleaned = _cleanTagToken(token);
      if (cleaned.isNotEmpty && seenInclude.add(cleaned.toLowerCase())) {
        include.add(cleaned);
      }
      i++;
    }

    if (tildeGroup.length >= 2) {
      orGroups.add(List.unmodifiable(tildeGroup));
    } else if (tildeGroup.length == 1) {
      final only = tildeGroup.first;
      if (seenInclude.add(only.toLowerCase())) {
        include.add(only);
      }
    }

    return DiscoverTagQuery(
      includeTags: List.unmodifiable(include),
      excludeTags: List.unmodifiable(exclude),
      orGroups: List.unmodifiable(orGroups),
    );
  }

  static String _cleanTagToken(String raw) {
    var s = raw.trim();
    while (s.startsWith('#')) {
      s = s.substring(1).trim();
    }
    return s;
  }

  final List<String> includeTags;
  final List<String> excludeTags;
  final List<List<String>> orGroups;

  bool get isEmpty =>
      includeTags.isEmpty && excludeTags.isEmpty && orGroups.isEmpty;
  bool get isNotEmpty => !isEmpty;

  /// 正向搜索词（不含 `-tag` 排除项），用于远端不支持 `-tag` 语法或需要独立传递检索词的接口。
  String get includeQuery => [
        ...includeTags,
        for (final group in orGroups) group.join(' OR '),
      ].join(' ');

  /// 规范化查询串，可直接传给 Booru 远端 API 的 `tags` 参数。
  String get normalized => [
        ...includeTags,
        for (final group in orGroups) group.join(' OR '),
        for (final tag in excludeTags) '-$tag',
      ].join(' ');

  bool containsInclude(String tag) {
    final lower = tag.toLowerCase();
    return includeTags.any((t) => t.toLowerCase() == lower);
  }

  bool containsExclude(String tag) {
    final lower = tag.toLowerCase();
    return excludeTags.any((t) => t.toLowerCase() == lower);
  }

  /// 在本地校验条目是否满足包含/排除条件。
  ///
  /// 普通标签严格只匹配 [FeedItem.tags]（或传入的跨频道标签并集 [tags]），
  /// 不靠作者名、来源名或标题兜底放行；
  /// [remoteFilteredIncludes] 仅在确定条目来自真正按标签请求过的远端接口时为 true，
  /// 用于保留远端别名与服务端元标签结果，但仍强制在本地执行 `-tag` 排除及可验证元标签。
  bool matches(
    FeedItem item, {
    bool remoteFilteredIncludes = false,
    Iterable<String>? tags,
  }) {
    if (isEmpty) return true;

    final normalizedTags = (tags ?? item.tags).map(_normalizeTag).toSet();

    for (final excluded in excludeTags) {
      if (_matchesToken(excluded, item, normalizedTags)) {
        return false;
      }
    }

    for (final included in includeTags) {
      final metaResult = _matchesMetatag(included, item);
      if (metaResult != null) {
        if (!metaResult) return false;
        continue;
      }
      if (remoteFilteredIncludes) continue;
      if (!expandLocalEquivalents(included).any(normalizedTags.contains)) {
        return false;
      }
    }

    if (!remoteFilteredIncludes) {
      for (final group in orGroups) {
        final anyMatched = group.any(
          (token) => _matchesToken(token, item, normalizedTags),
        );
        if (!anyMatched) return false;
      }
    }

    return true;
  }

  static String _normalizeTag(String raw) => normalizeTagSynonymToken(raw);

  static bool _matchesToken(
    String token,
    FeedItem item,
    Set<String> normalizedTags,
  ) {
    final metaResult = _matchesMetatag(token, item);
    if (metaResult != null) return metaResult;
    return expandLocalEquivalents(token).any(normalizedTags.contains);
  }

  /// 对项目已支持的元数据（rating / type / width / height）做精确本地校验；
  /// 返回 null 表示这不是已支持的本地元标签。
  static bool? _matchesMetatag(String token, FeedItem item) {
    final colon = token.indexOf(':');
    if (colon <= 0 || colon >= token.length - 1) return null;
    final key = token.substring(0, colon).trim().toLowerCase();
    final value = token.substring(colon + 1).trim().toLowerCase();

    switch (key) {
      case 'rating':
        return switch (value) {
          'g' || 'general' || 'safe' => item.rating == ContentRating.general,
          's' => item.rating == ContentRating.general ||
              item.rating == ContentRating.sensitive,
          'q' ||
          'questionable' ||
          'sensitive' =>
            item.rating == ContentRating.sensitive,
          'e' || 'explicit' || 'adult' => item.rating == ContentRating.adult,
          _ => null,
        };
      case 'type':
      case 'is':
      case 'filetype':
        return switch (value) {
          'video' ||
          'mp4' ||
          'webm' ||
          'mov' ||
          'm4v' =>
            item.kind == MediaKind.video,
          'image' ||
          'img' ||
          'jpg' ||
          'jpeg' ||
          'png' ||
          'gif' ||
          'webp' =>
            item.kind == MediaKind.image,
          _ => null,
        };
      case 'width':
        return _matchNumericComparison(item.width, value);
      case 'height':
        return _matchNumericComparison(item.height, value);
      default:
        return null;
    }
  }

  static bool? _matchNumericComparison(int? actual, String expr) {
    final match = RegExp(r'^(>=|<=|>|<|=)?(\d+)$').firstMatch(expr);
    if (match == null) return null;
    if (actual == null || actual <= 0) return false;
    final op = match.group(1) ?? '=';
    final target = int.tryParse(match.group(2)!);
    if (target == null) return null;
    return switch (op) {
      '>' => actual > target,
      '>=' => actual >= target,
      '<' => actual < target,
      '<=' => actual <= target,
      _ => actual == target,
    };
  }
}

/// 画幅比例筛选条件。
enum AspectRatioFilter {
  all('全部画幅'),
  portrait('竖图'),
  landscape('横图'),
  square('方图');

  const AspectRatioFilter(this.label);

  final String label;

  /// 判断给定尺寸是否符合画幅比例要求；方图按宽高比 0.9 ~ 1.1 判定。
  bool matchesDimensions(int? width, int? height) {
    if (this == AspectRatioFilter.all) return true;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return false;
    }
    final ratio = width / height;
    return switch (this) {
      AspectRatioFilter.all => true,
      AspectRatioFilter.portrait => ratio < 0.9,
      AspectRatioFilter.landscape => ratio > 1.1,
      AspectRatioFilter.square => ratio >= 0.9 && ratio <= 1.1,
    };
  }
}

/// 瀑布流排序方式。
enum FeedSortOrder {
  newest('最新优先'),
  oldest('最早优先'),
  highRes('高清分辨率优先');

  const FeedSortOrder(this.label);

  final String label;
}

/// 跨「筛选」页与「发现」页共享的多维精细筛选条件。
class DiscoverFilterCriteria {
  const DiscoverFilterCriteria({
    this.tagQuery = '',
    this.sources = const {},
    this.mediaKind,
    this.aspectFilter = AspectRatioFilter.all,
    this.nsfwFilter = NsfwFilter.sfwOnly,
    this.sortOrder = FeedSortOrder.newest,
  });

  final String tagQuery;
  final Set<SourceId> sources;
  final MediaKind? mediaKind;
  final AspectRatioFilter aspectFilter;
  final NsfwFilter nsfwFilter;
  final FeedSortOrder sortOrder;

  DiscoverTagQuery get parsedTagQuery => DiscoverTagQuery.parse(tagQuery);

  bool get isEmpty =>
      parsedTagQuery.isEmpty &&
      sources.isEmpty &&
      mediaKind == null &&
      aspectFilter == AspectRatioFilter.all &&
      nsfwFilter == NsfwFilter.sfwOnly &&
      sortOrder == FeedSortOrder.newest;

  bool get isNotEmpty => !isEmpty;

  /// 已生效的精细筛选维度数量（用于角标统计）。
  int get activeCount {
    var count = 0;
    if (parsedTagQuery.isNotEmpty) count++;
    if (sources.isNotEmpty) count++;
    if (mediaKind != null) count++;
    if (aspectFilter != AspectRatioFilter.all) count++;
    if (nsfwFilter != NsfwFilter.sfwOnly) count++;
    if (sortOrder != FeedSortOrder.newest) count++;
    return count;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DiscoverFilterCriteria &&
        other.tagQuery == tagQuery &&
        setEquals(other.sources, sources) &&
        other.mediaKind == mediaKind &&
        other.aspectFilter == aspectFilter &&
        other.nsfwFilter == nsfwFilter &&
        other.sortOrder == sortOrder;
  }

  @override
  int get hashCode => Object.hash(
        tagQuery,
        Object.hashAllUnordered(sources),
        mediaKind,
        aspectFilter,
        nsfwFilter,
        sortOrder,
      );
}
