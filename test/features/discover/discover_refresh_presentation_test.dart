import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/media/media_masonry_grid.dart';
import 'package:material_ui/material_ui.dart';

class _Source extends FeedSource {
  _Source(this.id, this.pages);

  @override
  final SourceId id;
  final List<FutureOr<FeedPage> Function()> pages;
  final requested = <String?>[];

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    requested.add(cursor);
    return pages.removeAt(0)();
  }
}

FeedItem _item(
  String id,
  int day, {
  List<String> tags = const [],
  int? width,
  int? height,
  ContentRating rating = ContentRating.general,
  MediaKind kind = MediaKind.image,
}) =>
    FeedItem(
      id: id,
      source: SourceId.danbooru,
      kind: kind,
      rating: rating,
      mediaUrl: '',
      pageUrl: 'https://example.test/$id',
      authorName: id,
      width: width,
      height: height,
      tags: tags,
      publishedAt: DateTime.utc(2026, 1, day),
    );

final _start = [
  for (var i = 0; i < 24; i++) _item('old-$i', 29 - i),
];

List<String> _ids(WidgetTester tester) {
  final grid = find.byType(MediaMasonryGrid<FeedItem>);
  if (grid.evaluate().isEmpty) return [];
  return tester
      .widget<MediaMasonryGrid<FeedItem>>(grid)
      .items
      .map((i) => i.id)
      .toList();
}

ScrollController _scroll(WidgetTester tester) =>
    tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;

