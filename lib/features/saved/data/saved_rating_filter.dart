import 'dart:convert';

import '../../discover/data/content_rules.dart';
import '../../discover/model/feed_item.dart';
import 'saved_database.dart';

/// Local Search and Saved use identical strict filtering; legacy ambiguous
/// rows retain their original safety rating and remain in the inclusive view.
bool allowsSavedOnlineImage(
  SavedItem item,
  CustomBlockedTagsStore? blockedTagsStore,
) {
  if (item.isOnlineReference != true) return true;
  if (blockedTagsStore?.loaded == false) return false;
  final tags = _decodeTags(item.tags);
  if (tags == null) return false;
  return !tags.any((tag) =>
      ContentRules.isBlockedByAny(tag, blockedTagsStore?.tags ?? const []));
}

bool matchesSavedRating(
  SavedItem item,
  NsfwFilter filter, {
  CustomBlockedTagsStore? blockedTagsStore,
}) {
  if (!allowsSavedOnlineImage(item, blockedTagsStore)) return false;
  final rating = ContentRating.values.byName(item.rating);
  if (filter != NsfwFilter.nsfwOnly) return filter.matches(rating);
  if (rating != ContentRating.adult) return false;

  final rawTags = _decodeTags(item.tags);
  if (rawTags == null || rawTags.any(ContentRules.isBlockedTag)) return false;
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
