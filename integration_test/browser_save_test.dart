import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cupertino_native_better/cupertino_native_better.dart'
    show PlatformVersion;
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show InAppWebView, InAppWebViewController, URLRequest, WebUri;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/browser/page_scan.dart';
import 'package:hako/features/browser/pixiv_scan.dart';
import 'package:hako/features/saved/data/saved_repository.dart';

/// 模拟器上的端到端测试：不替换 WebView，走真实的内置浏览器。
///
/// 流程：起一个本地 HTTP 服务提供一页带两张图片的网页 → 在网页页打开它
/// → 点「扫描图片」→ 勾选第一张 → 保存 → 确认收藏库里多出这一张，并且文件已写入。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('网页页能打开本地页面、扫描图片并保存所选的一张', (tester) async {
    // 每次运行用不同的地址，避免和上一次保存的记录重复（图片地址在库里是唯一的）。
    final nonce = DateTime.now().microsecondsSinceEpoch.toString();
    final server = await _startFixtureServer(nonce);
    addTearDown(() => server.close(force: true));

    final pageUrl = 'http://127.0.0.1:${server.port}/works/$nonce';
    final firstImageUrl = 'http://127.0.0.1:${server.port}/img/$nonce/a.svg';

    // 原生液态玻璃标签栏不在 Flutter 的控件树里，测试点不到。
    // 这个测试关心的是网页页，所以假装系统低于 iOS 26，让底部导航用 Flutter 的。
    // 原生标签栏另有测试：liquid_glass_shell_test.dart。
    PlatformVersion.debugOverrideVersions(iosVersion: 25);
    addTearDown(PlatformVersion.reset);

    await tester.pumpWidget(const HakoApp());
    await tester.pump();

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('设置'),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('内置网页抓图 / 登录'));
    await tester.pumpAndSettle();

    final addressField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == '输入网址',
    );
    await tester.enterText(addressField, pageUrl);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();

    // 页面需要一点时间加载，先等一下再扫描。
    await Future<void>.delayed(const Duration(seconds: 3));
    await tester.pump();
    await tester.tap(find.text('扫描图片'));
    await tester.pump();
    await _waitForText(tester, '找到 2 张图片');
    // 底部面板是从下方滑出来的，等动画结束再点，否则会点到屏幕外。
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await tester.pump();

    // 只保存第一张：勾选第一行，再点保存。
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();
    await tester.tap(find.text('保存所选（1 张）'));
    await tester.pump();
    await _waitForText(tester, '新保存 1 张。');

    final repository = await defaultSavedRepository();
    final rows = await repository.database.watchActive().first;
    final mine =
        rows.where((row) => row.mediaUrl.contains('/img/$nonce/')).toList();

    expect(mine, hasLength(1), reason: '收藏库里应该只多出所选的这一张');
    final saved = mine.single;
    expect(saved.mediaUrl, firstImageUrl);
    expect(saved.pageUrl, pageUrl);
    expect(saved.source, 'browser');
    expect(saved.kind, 'image');
    expect(saved.rating, 'sensitive');
    expect(File(repository.filePathOf(saved)).existsSync(), isTrue);
  });

  _pixivScriptTests();
}

