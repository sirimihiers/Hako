import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/browser/candidate_saver.dart';
import 'package:hako/features/browser/page_scan.dart';
import 'package:hako/features/browser/save_rules.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/hanime_verification_page.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/hanime_video_stream.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:hako/features/video/playback_diagnostics.dart';
import 'package:hako/features/video/video_download_exception.dart';
import 'package:hako/features/video/video_link.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:hako/features/video/video_progress_store.dart';
import 'package:hako/features/video/video_saver.dart';

import '../../support/fake_inappwebview_platform.dart';

const _watchUrl = 'https://hanime1.me/watch?v=123';
const _streamUrl = 'https://media.hanime1.me/video.mp4';
const _otherPage = 'https://example.test/watch';
const _otherStream = 'https://media.example.test/video.mp4';

FeedItem _video({
  SourceId source = SourceId.hanime,
  String pageUrl = _watchUrl,
  String mediaUrl = _streamUrl,
  List<String> tags = const ['裏番', 'Animation'],
  ContentRating rating = ContentRating.adult,
  bool hasExplicitAdultRating = false,
}) =>
    FeedItem(
      id: '${source.name}:123',
      source: source,
      kind: MediaKind.video,
      rating: rating,
      hasExplicitAdultRating: hasExplicitAdultRating,
      mediaUrl: mediaUrl,
      pageUrl: pageUrl,
      authorName: '测试作者',
      tags: tags,
      publishedAt: DateTime.utc(2026),
    );

PageScan _scan(String pageUrl) => PageScan(
      pageUrl: Uri.parse(pageUrl),
      tags: const ['Animation'],
      images: [
        ImageCandidate(url: Uri.parse('https://example.test/cover.jpg'))
      ],
      videos: [VideoCandidate(url: Uri.parse(_otherStream))],
    );

void _expectNoPlayer() {
  expect(find.byType(VideoPlayerPage), findsNothing);
  expect(find.byType(InAppWebView), findsNothing);
}

class _HanimeWebViewPlatform extends FakeInAppWebViewPlatform {
  _HanimeWebViewPlatform(this.documentStartSupported);

  final Future<bool> Function() documentStartSupported;

  @override
  PlatformWebViewFeature createPlatformWebViewFeatureStatic() =>
      _WebViewFeature(documentStartSupported);
}

class _WebViewFeature extends PlatformWebViewFeature {
  _WebViewFeature(this.documentStartSupported)
      : super.implementation(const PlatformWebViewFeatureCreationParams());

  final Future<bool> Function() documentStartSupported;

  @override
  Future<bool> isFeatureSupported(WebViewFeature feature) {
    expect(feature, WebViewFeature.DOCUMENT_START_SCRIPT);
    return documentStartSupported();
  }
}

class _ScanController extends PlatformInAppWebViewController {
  _ScanController(this.read)
      : super.implementation(
          const PlatformInAppWebViewControllerCreationParams(id: 0),
        );

  final Future<Object?> Function() read;
  late final controller = InAppWebViewController.fromPlatform(platform: this);
  late JavaScriptHandlerCallback _review;
  late int generation;
  int _revision = 0;

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {
    expect(handlerName, hanimeWebReviewHandler);
    _review = callback;
  }

  Future<dynamic> review({int? oldGeneration}) async =>
      _review([oldGeneration ?? generation, ++_revision]);

  @override
  Future<Object?> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) {
    if (source == hanimeWebTagsScript) return read();
    final match =
        RegExp("callHandler\\('$hanimeWebReviewHandler', (\\d+), current\\)")
            .firstMatch(source);
    expect(match, isNotNull);
    generation = int.parse(match!.group(1)!);
    expect(source, hanimeWebGuardScript(generation));
    _revision = 0;
    return Future.value(true);
  }
}

