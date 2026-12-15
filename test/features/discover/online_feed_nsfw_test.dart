import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/data/online_feed_nsfw.dart';
import 'package:hako/features/discover/model/feed_item.dart';

const _eligible = ['animation', '3DCG'];
const _page = 'https://hanime1.me/watch?v=123';

FeedItem _item({
  String id = 'hanime:123',
  String page = _page,
  SourceId source = SourceId.hanime,
  MediaKind kind = MediaKind.video,
  ContentRating rating = ContentRating.adult,
  List<String> tags = _eligible,
  int? restrict,
}) =>
    FeedItem(
      id: id,
      source: source,
      kind: kind,
      rating: rating,
      mediaUrl: '',
      pageUrl: page,
      authorName: 'Fixture',
      tags: tags,
      publishedAt: DateTime.utc(2026),
      pixivXRestrict: restrict,
    );

void main() {
  test('reviewed Hanime metadata is adult in the online UI, not R18 evidence',
      () {
    final cgItem = parseHanimeDetail('''
<div class="video-tags-wrapper"><div class="single-video-tag">
  <a href="/search?tags[]=animation">animation</a>
</div></div>
<div class="video-description-panel">
  <a href="/search?genre=3DCG">3DCG</a>
</div>
''', '123')!.item;
    expect(cgItem.rating, ContentRating.adult);
    expect(cgItem.hasExplicitAdultRating, isFalse);
    expect(NsfwFilter.nsfwOnly.matchesItem(cgItem), isFalse);
    expect(matchesOnlineFeedNsfw(NsfwFilter.sfwOnly, cgItem), isFalse);
    expect(matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, cgItem), isTrue);
    expect(matchesOnlineFeedNsfw(NsfwFilter.includeNsfw, cgItem), isTrue);

    final hybrid25dItem = parseHanimeDetail('''
<div class="video-tags-wrapper">
  <div class="single-video-tag"><a href="/search?tags[]=%E9%A8%8E%E4%B9%98%E4%BD%8D">騎乘位</a></div>
  <div class="single-video-tag"><a href="/search?tags[]=%E5%B7%A8%E4%B9%B3">巨乳</a></div>
</div>
<div class="video-description-panel">
  <a href="/search?genre=2.5D">2.5D</a>
</div>
''', '123')!.item;
    expect(hybrid25dItem.rating, ContentRating.adult);
    expect(hybrid25dItem.hasExplicitAdultRating, isFalse);
    expect(matchesOnlineFeedNsfw(NsfwFilter.sfwOnly, hybrid25dItem), isFalse);
    expect(matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, hybrid25dItem), isTrue);
    expect(
        matchesOnlineFeedNsfw(NsfwFilter.includeNsfw, hybrid25dItem), isTrue);

    final staleSensitiveHanime = _item(rating: ContentRating.sensitive);
    expect(
        matchesOnlineFeedNsfw(NsfwFilter.sfwOnly, staleSensitiveHanime),
        isFalse);
  });

  test('no fallback for unknown, blocked, non-canonical or R18G items', () {
    final blocked = [
      _item(id: 'hanime:456'),
      _item(page: 'https://example.test/watch?v=123'),
      _item(page: '$_page&extra=1'),
      _item(kind: MediaKind.image),
      _item(rating: ContentRating.general),
      _item(rating: ContentRating.sensitive),
      _item(tags: const ['animation']),
      _item(tags: const ['3DCG']),
      _item(tags: const [..._eligible, 'Cosplay']),
      _item(tags: const [..._eligible, '角色扮演']),
      _item(tags: const [..._eligible, 'R-18G']),
      _item(restrict: 2),
    ];
    for (final item in blocked) {
      expect(matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, item), isFalse);
    }
    expect(
        matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, _item(),
            tags: [..._eligible, 'R18g']),
        isFalse);
    expect(
        matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, _item(),
            tags: [..._eligible, '真人版']),
        isFalse);
  });

  test('Pixiv sensitive and unverified adult classifications stay excluded',
      () {
    final pixiv = _item(
      id: 'pixiv:123',
      page: 'https://www.pixiv.net/artworks/123',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.sensitive,
    );
    expect(matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, pixiv), isFalse);
    final unconfirmed = pixiv.withRatingEvidence(
      rating: ContentRating.adult,
      hasExplicitAdultRating: false,
      pixivXRestrict: null,
    );
    expect(matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, unconfirmed), isFalse);
    final explicit = pixiv.withRatingEvidence(
      rating: ContentRating.adult,
      hasExplicitAdultRating: true,
      pixivXRestrict: 1,
    );
    expect(matchesOnlineFeedNsfw(NsfwFilter.nsfwOnly, explicit), isTrue);
  });
}
