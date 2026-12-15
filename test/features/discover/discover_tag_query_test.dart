import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/discover_page.dart' as legacy;
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/discover/model/feed_item.dart';

FeedItem _item({
  List<String> tags = const ['Night_Sky', 'moon'],
  int? width = 1200,
  int? height = 900,
}) =>
    FeedItem(
      id: 'demo:1',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://example.invalid/demo.png',
      pageUrl: 'https://example.invalid/demo',
      authorName: 'Local test',
      tags: tags,
      publishedAt: DateTime.utc(2026),
      width: width,
      height: height,
    );

void main() {
  test('榜内标签不依赖远端别名，正向/OR/排除和纯排除各自生效', () {
    final query = DiscoverTagQuery.parse('night_sky moon OR sun -cloud');
    expect(query.matches(_item()), isTrue);
    expect(query.matches(_item(tags: ['night_sky', 'sun', 'cloud'])), isFalse);
    expect(query.matches(_item(tags: ['night_sky'])), isFalse);
    final negative = DiscoverTagQuery.parse('-moon');
    expect(negative.includeQuery, isEmpty);
    expect(negative.matches(_item()), isFalse);
    expect(negative.matches(_item(tags: ['sun'])), isTrue);
  });

  test('normalizes AND, OR, tilde and excluded tags without changing order',
      () {
    final query = DiscoverTagQuery.parse(
      '#night_sky NIGHT_SKY moon OR stars ~fog ~snow -rain -RAIN',
    );
    expect(query.includeTags, ['night_sky']);
    expect(query.orGroups, [
      ['moon', 'stars'],
      ['fog', 'snow'],
    ]);
    expect(query.excludeTags, ['rain']);
    expect(query.includeQuery, 'night_sky moon OR stars fog OR snow');
    expect(query.normalized, 'night_sky moon OR stars fog OR snow -rain');
    expect(query.matches(_item(tags: ['night sky', 'stars', 'snow'])), isTrue);
    expect(query.matches(_item(tags: ['night sky', 'stars'])), isFalse);
  });

  test('remote includes never override a local exclusion or dimension check',
      () {
    final query = DiscoverTagQuery.parse('server_alias -rain width:>=1200');
    expect(query.matches(_item()), isFalse);
    expect(query.matches(_item(), remoteFilteredIncludes: true), isTrue);
    expect(
      query.matches(_item(tags: ['rain']), remoteFilteredIncludes: true),
      isFalse,
    );
    expect(
      query.matches(_item(width: null), remoteFilteredIncludes: true),
      isFalse,
    );
  });

  test('criteria remain available through the old public page import', () {
    const a = legacy.DiscoverFilterCriteria(
      tagQuery: '#sky',
      sources: {SourceId.danbooru, SourceId.bluesky},
      aspectFilter: legacy.AspectRatioFilter.square,
    );
    const b = DiscoverFilterCriteria(
      tagQuery: '#sky',
      sources: {SourceId.bluesky, SourceId.danbooru},
      aspectFilter: AspectRatioFilter.square,
    );

    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a.activeCount, 3);
    expect(a.parsedTagQuery, isA<legacy.DiscoverTagQuery>());
    expect(a.aspectFilter.matchesDimensions(90, 100), isTrue);
    expect(a.aspectFilter.matchesDimensions(110, 100), isTrue);
    expect(a.aspectFilter.matchesDimensions(111, 100), isFalse);
  });

  test('支持中英日同义词跨语言本地筛查（正向/OR/排除），元标签保持精确校验', () {
    final whiteHairEn = _item(tags: const ['white_hair', '1girl']);
    final whiteHairJa = _item(tags: const ['白髪', '女の子']);
    final silverHair = _item(tags: const ['silver_hair', 'glasses']);

    final queryInclude = DiscoverTagQuery.parse('白毛');
    expect(queryInclude.matches(whiteHairEn), isTrue);
    expect(queryInclude.matches(whiteHairJa), isTrue);
    expect(queryInclude.matches(silverHair), isFalse);

    final queryOrAndExclude = DiscoverTagQuery.parse('白毛 OR 银发 -眼镜 width:>=1200');
    expect(queryOrAndExclude.matches(whiteHairEn), isTrue);
    expect(queryOrAndExclude.matches(whiteHairJa), isTrue);
    expect(queryOrAndExclude.matches(silverHair), isFalse);
    expect(
      queryOrAndExclude.matches(
        _item(tags: const ['white_hair'], width: 800),
      ),
      isFalse,
    );

    // 远端信任包含时仍强制本地执行跨语言排除与元标签校验。
    expect(
      queryOrAndExclude.matches(silverHair, remoteFilteredIncludes: true),
      isFalse,
    );
  });
}
