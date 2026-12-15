import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/browser/pixiv_scan.dart';
import 'package:hako/features/browser/pixiv_work_picker.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_inappwebview_platform.dart';

const _home = 'https://www.pixiv.net/';
const _origin = 'https://www.pixiv.net';
const _target = 'https://www.pixiv.net/artworks/314159';

Map<String, dynamic> _pageWorks({
  String origin = _origin,
  List<Object?> ids = const ['314159', '314159', '271828'],
}) =>
    {'origin': origin, 'status': 'ready', 'ids': ids};

class _PickerController extends PlatformInAppWebViewController {
  _PickerController(this.url)
      : super.implementation(
          const PlatformInAppWebViewControllerCreationParams(id: 0),
        );

  late final view = InAppWebViewController.fromPlatform(platform: this);
  String url;
  Object? listing = _pageWorks();
  final requests = <String>[];
  final scripts = <String>[];
  final scanned = <String>[];
  final payload = {
    'tags': ['synthetic-block'],
    'images': [
      {
        'src': 'https://example.invalid/synthetic.png',
        'width': 320,
        'height': 240
      }
    ],
  };

  @override
  Future<WebUri?> getUrl() async => WebUri(url);

  @override
  Future<bool> canGoBack() async => true;

  @override
  Future<bool> canGoForward() async => false;

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    requests.add(urlRequest.url.toString());
  }

  @override
  Future<Object?> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    scripts.add(source);
    return listing;
  }

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const {},
    ContentWorld? contentWorld,
  }) async {
    expect(functionBody, pixivScanFunctionBody);
    scanned.add(arguments['id'] as String);
    return CallAsyncJavaScriptResult(value: payload);
  }
}