Future<FeedController> _mount(
  WidgetTester tester,
  List<FeedSource> sources, {
  ValueNotifier<DiscoverFilterCriteria>? criteria,
}) async {
  final controller = FeedController(sources: sources);
  addTearDown(controller.dispose);
  await tester.pumpWidget(MaterialApp(
    home: DiscoverPage(controller: controller, filterCriteria: criteria),
  ));
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _pull(WidgetTester tester) async {
  await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

void main() {
  test('刷新不会与已有续页同时调用同一个有状态来源', () async {
    final pagination = Completer<FeedPage>();
    final replacement = Completer<FeedPage>();
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start, nextCursor: 'old-next'),
      () => pagination.future,
      () => replacement.future,
    ]);
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    await controller.refresh();
    final paginating = controller.loadMore();
    final staged = controller.stageRefresh();
    expect(source.requested, [null, 'old-next']);
    expect(controller.hasMore, isFalse);
    await controller.loadMore();
    expect(source.requested, [null, 'old-next']);

    pagination.complete(FeedPage(items: [_item('old-extra', 1)]));
    await paginating;
    await Future<void>.delayed(Duration.zero);
    expect(source.requested, [null, 'old-next', null]);
    expect(controller.items.last.id, 'old-extra');
    replacement.complete(
      FeedPage(items: [_item('replacement', 31)], nextCursor: 'new-next'),
    );
    await staged;
    expect(controller.items.last.id, 'old-extra');
    controller.applyStagedRefresh();
    expect(controller.items.single.id, 'replacement');
    expect(controller.hasMore, isTrue);
  });

  test('暂存详情的标签也受即时更新的用户屏蔽词约束', () async {
    final old = _item('custom-blocked', 30);
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: [old]),
      () => FeedPage(items: [
            _item('custom-blocked', 30, tags: ['personal-filter-fixture']),
          ]),
    ]);
    final rules = CustomBlockedTagsStore.memory();
    addTearDown(rules.dispose);
    final controller = FeedController(
      sources: [source],
      customBlockedTagsStore: rules,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.stageRefresh();
    expect(controller.items.single.id, old.id);
    await rules.add('personal-filter-fixture');
    expect(controller.items, isEmpty);
    expect(controller.canAccessItem(old), isFalse);
    controller.discardStagedRefresh();
    expect(controller.items, isEmpty);
  });

  testWidgets('画幅与排序仅在完成时一并回写，保留来源和标签，不重新拉取', (tester) async {
    final criteria = ValueNotifier(const DiscoverFilterCriteria(
      sources: {SourceId.danbooru},
      tagQuery: 'forest',
    ));
    addTearDown(criteria.dispose);
    var writes = 0;
    criteria.addListener(() => writes++);
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: [
            _item('portrait', 30, tags: ['forest'], width: 50, height: 100),
            _item('first', 20, tags: ['forest'], width: 100, height: 50),
            _item('second', 12, tags: ['forest'], width: 100, height: 60),
            _item('other', 15, tags: ['other'], width: 100, height: 50),
          ]),
    ]);
    await _mount(tester, [source], criteria: criteria);
    final initial = _ids(tester);
    expect(initial, ['portrait', 'first', 'second']);
    final button = find.byKey(const ValueKey('discover-filter'));
    bool dot() => tester
        .widget<ChannelFilterField>(find.byType(ChannelFilterField))
        .filterActive;
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> draft() async {
      await tap(button);
      expect(find.text('排序 · 已加载作品'), findsOneWidget);
      for (final chip in ['横图', '最早优先']) {
        final target = find.widgetWithText(ChoiceChip, chip);
        expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(44));
        await tap(target);
      }
    }

    expect(dot(), isFalse);
    await draft();
    await tester.tapAt(const Offset(10, 580));
    await tester.pumpAndSettle();
    expect(writes, 0);
    expect(_ids(tester), initial);
    expect(dot(), isFalse);
    await draft();
    await tap(find.text('完成'));
    expect(writes, 1);
    expect(
        criteria.value,
        const DiscoverFilterCriteria(
          tagQuery: 'forest',
          sources: {SourceId.danbooru},
          aspectFilter: AspectRatioFilter.landscape,
          sortOrder: FeedSortOrder.oldest,
        ));
    expect(_ids(tester), ['second', 'first']);
    expect(dot(), isTrue);
    await tap(button);
    await tap(find.text('重置'));
    expect(_ids(tester), ['second', 'first']);
    expect(writes, 1);
    await tap(find.text('完成'));
    expect(writes, 2);
    expect(dot(), isFalse);
    expect(_ids(tester), initial);
    await tap(find.byKey(const ValueKey('channel-kind-image')));
    expect(criteria.value.mediaKind, MediaKind.image);
    expect(dot(), isFalse);
    expect(source.requested, [null]);
  });

  testWidgets('已到续页阈值时双击回顶不请求下一游标', (tester) async {
    final page = Completer<FeedPage>();
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start, nextCursor: '2'),
      () => page.future,
    ]);
    final controller = await _mount(tester, [source]);
    final view = _scroll(tester);
    view.jumpTo(view.position.maxScrollExtent - 420);
    // 等瀑布流校正最后几列的估计高度后放开下一页。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    page.complete(const FeedPage(items: [], nextCursor: '3'));
    await tester.pumpAndSettle();
    expect(source.requested, [null, '2']);
    expect(view.position.extentAfter, lessThan(900));
    expect(controller.hasMore, isTrue);
    await tester.tap(find.text('发现'));
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(view.offset, closeTo(0, 1));
    expect(source.requested, [null, '2']);
    expect(controller.hasMore, isTrue);
  });

  testWidgets('续页在途切至没有匹配项的类型，落定后仍能下拉刷新', (tester) async {
    final page = Completer<FeedPage>();
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start, nextCursor: '2'),
      () => page.future,
      () => FeedPage(items: [_item('video', 31, kind: MediaKind.video)]),
    ]);
    final controller = await _mount(tester, [source]);
    final loading = controller.loadMore();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('channel-kind-video')));
    await tester.pump();
    expect(source.requested, [null, '2']);
    page.complete(FeedPage(items: [_item('extra-image', 1)]));
    await loading;
    await tester.pumpAndSettle();
    expect(_ids(tester), isEmpty);
    await _pull(tester);
    await tester.pumpAndSettle();
    expect(source.requested, [null, '2', null]);
    expect(_ids(tester), ['video']);
  });

  testWidgets('下拉后留在顶部：多个源只在全部完成时应用一次', (tester) async {
    final primary = Completer<FeedPage>();
    final secondary = Completer<FeedPage>();
    final a = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start),
      () => primary.future,
    ]);
    final b = _Source(SourceId.sakugabooru, [
      () => FeedPage(items: [_item('second-source-old', 30)]),
      () => secondary.future,
    ]);
    await _mount(tester, [a, b]);
    final initial = _ids(tester);
    await _pull(tester);
    expect(a.requested, [null, null]);
    expect(b.requested, [null, null]);

    primary.complete(FeedPage(items: [_item('new-a', 31)]));
    await tester.pump();
    expect(_ids(tester), initial);
    secondary.complete(FeedPage(items: [_item('new-b', 30)]));
    await tester.pumpAndSettle();

    expect(_ids(tester), ['new-a', 'new-b']);
    expect(
        find.byKey(const ValueKey('discover-pending-refresh')), findsNothing);
    expect(_scroll(tester).offset, closeTo(0, 1));
  });

  testWidgets('下拉后离开顶部：当前位置与旧卡不动，点击提示再应用', (tester) async {
    final pending = Completer<FeedPage>();
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start, nextCursor: 'old-next'),
      () => pending.future,
      () => FeedPage(items: [_item('next-page', 1)]),
    ]);
    final controller = await _mount(tester, [source]);
    final initial = _ids(tester);
    await _pull(tester);
    final view = _scroll(tester);
    view.jumpTo(560);
    await tester.pump();
    final at = view.offset;
    final viewport = tester.getRect(find.byType(CustomScrollView));
    final lastOffset = view.position.maxScrollExtent;

    pending.complete(FeedPage(
      items: [_item('new-top', 31), ..._start],
      nextCursor: 'new-next',
    ));
    await tester.pumpAndSettle();
    expect(view.offset, closeTo(at, 1));
    expect(_ids(tester), initial);
    expect(find.text('有新内容'), findsOneWidget);
    expect(controller.hasMore, isFalse);
    await controller.loadMore();
    expect(source.requested, [null, null]);

    final action = find.byKey(const ValueKey('discover-pending-refresh'));
    expect(action.hitTestable(), findsOneWidget);
    expect(find.ancestor(of: action, matching: find.byType(AppBar)),
        findsOneWidget);
    expect(tester.getRect(find.byType(CustomScrollView)), viewport);
    expect(view.position.maxScrollExtent, closeTo(lastOffset, 1));
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(view.offset, closeTo(0, 1));
    expect(_ids(tester).first, 'new-top');
    expect(find.text('有新内容'), findsNothing);
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    await tester.pumpAndSettle();
    expect(source.requested, [null, null, 'new-next']);
    expect(_ids(tester).last, 'next-page');
  });

  testWidgets('320dp 大字与减少动效：顶栏留足回顶和分级热区，触发后不丢阅读位置', (tester) async {
    tester.view.physicalSize = const Size(320, 830);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pending = Completer<FeedPage>();
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start),
      () => pending.future,
    ]);
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: HakoTheme.build(Brightness.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.6),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: DiscoverPage(controller: controller),
    ));
    await tester.pumpAndSettle();
    final view = _scroll(tester)..jumpTo(470);
    await tester.pumpAndSettle();
    final before = tester.getRect(find.byType(CustomScrollView));
    final firstCard = find.byType(FeedChannelCard).first;
    final anchor = tester.getTopLeft(firstCard);
    final title = tester.getRect(find.text('发现'));
    await tester.tap(find.byTooltip('刷新'));
    await tester.pump();
    view.jumpTo(0);
    await tester.pump();
    view.jumpTo(470);
    await tester.pumpAndSettle();
    pending.complete(FeedPage(items: [_item('updated', 30)]));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final action = find.byKey(const ValueKey('discover-pending-refresh'));
    final nsfw = find.byTooltip(NsfwFilter.sfwOnly.tooltip);
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.getSize(action).shortestSide, greaterThanOrEqualTo(44));
    expect(find.bySemanticsLabel('有新内容，应用并回到顶部'), findsOneWidget);
    expect(nsfw.hitTestable(), findsOneWidget);
    expect(tester.getRect(action).overlaps(tester.getRect(nsfw)), isFalse);
    expect(tester.getRect(find.text('发现')), title);
    expect(tester.getRect(find.byType(CustomScrollView)), before);
    expect(tester.getTopLeft(firstCard), anchor);
    expect(view.offset, closeTo(470, 1));
    await tester.tap(find.text('发现'));
    await tester.pump(const Duration(milliseconds: 75));
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(view.offset, 0);
    expect(action, findsOneWidget);
    expect(_ids(tester).first, 'old-0');
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(_ids(tester), ['updated']);
    expect(source.requested, [null, null]);
  });

  testWidgets('滚动到失败详情后再刷新：仍失败时保留逐项原因，不误报空列表', (tester) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sources = [
      for (final id in [
        SourceId.danbooru,
        SourceId.bluesky,
        SourceId.sakugabooru
      ])
        _Source(id, [
          () => throw const FeedSourceException('private', httpStatus: 408),
          () => throw const FeedSourceException('private', httpStatus: 429),
        ]),
    ];
    await _mount(tester, sources);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    final view = _scroll(tester)..jumpTo(55);
    await tester.pumpAndSettle();
    expect(view.offset, greaterThan(0));
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('3 个频道加载失败'), findsOneWidget);
    expect(find.textContaining('请求过于频繁'), findsWidgets);
    expect(find.textContaining('请求超时'), findsNothing);
    expect(find.byType(ChannelEmptyCard), findsNothing);
    expect(find.byTooltip('重试 Danbooru'), findsOneWidget);
  });

  testWidgets('同因全失败只有一张恢复卡；下拉和点击均只显示一处进度，保留逐源重试', (tester) async {
    const failure = FeedSourceException(
      'private-connect-detail',
      failureKind: FeedFailureKind.network,
    );
    final retry = Completer<FeedPage>();
    final a = _Source(SourceId.danbooru, [
      () => throw failure,
      () => retry.future,
      () => FeedPage(items: [_item('recovered', 30)]),
    ]);
    final b = _Source(SourceId.bluesky, [
      () => throw failure,
      () => throw failure,
      () => throw failure,
    ]);
    await _mount(tester, [a, b]);
    expect(find.text('2 个频道加载失败'), findsOneWidget);
    expect(find.textContaining('检查网络'), findsOneWidget);
    expect(find.textContaining('private-connect-detail'), findsNothing);
    expect(find.byType(ChannelEmptyCard), findsNothing);
    expect(find.text('查看详情'), findsOneWidget);
    expect(find.text('全部重试'), findsOneWidget);
    final button = find.byKey(const ValueKey('discover-retry-failures'));
    final top = tester.getTopLeft(button);
    await _pull(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(find.text('重试中'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    retry.completeError(failure);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(button), top);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('重试 Danbooru'), findsOneWidget);
    expect(find.byTooltip('重试 Bluesky'), findsOneWidget);
    await tester.tap(find.text('全部重试'));
    await tester.pumpAndSettle();
    expect(_ids(tester), ['recovered']);
    expect(find.byTooltip('重试 Bluesky'), findsOneWidget);
    expect(find.text('全部重试'), findsNothing);
    expect(a.requested, [null, null, null]);
    expect(b.requested, [null, null, null]);
  });

  testWidgets('部分失败折叠后可查不同原因，只重试失败频道，保留成功频道旧卡', (tester) async {
    final healthy = _Source(SourceId.danbooru, [
      () => FeedPage(items: [_item('keep', 20)]),
    ]);
    final delayed = Completer<FeedPage>();
    final other = Completer<FeedPage>();
    final timeout = _Source(SourceId.bluesky, [
      () => throw const FeedSourceException('private-a', httpStatus: 408),
      () => delayed.future,
    ]);
    final denied = _Source(SourceId.sakugabooru, [
      () => throw const FeedSourceException('private-b', httpStatus: 403),
      () => other.future,
    ]);
    await _mount(tester, [healthy, timeout, denied]);
    expect(_ids(tester), ['keep']);
    expect(find.textContaining('原因不同'), findsOneWidget);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('访问受限'), findsOneWidget);
    expect(find.textContaining('请求超时'), findsOneWidget);
    expect(find.textContaining('private-'), findsNothing);
    await tester.tap(find.text('全部重试'));
    await tester.pump();
    expect(_ids(tester), ['keep']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    other.complete(const FeedPage(items: []));
    delayed.complete(FeedPage(items: [_item('new-b', 30)]));
    await tester.pumpAndSettle();
    expect(_ids(tester), ['keep', 'new-b']);
    expect(healthy.requested, [null]);
    expect(timeout.requested, [null, null]);
    expect(denied.requested, [null, null]);
  });

  for (final brightness in Brightness.values) {
    testWidgets('画幅与排序：$brightness 选中浅底可读，完成按钮保留实色底', (tester) async {
      final source = _Source(SourceId.danbooru, [
        () => FeedPage(items: _start),
      ]);
      final controller = FeedController(sources: [source]);
      addTearDown(controller.dispose);
      final theme = HakoTheme.build(brightness);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: DiscoverPage(controller: controller),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discover-filter')));
      await tester.pumpAndSettle();
      final selected = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .where((chip) => chip.selected);
      expect(selected, hasLength(2));
      for (final chip in selected) {
        expect(chip.labelStyle?.color, theme.colorScheme.onSurface);
        expect(chip.checkmarkColor, theme.colorScheme.onSurface);
        expect(chip.selectedColor, channelAccent.withValues(alpha: .18));
      }
      final apply =
          tester.widget<FilledButton>(find.widgetWithText(FilledButton, '完成'));
      expect(apply.style!.foregroundColor!.resolve({}),
          channelBackground(Brightness.dark));
      expect(
          (apply.style!.backgroundColor ??
                  theme.filledButtonTheme.style!.backgroundColor)!
              .resolve({}),
          channelAccent);
    });
  }

  testWidgets('续页把较新的作品放到末尾并去重，显式改排序返回顶部', (tester) async {
    final page = Completer<FeedPage>();
    final criteria = ValueNotifier(const DiscoverFilterCriteria());
    addTearDown(criteria.dispose);
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start, nextCursor: '2'),
      () => page.future,
    ]);
    final controller = await _mount(tester, [source], criteria: criteria);
    final initial = _ids(tester);
    final view = _scroll(tester)..jumpTo(460);
    await tester.pump();
    final request = controller.loadMore();
    await tester.pump();
    page.complete(FeedPage(items: [
      _item('old-1', 31),
      _item('pagination-newest', 31),
      _item('pagination-older', 2),
    ]));
    await request;
    await tester.pumpAndSettle();

    expect(_ids(tester), [...initial, 'pagination-newest', 'pagination-older']);
    expect(view.offset, closeTo(460, 1));
    expect(
      tester
          .widget<FeedChannelCard>(
            find.byType(FeedChannelCard).first,
          )
          .key,
      isA<ValueKey<String>>(),
    );
    criteria.value =
        const DiscoverFilterCriteria(sortOrder: FeedSortOrder.oldest);
    await tester.pumpAndSettle();
    expect(view.offset, closeTo(0, 1));
    expect(_ids(tester).first, 'pagination-older');
    expect(_ids(tester).last, 'pagination-newest');
  });

  testWidgets('显式筛选取消正在进行的刷新，迟到结果不会复活', (tester) async {
    final pending = Completer<FeedPage>();
    final criteria = ValueNotifier(const DiscoverFilterCriteria());
    addTearDown(criteria.dispose);
    final source = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start),
      () => pending.future,
    ]);
    await _mount(tester, [source], criteria: criteria);
    await _pull(tester);
    final view = _scroll(tester)..jumpTo(470);
    await tester.pump();
    criteria.value = const DiscoverFilterCriteria(mediaKind: MediaKind.video);
    await tester.pump();
    expect(view.offset, closeTo(0, 1));

    pending.complete(FeedPage(items: [
      _item('stale-video', 31, kind: MediaKind.video),
    ]));
    await tester.pumpAndSettle();
    expect(_ids(tester), isEmpty);
    expect(
        find.byKey(const ValueKey('discover-pending-refresh')), findsNothing);
  });

  testWidgets('暂存页即刻提高分级和应用永久屏蔽，但不能宣称有新可见内容', (tester) async {
    final pending = Completer<FeedPage>();
    final first = _Source(SourceId.danbooru, [
      () => FeedPage(items: _start),
      () => pending.future,
    ]);
    final controller = await _mount(tester, [first]);
    final initial = _ids(tester);
    await _pull(tester);
    _scroll(tester).jumpTo(520);
    await tester.pump();

    pending.complete(FeedPage(items: [
      _item('old-0', 31, tags: ['Underage']),
      _item('old-1', 30, rating: ContentRating.adult),
      _item('new-hidden', 25, rating: ContentRating.adult),
      ..._start.skip(2),
    ]));
    await tester.pumpAndSettle();

    expect(_ids(tester), initial.skip(2).toList());
    expect(controller.canAccessItem(_start[0]), isFalse);
    expect(controller.canDisplayItem(_start[1], NsfwFilter.sfwOnly), isFalse);
    expect(find.text('有新内容'), findsNothing);
    expect(find.text('刷新结果待应用'), findsOneWidget);
  });
}
