import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../shared/webview_cookie_reset.dart';
import 'pixiv_http_bridge.dart';

const _pixivHome = 'https://www.pixiv.net/';

/// 只有落在 www.pixiv.net 上才能做同源 fetch；登录站、touch 站和图片站都不行。
const _pixivFetchOrigin = 'www.pixiv.net';

/// JS 侧发现当前文档不在 [pixivHome] 源上时返回的伪状态码。
const _originMismatchStatus = -1;

bool get _isFlutterTest => Platform.environment['FLUTTER_TEST'] == 'true';

bool get _supportsHeadlessWebView {
  if (_isFlutterTest) return false;
  return Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows;
}

/// 默认真机可用的 WebView 抓取器；单元测试、Web 和 Linux 返回 null，
/// 让 [PixivHttpBridge] 直接走 http 回退。
PixivWebFetch? defaultPixivWebFetch() =>
    _supportsHeadlessWebView ? PixivWebViewSession.instance.fetch : null;

/// 常驻的 Headless WebView 会话：停在 `https://www.pixiv.net/`，
/// 用同源 `fetch(..., {credentials: 'include'})` 复用 WebView 的登录态、
/// 系统代理和真实浏览器 TLS 指纹。
class PixivWebViewSession {
  PixivWebViewSession._();

  static final PixivWebViewSession instance = PixivWebViewSession._();

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _controller;
  bool _ready = false;
  Future<void>? _starting;

  Future<void> _ensureReady() async {
    if (_ready && _controller != null) return;
    final pending = _starting;
    if (pending != null) {
      await pending;
      return;
    }

    final completer = Completer<void>();
    final future = completer.future;
    _starting = future;
    late final HeadlessInAppWebView headless;
    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(_pixivHome)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: pixivApiUserAgent,
        useShouldOverrideUrlLoading: false,
        isInspectable: false,
      ),
      onWebViewCreated: (controller) {
        if (identical(_headless, headless)) _controller = controller;
      },
      onLoadStop: (controller, url) {
        // 登录页、accounts 站和图片站加载完都不代表首页可同源 fetch，
        // 在此判定就绪会让后续 fetch 跨源失败。
        final host = url?.host.toLowerCase() ?? '';
        if (identical(_headless, headless) &&
            host == _pixivFetchOrigin &&
            !completer.isCompleted) {
          _ready = true;
          completer.complete();
        }
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame == true && !completer.isCompleted) {
          completer.completeError(
            StateError('加载 Pixiv 首页失败：${error.description}'),
          );
        }
      },
    );
    _headless = headless;

    headless.run().catchError((Object error, StackTrace stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    });

    try {
      await future.timeout(const Duration(seconds: 25));
    } catch (_) {
      if (identical(_headless, headless)) await dispose();
      rethrow;
    }
  }

  Future<PixivHttpResponse> fetch(String url) async {
    if (WebViewCookieReset.inProgress) throw StateError('正在清除 WebView Cookie');
    await _ensureReady();
    if (WebViewCookieReset.inProgress) throw StateError('正在清除 WebView Cookie');
    final controller = _controller;
    if (controller == null) {
      throw StateError('Headless WebView 尚未就绪');
    }

    final CallAsyncJavaScriptResult? result;
    try {
      result = await controller.callAsyncJavaScript(
        functionBody: pixivFetchFunctionBody,
        arguments: {'target': url},
      );
    } catch (_) {
      await _disposeIfCurrent(controller);
      rethrow;
    }
    if (!identical(_controller, controller) || WebViewCookieReset.inProgress) {
      throw StateError('WebView 会话已重置');
    }
    if (result?.error != null) {
      await _disposeIfCurrent(controller);
      throw StateError('Pixiv WebView 请求失败：${result!.error}');
    }
    final raw = result?.value;
    if (raw is! String) {
      await _disposeIfCurrent(controller);
      throw StateError('Pixiv WebView 返回格式异常');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      await _disposeIfCurrent(controller);
      throw StateError('Pixiv WebView 返回格式异常');
    }
    final status = decoded['status'];
    final statusCode = status is int ? status : int.tryParse('$status') ?? 0;
    if (statusCode == 0) {
      // 网络中断或 WebView 渲染进程被系统回收时重建会话，避免后续一直卡死。
      await _disposeIfCurrent(controller);
    } else if (statusCode == _originMismatchStatus) {
      // 页面被跳到登录站或子域后同源 fetch 会被浏览器拒绝：丢弃会话重建，
      // 并向上抛错让 [PixivHttpBridge] 选择回退通道。
      await _disposeIfCurrent(controller);
      throw StateError('Pixiv WebView 当前文档不在绘图站源上');
    }
    return PixivHttpResponse(
      statusCode: statusCode,
      body: decoded['body']?.toString() ?? '',
      viaWebView: true,
    );
  }

  Future<void> _disposeIfCurrent(InAppWebViewController controller) async {
    if (identical(_controller, controller)) await dispose();
  }

  Future<void> dispose() async {
    _ready = false;
    _controller = null;
    _starting = null;
    final headless = _headless;
    _headless = null;
    await headless?.dispose();
  }
}

/// 在 WebView 里执行的同源 fetch；不是 www.pixiv.net 源时返回 -1 让 Dart 侧重建。
const pixivFetchFunctionBody = r'''
try {
  if (window.location.origin !== 'https://www.pixiv.net') {
    return JSON.stringify({ status: -1, body: 'origin_mismatch' });
  }
  const response = await fetch(target, {
    credentials: 'include',
    headers: { 'Accept': 'application/json' },
    referrer: 'https://www.pixiv.net/',
  });
  const body = await response.text();
  return JSON.stringify({ status: response.status, body: body });
} catch (error) {
  return JSON.stringify({ status: 0, body: String(error) });
}
''';