/// 模拟器上直接跑 Pixiv 专用脚本：本地服务按 Pixiv 的页面结构和接口格式造数据，
/// 在真实 WebView 里执行 [pixivScanFunctionBody]，检查读出的标签、作者、每一页原图，
/// 以及登录墙和接口出错时的返回。
///
/// 这里不走网页页：网页页只对 www.pixiv.net 启用 Pixiv 脚本，本地地址不会触发。
/// 作品页地址的识别由单元测试覆盖。
void _pixivScriptTests() {
  const okId = '9001';
  const gateId = '9002';
  const errorId = '9003';

  testWidgets('Pixiv 脚本：读出标签、作者和每一页的原图地址', (tester) async {
    final server = await _startPixivFixtureServer(
      okId: okId,
      gateId: gateId,
      errorId: errorId,
    );
    addTearDown(() => server.close(force: true));

    final result = await _runPixivScript(
      tester,
      'http://127.0.0.1:${server.port}/en/artworks/$okId',
      okId,
    );

    final scan = PageScan.fromJson(
      result,
      pageUrl: Uri.parse('http://127.0.0.1:${server.port}/en/artworks/$okId'),
    );
    expect(scan.authorName, '小牧まりあ');
    // 原文和英文译名都要收，没有译名的只收原文。
    expect(scan.tags, ['オリジナル', 'original', '女の子', 'Girl', '无译名']);
    expect(scan.images.map((image) => image.url.toString()), [
      'http://127.0.0.1:${server.port}/img-original/${okId}_p0.jpg',
      'http://127.0.0.1:${server.port}/img-original/${okId}_p1.png',
    ]);
    expect(scan.images.first.width, 2508);
    expect(scan.images.first.height, 2508);
    expect(scan.images.last.width, 1200);
    expect(scan.images.last.height, 1600);
  });

  testWidgets('Pixiv 脚本：登录墙页面返回需要登录，不请求接口', (tester) async {
    final server = await _startPixivFixtureServer(
      okId: okId,
      gateId: gateId,
      errorId: errorId,
    );
    addTearDown(() => server.close(force: true));

    final result = await _runPixivScript(
      tester,
      'http://127.0.0.1:${server.port}/en/artworks/$gateId',
      gateId,
    );

    expect(result, {'needsLogin': true});
    expect(
      server.apiRequests,
      isEmpty,
      reason: '登录墙页面不该再去请求作品接口',
    );
  });

  testWidgets('Pixiv 脚本：接口返回出错时带回错误信息', (tester) async {
    final server = await _startPixivFixtureServer(
      okId: okId,
      gateId: gateId,
      errorId: errorId,
    );
    addTearDown(() => server.close(force: true));

    final result = await _runPixivScript(
      tester,
      'http://127.0.0.1:${server.port}/en/artworks/$errorId',
      errorId,
    );

    expect(result.keys, ['error']);
    expect(result['error'], contains('作品不存在'));
  });
}

/// 在真实 WebView 里打开 [pageUrl]，页面加载完后执行 Pixiv 专用脚本，返回解析后的 JSON。
Future<Map<String, dynamic>> _runPixivScript(
  WidgetTester tester,
  String pageUrl,
  String id,
) async {
  final loaded = Completer<void>();
  final controllerReady = Completer<InAppWebViewController>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri(pageUrl)),
          onWebViewCreated: controllerReady.complete,
          onLoadStop: (controller, url) {
            if (!loaded.isCompleted) loaded.complete();
          },
        ),
      ),
    ),
  );

  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!loaded.isCompleted) {
    if (DateTime.now().isAfter(deadline)) fail('页面加载超时：$pageUrl');
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump();
  }

  final controller = await controllerReady.future;
  final result = await controller.callAsyncJavaScript(
    functionBody: pixivScanFunctionBody,
    arguments: {'id': id},
  );
  expect(result?.error, isNull, reason: '脚本本身不该抛出异常');
  final value = result?.value;
  expect(value, isA<String>());
  return jsonDecode(value as String) as Map<String, dynamic>;
}

/// 带请求记录的本地服务，记下被请求过的作品接口路径。
class _PixivFixtureServer {
  _PixivFixtureServer(this._server);

  final HttpServer _server;
  final apiRequests = <String>[];

  int get port => _server.port;

  Future<void> close({bool force = false}) => _server.close(force: force);
}

