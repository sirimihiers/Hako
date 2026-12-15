import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_source_failures.dart';
import 'package:hako/features/discover/hanime_rank_category_strip.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/settings/sources_settings_page.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:material_ui/material_ui.dart';

class _FixtureSource extends FeedSource {
  _FixtureSource(this.item);

  final FeedItem item;

  @override
  SourceId get id => SourceId.hanime;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: [item]);
}

class _AvailabilityFixtureSource extends FeedSource {
  var upstreamState = 0;
  var indexRequests = 0;
  FeedSourceException? diagnosed;

  @override
  SourceId get id => SourceId.hanime;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    indexRequests++;
    if (upstreamState == 0) {
      throw diagnosed ?? const FeedSourceException('SECRET REFUSAL');
    }
    if (upstreamState == 1) {
      return const FeedPage(
        items: [],
        availability: FeedAvailability.upstreamEmpty,
      );
    }
    return FeedPage(
      items: [
        FeedItem(
          id: 'hanime:fixture',
          source: SourceId.hanime,
          kind: MediaKind.video,
          rating: ContentRating.adult,
          mediaUrl: '',
          pageUrl: 'https://hanime1.me/watch?v=421',
          title: '不可显示的占位作品名',
          authorName: 'PRIVATE CANDIDATE',
          tags: const ['fixture', 'MMD'],
          publishedAt: DateTime.utc(2026),
        ),
      ],
      availability: FeedAvailability.candidates,
    );
  }
}

