import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/theme/hako_theme.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_source_failures.dart';
import 'package:hako/features/discover/hanime_rank_category_strip.dart';
import 'package:hako/features/discover/hanime_verification_page.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:hako/features/settings/sources_settings_page.dart';
import 'package:hako/features/video/inline_video_preview.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_inappwebview_platform.dart';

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
  String? nextCursor;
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
      nextCursor: nextCursor,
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
    expect(find.text('当前分类暂无结果。'), findsOneWidget);

    fixture.upstreamState = 2;
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('当前隐藏了成人内容；切换 NSFW 查看。'), findsOneWidget);
    expect(find.text('不可显示的占位作品名'), findsNothing);
    expect(find.textContaining('PRIVATE CANDIDATE'), findsNothing);
    expect(find.byTooltip(NsfwFilter.sfwOnly.tooltip), findsOneWidget);
  });

  testWidgets('成人内容隐藏且仍有后续页时提示最短操作文案', (tester) async {
    final fixture = _AvailabilityFixtureSource()
      ..upstreamState = 2
      ..nextCursor = 'next';
    final controller = FeedController(sources: [fixture]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();

    expect(find.text('成人内容已隐藏；切换 NSFW 或加载更多。'), findsOneWidget);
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

    expect(find.text('当前隐藏了成人内容；切换 NSFW 查看。'), findsOneWidget);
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
    expect(find.text('当前隐藏了成人内容；切换 NSFW 查看。'), findsOneWidget);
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

  test('isAllowedHanimeVerificationUri 仅放行主站(非 /watch)与 Cloudflare 验证域名', () {
    expect(
      isAllowedHanimeVerificationUri(Uri.parse('https://hanime1.me/search')),
      isTrue,
    );
    expect(
      isAllowedHanimeVerificationUri(Uri.parse('https://sub.hanime1.me/')),
      isTrue,
    );
    expect(
      isAllowedHanimeVerificationUri(
        Uri.parse('https://challenges.cloudflare.com/turnstile/v0/api.js'),
      ),
      isTrue,
    );
    expect(
      isAllowedHanimeVerificationUri(
        Uri.parse('about:blank'),
        isMainFrame: false,
      ),
      isTrue,
    );
    expect(isAllowedHanimeVerificationUri(Uri.parse('about:blank')), isFalse);
    expect(
      isAllowedHanimeVerificationUri(
        Uri.parse('https://hanime1.me/watch?v=123'),
      ),
      isFalse,
    );
    expect(
      isAllowedHanimeVerificationUri(Uri.parse('http://hanime1.me/search')),
      isFalse,
    );
    expect(
      isAllowedHanimeVerificationUri(
        Uri.parse('https://user:pass@hanime1.me/search'),
      ),
      isFalse,
    );
    expect(
      isAllowedHanimeVerificationUri(
        Uri.parse('https://hanime1.me:8443/search'),
      ),
      isFalse,
    );
    expect(
      isAllowedHanimeVerificationUri(
        Uri.parse('https://hanime1.me.evil.test/search'),
      ),
      isFalse,
    );
    expect(isAllowedHanimeVerificationUri(null), isFalse);
  });

  testWidgets('HanimeVerificationPage 支持取消与确认返回结果，且受限导航不放行 /watch',
      (tester) async {
    final previousPlatform = InAppWebViewPlatform.instance;
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
    addTearDown(() {
      if (previousPlatform != null) {
        InAppWebViewPlatform.instance = previousPlatform;
      }
    });

    final outcomes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () async =>
                      outcomes.add(await openHanimeVerification(context)),
                  child: const Text('打开验证'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开验证'));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1 需要手动验证'), findsOneWidget);
    expect(find.text('打开验证页'), findsOneWidget);
    expect(find.text('继续重试'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    // 提示弹窗的取消不打开 WebView，也不触发重试。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(outcomes, [false]);
    expect(find.text('Hanime1 · 手动验证'), findsNothing);

    // 继续重试复用现有 runner 语义，不要求绕过站点验证。
    await tester.tap(find.text('打开验证'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续重试'));
    await tester.pumpAndSettle();
    expect(outcomes, [false, true]);

    // 只有明确选择「打开验证页」时才进入受限 WebView。
    await tester.tap(find.text('打开验证'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开验证页'));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1 · 手动验证'), findsOneWidget);
    final params =
        tester.widget<InAppWebView>(find.byType(InAppWebView)).platform.params;
    expect(
      params.initialSettings?.userAgent,
      isNotEmpty,
    );
    final controller = InAppWebViewController.fromPlatform(
        platform: _DummyWebViewController());
    expect(
      await params.shouldOverrideUrlLoading!(
        controller,
        NavigationAction(
          request: URLRequest(url: WebUri('https://hanime1.me/watch?v=123')),
          isForMainFrame: true,
          navigationType: NavigationType.LINK_ACTIVATED,
        ),
      ),
      NavigationActionPolicy.CANCEL,
    );
    expect(
      await params.shouldOverrideUrlLoading!(
        controller,
        NavigationAction(
          request: URLRequest(
            url: WebUri('https://challenges.cloudflare.com/cdn-cgi/foo'),
          ),
          isForMainFrame: false,
          navigationType: NavigationType.OTHER,
        ),
      ),
      NavigationActionPolicy.ALLOW,
    );

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(outcomes, [false, true, false]);

    await tester.tap(find.text('打开验证'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开验证页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('验证完成，重新加载'));
    await tester.pumpAndSettle();
    expect(outcomes, [false, true, false, true]);
  });

  testWidgets('HanimeEmptyCard 按验证页、普通 403 列表/详情与 429 区分提示与操作', (tester) async {
    final fixture = _AvailabilityFixtureSource()
      ..diagnosed = const HanimeFeedFailure(
        HanimeFeedFailureKind.accessDenied,
        httpStatus: 403,
        stage: HanimeFeedStage.listing,
      );
    final controller = FeedController(sources: [fixture]);
    addTearDown(controller.dispose);
    await tester
        .pumpWidget(MaterialApp(home: DiscoverPage(controller: controller)));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1：列表访问被拒（HTTP 403）'), findsOneWidget);
    expect(find.text('稍后重试当前列表'), findsOneWidget);
    expect(find.text('前往验证'), findsNothing);

    fixture.diagnosed = const HanimeFeedFailure(
      HanimeFeedFailureKind.accessDenied,
      httpStatus: 403,
      stage: HanimeFeedStage.details,
    );
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Hanime1：作品详情访问被拒（HTTP 403）'), findsOneWidget);
    expect(find.text('重新核验当前作品'), findsOneWidget);

    fixture.diagnosed = const HanimeFeedFailure(
      HanimeFeedFailureKind.rateLimited,
      httpStatus: 429,
    );
    await controller.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Hanime1：请求过于频繁'), findsOneWidget);
    expect(find.text('暂停自动请求，稍后重试'), findsOneWidget);
  });

  testWidgets('发现页单源 Hanime1 手动验证：取消不发请求，确认仅重试一次并处理验证后仍拒', (tester) async {
    var verifyCalls = 0;
    var verifyResult = false;
    final source = _ScriptedHanimeSource((cursor, attempt) async {
      if (attempt <= 2) {
        throw const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 403,
        );
      }
      return FeedPage(items: [_hanimeVideoItem('501', author: '验证后恢复作者')]);
    });
    final controller = FeedController(sources: [source]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: controller,
          onVerifyHanime: (_) async {
            verifyCalls++;
            return verifyResult;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.requestedCursors, [null]);
    expect(find.text('Hanime1：站点需要你手动完成验证'), findsOneWidget);
    expect(find.text('前往验证'), findsOneWidget);

    // 取消验证：停留在原处，不重发请求，保留前往验证入口。
    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();
    expect(verifyCalls, 1);
    expect(source.requestedCursors, [null]);
    expect(find.text('前往验证'), findsOneWidget);

    // 确认验证但仍被拒：仅重试一次，提示验证后仍无法读取。
    verifyResult = true;
    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();
    expect(verifyCalls, 2);
    expect(source.requestedCursors, [null, null]);
    expect(
        find.text('Hanime1：$postVerificationRefusalMessage'), findsOneWidget);

    // 再次验证后成功：清除仍拒标记，切换 NSFW 后正常展示恢复作品。
    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();
    expect(verifyCalls, 3);
    expect(source.requestedCursors, [null, null, null]);
    expect(find.textContaining(postVerificationRefusalMessage), findsNothing);
    expect(find.text('切换 NSFW 筛选'), findsOneWidget);
    await tester.tap(find.text('切换 NSFW 筛选'));
    await tester.pumpAndSettle();
    expect(find.text('验证后恢复作者'), findsOneWidget);
  });

  testWidgets('发现页混合来源翻页失败时，底部恢复条与顶部横幅保留滚动位置和游标并单次验证恢复', (tester) async {
    final danbooruItems = [
      for (var i = 1; i <= 10; i++) _danbooruItem('d$i'),
    ];
    final healthy = _HealthyImageSource(danbooruItems);
    final hanime = _ScriptedHanimeSource((cursor, attempt) async {
      if (cursor == null) {
        return FeedPage(
          items: [_hanimeVideoItem('601', author: '首屏作者')],
          nextCursor: '1:1',
          availability: FeedAvailability.candidates,
        );
      }
      if (attempt == 2) {
        throw const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 403,
        );
      }
      return FeedPage(
        items: [
          _hanimeVideoItem('602', author: '续页恢复作者'),
          _hanimeVideoItem('603', author: '续页恢复作者2'),
          _hanimeVideoItem('604', author: '续页恢复作者3'),
          _hanimeVideoItem('605', author: '续页恢复作者4'),
        ],
        availability: FeedAvailability.candidates,
      );
    });
    var verifyCalls = 0;
    final controller = FeedController(sources: [hanime, healthy]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: controller,
          onVerifyHanime: (_) async {
            verifyCalls++;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView).first);
    final scrollController = scrollView.controller!;
    scrollController.jumpTo(scrollController.position.maxScrollExtent);
    await tester.pumpAndSettle();

    expect(hanime.requestedCursors, [null, '1:1']);
    expect(healthy.requests, 1);
    final footerBar = find.byKey(const ValueKey('feed-pagination-failure-bar'));
    await tester.ensureVisible(footerBar);
    await tester.pumpAndSettle();
    expect(footerBar, findsOneWidget);
    final offsetBeforeVerify = scrollController.offset;

    final footerVerify =
        find.descendant(of: footerBar, matching: find.text('前往验证'));
    await tester.ensureVisible(footerVerify);
    await tester.tap(footerVerify);
    await tester.pumpAndSettle();

    expect(verifyCalls, 1);
    expect(hanime.requestedCursors, [null, '1:1', '1:1']);
    expect(healthy.requests, 1);
    expect(scrollController.offset,
        greaterThanOrEqualTo(offsetBeforeVerify - 120));
    expect(footerBar, findsNothing);
    await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('续页恢复作者'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('续页恢复作者'), findsOneWidget);
  });

  testWidgets('搜索页 Hanime1 验证取消/重试/后仍拒与在线书签验证失败不叠加空匹配卡', (tester) async {
    final repository = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory.systemTemp,
    );
    addTearDown(repository.database.close);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        enableHanime: true,
        hanimeBookmarks: ['701'],
      ),
    );
    addTearDown(store.dispose);

    var verifyResult = false;
    var verifyCalls = 0;
    final hanime = _ScriptedHanimeSource((cursor, attempt) async {
      if (attempt <= 2) {
        throw const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 403,
        );
      }
      return FeedPage(items: [_hanimeVideoItem('701', author: '搜索恢复作者')]);
    });
    final bookmarks = _ScriptedHanimeSource(
      (cursor, attempt) async {
        throw const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 403,
          stage: HanimeFeedStage.details,
        );
      },
      id: SourceId.hanimeBookmarks,
      capabilities: defaultCapabilitiesFor(SourceId.hanimeBookmarks),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          repository: repository,
          sourcesStore: store,
          onVerifyHanime: (_) async {
            verifyCalls++;
            return verifyResult;
          },
          onlineSourcesBuilder: (_) => [hanime, bookmarks],
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    final filter = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('选择标签与来源'));

    // 1. 仅选 Hanime1 · 在线书签并验证失败：显示前往验证，且不再显示「暂时没有搜索结果」。
    await tap(filter);
    await tap(find.text('Hanime1 · 在线书签'));
    await tap(find.text('应用筛选'));
    expect(find.text('Hanime1 · 在线书签 站点需要你手动完成验证'), findsOneWidget);
    expect(find.text('前往验证'), findsOneWidget);
    expect(find.text('Tags // NO MATCH'), findsNothing);
    expect(find.textContaining('暂时没有搜索结果'), findsNothing);

    // 2. 切到仅选 Hanime1 日榜：取消验证不重发，确认后仅重试一次并保留排行，验证后仍拒显示提示。
    await tap(filter);
    await tap(find.text('Hanime1 · 在线书签'));
    await tap(find.text('Hanime1'));
    await tap(find.text('排序 · 最新'));
    await tap(find.text('日榜'));
    await tap(find.text('应用筛选'));
    expect(hanime.requestedCursors, [null]);
    expect(find.text('Hanime1：站点需要你手动完成验证'), findsOneWidget);

    await tap(find.text('前往验证'));
    expect(verifyCalls, 1);
    expect(hanime.requestedCursors, [null]);

    verifyResult = true;
    await tap(find.text('前往验证'));
    expect(verifyCalls, 2);
    expect(hanime.requestedCursors, [null, null]);
    expect(
        find.text('Hanime1：$postVerificationRefusalMessage'), findsOneWidget);
    // 确认验证重试后仍保留所选日榜配置（打开筛选可见排序仍为日榜）。
    await tap(filter);
    await tap(find.text('Hanime1'));
    expect(find.text('排序 · 日榜'), findsOneWidget);
    Navigator.of(tester.element(find.text('应用筛选'))).pop();
    await tester.pumpAndSettle();

    await tap(find.text('前往验证'));
    expect(verifyCalls, 3);
    await tap(find.text('切换 NSFW 筛选'));
    expect(find.text('搜索恢复作者'), findsOneWidget);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('FeedSourceFailures 对不可重试/未配置隐藏重试，并在折叠组中提供前往验证', (tester) async {
    var verifyCalls = 0;
    final hanime = _ScriptedHanimeSource((cursor, attempt) async {
      throw const HanimeFeedFailure(
        HanimeFeedFailureKind.verificationRequired,
        httpStatus: 403,
      );
    });
    final expired = _ScriptedHanimeSource(
      (cursor, attempt) async {
        throw const FeedSourceException(
          'cursor expired',
          failureKind: FeedFailureKind.cursorExpired,
          retryable: false,
        );
      },
      id: SourceId.danbooru,
    );
    final unconfigured = _ScriptedHanimeSource(
      (cursor, attempt) async {
        throw const FeedSourceException(
          'missing config',
          notConfigured: true,
        );
      },
      id: SourceId.bluesky,
    );
    final controller = FeedController(sources: [hanime, expired, unconfigured]);
    addTearDown(controller.dispose);
    await controller.refresh();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeedSourceFailures(
            controller: controller,
            summarize: true,
            onVerifyHanime: () => verifyCalls++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3 个频道加载失败'), findsOneWidget);
    expect(find.text('前往验证'), findsOneWidget);
    expect(find.text('全部重试'), findsNothing);
    await tester.tap(find.text('前往验证'));
    expect(verifyCalls, 1);

    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    // 只有 Hanime1 有「前往验证」；显式不可重试和未配置不渲染无效的「重试」。
    expect(find.text('前往验证'), findsNWidgets(2));
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('搜索页翻页失败时底部恢复条保留滚动位置并在验证后仅重试一次', (tester) async {
    final repository = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory.systemTemp,
    );
    addTearDown(repository.database.close);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(enableHanime: true),
    );
    addTearDown(store.dispose);

    final danbooruItems = [
      for (var i = 1; i <= 10; i++) _danbooruItem('sd$i'),
    ];
    final healthy = _HealthyImageSource(danbooruItems);
    final hanime = _ScriptedHanimeSource((cursor, attempt) async {
      if (cursor == null) {
        return FeedPage(
          items: [_hanimeVideoItem('801', author: '搜索首屏作者')],
          nextCursor: '1:1',
          availability: FeedAvailability.candidates,
        );
      }
      if (attempt == 2) {
        throw const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 403,
        );
      }
      return FeedPage(
        items: [
          _hanimeVideoItem('802', author: '搜索续页恢复作者'),
          _hanimeVideoItem('803', author: '搜索续页恢复作者2'),
        ],
        availability: FeedAvailability.candidates,
      );
    });

    var verifyCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          repository: repository,
          sourcesStore: store,
          onVerifyHanime: (_) async {
            verifyCalls++;
            return true;
          },
          onlineSourcesBuilder: (_) => [hanime, healthy],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'animation');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // 滚动并加载下一页触发 Hanime1 翻页验证失败。
    final scrollView =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView).first);
    final scrollController = scrollView.controller!;
    scrollController.jumpTo(scrollController.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('加载更多'));
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();

    expect(hanime.requestedCursors, [null, '1:1']);
    final footerBar = find.byKey(const ValueKey('feed-pagination-failure-bar'));
    await tester.ensureVisible(footerBar);
    await tester.pumpAndSettle();
    expect(footerBar, findsOneWidget);
    final offsetBeforeVerify = scrollController.offset;

    final footerVerify =
        find.descendant(of: footerBar, matching: find.text('前往验证'));
    await tester.ensureVisible(footerVerify);
    await tester.tap(footerVerify);
    await tester.pumpAndSettle();

    expect(verifyCalls, 1);
    expect(hanime.requestedCursors, [null, '1:1', '1:1']);
    expect(healthy.requests, 1);
    expect(
        scrollController.offset, greaterThanOrEqualTo(offsetBeforeVerify - 80));
    await tester.ensureVisible(find.text('搜索续页恢复作者'));
    expect(find.text('搜索续页恢复作者'), findsOneWidget);
    expect(footerBar, findsNothing);

    await tester.runAsync(() => repository.database.close());
  });

  test('isAllowedHanimeVerificationUri 无论是否主帧都拒绝 /watch 及其大小写变体', () {
    const watchUrls = [
      'https://hanime1.me/watch',
      'https://hanime1.me/watch?v=123',
      'https://hanime1.me/watch/123',
      'https://hanime1.me/Watch/123',
      'https://hanime1.me/WATCH?v=123',
      'https://sub.hanime1.me/Watch/123',
      'https://HANIME1.ME/wAtCh/123',
    ];
    for (final raw in watchUrls) {
      final uri = Uri.parse(raw);
      expect(
        isAllowedHanimeVerificationUri(uri, isMainFrame: true),
        isFalse,
        reason: 'main frame: $raw',
      );
      expect(
        isAllowedHanimeVerificationUri(uri, isMainFrame: false),
        isFalse,
        reason: 'sub frame: $raw',
      );
    }
    for (final isMainFrame in [true, false]) {
      expect(
        isAllowedHanimeVerificationUri(
          Uri.parse('https://HANIME1.ME/search?genre=2D%E5%8B%95%E7%95%AB'),
          isMainFrame: isMainFrame,
        ),
        isTrue,
      );
    }
  });

  testWidgets('HanimeVerificationPage 在 320px 窄屏与 1.6 倍字号下无溢出且堆叠按钮',
      (tester) async {
    final previousPlatform = InAppWebViewPlatform.instance;
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
    addTearDown(() {
      if (previousPlatform != null) {
        InAppWebViewPlatform.instance = previousPlatform;
      }
    });

    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.6),
          ),
          child: child!,
        ),
        home: const HanimeVerificationPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Hanime1 · 手动验证'), findsOneWidget);
    final confirm = find.text('验证完成，重新加载');
    final cancel = find.text('取消');
    expect(confirm, findsOneWidget);
    expect(cancel, findsOneWidget);

    final confirmRect = tester.getRect(confirm);
    final cancelRect = tester.getRect(cancel);
    expect(confirmRect.left, greaterThanOrEqualTo(0));
    expect(confirmRect.right, lessThanOrEqualTo(320));
    expect(cancelRect.left, greaterThanOrEqualTo(0));
    expect(cancelRect.right, lessThanOrEqualTo(320));
    expect(confirmRect.bottom, lessThanOrEqualTo(cancelRect.top));

    final params =
        tester.widget<InAppWebView>(find.byType(InAppWebView)).platform.params;
    final controller = InAppWebViewController.fromPlatform(
        platform: _DummyWebViewController());
    expect(
      await params.shouldOverrideUrlLoading!(
        controller,
        NavigationAction(
          request: URLRequest(url: WebUri('https://hanime1.me/Watch/123')),
          isForMainFrame: false,
          navigationType: NavigationType.OTHER,
        ),
      ),
      NavigationActionPolicy.CANCEL,
    );

    // 切换到加载失败长文案状态，仍不得发生 RenderFlex 溢出。
    params.onReceivedError!(
      controller,
      WebResourceRequest(
        url: WebUri('https://hanime1.me/search'),
        isForMainFrame: true,
      ),
      WebResourceError(
        type: WebResourceErrorType.HOST_LOOKUP,
        description: 'net::ERR_NAME_NOT_RESOLVED',
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('验证页加载失败'), findsOneWidget);
  });

  testWidgets(
      'DiscoverPage 与 SearchPage 自定义 onVerifyHanime 直达播放验证而不打开默认 WebView',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final previousPlatform = InAppWebViewPlatform.instance;
    InAppWebViewPlatform.instance = _ForbiddenWebViewPlatform();
    addTearDown(() {
      if (previousPlatform != null) {
        InAppWebViewPlatform.instance = previousPlatform;
      }
    });

    final watchedUris = <String>[];
    await http.runWithClient(() async {
      // 1. DiscoverPage -> OnlineMediaActions -> InlineVideoPreview / HanimePlayerPage
      var discoverVerifyCalls = 0;
      final discoverItem = _hanimeVideoItem('911', author: '发现验证作者');
      final controller =
          FeedController(sources: [_FixtureSource(discoverItem)]);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: DiscoverPage(
            controller: controller,
            onVerifyHanime: (_) async {
              discoverVerifyCalls++;
              return false;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
      await tester.pumpAndSettle();
      for (var tap = 0; tap < 2; tap++) {
        await tester.tap(find.text('发现验证作者'));
        await tester.pumpAndSettle();
      }

      final discoverPlayInline = find.descendant(
        of: find.byType(InlineVideoPreview),
        matching: find.byIcon(Icons.play_arrow_rounded),
      );
      await tester.ensureVisible(discoverPlayInline);
      await tester.tap(discoverPlayInline);
      await tester.pumpAndSettle();

      final discoverInlineVerify = find.descendant(
        of: find.byType(InlineVideoPreview),
        matching: find.text('前往验证'),
      );
      await tester.ensureVisible(discoverInlineVerify);
      await tester.tap(discoverInlineVerify);
      await tester.pumpAndSettle();

      expect(discoverVerifyCalls, 1);
      expect(find.byType(HanimeVerificationPage), findsNothing);

      final discoverFullPlay = find.text('播放');
      await tester.ensureVisible(discoverFullPlay);
      await tester.tap(discoverFullPlay);
      await tester.pumpAndSettle();
      expect(find.byType(HanimePlayerPage), findsOneWidget);

      final discoverPlayerVerify = find.descendant(
        of: find.byType(HanimePlayerPage),
        matching: find.text('前往验证'),
      );
      await tester.ensureVisible(discoverPlayerVerify);
      await tester.tap(discoverPlayerVerify);
      await tester.pumpAndSettle();

      expect(discoverVerifyCalls, 2);
      expect(find.byType(HanimeVerificationPage), findsNothing);

      Navigator.of(tester.element(find.byType(HanimePlayerPage))).pop();
      await tester.pumpAndSettle();

      // 2. SearchPage -> OnlineItemActions -> InlineVideoPreview / HanimePlayerPage
      final repository = SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: Directory.systemTemp,
      );
      addTearDown(repository.database.close);
      final store = SourcesStore.memory(
        initial: const SourcesPreferences(enableHanime: true),
      );
      addTearDown(store.dispose);

      var searchVerifyCalls = 0;
      final searchItem = _hanimeVideoItem('912', author: '搜索验证作者');
      await tester.pumpWidget(
        MaterialApp(
          home: SearchPage(
            repository: repository,
            sourcesStore: store,
            onVerifyHanime: (_) async {
              searchVerifyCalls++;
              return false;
            },
            onlineSourcesBuilder: (_) => [_FixtureSource(searchItem)],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(NsfwFilter.sfwOnly.tooltip));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'animation');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      for (var tap = 0; tap < 2; tap++) {
        await tester.tap(find.text('搜索验证作者'));
        await tester.pumpAndSettle();
      }

      final searchPlayInline = find.descendant(
        of: find.byType(InlineVideoPreview),
        matching: find.byIcon(Icons.play_arrow_rounded),
      );
      await tester.ensureVisible(searchPlayInline);
      await tester.tap(searchPlayInline);
      await tester.pumpAndSettle();

      final searchInlineVerify = find.descendant(
        of: find.byType(InlineVideoPreview),
        matching: find.text('前往验证'),
      );
      await tester.ensureVisible(searchInlineVerify);
      await tester.tap(searchInlineVerify);
      await tester.pumpAndSettle();

      expect(searchVerifyCalls, 1);
      expect(find.byType(HanimeVerificationPage), findsNothing);

      final searchFullPlay = find.text('播放');
      await tester.ensureVisible(searchFullPlay);
      await tester.tap(searchFullPlay);
      await tester.pumpAndSettle();
      expect(find.byType(HanimePlayerPage), findsOneWidget);

      final searchPlayerVerify = find.descendant(
        of: find.byType(HanimePlayerPage),
        matching: find.text('前往验证'),
      );
      await tester.ensureVisible(searchPlayerVerify);
      await tester.tap(searchPlayerVerify);
      await tester.pumpAndSettle();

      expect(searchVerifyCalls, 2);
      expect(find.byType(HanimeVerificationPage), findsNothing);
      expect(watchedUris, [
        'https://hanime1.me/watch?v=911',
        'https://hanime1.me/watch?v=911',
        'https://hanime1.me/watch?v=912',
        'https://hanime1.me/watch?v=912',
      ]);

      Navigator.of(tester.element(find.byType(HanimePlayerPage))).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.runAsync(() => repository.database.close());
    },
        () => MockClient((request) async {
              watchedUris.add(request.url.toString());
              return http.Response(
                '<div class="cf-turnstile"></div>',
                403,
                headers: {'content-type': 'text/html; charset=utf-8'},
              );
            }));
  });

  testWidgets('HanimeRankCategoryStrip 选中态在浅色与暗色主题下文字均保持高对比度', (tester) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = HakoTheme.build(brightness);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: HanimeRankCategoryStrip(
            options: HanimeBrowseOptions(
              sort: HanimeSort.daily,
              genres: const [HanimeGenre.mmd, HanimeGenre.animation2d],
            ),
            active: HanimeGenre.mmd,
            onSelect: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final selectedChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, HanimeGenre.mmd.label),
      );
      expect(selectedChip.selected, isTrue);
      expect(
        selectedChip.labelStyle?.color,
        theme.colorScheme.onSurface,
      );
      if (brightness == Brightness.light) {
        expect(selectedChip.labelStyle?.color, isNot(Colors.white));
      }
    }
  });

  testWidgets('Sakugabooru 设置说明不再失实声称支持保存到收藏库', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await tester
        .pumpWidget(MaterialApp(home: SourcesSettingsPage(store: store)));
    await tester.pumpAndSettle();

    final cardTitle = find.text('Sakugabooru（原画作画视频站）');
    await tester.scrollUntilVisible(
      cardTitle,
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前仅支持在线播放'), findsOneWidget);
    expect(find.textContaining('保存到收藏库'), findsNothing);
  });
}

