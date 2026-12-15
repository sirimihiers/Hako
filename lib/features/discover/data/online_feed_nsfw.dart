import '../model/feed_item.dart';
import 'content_rules.dart';
import 'hanime_parser.dart';

/// UI-only handling for the screened Hanime1 catalogue. This does not turn a
/// source-wide adult classification into a per-item R-18 verification, and is
/// never used when saving an item's rating evidence.
bool matchesOnlineFeedNsfw(
  NsfwFilter filter,
  FeedItem item, {
  Iterable<String>? tags,
  bool? freshlyConfirmedAdult,
}) {
  final reviewedTags = tags ?? item.tags;
  if (filter == NsfwFilter.sfwOnly && item.source == SourceId.hanime) {
    return false;
  }
  final effectiveRating =
      freshlyConfirmedAdult == true && item.rating != ContentRating.adult
          ? ContentRating.adult
          : item.rating;
  final strictMatch = filter.matchesVerifiedRating(
    effectiveRating,
    confirmedAdult: (freshlyConfirmedAdult ?? item.hasExplicitAdultRating) &&
        item.pixivXRestrict != 2,
    tags: reviewedTags,
  );
  if (filter != NsfwFilter.nsfwOnly || item.source != SourceId.hanime) {
    return strictMatch;
  }
  if (item.kind != MediaKind.video ||
      !eligibleHanimeTags(item.tags) ||
      !eligibleHanimeTags(reviewedTags) ||
      item.tags.any(ContentRules.isR18GTag) ||
      reviewedTags.any(ContentRules.isR18GTag)) {
    return false;
  }
  if (strictMatch) return true;

  // Bookmark feeds return the same underlying Hanime1 item, not a new rating.
  final page = Uri.tryParse(item.pageUrl);
  final id = hanimeVideoId(page);
  if (id == null || page != hanimeWatchUri(id) || item.id != 'hanime:$id') {
    return false;
  }

  return effectiveRating == ContentRating.adult && item.pixivXRestrict != 2;
}
