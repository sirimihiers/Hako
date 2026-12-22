import 'dart:convert';

import 'package:meta/meta.dart' show visibleForTesting;

import '../../discover/data/content_rules.dart';
import '../../discover/data/tag_synonyms.dart';
import '../../discover/discover_tag_query.dart';
import '../../discover/data/hanime_browse_options.dart';
import '../../discover/model/feed_item.dart';
import '../../discover/source_filter.dart';
import '../../saved/data/saved_database.dart';
import '../../saved/data/saved_rating_filter.dart';
import '../../saved/data/saved_source_label.dart';
import 'local_search_query.dart';

/// 兼容原有纯函数调用的补位词；正式搜索页只使用可用来源和本地实存标签。
const List<String> searchQuickTags = <String>[
  'original',
  '風景',
  '女の子',
  'イラスト',
  '漫画',
  'anime',
  'landscape',
];

/// 只为当前能接收关键词的来源建议检索词，不声称它们是站点热榜。
/// 按来源交错而非拼接，避免第一屏永远只有第一个站点。
List<String> onlineSuggestions(
  List<DiscoverSourceOption> options,
  Set<String> selected, {
  required NsfwFilter nsfwFilter,
  CustomBlockedTagsStore? blockedTagsStore,
}) {
  if (blockedTagsStore?.loaded == false) return const [];
  final pools = <List<String>>{};
  for (final option in options) {
    if (!option.isRemoteTagSearchChannel ||
        (selected.isNotEmpty && !selected.contains(option.key))) {
      continue;
    }
    if (option.kind == DiscoverSourceKind.pixivTagSearch) {
      pools.add(const [
        'オリジナル',
        '風景',
        'イラスト',
        '漫画',
        '創作',
        '背景',
        '水彩',
        '空',
        '海',
        '夜景',
        '桜',
        'ファンタジー'
      ]);
    } else if (option.sourceId == SourceId.hanime) {
      if (nsfwFilter != NsfwFilter.sfwOnly) {
        pools.add([
          for (final genre in HanimeGenre.values)
            if (genre.queryValue case final String word
                when !word.contains(' '))
              word,
        ]);
      }
    } else if (option.kind == DiscoverSourceKind.customSite ||
        option.kind == DiscoverSourceKind.booruArtist ||
        option.sourceId == SourceId.danbooru ||
        option.sourceId == SourceId.sakugabooru) {
      if (selected.isEmpty && option.kind == DiscoverSourceKind.booruArtist) {
        continue;
      }
      pools.add(const [
        'original',
        'landscape',
        'scenery',
        'blue_sky',
        'cloud',
        'ocean',
        'night',
        'cityscape',
        'sunset',
        'forest',
        'rain',
        'watercolor_(medium)'
      ]);
    }
  }
  final blocked = blockedTagsStore?.tags ?? const <String>[];
  final suggestions = <String>{};
  for (var index = 0; pools.any((pool) => index < pool.length); index++) {
    for (final pool in pools) {
      if (index < pool.length &&
          !ContentRules.isBlockedByAny(pool[index], blocked)) {
        suggestions.add(pool[index]);
      }
    }
  }
  return suggestions.toList();
}

/// 私有标签、被分级隐藏的记录与黑名单命中记录不能通过标签建议泄露。
List<String> visibleLocalTags(
  List<SavedItem> items, {
  required NsfwFilter nsfwFilter,
  CustomBlockedTagsStore? blockedTagsStore,
}) {
  final allowed = items.where((item) => matchesSavedRating(
        item,
        nsfwFilter,
        blockedTagsStore: blockedTagsStore,
      ));
  return localPopularTags(allowed.toList(), includeFallback: false);
}

/// 最近搜索只展示可原样重放的查询；不改写 OR 分组、引号或负向筛选。
bool canSuggestQuery(
  String text, {
  required bool local,
  CustomBlockedTagsStore? blockedTagsStore,
}) {
  if (blockedTagsStore?.loaded == false) return false;
  final blocked = blockedTagsStore?.tags ?? const <String>[];
  final localQuery = local ? LocalSearchQuery.parse(text) : null;
  final tags = localQuery?.tags ?? DiscoverTagQuery.parse(text);
  final keywords =
      localQuery?.keywords.where((word) => !word.startsWith('-')) ??
          const <String>[];
  final terms = [
    ...keywords,
    ...tags.includeTags,
    for (final group in tags.orGroups) ...group,
  ];
  return ![...terms, terms.join(' ')]
      .any((word) => ContentRules.isBlockedByAny(word, blocked));
}

/// 标签解码缓存上限；本地搜索反复读取同一批收藏记录时避免重复解析。
const int savedTagsCacheLimit = 2048;

/// 超过该长度的原始标签文本跳过缓存，防止超长或畸形字符串常驻内存。
const int savedTagsCacheMaxRawLength = 4096;

final Map<String, List<String>> _savedTagsCache = <String, List<String>>{};

/// 仅供测试断言缓存有界；生产代码不要依赖。
@visibleForTesting
int get savedTagsCacheSize => _savedTagsCache.length;

/// 仅供测试隔离缓存状态。
@visibleForTesting
void resetSavedTagsCache() => _savedTagsCache.clear();