/// 本地服务，按 Pixiv 的结构提供：
/// - `/en/artworks/<id>`：作品页。[okId] 和 [errorId] 的作品区里有主图，[gateId] 没有（模拟登录墙）。
/// - `/ajax/illust/<id>` 和 `/ajax/illust/<id>/pages`：作品接口，格式和 Pixiv 一致。
///   [errorId] 的接口返回 error: true。
Future<_PixivFixtureServer> _startPixivFixtureServer({
  required String okId,
  required String gateId,
  required String errorId,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final fixture = _PixivFixtureServer(server);
  server.listen((request) async {
    final response = request.response;
    final path = request.uri.path;
    final origin = 'http://127.0.0.1:${server.port}';
    final pagePath = RegExp(r'^/en/artworks/(\d+)$').firstMatch(path);
    final apiPath = RegExp(r'^/ajax/illust/(\d+)(/pages)?$').firstMatch(path);

    if (pagePath != null) {
      final id = pagePath.group(1)!;
      response.headers.contentType = ContentType.html;
      // 登录墙页面的作品区只有提示文字，没有这件作品的图。
      final image = id == gateId
          ? '<p>Please log in to view this work.</p>'
          : '<img src="/img-master/${id}_p0_master1200.jpg" width="600" height="600">';
      response.write(
        '<!doctype html><html><head><meta charset="utf-8"></head>'
        '<body><main>$image</main></body></html>',
      );
    } else if (apiPath != null) {
      fixture.apiRequests.add(path);
      final id = apiPath.group(1)!;
      final isPages = apiPath.group(2) != null;
      response.headers.contentType = ContentType.json;
      if (id == errorId) {
        response.write(
          jsonEncode({'error': true, 'message': '作品不存在', 'body': <Object?>[]}),
        );
      } else if (isPages) {
        response.write(
          jsonEncode({
            'error': false,
            'message': '',
            'body': [
              {
                'urls': {'original': '$origin/img-original/${id}_p0.jpg'},
                'width': 2508,
                'height': 2508,
              },
              {
                'urls': {'original': '$origin/img-original/${id}_p1.png'},
                'width': 1200,
                'height': 1600,
              },
            ],
          }),
        );
      } else {
        response.write(
          jsonEncode({
            'error': false,
            'message': '',
            'body': {
              'userName': '小牧まりあ',
              'tags': {
                'tags': [
                  {
                    'tag': 'オリジナル',
                    'translation': {'en': 'original'},
                  },
                  {
                    'tag': '女の子',
                    'translation': {'en': 'Girl'},
                  },
                  {'tag': '无译名'},
                ],
              },
            },
          }),
        );
      }
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  });
  return fixture;
}

/// 本地 HTTP 服务：一个网页，两张图片。图片内容和地址都带上 [nonce]，每次运行都不一样。
Future<HttpServer> _startFixtureServer(String nonce) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final response = request.response;
    final path = request.uri.path;
    if (path == '/works/$nonce') {
      response.headers.contentType = ContentType.html;
      response.write(_pageHtml(nonce));
    } else if (path.startsWith('/img/$nonce/')) {
      final name = path.split('/').last;
      response.headers.contentType = ContentType('image', 'svg+xml');
      response.write(_svg('$name-$nonce'));
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  });
  return server;
}

String _pageHtml(String nonce) => '''
<!doctype html>
<html lang="zh">
<head>
  <meta charset="utf-8">
  <meta name="keywords" content="集成测试,本地页面">
</head>
<body>
  <img src="/img/$nonce/a.svg" width="300" height="300" alt="a">
  <img src="/img/$nonce/b.svg" width="300" height="300" alt="b">
</body>
</html>
''';

String _svg(String label) =>
    '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="300">'
    '<rect width="300" height="300" fill="#6750a4"/>'
    '<text x="20" y="160" font-size="40" fill="#ffffff">$label</text>'
    '</svg>';

/// 等待页面上出现 [text]。超时后把当前的提示文字一起报出来，方便判断原因。
Future<void> _waitForText(
  WidgetTester tester,
  String text, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (find.text(text).evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等不到「$text」。页面上的提示：${_snackBarTexts(tester)}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump();
  }
}

String _snackBarTexts(WidgetTester tester) {
  final texts = tester
      .widgetList<Text>(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.byType(Text),
        ),
      )
      .map((text) => text.data ?? '')
      .where((text) => text.isNotEmpty)
      .toList();
  return texts.isEmpty ? '（没有）' : texts.join(' / ');
}
