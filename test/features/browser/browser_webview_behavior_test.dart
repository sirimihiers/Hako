import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/browser/x_public_post_preview.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_inappwebview_platform.dart';

class _BrowserController extends PlatformInAppWebViewController {
  _BrowserController()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
      );

  late final view = InAppWebViewController.fromPlatform(platform: this);
  final requested = <String>[];
  var backwards = 0;
  var reloads = 0;
  var stops = 0;
  var canGoBackValue = true;
  FutureOr<Object?> Function(String source)? onEvaluate;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    requested.add(urlRequest.url.toString());
  }

  @override
  Future<bool> canGoBack() async => canGoBackValue;

  @override
  Future<bool> canGoForward() async => false;

  @override
  Future<void> goBack() async => backwards++;

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<void> stopLoading() async => stops++;

  @override
  Future<WebUri?> getUrl() async => WebUri('https://example.test/');

  @override
  Future<Object?> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async => onEvaluate == null ? null : await onEvaluate!(source);
}

void main() {
  setUp(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  InAppWebView webView(WidgetTester tester) =>
      tester.widget<InAppWebView>(find.byType(InAppWebView));

  NavigationAction navigation(String url) => NavigationAction(
    request: URLRequest(url: WebUri(url)),
    isForMainFrame: true,
    navigationType: NavigationType.OTHER,
  );

  testWidgets('公开单帖从网页操作打开预览，主动点击前不发送请求', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserPage(
          initialUrl: 'https://x.com/Interior/status/507185938620219395?s=46',
          xPublicPreviewLoader: (post) async {
            calls++;
            expect(post.url.query, isEmpty);
            return XPublicPostPreview(link: post, author: 'Interior');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('X 链接'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('预览当前帖子'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Interior'), findsOneWidget);
    expect(find.text('图片和视频在原帖查看。'), findsOneWidget);
    await tester.tap(find.text('返回原帖'));
    await tester.pumpAndSettle();
    expect(find.text('X 帖子预览'), findsNothing);
  });

  testWidgets('私人书签不显示公开预览入口', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserPage(
          initialUrl: 'https://x.com/i/bookmarks',
          xPublicPreviewLoader: (_) =>
              throw StateError('should not make a request'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('X 链接'));
    await tester.pumpAndSettle();
    expect(find.text('预览当前帖子'), findsNothing);
    expect(find.text('粘贴公开帖子链接'), findsOneWidget);
  });

  testWidgets('X 链接合用一个菜单：只在提交合法公开帖时预览', (tester) async {
    final seen = <XPublicPostLink>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: BrowserPage(
          startBlank: true,
          xPublicPreviewLoader: (post) async {
            seen.add(post);
            return XPublicPostPreview(link: post, author: 'Example Author');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('X 链接'));
    await tester.pumpAndSettle();
    expect(seen, isEmpty);
    expect(find.text('在 X 打开作者或列表'), findsOneWidget);
    await tester.tap(find.text('粘贴公开帖子链接'));
    await tester.pumpAndSettle();
    final field = find.byType(TextFormField);
    await tester.enterText(field, 'https://x.com/i/bookmarks');
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(seen, isEmpty);
    await tester.enterText(
      field,
      'https://x.com/interior/status/507185938620219395?s=46',
    );
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(seen.single.url.query, isEmpty);
    expect(find.text('Example Author'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('Example Author'), findsNothing);
  });

  testWidgets('补齐可选多窗口/脚本/手势设置并拦截外链 schema', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final settings = webView(tester).platform.params.initialSettings;
    expect(settings?.useShouldOverrideUrlLoading, isTrue);
    expect(settings?.supportMultipleWindows, isTrue);
    expect(settings?.javaScriptEnabled, isTrue);
    expect(settings?.mediaPlaybackRequiresUserGesture, isTrue);

    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    expect(
      await params.shouldOverrideUrlLoading!(
        controller.view,
        navigation('https://example.test/page'),
      ),
      NavigationActionPolicy.ALLOW,
    );
    expect(
      await params.shouldOverrideUrlLoading!(
        controller.view,
        navigation('about:blank'),
      ),
      NavigationActionPolicy.ALLOW,
    );

    await params.shouldOverrideUrlLoading!(
      controller.view,
      navigation('intent://scan/#Intent;scheme=zxing;end'),
    );
    await tester.pump();
    expect(find.textContaining('需要用外部应用打开'), findsOneWidget);
    expect(controller.requested, isEmpty);
  });

  testWidgets('新窗口请求在当前 WebView 打开，不额外创建实例', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    final opened = await params.onCreateWindow!(
      controller.view,
      CreateWindowAction(
        windowId: 1,
        request: URLRequest(url: WebUri('https://accounts.pixiv.net/login')),
        isForMainFrame: true,
      ),
    );

    expect(opened, isFalse);
    expect(controller.requested, ['https://accounts.pixiv.net/login']);
  });

  testWidgets('有网页历史时系统返回只退网页，不退出页面', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const BrowserPage()),
              ),
              child: const Text('打开浏览器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开浏览器'));
    await tester.pumpAndSettle();

    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    params.onLoadStop!(controller.view, WebUri('https://example.test/'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(controller.backwards, 1);
    expect(find.byType(BrowserPage), findsOneWidget);
  });

  testWidgets('网页没有历史时系统返回退出页面', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const BrowserPage()),
              ),
              child: const Text('打开浏览器'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开浏览器'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(BrowserPage), findsNothing);
  });

  testWidgets('加载中可从菜单停止加载', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    params.onLoadStart!(controller.view, WebUri('https://example.test/'));
    params.onProgressChanged!(controller.view, 40);
    await tester.pump();

    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('停止加载'));
    await tester.pumpAndSettle();

    expect(controller.stops, 1);
  });

  testWidgets('主帧加载失败显示原因与重试按钮，不暴露网址', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    params.onReceivedError!(
      controller.view,
      WebResourceRequest(
        url: WebUri('https://secret.example.test/private?token=abc'),
        isForMainFrame: true,
      ),
      WebResourceError(
        type: WebResourceErrorType.HOST_LOOKUP,
        description: 'net::ERR_NAME_NOT_RESOLVED',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('无法解析网站域名，请检查网络或代理设置。'), findsOneWidget);
    expect(find.textContaining('secret.example.test'), findsNothing);
    expect(find.textContaining('token'), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(controller.reloads, 1);
    expect(find.text('无法解析网站域名，请检查网络或代理设置。'), findsNothing);
  });

  testWidgets('用户主动停止加载不算失败，不弹失败遮罩', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    params.onReceivedError!(
      controller.view,
      WebResourceRequest(
        url: WebUri('https://example.test/'),
        isForMainFrame: true,
      ),
      WebResourceError(
        type: WebResourceErrorType.CANCELLED,
        description: 'cancelled',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('重试'), findsNothing);
  });

  testWidgets('通用扫描为空时短暂重试一次，仍为空则提示可能仍在加载', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController();
    var scans = 0;
    controller.onEvaluate = (source) {
      scans++;
      return {
        'tags': ['原创'],
        'images': <Object?>[],
        'videos': <Object?>[],
      };
    };
    webView(tester).platform.params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    await tester.tap(find.text('扫描媒体'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();

    expect(scans, 2);
    expect(find.textContaining('页面可能仍在加载'), findsOneWidget);
  });

  testWidgets('重试后拿到图片就继续进入勾选面板', (tester) async {
    final tags = CustomBlockedTagsStore.memory();
    addTearDown(tags.dispose);
    await tester.pumpWidget(
      MaterialApp(home: BrowserPage(customBlockedTagsStore: tags)),
    );
    final controller = _BrowserController();
    var scans = 0;
    controller.onEvaluate = (source) {
      scans++;
      if (scans == 1) {
        return {
          'tags': ['原创'],
          'images': <Object?>[],
          'videos': <Object?>[],
        };
      }
      return {
        'tags': ['原创'],
        'images': [
          {
            'src': 'https://cdn.example.test/lazy.jpg',
            'width': 800,
            'height': 600,
          },
        ],
        'videos': <Object?>[],
      };
    };
    webView(tester).platform.params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();

    await tester.tap(find.text('扫描媒体'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    // 缩略图会去请求网络：用固定帧推进，不等它加载完。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(scans, 2);
    expect(find.text('找到 1 张图片'), findsOneWidget);
  });
}
