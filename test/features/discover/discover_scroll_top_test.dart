import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/shared/channel/channel_filter_bubble.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';

class _FixtureSource extends FeedSource {
  int requests = 0;
  final replace = Completer<FeedPage>();

  @override
  SourceId get id => SourceId.bluesky;

  FeedPage page(String prefix) => FeedPage(
        items: List.generate(
          24,
          (i) => FeedItem(
            id: '$prefix:$i',
            source: id,
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: '',
            authorName: 'QA fixture',
            tags: const ['test'],
            pageUrl: 'https://example.test/$prefix/$i',
            title: '$prefix $i',
            publishedAt: DateTime.utc(2026, 1, 1, 0, i),
          ),
        ),
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    requests++;
    return requests == 1 ? page('Before') : replace.future;
  }
}

Future<void> _doubleTap(WidgetTester tester, Offset point) async {
  await tester.tapAt(point);
  await tester.pump(const Duration(milliseconds: 70));
  await tester.tapAt(point);
}

void main() {
  testWidgets('深滚后筛选栏随列表滚走不反向浮现，左下角浮现旧版筛选气泡且切换不跳位', (tester) async {
    final source = _FixtureSource();
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: DiscoverPage(controller: controller),
    ));
    await tester.pumpAndSettle();
    final list = find.byType(CustomScrollView);
    final scroll = tester.widget<CustomScrollView>(list).controller!;
    final sourceMenu = find.byType(ChannelSourceSummary);
    final filter = find.byKey(const ValueKey('discover-filter'));
    final bubble = find.byType(ChannelFilterBubble);
    expect(bubble, findsNothing);

    await tester.timedDrag(
        list, const Offset(0, -380), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(300));
    expect(sourceMenu.hitTestable(), findsNothing);
    expect(filter.hitTestable(), findsNothing);
    expect(bubble.hitTestable(), findsOneWidget);

    final before = scroll.offset;
    await tester.timedDrag(
        list, const Offset(0, 32), const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    final depth = scroll.offset;
    expect(depth, inInclusiveRange(before - 40, before - 1));
    expect(sourceMenu.hitTestable(), findsNothing,
        reason: '轻回滑动不再浮出顶部筛选条');
    expect(filter.hitTestable(), findsNothing);
    expect(bubble.hitTestable(), findsOneWidget);

    await tester.tap(bubble);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
          .selected,
      MediaKind.image,
    );
    expect(scroll.offset, closeTo(0, 1));
    expect(bubble, findsNothing);
    expect(sourceMenu.hitTestable(), findsOneWidget);
    expect(source.requests, 1);

    await tester.timedDrag(
        list, const Offset(0, -380), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(bubble.hitTestable(), findsOneWidget);
    expect(find.descendant(of: bubble, matching: find.text('图片')),
        findsOneWidget);
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    expect(sourceMenu.hitTestable(), findsOneWidget);
  });

  testWidgets('title and blank toolbar return to top without network refresh',
      (tester) async {
    final source = _FixtureSource();
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: DiscoverPage(controller: controller),
    ));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final title = tester.getCenter(find.text('发现'));
    final blank = Offset(tester.getCenter(find.byType(AppBar)).dx, title.dy);

    for (final target in [title, blank]) {
      position.jumpTo(500);
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(500, 1));
      await tester.tapAt(target);
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(position.pixels, closeTo(500, 1));
      await _doubleTap(tester, target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(position.pixels, lessThan(499));
      expect(position.pixels, greaterThan(position.minScrollExtent));
      await tester.pumpAndSettle();
      expect(position.pixels, position.minScrollExtent);
      expect(source.requests, 1);
    }

    position.jumpTo(500);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新'));
    await tester.pump();
    expect(source.requests, 2,
        reason: 'inside the toolbar, refresh still works');
    source.replace.complete(source.page('After'));
    await tester.pumpAndSettle();
    final pending = find.byKey(const ValueKey('discover-pending-refresh'));
    expect(pending, findsOneWidget);

    await _doubleTap(tester, blank);
    await tester.pumpAndSettle();
    expect(position.pixels, position.minScrollExtent);
    expect(pending, findsOneWidget, reason: 'scrolling must not apply refresh');
    expect(source.requests, 2);
    expect(
      controller.itemsFor(NsfwFilter.sfwOnly).first.id,
      startsWith('Before:'),
    );
  });
}