String _scanTags(List<String> tags, {bool hasEmbeddedContent = false}) =>
    jsonEncode({
      'url': _watchUrl,
      'canonical': '/watch?v=123',
      'hasEmbeddedContent': hasEmbeddedContent,
      'genres': [
        {'href': '/search?genre=MMD', 'text': 'MMD'},
      ],
      'tags': [
        for (final tag in tags) {'href': null, 'text': tag},
      ],
    });

Finder get _webView => find.byType(InAppWebView, skipOffstage: false);

void main() {
  setUp(() {
    InAppWebViewPlatform.instance = _HanimeWebViewPlatform(() async => true);
  });

  testWidgets('检查中、作品被拒或重新检查失败时均不创建播放器', (tester) async {
    final initialCheck = Completer<HanimeDetail?>();
    final item = _video();
    var checks = 0;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (requested) async {
          expect(requested, same(item));
          if (++checks == 1) return initialCheck.future;
          throw const FeedSourceException('Hanime1 要求网页验证，暂时无法读取。');
        },
      ),
    ));

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    _expectNoPlayer();

    initialCheck.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
    _expectNoPlayer();

    await tester.tap(find.text('重新检查'));
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(find.text('Hanime1 要求网页验证，暂时无法读取。'), findsOneWidget);
    _expectNoPlayer();
  });

  testWidgets('继续观看仍核验最新详情，原生播放器使用同一进度记录并直接续播', (tester) async {
    final item = _video();
    final progress = VideoProgressStore();
    final key = VideoProgressKey.forWork(item);
    await progress.update(key, const Duration(seconds: 18), generation: 0);
    addTearDown(progress.dispose);
    final check = Completer<HanimeDetail?>();
    VideoPlayerPage? streamPlayer;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        progressStore: progress,
        resumeWithoutPrompt: true,
        resolve: (_) => check.future,
        buildStreamPlayer: (player) {
          streamPlayer = player;
          return const SizedBox.shrink();
        },
      ),
    ));
    expect(streamPlayer, isNull);
    check.complete((item: item, streams: [Uri.parse(_streamUrl)]));
    await tester.pumpAndSettle();
    expect(streamPlayer!.resumeWithoutPrompt, isTrue);
    expect(streamPlayer!.progressStore, same(progress));
    expect(streamPlayer!.progressKey!.digest, key.digest);
  });

  testWidgets('最新详情触发屏蔽偏好时，已有流地址也不能播放', (tester) async {
    final previousPreferences = contentBlockPreferences.value;
    contentBlockPreferences.value =
        const ContentBlockPreferences(blockGuro: true);
    addTearDown(() => contentBlockPreferences.value = previousPreferences);

    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: _video(),
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (_) async => (
          item: _video(tags: const ['裏番', '獵奇']),
          streams: [Uri.parse(_streamUrl)],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
    _expectNoPlayer();
  });

  testWidgets('Android 在确认文档起始注入前不创建原站 WebView，缺少能力时保持阻断', (tester) async {
    final supported = Completer<bool>();
    InAppWebViewPlatform.instance =
        _HanimeWebViewPlatform(() => supported.future);
    final item = _video();
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (_) async => (item: item, streams: <Uri>[]),
      ),
    ));
    await tester.pumpAndSettle();

    expect(_webView, findsNothing);
    expect(find.text('正在检查网页内容…'), findsOneWidget);

    supported.complete(false);
    await tester.pumpAndSettle();
    expect(_webView, findsNothing);
    expect(find.text('当前 Android WebView 不支持安全的原站播放。'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('原站重新加载收到 null URL 时遮盖，等待真实 URL 核验', (tester) async {
    final item = _video();
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (_) async => (item: item, streams: <Uri>[]),
      ),
    ));
    await tester.pumpAndSettle();

    final params = tester.widget<InAppWebView>(_webView).platform.params;
    expect(params.initialUrlRequest!.url.toString(), _watchUrl);
    expect(params.initialSettings!.mediaPlaybackRequiresUserGesture, isTrue);
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.text('正在检查网页内容…'), findsOneWidget);
    expect(find.byType(VideoPlayerPage), findsNothing);
    expect(find.byTooltip('收藏视频'), findsNothing);

    var scan = Completer<String>();
    final web = _ScanController(() => scan.future);
    params.onWebViewCreated!(web.controller);
    final url = WebUri(_watchUrl);
    params.onLoadStop!(web.controller, url);
    final oldGeneration = web.generation;
    final oldReview = web.review();
    await tester.pump();
    expect(find.byType(InAppWebView), findsNothing);

    params.onLoadStart!(web.controller, null);
    scan.complete(_scanTags(['Animation']));
    expect(await oldReview, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('正在检查网页内容…'), findsOneWidget);

    scan = Completer<String>()..complete(_scanTags(['Animation']));
    params.onLoadStop!(web.controller, url);
    expect(await web.review(oldGeneration: oldGeneration), isFalse);
    expect(await web.review(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(InAppWebView), findsOneWidget);

    params.onLoadStart!(web.controller, url);
    await tester.pumpAndSettle();
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.text('正在检查网页内容…'), findsOneWidget);
  });

  testWidgets('同 URL 页面变更复查时重新遮盖，过期扫描不能恢复页面', (tester) async {
    final item = _video();
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (_) async => (item: item, streams: <Uri>[]),
      ),
    ));
    await tester.pumpAndSettle();

    final params = tester.widget<InAppWebView>(_webView).platform.params;
    var scan = Completer<String>()..complete(_scanTags(['Animation']));
    final web = _ScanController(() => scan.future);
    params.onWebViewCreated!(web.controller);
    params.onLoadStop!(web.controller, WebUri(_watchUrl));
    expect(await web.review(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(InAppWebView), findsOneWidget);

    scan = Completer<String>();
    final updatedReview = web.review();
    await tester.pump();
    expect(find.text('正在检查网页内容…'), findsOneWidget);
    expect(find.byType(InAppWebView), findsNothing);
    scan.complete(_scanTags(['Animation', 'R-18']));
    expect(await updatedReview, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(InAppWebView), findsOneWidget);

    final stale = scan = Completer<String>();
    final staleReview = web.review();
    scan = Completer<String>()..complete(_scanTags(['Animation', 'loli']));
    expect(await web.review(), isFalse);
    stale.complete(_scanTags(['Animation']));
    expect(await staleReview, isFalse);
    await tester.pumpAndSettle();
    expect(_webView, findsNothing);
    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
  });

  testWidgets('原站只允许核验页主框架，嵌入内容触发复查后保持阻断', (tester) async {
    final item = _video();
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (_) async => (item: item, streams: <Uri>[]),
      ),
    ));
    await tester.pumpAndSettle();

    final params = tester.widget<InAppWebView>(_webView).platform.params;
    final policy = params.initialUserScripts!.single;
    expect(policy.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_START);
    expect(policy.forMainFrameOnly, isTrue);
    expect(policy.source, contains("frame-src 'none'; object-src 'none'"));
    expect(policy.source, contains('media-src https://hanime1.me '));
    final androidFramePolicy = RegExp(
      params.initialSettings!.regexToCancelSubFramesLoading!,
    );

    var scan = Completer<String>()..complete(_scanTags(['Animation']));
    final web = _ScanController(() => scan.future);
    Future<NavigationActionPolicy?> navigate(String url, bool mainFrame) =>
        params.shouldOverrideUrlLoading!(
          web.controller,
          NavigationAction(
            isForMainFrame: mainFrame,
            request: URLRequest(url: WebUri(url)),
          ),
        );
    expect(await navigate(_watchUrl, true), NavigationActionPolicy.ALLOW);
    expect(await navigate(_otherPage, true), NavigationActionPolicy.CANCEL);
    for (final url in [_watchUrl, _otherPage, 'about:srcdoc', 'about:blank']) {
      expect(androidFramePolicy.stringMatch(url), url);
      expect(await navigate(url, false), NavigationActionPolicy.CANCEL);
    }

    params.onWebViewCreated!(web.controller);
    params.onLoadStop!(web.controller, WebUri(_watchUrl));
    expect(await web.review(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(InAppWebView), findsOneWidget);

    scan = Completer<String>();
    final review = web.review();
    await tester.pump();
    expect(find.byType(InAppWebView), findsNothing);
    expect(find.text('正在检查网页内容…'), findsOneWidget);
    scan.complete(_scanTags(['Animation'], hasEmbeddedContent: true));
    expect(await review, isFalse);
    scan = Completer<String>()..complete(_scanTags(['Animation']));
    expect(await web.review(), isFalse);
    await tester.pumpAndSettle();
    expect(_webView, findsNothing);
    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
  });

  testWidgets('最新详情命中自定义屏蔽词时拦截原生和原站播放', (tester) async {
    final tagsStore = CustomBlockedTagsStore.memory(initial: ['#blocked']);
    addTearDown(tagsStore.dispose);
    var resolved = false;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: _video(),
        nsfwFilter: NsfwFilter.includeNsfw,
        customBlockedTagsStore: tagsStore,
        resolve: (_) async {
          resolved = true;
          return (
            item: _video(tags: const ['裏番', 'Animation', 'Blocked']),
            streams: [Uri.parse(_streamUrl)],
          );
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(resolved, isTrue);
    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
    _expectNoPlayer();
  });

  testWidgets('仅 NSFW 允许仍通过复核的 Hanime 视频，不要求额外 R18 标签', (tester) async {
    var checks = 0;
    late VideoPlayerPage player;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: _video(),
        nsfwFilter: NsfwFilter.nsfwOnly,
        resolve: (_) async {
          checks++;
          return (item: _video(), streams: [Uri.parse(_streamUrl)]);
        },
        buildStreamPlayer: (attempt) {
          player = attempt;
          return const Text('原生播放器测试替身');
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(checks, 1);
    expect(find.text('原生播放器测试替身'), findsOneWidget);
    expect(player.canAccess?.call(), isTrue);
  });

  testWidgets('仅 NSFW 可以用没有 R18 标签的已复核原站页面', (tester) async {
    final item = _video();
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.nsfwOnly,
        resolve: (_) async => (item: item, streams: <Uri>[]),
      ),
    ));
    await tester.pumpAndSettle();
    final params = tester.widget<InAppWebView>(_webView).platform.params;
    final web = _ScanController(() async => _scanTags(['Animation']));
    params.onWebViewCreated!(web.controller);
    params.onLoadStop!(web.controller, WebUri(_watchUrl));
    expect(await web.review(), isTrue);
    await tester.pumpAndSettle();
    expect(_webView, findsOneWidget);
  });

  for (final (name, tags) in <(String, List<String>)>[
    ('缺少作品标签', []),
    ('永久黑名单', ['Animation', 'R-18', 'loli']),
    ('站内黑名单别名', ['Animation', 'R-18', '真人版']),
    ('自定义屏蔽词', ['Animation', 'R-18', 'blocked']),
    ('内容封禁偏好', ['Animation', 'R-18', '獵奇']),
    ('R-18G', ['Animation', 'R-18', 'R18G']),
  ]) {
    testWidgets('原站扫描遇到$name时保持遮盖', (tester) async {
      final previousPreferences = contentBlockPreferences.value;
      contentBlockPreferences.value =
          const ContentBlockPreferences(blockGuro: true);
      addTearDown(() => contentBlockPreferences.value = previousPreferences);
      final tagsStore = CustomBlockedTagsStore.memory(initial: ['blocked']);
      addTearDown(tagsStore.dispose);
      final item = _video(
        tags: const ['裏番', 'Animation', 'R-18'],
        hasExplicitAdultRating: true,
      );
      await tester.pumpWidget(MaterialApp(
        home: HanimePlayerPage(
          item: item,
          nsfwFilter: NsfwFilter.nsfwOnly,
          customBlockedTagsStore: tagsStore,
          resolve: (_) async => (item: item, streams: <Uri>[]),
        ),
      ));
      await tester.pumpAndSettle();

      final params = tester.widget<InAppWebView>(_webView).platform.params;
      final web = _ScanController(() async => _scanTags(tags));
      params.onWebViewCreated!(web.controller);
      params.onLoadStop!(web.controller, WebUri(_watchUrl));
      expect(await web.review(), isFalse);
      await tester.pumpAndSettle();

      expect(_webView, findsNothing);
      expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
    });
  }

  testWidgets('原生流按顺序重试，重复失败回调不会跳过下一条', (tester) async {
    final item = _video();
    const nextUrl = 'https://media.hanime1.me/video.webm';
    late VideoPlayerPage player;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolve: (_) async => (
          item: item,
          streams: [Uri.parse(_streamUrl), Uri.parse(nextUrl)],
        ),
        buildStreamPlayer: (attempt) {
          player = attempt;
          return Text(attempt.url);
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text(_streamUrl), findsOneWidget);
    expect(player.resumeWithoutPrompt, isFalse);
    expect(_webView, findsNothing);
    final firstFailure = player.onPlaybackFailure!;
    firstFailure();
    firstFailure();
    await tester.pumpAndSettle();
    expect(find.text(nextUrl), findsOneWidget);
    expect(player.resumeWithoutPrompt, isTrue);
    expect(player.headers?['Referer'], _watchUrl);
    expect(_webView, findsNothing);

    player.onPlaybackFailure!();
    await tester.pumpAndSettle();
    expect(find.text(nextUrl), findsNothing);
    expect(_webView, findsOneWidget);
    expect(find.text('正在检查网页内容…'), findsOneWidget);
  });

  testWidgets('签名地址失效时在降级网页前自动重新解析一次 /watch 新地址并保留续播',
      (tester) async {
    final item = _video();
    const expired480 = 'https://vdownload.hembed.com/123-480p.mp4?secure=old';
    const fresh480 = 'https://vdownload.hembed.com/123-480p.mp4?secure=new';
    const fresh720 = 'https://vdownload.hembed.com/123-720p.mp4?secure=new';
    var calls = 0;
    late VideoPlayerPage player;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        resolveQualities: (_) async {
          calls++;
          if (calls == 1) {
            return (
              item: item,
              genres: const <String>{'裏番'},
              streams: [
                HanimeVideoStream(uri: Uri.parse(expired480), height: 480),
              ],
            );
          }
          return (
            item: item,
            genres: const <String>{'裏番'},
            streams: [
              HanimeVideoStream(uri: Uri.parse(fresh480), height: 480),
              HanimeVideoStream(uri: Uri.parse(fresh720), height: 720),
            ],
          );
        },
        buildStreamPlayer: (attempt) {
          player = attempt;
          return Text(attempt.url);
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text(expired480), findsOneWidget);
    expect(player.qualities, hasLength(1));

    // 旧签名地址失效后，自动重新解析 /watch 一次并重试新地址且无弹窗续播。
    player.onPlaybackFailure!();
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text(fresh480), findsOneWidget);
    expect(player.resumeWithoutPrompt, isTrue);
    expect(player.qualities, hasLength(2));
    expect(_webView, findsNothing);

    // 若重解析后的多档地址也全部失效，才降级到受限网页。
    player.onPlaybackFailure!();
    await tester.pumpAndSettle();
    expect(find.text(fresh720), findsOneWidget);
    player.onPlaybackFailure!();
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(_webView, findsOneWidget);
  });

  testWidgets('打开详情后取消访问资格，原按钮回调也不能添加在线书签', (tester) async {
    final sources = SourcesStore.memory(
      initial: const SourcesPreferences(enableHanime: true),
    );
    addTearDown(sources.dispose);
    final tagsStore = CustomBlockedTagsStore.memory();
    addTearDown(tagsStore.dispose);
    var canAccess = true;
    final item = _video();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: onlineBookmarkButton(
          item,
          sources,
          customBlockedTagsStore: tagsStore,
          canAccess: () => canAccess,
        ),
      ),
    ));
    final button = find.widgetWithText(OutlinedButton, '添加在线书签');
    final action = tester.widget<OutlinedButton>(button).onPressed!;
    canAccess = false;
    action();
    await tester.pump();
    expect(sources.prefs.hanimeBookmarks, isEmpty);

    canAccess = true;
    await tagsStore.add('Animation');
    action();
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(sources.prefs.hanimeBookmarks, isEmpty);
  });

  testWidgets('HanimePlayerPage 遭遇需验证时：取消不循环、验证完成仅重试一次并起播',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final item = _video();
    var resolveCalls = 0;
    var verifyCalls = 0;
    var verifyResult = false;
    final verifyGate = Completer<bool>();
    VideoPlayerPage? streamPlayer;

    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        verifyHanime: (_) {
          verifyCalls++;
          if (verifyCalls == 1) return Future.value(verifyResult);
          return verifyGate.future;
        },
        resolveQualities: (_) async {
          resolveCalls++;
          if (resolveCalls == 1) {
            throw const HanimeFeedFailure(
              HanimeFeedFailureKind.verificationRequired,
            );
          }
          return (
            item: item,
            genres: const <String>{'裏番'},
            streams: [
              HanimeVideoStream(uri: Uri.parse(_streamUrl), height: 480),
            ],
          );
        },
        buildStreamPlayer: (player) {
          streamPlayer = player;
          return Text(player.url);
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Hanime1：站点需要你手动完成验证'), findsOneWidget);
    expect(find.text('前往验证'), findsOneWidget);
    _expectNoPlayer();
    final entry = FeedDiagnosticLog.shared.entries.first;
    expect(entry.operation, '播放 · 作品详情');
    expect(entry.statusLabel, '站点要求手动验证');
    expect(entry.httpStatus, isNull);

    // 取消后留在原地，不自动弹窗也不发重试请求。
    verifyResult = false;
    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();
    expect(verifyCalls, 1);
    expect(resolveCalls, 1);
    expect(find.text('前往验证'), findsOneWidget);

    // 重复点击不重入验证，验证完成后仅发起一次重试并起播。
    final verifyBtn =
        tester.widget<TextButton>(find.widgetWithText(TextButton, '前往验证'));
    verifyBtn.onPressed!();
    verifyBtn.onPressed!();
    await tester.pump();
    expect(verifyCalls, 2);

    verifyGate.complete(true);
    await tester.pumpAndSettle();
    expect(resolveCalls, 2);
    expect(streamPlayer, isNotNull);
    expect(find.text(_streamUrl), findsOneWidget);
  });

  testWidgets('HanimePlayerPage 验证后详情仍被拒时展示明确拒绝提示且不循环验证',
      (tester) async {
    final item = _video();
    var resolveCalls = 0;

    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        verifyHanime: (_) async => true,
        resolveQualities: (_) async {
          resolveCalls++;
          if (resolveCalls == 1) {
            throw const HanimeFeedFailure(
              HanimeFeedFailureKind.verificationRequired,
            );
          }
          throw const HanimeFeedFailure(
            HanimeFeedFailureKind.accessDenied,
            httpStatus: 403,
          );
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Hanime1：站点需要你手动完成验证'), findsOneWidget);
    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();

    expect(resolveCalls, 2);
    expect(find.text('Hanime1：$postVerificationRefusalMessage'), findsOneWidget);
    expect(find.text('前往验证'), findsNothing);
    expect(find.text('重新获取并重试'), findsOneWidget);
    _expectNoPlayer();
  });

  testWidgets('HanimePlayerPage 收到 403 或需验证的启动故障时停止自动切流与降级原站',
      (tester) async {
    final item = _video();
    const secondUrl = 'https://media.hanime1.me/video-720.mp4';
    var resolveCalls = 0;
    var playerBuilds = 0;
    late VideoPlayerPage currentPlayer;

    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: item,
        nsfwFilter: NsfwFilter.includeNsfw,
        verifyHanime: (_) async => true,
        resolveQualities: (_) async {
          resolveCalls++;
          return (
            item: item,
            genres: const <String>{'裏番'},
            streams: [
              HanimeVideoStream(uri: Uri.parse(_streamUrl), height: 480),
              HanimeVideoStream(uri: Uri.parse(secondUrl), height: 720),
            ],
          );
        },
        buildStreamPlayer: (player) {
          playerBuilds++;
          currentPlayer = player;
          return Text(player.url);
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(playerBuilds, 1);

    // 1. 媒体流 403 不自动切换第二条流，也不切到受限原站。
    currentPlayer.onStartupIssue!(const PlaybackIssue(
      '媒体流访问被拒（HTTP 403）。请重新获取播放地址，仍被拒时请稍后再试。',
      denied: true,
      timedOut: false,
    ));
    await tester.pumpAndSettle();
    expect(playerBuilds, 1);
    expect(resolveCalls, 1);
    expect(_webView, findsNothing);
    expect(
      find.text('媒体流访问被拒（HTTP 403）。请重新获取播放地址，仍被拒时请稍后再试。'),
      findsOneWidget,
    );
    expect(find.text('重新获取并重试'), findsOneWidget);

    // 2. 手动重试后若播放器再次回报需要验证，验证完成再被拒则提示验证后仍无法读取。
    await tester.tap(find.text('重新获取并重试'));
    await tester.pumpAndSettle();
    expect(playerBuilds, 2);
    expect(resolveCalls, 2);

    currentPlayer.onStartupIssue!(const PlaybackIssue(
      '站点需要你手动完成验证',
      denied: true,
      timedOut: false,
      verificationRequired: true,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1：站点需要你手动完成验证'), findsOneWidget);

    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();
    expect(playerBuilds, 3);
    expect(resolveCalls, 3);

    currentPlayer.onStartupIssue!(const PlaybackIssue(
      '媒体流访问被拒（HTTP 403）。请重新获取播放地址，仍被拒时请稍后再试。',
      denied: true,
      timedOut: false,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hanime1：$postVerificationRefusalMessage'), findsOneWidget);
    expect(_webView, findsNothing);
  });

  testWidgets('HanimePlayerPage 解析直接抛出 TimeoutException 时展示诊断超时文案并记录日志',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: _video(),
        nsfwFilter: NsfwFilter.includeNsfw,
        resolveQualities: (_) async =>
            throw TimeoutException('resolve timed out'),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('作品详情读取超时，请重试。'), findsOneWidget);
    expect(find.text('重新获取并重试'), findsOneWidget);
    expect(find.text('前往验证'), findsNothing);
    _expectNoPlayer();

    final entry = FeedDiagnosticLog.shared.entries.single;
    expect(entry.operation, '播放 · 作品详情');
    expect(entry.statusLabel, '连接超时');
    expect(entry.httpStatus, isNull);
  });

  testWidgets(
      'HanimePlayerPage 启动错误态下访问或标签策略被撤销时立即改为不可用提示且 320dp 无溢出',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. 需验证启动错误态下 canAccess 翻转为 false，立即隐藏验证按钮并显示不可用文案。
    final accessChanges = ChangeNotifier();
    addTearDown(accessChanges.dispose);
    var allowed = true;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        key: const ValueKey('access-revoked'),
        item: _video(),
        nsfwFilter: NsfwFilter.includeNsfw,
        canAccess: () => allowed,
        accessChanges: accessChanges,
        resolveQualities: (_) async => throw const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Hanime1：站点需要你手动完成验证'), findsOneWidget);
    expect(find.text('前往验证'), findsOneWidget);
    expect(tester.takeException(), isNull);

    allowed = false;
    accessChanges.notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
    expect(find.text('Hanime1：站点需要你手动完成验证'), findsNothing);
    expect(find.text('前往验证'), findsNothing);
    expect(find.text('重新检查'), findsOneWidget);
    _expectNoPlayer();
    expect(tester.takeException(), isNull);

    // 2. 超时错误态下标签策略命中自定义屏蔽词，同样立即刷新为不可用提示且 320dp 无溢出。
    final tagsStore = CustomBlockedTagsStore.memory();
    addTearDown(tagsStore.dispose);
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        key: const ValueKey('tag-revoked'),
        item: _video(),
        nsfwFilter: NsfwFilter.includeNsfw,
        customBlockedTagsStore: tagsStore,
        resolveQualities: (_) async =>
            throw TimeoutException('resolve timed out'),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('作品详情读取超时，请重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tagsStore.add('Animation');
    await tester.pumpAndSettle();

    expect(find.text('作品已不可用或未通过内容检查。'), findsOneWidget);
    expect(find.text('作品详情读取超时，请重试。'), findsNothing);
    expect(find.text('重新检查'), findsOneWidget);
    _expectNoPlayer();
    expect(tester.takeException(), isNull);
  });

  test('网页保存门禁拒绝 Hanime 主域与子域', () {
    for (final page in [_watchUrl, 'https://www.hanime1.me/watch?v=123']) {
      expect(
        decideSave(_scan(page)),
        isA<SaveBlocked>()
            .having((block) => block.reason, '提示', streamingOnlyMessage),
      );
    }
    expect(decideSave(_scan('https://hanime1.me.example.test/watch')),
        isA<SaveAllowed>());
  });

  group('下载前的保存门禁', () {
    late Directory tempDir;
    late SavedDatabase database;
    late SavedRepository repository;
    late MockClient client;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hako_hanime_playback_');
      final filesDir = Directory(p.join(tempDir.path, 'saved'))..createSync();
      database = SavedDatabase(NativeDatabase.memory());
      repository =
          SavedRepository(database: database, filesDirectory: filesDir);
      client = MockClient((request) async {
        fail('保存门禁不应发出 HTTP 请求：${request.url}');
      });
    });

    tearDown(() async {
      client.close();
      await database.close();
      await tempDir.delete(recursive: true);
    });

    test('直接调用网页候选保存也会拒绝 Hanime 图片与视频', () async {
      final scan = _scan(_watchUrl);
      final report = await CandidateSaver(
              repository: repository, client: client)
          .saveSelected(scan: scan, images: scan.images, videos: scan.videos);

      expect(report.saved, 0);
      expect(report.alreadySaved, 0);
      expect(report.failures, [streamingOnlyMessage]);
      expect(await database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
      expect(repository.tempDirectory.existsSync(), isFalse);
    });

    test('视频保存器按来源、页面域名或媒体域名独立拒绝 Hanime', () async {
      final videos = [
        _video(
            pageUrl: _otherPage,
            mediaUrl: _otherStream,
            rating: ContentRating.general),
        _video(
            source: SourceId.hanimeBookmarks,
            pageUrl: _otherPage,
            mediaUrl: _otherStream,
            rating: ContentRating.general),
        _video(
            source: SourceId.browser,
            mediaUrl: _otherStream,
            rating: ContentRating.general),
        _video(
            source: SourceId.browser,
            pageUrl: _otherPage,
            rating: ContentRating.general),
      ];
      final saver = VideoSaver(repository: repository, client: client);
      for (final video in videos) {
        await expectLater(
          saver.save(video),
          throwsA(isA<VideoDownloadException>()
              .having((error) => error.message, '提示', streamingOnlyMessage)),
          reason:
              '来源 ${video.source.name}，页面 ${video.pageUrl}，媒体 ${video.mediaUrl}',
        );
      }
      expect(await database.watchActive().first, isEmpty);
      expect(repository.filesDirectory.listSync(), isEmpty);
      expect(repository.tempDirectory.existsSync(), isFalse);
    });
  });
}