void main() {
  testWidgets('发现区分来源失败、实际空结果和分级隐藏', (tester) async {
    final fixture = _AvailabilityFixtureSource();
    final controller = FeedController(sources: [fixture]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('Hanime1 // RETRY'), findsOneWidget);
    expect(find.textContaining('SECRET REFUSAL'), findsNothing);
    expect(find.textContaining('未返回作品'), findsNothing);
    fixture.upstreamState = 1;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(fixture.indexRequests, 2);
    expect(find.text('Hanime1 在当前搜索或分类下未返回作品。'), findsOneWidget);

    fixture.upstreamState = 2;
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('经内容核验及当前筛选后'), findsOneWidget);
    expect(find.text('不可显示的占位作品名'), findsNothing);
    expect(find.textContaining('PRIVATE CANDIDATE'), findsNothing);
    expect(find.byTooltip(NsfwFilter.sfwOnly.tooltip), findsOneWidget);
  });

  testWidgets('Hanime1 详情格式错误在混合来源横幅和单来源空态可见', (tester) async {
    final fixture = _AvailabilityFixtureSource()
      ..diagnosed = const HanimeFeedFailure(
        HanimeFeedFailureKind.pageFormat,
        stage: HanimeFeedStage.details,
      );
    final controller = FeedController(sources: [fixture]);
    addTearDown(controller.dispose);
    await controller.refresh();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: FeedSourceFailures(controller: controller)),
    ));
    expect(find.text('Hanime1 无法识别作品详情格式，请稍后重试。'), findsOneWidget);
    await tester.pumpWidget(MaterialApp(
      home: DiscoverPage(controller: controller),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1：无法识别作品详情格式，请稍后重试。'), findsOneWidget);
    expect(find.textContaining('未返回作品'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('Hanime1 设置默认关闭，用户可启用、保存和关闭', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await tester
        .pumpWidget(MaterialApp(home: SourcesSettingsPage(store: store)));
    await tester.pumpAndSettle();

    final row = find.widgetWithText(Row, 'Hanime1（仅限成年人）');
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    await tester.scrollUntilVisible(
      toggle,
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(
      tester.element(toggle),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(store.prefs.enableHanime, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(store.prefs.enableHanime, isFalse);
    await tester.tap(find.byTooltip('保存配置'));
    await tester.pumpAndSettle();
    expect(store.prefs.enableHanime, isTrue);
    expect(find.text('订阅源已保存，发现页将自动刷新。'), findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('保存配置'));
    await tester.pumpAndSettle();
    expect(store.prefs.enableHanime, isFalse);
  });

  testWidgets('发现页按 NSFW 保护显示视频，详情支持添加和移除在线书签', (tester) async {
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableHanime: true),
    );
    addTearDown(store.dispose);
    final item = FeedItem(
      id: 'hanime:123',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=123',
      authorName: '示例作者',
      title: '示例视频',
      tags: const ['animation', '2D動畫'],
      publishedAt: DateTime.utc(2026),
    );
    final played = <FeedItem>[];
    final controller = FeedController(sources: [_FixtureSource(item)]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: DiscoverPage(
        controller: controller,
        sourcesStore: store,
        onPlayVideo: played.add,
      ),
    ));
    await tester.pumpAndSettle();

    final author = find.text('示例作者');
    expect(author, findsNothing);
    await tester.tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
    await tester.pumpAndSettle();
    expect(author, findsOneWidget);
    await tester.tap(find.byTooltip(NsfwFilter.includeNsfw.tooltip));
    await tester.pumpAndSettle();
    expect(author, findsOneWidget);
    expect(item.hasExplicitAdultRating, isFalse);
    expect(find.text('NSFW'), findsOneWidget);
    expect(find.byIcon(Icons.play_circle_fill), findsNothing);

    final addBookmark = find.text('添加在线书签');
    await tester.tap(author);
    await tester.pumpAndSettle();
    expect(addBookmark, findsNothing);
    await tester.tap(author);
    await tester.pumpAndSettle();
    expect(addBookmark, findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.text('敏感'), findsNothing);
    expect(find.text('NSFW').hitTestable(), findsOneWidget);

    await tester.ensureVisible(addBookmark);
    await tester.pumpAndSettle();
    await tester.tap(addBookmark);
    await tester.pumpAndSettle();
    expect(store.prefs.hanimeBookmarks, ['123']);

    final removeBookmark = find.text('移除在线书签');
    expect(removeBookmark, findsOneWidget);
    await tester.tap(removeBookmark);
    await tester.pumpAndSettle();
    expect(store.prefs.hanimeBookmarks, isEmpty);
    expect(addBookmark, findsOneWidget);

    expect(played, isEmpty);
  });

  testWidgets('发现页将当前 NSFW 筛选传给 Hanime1 播放页', (tester) async {
    final item = FeedItem(
      // 不匹配的作品编号使真实解析器在发出请求前返回。
      id: 'hanime:fixture',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=123',
      authorName: '示例作者',
      tags: const ['animation', 'MMD'],
      publishedAt: DateTime.utc(2026),
    );
    final controller = FeedController(sources: [_FixtureSource(item)]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
    await tester.pumpAndSettle();
    for (var tap = 0; tap < 2; tap++) {
      await tester.tap(find.text('示例作者'));
      await tester.pumpAndSettle();
    }
    final play = find.text('播放');
    await tester.ensureVisible(play);
    await tester.tap(play);
    await tester.pumpAndSettle();
    final player =
        tester.widget<HanimePlayerPage>(find.byType(HanimePlayerPage));
    expect(player.nsfwFilter, NsfwFilter.includeNsfw);
  });

  testWidgets('sfwOnly 隐藏成人 Hanime 结果时给出明确提示与快捷切换按钮', (tester) async {
    final fixture = _AvailabilityFixtureSource()..upstreamState = 2;
    final controller = FeedController(sources: [fixture]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.textContaining('当前隐藏了成人内容，可在顶栏切换 NSFW 筛选查看'), findsOneWidget);
    expect(find.text('切换 NSFW 筛选'), findsOneWidget);

    await tester.tap(find.text('切换 NSFW 筛选'));
    await tester.pumpAndSettle();
    expect(find.text('不可显示的占位作品名'), findsOneWidget);
    expect(find.text('PRIVATE CANDIDATE'), findsOneWidget);
  });

  testWidgets('2.5D 无 R-18 字面标签作品在 sfwOnly 下隐藏并提示切换 NSFW', (tester) async {
    final item = FeedItem(
      id: 'hanime:250',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=250',
      title: '2.5D 同人作品',
      authorName: '作者25D',
      tags: const ['騎乘位', '巨乳', '2.5D'],
      publishedAt: DateTime.utc(2026),
    );
    final controller = FeedController(sources: [_FixtureSource(item)]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('2.5D 同人作品'), findsNothing);
    expect(find.textContaining('当前隐藏了成人内容，可在顶栏切换 NSFW 筛选查看'), findsOneWidget);
    await tester.tap(find.text('切换 NSFW 筛选'));
    await tester.pumpAndSettle();
    expect(find.text('2.5D 同人作品'), findsOneWidget);
  });

  testWidgets('非 Union 模式部分失败返回 incomplete 时展示轻提示', (tester) async {
    final source = _IncompleteSingleSource();
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('完整作品'), findsNothing);
    expect(find.text('切换 NSFW 筛选'), findsOneWidget);
    await tester.tap(find.text('切换 NSFW 筛选'));
    await tester.pumpAndSettle();

    expect(find.byType(HanimeUnionIncompleteNotice), findsOneWidget);
    expect(find.text('部分作品详情暂未加载，已显示可核验结果。'), findsOneWidget);
    expect(find.text('完整作品'), findsOneWidget);
  });
}

class _IncompleteSingleSource extends FeedSource {
  @override
  SourceId get id => SourceId.hanime;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(
        items: [
          FeedItem(
            id: 'hanime:777',
            source: SourceId.hanime,
            kind: MediaKind.video,
            rating: ContentRating.adult,
            mediaUrl: '',
            pageUrl: 'https://hanime1.me/watch?v=777',
            authorName: '完整作品',
            tags: const ['animation', '2D動畫'],
            publishedAt: DateTime.utc(2026),
          ),
        ],
        availability: FeedAvailability.incomplete,
      );
}
