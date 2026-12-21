import 'dart:convert';

import '../../discover/data/content_rules.dart';
import '../../discover/model/feed_item.dart';
import 'saved_database.dart';

/// 本地收藏记录访问拦截原因，供列表、详情、回收站与恢复流程复用。
enum SavedAccessBlockReason {
  loadingRules,
  untrustedTags,
  permanentBlacklist,
  customBlockedTag,
}

/// 统一检查一条本地文件或在线引用是否允许展示、访问或恢复。
///
/// 无论筛选模式如何，永久黑名单与不可信标签均始终拦截；个人屏蔽词在解除前保持拦截。
SavedAccessBlockReason? savedItemBlockReason(
  SavedItem item, {
  CustomBlockedTagsStore? blockedTagsStore,
  Iterable<String>? blockedTags,
}) {
  if (blockedTagsStore?.loaded == false) {
    return SavedAccessBlockReason.loadingRules;
  }
  final tags = _decodeTags(item.tags);
  if (tags == null) return SavedAccessBlockReason.untrustedTags;
  if (tags.any(ContentRules.isBlockedTag)) {
    return SavedAccessBlockReason.permanentBlacklist;
  }
  final custom = <String>[
    ...?blockedTagsStore?.tags,
    ...?blockedTags,
  ];
  if (custom.isNotEmpty &&
      tags.any((tag) => ContentRules.isBlockedByAny(tag, custom))) {
    return SavedAccessBlockReason.customBlockedTag;
  }
  return null;
}

bool allowsSavedItem(
  SavedItem item,
  CustomBlockedTagsStore? blockedTagsStore, {
  Iterable<String>? blockedTags,
}) =>
    savedItemBlockReason(
      item,
      blockedTagsStore: blockedTagsStore,
      blockedTags: blockedTags,
    ) ==
    null;

/// Local Search and Saved use identical strict filtering; legacy ambiguous
/// rows retain their original safety rating and remain in the inclusive view.
bool allowsSavedOnlineImage(
  SavedItem item,
  CustomBlockedTagsStore? blockedTagsStore,
) =>
    allowsSavedItem(item, blockedTagsStore);

bool matchesSavedRating(
  SavedItem item,
  NsfwFilter filter, {
  CustomBlockedTagsStore? blockedTagsStore,
}) {
  if (!allowsSavedItem(item, blockedTagsStore)) return false;
  final rating = ContentRating.values.asNameMap()[item.rating];
  if (rating == null) return false;
  if (filter != NsfwFilter.nsfwOnly) return filter.matches(rating);
  if (rating != ContentRating.adult) return false;

  final rawTags = _decodeTags(item.tags);
  if (rawTags == null) return false;
  return filter.matchesVerifiedRating(
    rating,
    confirmedAdult: item.isR18Confirmed ?? _legacyExplicit(item, rawTags),
    tags: rawTags,
  );
}

List<String>? _decodeTags(String json) {
  try {
    final decoded = jsonDecode(json);
    if (decoded is List && decoded.every((tag) => tag is String)) {
      return decoded.cast<String>();
    }
  } on FormatException {
    // No trustworthy tag record: do not infer eligibility.
  }
  return null;
}

bool _legacyExplicit(SavedItem item, List<String> tags) {
  // These dedicated adapters previously classified only Explicit as adult.
  if (item.source == SourceId.danbooru.name ||
      item.source == SourceId.sakugabooru.name) {
    return true;
  }
  // A legacy Pixiv record kept its tags and canonical artwork URL, but not
  // xRestrict. Never use a generic adult tag or the URL alone as confirmation.
  final page = Uri.tryParse(item.pageUrl);
  if (item.source == SourceId.custom.name &&
      page?.scheme == 'https' &&
      (page?.host == 'www.pixiv.net' || page?.host == 'pixiv.net')) {
    return tags.any(ContentRules.isR18Tag);
  }
  return false;
}