/// 安全解析收藏记录里的标签 JSON；损坏时按无标签处理。
List<String> savedTagsOf(SavedItem item) {
  final raw = item.tags;
  final cacheable = raw.length <= savedTagsCacheMaxRawLength;
  if (cacheable) {
    final cached = _savedTagsCache.remove(raw);
    if (cached != null) {
      // 重新插入到尾部，维持最近最少使用顺序。
      _savedTagsCache[raw] = cached;
      return cached;
    }
  }
  List<String> tags;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    tags = List<String>.unmodifiable(List<String>.from(decoded));
  } catch (_) {
    // 损坏 JSON 不写入缓存，避免异常文本占满缓存槽位。
    return const [];
  }
  if (cacheable) {
    _savedTagsCache[raw] = tags;
    while (_savedTagsCache.length > savedTagsCacheLimit) {
      _savedTagsCache.remove(_savedTagsCache.keys.first);
    }
  }
  return tags;
}

/// 本地收藏是否命中当前筛选：
/// 分级/屏蔽标签、媒体类型、画幅、来源芯片、关键词与 `#tag` 精确条件。
bool matchesLocalSavedItem(
  SavedItem item,
  LocalSearchQuery query, {
  required NsfwFilter nsfwFilter,
  required List<DiscoverSourceOption> localOptions,
  Map<String, String> customSourceNames = const {},
  CustomBlockedTagsStore? blockedTagsStore,
  MediaKind? mediaFilter,
  AspectRatioFilter aspectFilter = AspectRatioFilter.all,
  Set<String> selectedSourceKeys = const {},
}) {
  if (!matchesSavedRating(item, nsfwFilter,
      blockedTagsStore: blockedTagsStore)) {
    return false;
  }
  if (mediaFilter != null && item.kind != mediaFilter.name) return false;
  if (!aspectFilter.matchesDimensions(item.width, item.height)) return false;
  if (selectedSourceKeys.isNotEmpty) {
    final selectedOptions =
        localOptions.where((o) => selectedSourceKeys.contains(o.key)).toList();
    if (!selectedOptions.any((o) => o.matchesSavedItem(item))) {
      return false;
    }
  }
  final tags = savedTagsOf(item);
  if (query.keywords.isEmpty && query.tags.isEmpty) return true;

  final sourceLabel = resolveSavedSourceLabel(
      source: SourceId.values.byName(item.source),
      pageUrl: item.pageUrl,
      customSourceNames: customSourceNames);
  final resolvedSourceLabel = localOptions
      .where((o) => o.matchesSavedItem(item))
      .map((o) => o.label)
      .join(' ');
  final haystack = [
    item.authorName,
    sourceLabel,
    if (resolvedSourceLabel.isNotEmpty) resolvedSourceLabel,
    item.source,
    item.pageUrl,
    ...tags,
  ].join(' ').toLowerCase();

  final itemTags = tags.map(normalizeTagSynonymToken).toSet();
  for (final keyword in query.keywords) {
    final excluded = keyword.startsWith('-') && keyword.length > 1;
    final rawTerm = excluded ? keyword.substring(1) : keyword;
    final term = rawTerm.toLowerCase();
    final matched = haystack.contains(term) ||
        expandLocalEquivalents(rawTerm).any(itemTags.contains);
    if (matched == excluded) return false;
  }
  for (final excluded in query.tags.excludeTags) {
    if (expandLocalEquivalents(excluded).any(itemTags.contains)) return false;
  }
  for (final included in query.tags.includeTags) {
    if (!expandLocalEquivalents(included).any(itemTags.contains)) return false;
  }
  return true;
}

/// 统计本地标签热度：取前 10；[includeFallback] 时用推荐标签补到至少 6 个。
List<String> localPopularTags(
  List<SavedItem> items, {
  bool includeFallback = true,
}) {
  final counts = <String, int>{};
  for (final item in items) {
    for (final tag in savedTagsOf(item)) {
      final trimmed = tag.trim();
      if (trimmed.isEmpty) continue;
      counts[trimmed] = (counts[trimmed] ?? 0) + 1;
    }
  }
  final entries = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final result = entries.take(10).map((e) => e.key).toList();
  if (!includeFallback) return result;
  final seen = result.map((t) => t.toLowerCase()).toSet();
  for (final fallback in searchQuickTags) {
    if (result.length >= 6) break;
    if (seen.add(fallback.toLowerCase())) result.add(fallback);
  }
  return result;
}

/// 本地收藏排序：高清优先时先比像素总数，再按保存时间与 id 稳定排序。
void sortSavedItems(
  List<SavedItem> items, {
  required FeedSortOrder sortOrder,
}) {
  items.sort((a, b) {
    if (sortOrder == FeedSortOrder.highRes) {
      final pixels = ((b.width ?? 0) * (b.height ?? 0))
          .compareTo((a.width ?? 0) * (a.height ?? 0));
      if (pixels != 0) return pixels;
    }
    final cmp = b.savedAt.compareTo(a.savedAt);
    final order = cmp != 0 ? cmp : b.id.compareTo(a.id);
    return sortOrder == FeedSortOrder.oldest ? -order : order;
  });
}
