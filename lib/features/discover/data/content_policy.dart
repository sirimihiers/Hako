import '../model/feed_item.dart';

/// 顶栏 NSFW 快捷筛选模式。黑名单标签在所有模式下都会强制拦截。
enum NsfwFilter {
  /// 默认模式：隐藏成人内容（NSFW），保留全年龄和默认模糊的敏感内容。
  sfwOnly,

  /// 全部模式：显示全年龄、敏感和成人内容（敏感/成人仍默认模糊）。
  includeNsfw,

  /// 仅看 NSFW：在线源只显示明确分级的 R-18 / Explicit 作品。
  nsfwOnly;

  /// 点击顶栏快捷开关时循环切换的下一个模式。
  NsfwFilter get next => switch (this) {
        NsfwFilter.sfwOnly => NsfwFilter.includeNsfw,
        NsfwFilter.includeNsfw => NsfwFilter.nsfwOnly,
        NsfwFilter.nsfwOnly => NsfwFilter.sfwOnly,
      };

  String get label => switch (this) {
        NsfwFilter.sfwOnly => '隐藏 NSFW',
        NsfwFilter.includeNsfw => '含 NSFW',
        NsfwFilter.nsfwOnly => '仅 NSFW',
      };

  String get tooltip => switch (this) {
        NsfwFilter.sfwOnly => 'NSFW：已隐藏（点击显示）',
        NsfwFilter.includeNsfw => 'NSFW：显示全部（点击仅看 NSFW）',
        NsfwFilter.nsfwOnly => 'NSFW：仅看 NSFW（点击隐藏）',
      };

  /// 判断某条内容的分级是否符合当前筛选模式。
  bool matches(ContentRating rating) => switch (this) {
        NsfwFilter.sfwOnly => rating != ContentRating.adult,
        NsfwFilter.includeNsfw => true,
        NsfwFilter.nsfwOnly => rating == ContentRating.adult,
      };

  /// 在线条目同时需要单作品的明确信号，不能只用为安全而保守推断的
  /// 成人分级。R-18G 不属于仅 R-18；跨频道出现的 R-18G 标签也优先排除。
  bool matchesItem(FeedItem item, {Iterable<String>? tags}) =>
      matchesVerifiedRating(
        item.rating,
        confirmedAdult: item.hasExplicitAdultRating && item.pixivXRestrict != 2,
        tags: tags ?? item.tags,
      );

  /// Apply exactly the same strict match to live and persisted evidence.
  bool matchesVerifiedRating(
    ContentRating rating, {
    required bool confirmedAdult,
    required Iterable<String> tags,
  }) {
    if (!matches(rating)) return false;
    if (this != NsfwFilter.nsfwOnly) return true;
    return confirmedAdult && !tags.any(ContentRules.isR18GTag);
  }
}

/// 固定的内容规则，没有开关，所有来源都要经过这里。
///
/// - 标签黑名单：命中任一标签就整条不显示、不保存。涉及未成年人和真人的标签都放在这里。
/// - 分级：默认隐藏成人内容，可通过顶栏 NSFW 快捷开关切换。
///
/// 按完整标签匹配，避免子串匹配误伤普通标签。
class ContentRules {
  const ContentRules({this.customBlockedTags = const <String>{}});

  /// 用户自定义的额外屏蔽标签（规范化后的小写形式）。仅叠加拦截，不能覆盖永久规则。
  final Set<String> customBlockedTags;

  static const blockedTags = <String>{
    // 未成年人相关
    'loli',
    'lolicon',
    'shota',
    'shotacon',
    'child',
    'children',
    'underage',
    'minor',
    'minors',
    'toddler',
    'infant',
    'ロリ',
    'ロリコン',
    'ショタ',
    '幼女',
    '幼児',
    '児童',
    '未成年',
    // 真人内容（本 app 只收二次元）
    'photo',
    'photograph',
    'photography',
    'real person',
    'cosplay',
    'irl',
    '実写',
    '写真',
    '真人',
    'コスプレ',
  };

  static String normalizeTag(String tag) => tag.trim().toLowerCase();

  /// 规范化用于内容屏蔽组匹配的标签：去除首尾空白与前导 `#`、`_` 转空格、折叠空白并转小写。
  static String normalizeBlockTag(String tag) => tag
      .trim()
      .replaceFirst(RegExp(r'^#+'), '')
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();

  static bool isR18Tag(String tag) => switch (normalizeTag(tag)) {
        'r-18' || 'r18' => true,
        _ => false,
      };

  static bool isR18GTag(String tag) => switch (normalizeTag(tag)) {
        'r-18g' || 'r18g' => true,
        _ => false,
      };

  /// 规范化用户输入的自定义屏蔽标签：去除首尾空白、前导 `#` 并统一小写。
  static String normalizeCustomTag(String tag) =>
      normalizeTag(tag.trim().replaceFirst(RegExp(r'^#+'), ''));

  static bool isBlockedTag(String tag) {
    final normalized = normalizeTag(tag);
    if (blockedTags.contains(normalized)) return true;
    final canonical = normalizeBlockTag(tag);
    return canonical.isNotEmpty && blockedTags.contains(canonical);
  }

  static bool _matchesCustomEntry(
    String normalized,
    String canonical,
    String entry,
  ) {
    final entryNormalized = normalizeCustomTag(entry);
    if (entryNormalized.isNotEmpty && entryNormalized == normalized) {
      return true;
    }
    final entryCanonical = normalizeBlockTag(entry);
    return entryCanonical.isNotEmpty && entryCanonical == canonical;
  }

  /// 判断标签是否命中永久黑名单或传入的自定义屏蔽标签。
  static bool isBlockedByAny(String tag, Iterable<String> customTags) {
    if (isBlockedTag(tag)) return true;
    final normalized = normalizeTag(tag);
    final canonical = normalizeBlockTag(tag);
    if (normalized.isEmpty && canonical.isEmpty) return false;
    for (final custom in customTags) {
      if (_matchesCustomEntry(normalized, canonical, custom)) return true;
    }
    return false;
  }

  /// 从正文里取出 #标签，支持中文、日文和英文。
  static List<String> hashtagsIn(String text) {
    final pattern = RegExp(r'#([\p{L}\p{N}_]+)', unicode: true);
    return [for (final match in pattern.allMatches(text)) match.group(1)!];
  }

  /// 是否命中用户自定义屏蔽标签。
  bool isBlockedByCustom(String tag) {
    if (customBlockedTags.isEmpty) return false;
    final normalized = normalizeTag(tag);
    final canonical = normalizeBlockTag(tag);
    if (normalized.isEmpty && canonical.isEmpty) return false;
    if ((normalized.isNotEmpty && customBlockedTags.contains(normalized)) ||
        (canonical.isNotEmpty && customBlockedTags.contains(canonical))) {
      return true;
    }
    return customBlockedTags
        .any((t) => _matchesCustomEntry(normalized, canonical, t));
  }

  /// 是否命中永久黑名单或自定义屏蔽标签。
  bool isBlocked(String tag) => isBlockedTag(tag) || isBlockedByCustom(tag);

  /// 是否通过标签黑名单检查（永久黑名单在所有模式下均生效，无开关；
  /// 若配置了自定义屏蔽标签则一并拦截）。
  bool isAllowedByBlacklist(FeedItem item) => !item.tags.any(isBlocked);

  /// 这条内容能否在默认发现页（隐藏 NSFW）中显示。
  bool isVisible(FeedItem item, {NsfwFilter filter = NsfwFilter.sfwOnly}) {
    if (!isAllowedByBlacklist(item)) return false;
    return filter.matchesItem(item);
  }
}
