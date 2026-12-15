import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_inappwebview_platform.dart';

class _BrowserController extends PlatformInAppWebViewController {
  _BrowserController()
      : super.implementation(
          const PlatformInAppWebViewControllerCreationParams(id: 0),
        );

  late final view = InAppWebViewController.fromPlatform(platform: this);
  final requested = <String>[];
  var reloads = 0;
  var backwards = 0;
  var forwards = 0;
  Completer<Object?>? scan;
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
  Future<bool> canGoBack() async => true;

  @override
  Future<bool> canGoForward() async => true;

  @override
  Future<void> goBack() async => backwards++;

  @override
  Future<void> goForward() async => forwards++;

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<WebUri?> getUrl() async => WebUri('https://example.test/');

  @override
  Future<Object?> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async =>
      onEvaluate == null ? await scan!.future : await onEvaluate!(source);
}

void main() {
  setUp(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  final address = find.byType(TextField);
  String addressText(WidgetTester tester) =>
      tester.widget<TextField>(address).controller!.text;

  InAppWebView webView(WidgetTester tester) =>
      tester.widget<InAppWebView>(find.byType(InAppWebView));

  testWidgets('窄屏上地址可编辑、粘贴不会立即导航；显式和键盘前往均可用', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'example.test/a?x=1#slot'}
          : null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(MaterialApp(
        home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const BrowserPage(
              initialUrl: 'https://start.test/welcome?tab=3#main',
            ),
          )),
          child: const Text('打开网页'),
        ),
      ),
    )));
    await tester.tap(find.text('打开网页'));
    await tester.pumpAndSettle();
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    expect(params.initialUrlRequest!.url.toString(),
        'https://start.test/welcome?tab=3#main');
    expect(addressText(tester), 'start.test');
    expect(find.byType(BackButton), findsOneWidget);
    expect(tester.getSize(address).width, greaterThan(160));
    expect(tester.getSize(address).height, greaterThanOrEqualTo(44));
    expect(find.byTooltip('扫描当前网页中的图片和视频'), findsOneWidget);

    await tester.tap(address);
    await tester.pumpAndSettle();
    expect(addressText(tester), 'https://start.test/welcome?tab=3#main');
    expect(tester.widget<TextField>(address).controller!.selection,
        TextSelection(baseOffset: 0, extentOffset: addressText(tester).length));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(find.byTooltip('扫描当前网页中的图片和视频').hitTestable(), findsOneWidget);
    expect(find.byTooltip('网页操作'), findsNothing);
    expect(find.byTooltip('粘贴网址').hitTestable(), findsOneWidget);
    expect(find.byTooltip('清空网址'), findsNothing);
    expect(tester.getSize(find.byType(EditableText)).width, greaterThan(95));
    expect(find.byTooltip('前往').hitTestable(), findsOneWidget);

    await tester.tap(find.byTooltip('粘贴网址'));
    await tester.pumpAndSettle();
    expect(addressText(tester), 'example.test/a?x=1#slot');
    expect(controller.requested, isEmpty);
    expect(find.byTooltip('清空网址').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('前往'));
    await tester.pumpAndSettle();
    expect(controller.requested.single, 'https://example.test/a?x=1#slot');

    await tester.tap(address);
    await tester.pumpAndSettle();
    await tester.enterText(address, 'replace-me.test');
    await tester.pump();
    await tester.tap(find.byTooltip('清空网址'));
    expect(addressText(tester), isEmpty);
    await tester.pump();
    expect(find.byTooltip('粘贴网址').hitTestable(), findsOneWidget);
    await tester.enterText(address, 'https://next.test/final');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(controller.requested.last, 'https://next.test/final');
    expect(find.byTooltip('网页操作'), findsOneWidget);
  });

  testWidgets('窄屏明确展开长网址，保留中间编辑、查询和锚点；返回逐层收起', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final base =
        'https://studio.test/notes/${List.filled(42, 'long-segment').join('/')}/original';
    final draft = '$base?source=fixture&view=%2B#details';
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return Scaffold(
          body: TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => BrowserPage(initialUrl: draft),
        )),
        child: const Text('进入测试网页'),
      ));
    })));
    await tester.tap(find.text('进入测试网页'));
    await tester.pumpAndSettle();
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    expect(addressText(tester), 'studio.test');
    expect(find.byTooltip('网页操作'), findsOneWidget);
    expect(find.byTooltip('展开网址'), findsNothing);

    await tester.tap(address);
    await tester.pumpAndSettle();
    final compactHeight = tester.getSize(address).height;
    expect(addressText(tester), draft);
    expect(tester.widget<TextField>(address).maxLines, 1);
    expect(find.byTooltip('展开网址'), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();

    final compactState =
        tester.state<EditableTextState>(find.byType(EditableText));
    await tester.tap(find.byTooltip('展开网址'));
    await tester.pumpAndSettle();
    final multiline = tester.widget<TextField>(address);
    expect(multiline.expands, isTrue);
    expect(multiline.maxLines, isNull);
    expect(tester.getSize(address).height, greaterThan(compactHeight * 5));
    expect(tester.getSize(find.byType(EditableText)).width, greaterThan(275));
    final expandedState =
        tester.state<EditableTextState>(find.byType(EditableText));
    expect(identical(compactState, expandedState), isTrue);
    expect(multiline.focusNode!.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(multiline.controller!.selection.start, 0);
    expect(multiline.controller!.selection.end, draft.length);
    final boxes = expandedState.renderEditable.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: draft.length),
    );
    expect(boxes.map((box) => box.top).toSet().length, greaterThan(6));
    final initialOffset = expandedState.renderEditable.offset.pixels;
    expect(initialOffset, 0);
    await tester.drag(find.byType(EditableText), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(
        expandedState.renderEditable.offset.pixels, greaterThan(initialOffset));
    expect(controller.requested, isEmpty);

    final middle = draft.indexOf('long-segment', 55);
    final edited = draft.replaceRange(middle, middle + 4, 'edited');
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: edited,
      selection: TextSelection.collapsed(offset: middle + 6),
    ));
    await tester.pumpAndSettle();
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: edited.replaceRange(middle, middle, '\n'),
      selection: TextSelection.collapsed(offset: middle + 1),
    ));
    await tester.pumpAndSettle();
    expect(addressText(tester), edited);
    expect(multiline.controller!.selection,
        TextSelection.collapsed(offset: middle + 6));
    params.onUpdateVisitedHistory!(
      controller.view,
      WebUri('https://redirect.test/arrived'),
      false,
    );
    await tester.pumpAndSettle();
    expect(addressText(tester), edited);

    await tester.tap(find.byTooltip('收起网址'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(address).maxLines, 1);
    expect(tester.widget<TextField>(address).controller!.selection,
        TextSelection.collapsed(offset: middle + 6));
    expect(addressText(tester), edited);
    expect(controller.requested, isEmpty);

    await tester.tap(find.byTooltip('展开网址'));
    await tester.pumpAndSettle();
    // Android can consume Back inside its IME rather than notifying PopScope.
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(address).maxLines, 1);
    expect(addressText(tester), edited);
    await tester.tap(find.byTooltip('展开网址'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(address).maxLines, 1);
    expect(addressText(tester), edited);
    await tester.tap(find.byTooltip('展开网址'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('前往'));
    await tester.pumpAndSettle();
    expect(controller.requested.single, edited);
    expect(addressText(tester), 'redirect.test');

    await tester.tap(address);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('展开网址'));
    await tester.pumpAndSettle();
    await tester.enterText(address, draft);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(controller.requested, [edited, draft]);
    expect(find.byTooltip('网页操作'), findsOneWidget);

    await tester.tap(address);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip('网页操作'), findsOneWidget);
    expect(find.text('进入测试网页'), findsNothing);
  });

  testWidgets('页面跳转不覆盖输入草稿，退出编辑显示实际页面', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController();
    final params = webView(tester).platform.params;
    expect(addressText(tester), 'www.pixiv.net');
    params.onWebViewCreated!(controller.view);
    await tester.tap(address);
    await tester.pumpAndSettle();
    await tester.enterText(address, 'draft.test/unfinished');
    params.onLoadStop!(controller.view, WebUri('https://redirect.test/a'));
    params.onUpdateVisitedHistory!(
        controller.view, WebUri('https://latest.test/b?x=y'), false);
    await tester.pumpAndSettle();
    expect(addressText(tester), 'draft.test/unfinished');
    tester.widget<TextField>(address).focusNode!.unfocus();
    await tester.pumpAndSettle();
    expect(addressText(tester), 'latest.test');
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    expect(find.text('网页后退'), findsOneWidget);
    expect(find.text('网页前进'), findsOneWidget);
    expect(find.text('同步网页登录'), findsNothing);
    await tester.tap(find.text('刷新网页'));
    await tester.pumpAndSettle();
    expect(controller.reloads, 1);

    await tester.tap(address);
    await tester.pumpAndSettle();
    expect(addressText(tester), 'https://latest.test/b?x=y');
  });

  testWidgets('内置浏览器菜单的登录打开官方账号页，而不是同步', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(home: BrowserPage(sourcesStore: store)),
    );
    final controller = _BrowserController();
    webView(tester).platform.params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    expect(find.text('同步网页登录'), findsOneWidget);
    await tester.tap(find.text('登录 Pixiv'));
    await tester.pumpAndSettle();
    expect(controller.requested, ['https://accounts.pixiv.net/login']);
    expect(find.textContaining('已同步'), findsNothing);
  });

  testWidgets('无效输入不导航，浏览器初始化提示与格式错误有区分', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    await tester.tap(address);
    await tester.pumpAndSettle();
    await tester.enterText(address, 'javascript:alert(1)');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(find.text('请输入有效的 HTTP 或 HTTPS 网址。'), findsOneWidget);
    expect(addressText(tester), 'javascript:alert(1)');
    await tester.enterText(address, 'https://example.test/');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('浏览器正在初始化，请稍后再试。'), findsOneWidget);
    expect(addressText(tester), 'https://example.test/');
  });

  testWidgets('普通网页只读查看实际加载媒体，不显示地址或导航', (tester) async {
    final blocked = CustomBlockedTagsStore.memory();
    addTearDown(blocked.dispose);
    await tester.pumpWidget(MaterialApp(
      home: BrowserPage(
        initialUrl: 'https://example.test/',
        customBlockedTagsStore: blocked,
      ),
    ));
    final scripts = <String>[];
    final controller = _BrowserController()
      ..onEvaluate = (source) {
        scripts.add(source);
        if (!source.contains('getEntriesByType')) return {'tags': []};
        return {
          'pageUrl': 'https://example.test/',
          'entries': [
            {
              'url':
                  'https://cdn.example.test/private-picture.png?token=secret',
              'initiatorType': 'img'
            },
            {
              'url': 'https://cdn.example.test/private-video.mp4',
              'initiatorType': 'video'
            },
          ],
        };
      };
    webView(tester).platform.params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已加载媒体'));
    await tester.pumpAndSettle();

    expect(find.text('图片 · 1'), findsOneWidget);
    expect(find.text('视频 · 1'), findsOneWidget);
    expect(find.text('cdn.example.test'), findsNWidgets(2));
    expect(find.textContaining('private-picture'), findsNothing);
    expect(find.textContaining('token=secret'), findsNothing);
    expect(find.textContaining('下载所选'), findsNothing);
    expect(controller.requested, isEmpty);
    expect(scripts.length, 2);
    webView(tester).platform.params.onLoadStart!(
        controller.view, WebUri('https://example.test/next'));
    await tester.pumpAndSettle();
    expect(find.text('网页已变化，请关闭后重新查看。'), findsOneWidget);
    expect(find.text('cdn.example.test'), findsNothing);
  });

  testWidgets('屏蔽标签命中时不读取网页已加载资源', (tester) async {
    final blocked = CustomBlockedTagsStore.memory(initial: ['qa-blocked']);
    addTearDown(blocked.dispose);
    await tester.pumpWidget(MaterialApp(
      home: BrowserPage(
        initialUrl: 'https://example.test/',
        customBlockedTagsStore: blocked,
      ),
    ));
    var scriptCalls = 0;
    final controller = _BrowserController()
      ..onEvaluate = (source) {
        scriptCalls++;
        expect(source.contains('getEntriesByType'), isFalse);
        return {
          'tags': ['qa-blocked']
        };
      };
    webView(tester).platform.params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('网页操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已加载媒体'));
    await tester.pumpAndSettle();

    expect(find.text('当前网页不显示已加载媒体。'), findsOneWidget);
    expect(scriptCalls, 1);
    expect(controller.requested, isEmpty);
  });

  testWidgets('扫描媒体保留等待中状态和图片视频提示', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));
    final controller = _BrowserController()..scan = Completer<Object?>();
    webView(tester).platform.params.onWebViewCreated!(controller.view);
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫描媒体'));
    await tester.pump();
    expect(find.text('扫描中…'), findsOneWidget);
    final scanButton = find.ancestor(
      of: find.text('扫描中…'),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(scanButton).onPressed, isNull);
    expect(tester.getSize(scanButton).height, greaterThanOrEqualTo(48));
    controller.scan!.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('扫描媒体'), findsOneWidget);
  });
}
