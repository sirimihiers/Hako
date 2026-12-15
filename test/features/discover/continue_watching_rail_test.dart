import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/continue_watching_rail.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/video/video_progress_store.dart';
import 'package:material_ui/material_ui.dart';

class _FixtureSource extends FeedSource {
  _FixtureSource(this.items);
  final List<FeedItem> items;

  @override
  SourceId get id => SourceId.hanime;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

FeedItem _work(
  String id, {
  List<String> tags = const ['2D動畫', 'synthetic-a'],
  String? pageUrl,
}) =>
    FeedItem(
      id: 'hanime:$id',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: pageUrl ?? 'https://hanime1.me/watch?v=$id',
      authorName: '示例作者',
      title: '合成视频 $id',
      tags: tags,
      publishedAt: DateTime.utc(2026),
    );

void main() {
  testWidgets('专属发现页只列可见未完作品，点击使用原有播放入口', (tester) async {
    final first = _work('101');
    final second = _work('102', tags: ['2D動畫', 'synthetic-b']);
    final noProgress = _work('103');
    final unverified = _work('104', tags: ['2D動畫']);
    final invalidId = _work('105', pageUrl: 'https://hanime1.me/watch?v=106');
    final absent = _work('107');
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableHanime: true),
    );
    final progress = VideoProgressStore();
    final played = <FeedItem>[];
    final blocks = CustomBlockedTagsStore.memory();
    final controller = FeedController(
      sources: [
        _FixtureSource([first, second, noProgress, unverified, invalidId]),
      ],
      preserveSingleSourceOrder: true,
      customBlockedTagsStore: blocks,
    );
    final criteria = ValueNotifier(const DiscoverFilterCriteria(
      sources: {SourceId.hanime},
    ));
    addTearDown(store.dispose);
    addTearDown(progress.dispose);
    addTearDown(blocks.dispose);
    addTearDown(controller.dispose);
    addTearDown(criteria.dispose);
    Future<void> checkpoint(FeedItem item, int? seconds) => progress.update(
          VideoProgressKey.forWork(item),
          seconds == null ? null : Duration(seconds: seconds),
          generation: progress.generation,
        );
    await checkpoint(first, 40);
    await checkpoint(second, 22);
    await checkpoint(unverified, 25);
    await checkpoint(invalidId, 26);
    await checkpoint(absent, 27);

    await tester.pumpWidget(MaterialApp(
      home: DiscoverPage(
        controller: controller,
        sourcesStore: store,
        customBlockedTagsStore: blocks,
        filterCriteria: criteria,
        videoProgressStore: progress,
        onPlayVideo: played.add,
      ),
    ));
    await tester.pumpAndSettle();

    final rail = find.byType(ContinueWatchingRail);
    Finder card(String text) =>
        find.descendant(of: rail, matching: find.text(text));
    expect(find.text('继续观看'), findsNothing);
    await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
    await tester.pumpAndSettle();

    expect(find.text('继续观看'), findsOneWidget);
    expect(card('合成视频 101'), findsOneWidget);
    expect(card('合成视频 102'), findsOneWidget);
    for (final id in ['103', '104', '105', '107']) {
      expect(card('合成视频 $id'), findsNothing);
    }
    expect(tester.getTopLeft(card('合成视频 102')).dx,
        lessThan(tester.getTopLeft(card('合成视频 101')).dx));

    await tester.tap(card('合成视频 102'));
    expect(played.single.id, 'hanime:102');

    await checkpoint(second, null);
    await tester.pumpAndSettle();
    expect(card('合成视频 102'), findsNothing);
    await progress.setEnabled(false);
    await tester.pumpAndSettle();
    expect(find.text('继续观看'), findsNothing);
    await progress.setEnabled(true);
    await tester.pumpAndSettle();
    expect(card('合成视频 101'), findsOneWidget);
    await blocks.add('synthetic-a');
    await tester.pumpAndSettle();
    expect(find.text('继续观看'), findsNothing);
  });
}
