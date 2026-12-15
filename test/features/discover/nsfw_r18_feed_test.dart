import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/bluesky_source.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> _raw(String name, Map<String, Object?> fields) => {
      'id': name,
      'userName': name,
      'url': 'https://fixture.invalid/$name.jpg',
      ...fields,
    };

FeedItem _pixiv(String name, Map<String, Object?> fields) =>
    parsePixivIllustMap(_raw(name, fields))!;

class _FixtureSource extends FeedSource {
  _FixtureSource(this.key, this.items);

  @override
  final String key;

  final List<FeedItem> items;

  @override
  SourceId get id => SourceId.custom;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

List<FeedItem> _fixtures() => [
      _pixiv('safe-general', {'xRestrict': 0}),
      _pixiv('sensitive-r15', {
        'sl': 4,
        'tags': ['R-15'],
      }),
      _pixiv('confirmed-flag', {'xRestrict': 1}),
      _pixiv('confirmed-tag', {
        'tags': [' R-18 '],
      }),
      _pixiv('unconfirmed-score', {'sl': 6}),
      _pixiv('unconfirmed-adult-tag', {
        'tags': ['adult'],
      }),
      _pixiv('conflicting-general-flag', {
        'xRestrict': 0,
        'tags': ['R-18'],
      }),
      _pixiv('r18g-restriction', {'xRestrict': 2}),
      _pixiv('r18g-tag', {
        'xRestrict': 1,
        'tags': ['R-18G'],
      }),
      _pixiv('blocked-permanently', {
        'xRestrict': 1,
        'tags': ['underage'],
      }),
      ...parsePixivRankingJson({
        'contents': [
          _raw('r18-ranking-without-work-evidence', {}),
          _raw('r18-ranking-sensitive', {
            'sl': 4,
            'tags': ['R-15'],
          }),
        ],
      }, includeR18: true),
    ];

void main() {
  test('strict feed needs work-level evidence, not safety inference', () async {
    final controller =
        FeedController(sources: [_FixtureSource('fixture', _fixtures())]);
    addTearDown(controller.dispose);
    await controller.refresh();

    Iterable<String> names(List<FeedItem> items) =>
        items.map((item) => item.authorName);
    const only = NsfwFilter.nsfwOnly;
    expect(names(controller.itemsFor(only)),
        unorderedEquals(['confirmed-flag', 'confirmed-tag']));
    expect(names(controller.itemsForSourceKeys({'fixture'}, only)),
        unorderedEquals(['confirmed-flag', 'confirmed-tag']));
    expect(names(controller.items),
        unorderedEquals(['safe-general', 'sensitive-r15']));
    // Filtering has not reclassified risky entries as safe or weakened the
    // permanent block; the existing "show all" mode remains unchanged.
    final included = names(controller.itemsFor(NsfwFilter.includeNsfw));
    expect(included, hasLength(11));
    expect(included, contains('unconfirmed-score'));
    expect(included, contains('r18-ranking-sensitive'));
    expect(included, isNot(contains('blocked-permanently')));
  });

  test('R-18G tag across channels excludes even a confirmed duplicate',
      () async {
    final controller = FeedController(sources: [
      _FixtureSource('one', [
        _pixiv('duplicate', {'xRestrict': 1})
      ]),
      _FixtureSource('two', [
        _pixiv('duplicate', {
          'xRestrict': 2,
          'tags': ['R-18G']
        }),
      ]),
    ]);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.itemsFor(NsfwFilter.nsfwOnly), isEmpty);
    expect(
      controller.itemsForSourceKeys({'one'}, NsfwFilter.nsfwOnly),
      isEmpty,
    );
    expect(controller.itemsFor(NsfwFilter.includeNsfw), hasLength(1));
  });

  test('generic Bluesky hide label guards content without proving Explicit',
      () {
    FeedItem fromLabel(String value) => parseAuthorFeed({
          'feed': [
            {
              'post': {
                'uri': 'at://fixture/post/$value',
                'author': {'handle': 'fixture'},
                'record': <String, Object?>{},
                'labels': [
                  {'val': value},
                ],
                'embed': {
                  r'$type': 'app.bsky.embed.images#view',
                  'images': [
                    {'fullsize': 'https://fixture.invalid/image.png'}
                  ],
                },
              },
            },
          ],
        }).single;

    final unconfirmed = fromLabel('!hide');
    expect(unconfirmed.rating, ContentRating.adult);
    expect(NsfwFilter.sfwOnly.matchesItem(unconfirmed), isFalse);
    expect(NsfwFilter.nsfwOnly.matchesItem(unconfirmed), isFalse);
    expect(NsfwFilter.nsfwOnly.matchesItem(fromLabel('porn')), isTrue);
  });

  testWidgets('Android Discover toolbar only shows confirmed R-18 authors',
      (tester) async {
    final controller =
        FeedController(sources: [_FixtureSource('fixture', _fixtures())]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: DiscoverPage(controller: controller),
    ));
    await tester.pumpAndSettle();
    expect(find.text('sensitive-r15'), findsOneWidget);
    expect(find.text('confirmed-flag'), findsNothing);

    await tester.tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('NSFW：仅看 NSFW（点击隐藏）'), findsOneWidget);
    expect(find.text('confirmed-flag'), findsOneWidget);
    expect(find.text('confirmed-tag'), findsOneWidget);
    for (final item in _fixtures()
        .where((item) => !item.authorName.startsWith('confirmed-'))) {
      expect(find.text(item.authorName), findsNothing);
    }
    expect(find.byType(ImageFiltered), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