void main() {
  setUp(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  test('仅接收同源的有限数字作品编号，可兼容 Android WebView 返回形态', () {
    final current = Uri.parse(_home);
    final page = _pageWorks();
    for (final raw in [page, jsonEncode(page), jsonEncode(jsonEncode(page))]) {
      expect(parseVisiblePixivWorks(raw, current)?.ids, ['314159', '271828']);
    }
    expect(
        parseVisiblePixivWorks(
            _pageWorks(origin: 'https://pixiv.net'), current),
        isNull);
    expect(
        parseVisiblePixivWorks(
            _pageWorks(origin: 'https://www.pixiv.net.evil.test'), current),
        isNull);
    for (final id in [
      'https://www.pixiv.net/artworks/314159',
      '314159_p0.jpg',
      '1/2',
      314159
    ]) {
      expect(parseVisiblePixivWorks(_pageWorks(ids: [id]), current), isNull);
    }
    expect(
        parseVisiblePixivWorks(_pageWorks(ids: List.filled(17, '1')), current),
        isNull);
    expect(
        parseVisiblePixivWorks(
            _pageWorks(), Uri.parse('http://www.pixiv.net/')),
        isNull);
    expect(
        parseVisiblePixivWorks(
            _pageWorks(), Uri.parse('https://www.pixiv.net:444/')),
        isNull);
  });

  Future<PlatformInAppWebViewWidgetCreationParams> open(
      WidgetTester tester, _PickerController controller) async {
    final blocked = CustomBlockedTagsStore.memory();
    await blocked.add('synthetic-block');
    addTearDown(blocked.dispose);
    await tester.pumpWidget(MaterialApp(
        home: BrowserPage(
      initialUrl: controller.url,
      customBlockedTagsStore: blocked,
    )));
    final params =
        tester.widget<InAppWebView>(find.byType(InAppWebView)).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描媒体'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    return params;
  }

  testWidgets('主页扫描展示去重作品，只有匹配的作品页加载完成才使用逐作品扫描', (tester) async {
    final controller = _PickerController(_home)
      ..listing = jsonEncode(jsonEncode(_pageWorks()));
    final params = await open(tester, controller);
    expect(controller.scripts, [visiblePixivWorksScript]);
    expect(find.text('选择要扫描的作品'), findsOneWidget);
    expect(find.text('作品 314159'), findsOneWidget);
    expect(find.text('作品 271828'), findsOneWidget);
    expect(controller.scanned, isEmpty);

    await tester.tap(find.text('作品 314159'));
    await tester.pump();
    expect(controller.requests.single, _target);
    expect(controller.scanned, isEmpty);
    params.onLoadStop!(controller.view, WebUri(_home));
    await tester.pump();
    expect(controller.scanned, isEmpty);
    controller.url = _target;
    params.onLoadStop!(controller.view, WebUri(_target));
    await tester.pumpAndSettle();
    expect(controller.scanned, ['314159']);
    expect(find.textContaining('命中了黑名单'), findsOneWidget);
    expect(find.text('扫描媒体'), findsOneWidget);
  });

  testWidgets('所选作品重定向到登录时不扫描，并恢复按钮', (tester) async {
    final controller = _PickerController(_home);
    final params = await open(tester, controller);
    await tester.tap(find.text('作品 314159'));
    await tester.pump();
    controller.url = 'https://accounts.pixiv.net/login';
    params.onLoadStop!(controller.view, WebUri(controller.url));
    await tester.pumpAndSettle();
    expect(controller.scanned, isEmpty);
    expect(find.textContaining('请先完成 Pixiv 登录或验证'), findsOneWidget);
    expect(find.text('扫描媒体'), findsOneWidget);
  });

  testWidgets('错误作品的加载回调与取消列表都不会启动逐作品扫描', (tester) async {
    final controller = _PickerController(_home);
    final params = await open(tester, controller);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.requests, isEmpty);
    expect(find.text('扫描媒体'), findsOneWidget);
    await tester.tap(find.text('扫描媒体'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('作品 314159'));
    await tester.pump();
    controller.url = 'https://www.pixiv.net/artworks/123';
    params.onLoadStop!(controller.view, WebUri(controller.url));
    await tester.pumpAndSettle();
    expect(controller.scanned, isEmpty);
    expect(find.textContaining('未能确认已打开所选作品'), findsOneWidget);
  });

  testWidgets('非列表空结果、需验证、解析错误提示各不相同', (tester) async {
    final controller = _PickerController(_home)
      ..listing = _pageWorks(ids: const []);
    await open(tester, controller);
    expect(find.textContaining('当前页面还没有可扫描的 Pixiv 作品'), findsOneWidget);
    controller.listing = {'origin': _origin, 'status': 'restricted'};
    await tester.tap(find.text('扫描媒体'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请先在网页里完成 Pixiv 登录或验证'), findsOneWidget);
    controller.listing = {'origin': _origin, 'status': 'invalid'};
    await tester.tap(find.text('扫描媒体'));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂时无法读取 Pixiv 的可见作品'), findsOneWidget);
    expect(controller.scanned, isEmpty);
  });

  testWidgets('作品加载超时后释放扫描状态，迟来的回调不启动扫描', (tester) async {
    final controller = _PickerController(_home);
    final params = await open(tester, controller);
    await tester.tap(find.text('作品 314159'));
    await tester.pump();
    expect(controller.requests.single, _target);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.text('扫描媒体'), findsOneWidget);
    expect(find.textContaining('未能确认已打开所选作品'), findsOneWidget);
    controller.url = _target;
    params.onLoadStop!(controller.view, WebUri(_target));
    await tester.pumpAndSettle();
    expect(controller.scanned, isEmpty);
  });

  testWidgets('直接打开作品页沿用原有逐作品扫描，不枚举列表', (tester) async {
    final controller = _PickerController(_target);
    await open(tester, controller);
    expect(controller.scripts, isEmpty);
    expect(controller.scanned, ['314159']);
    expect(find.textContaining('命中了黑名单'), findsOneWidget);
  });
}