class _ForbiddenWebViewPlatform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    throw StateError(
        'Fallback to default InAppWebView navigation is forbidden');
  }
}

class _DummyWebViewController extends PlatformInAppWebViewController {
  _DummyWebViewController()
      : super.implementation(
          const PlatformInAppWebViewControllerCreationParams(id: 1),
        );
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

class _ScriptedHanimeSource extends FeedSource {
  _ScriptedHanimeSource(
    this.handler, {
    SourceId id = SourceId.hanime,
    SourceCapabilities? capabilities,
  })  : _id = id,
        _capabilities = capabilities;

  final SourceId _id;
  final SourceCapabilities? _capabilities;
  final Future<FeedPage> Function(String? cursor, int attempt) handler;
  final requestedCursors = <String?>[];

  @override
  SourceId get id => _id;

  @override
  SourceCapabilities get capabilities => _capabilities ?? super.capabilities;

  @override
  Future<FeedPage> fetchPage({String? cursor}) {
    requestedCursors.add(cursor);
    return handler(cursor, requestedCursors.length);
  }
}

class _HealthyImageSource extends FeedSource {
  _HealthyImageSource(this.items);
  final List<FeedItem> items;
  int requests = 0;

  @override
  SourceId get id => SourceId.danbooru;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    requests++;
    return FeedPage(items: items);
  }
}

FeedItem _hanimeVideoItem(String id, {String author = 'Hanime 作者'}) => FeedItem(
      id: 'hanime:$id',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://hanime1.me/watch?v=$id',
      authorName: author,
      title: '作品 $id',
      tags: const ['animation', '2D動畫'],
      publishedAt: DateTime.utc(2026),
    );

FeedItem _danbooruItem(String id) => FeedItem(
      id: 'danbooru:$id',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://example.test/$id.jpg',
      pageUrl: 'https://example.test/posts/$id',
      authorName: 'Danbooru 作者 $id',
      tags: const ['original'],
      publishedAt: DateTime.utc(2026),
    );
