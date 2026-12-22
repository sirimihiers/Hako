import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../shared/bounded_http.dart';
import '../../../shared/media_headers.dart';

/// 排行榜的 `format=json` 在移动端 UA 下仍会返回 HTML。
const pixivApiUserAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// Pixiv 请求结果（WebView 通道和 http 回退通道统一成这个结构）。
class PixivHttpResponse {
  const PixivHttpResponse({
    required this.statusCode,
    required this.body,
    this.viaWebView = false,
  });

  final int statusCode;
  final String body;

  /// 是否由内置 WebView 的同源 fetch 取得（用于界面提示和诊断）。
  final bool viaWebView;

  bool get isOk => statusCode >= 200 && statusCode < 300;

  /// 401 只代表登录态失效；403 也可能是风控或需要人工验证。
  bool get isUnauthorized => statusCode == 401;

  bool get isForbidden => statusCode == 403;

  /// 兼容旧调用：两者都需要重新登录/验证。
  bool get isAuthFailure => isUnauthorized || isForbidden;
}

/// 可注入的 WebView 抓取函数：在已登录的 pixiv.net 同源页面里执行 fetch。
typedef PixivWebFetch = Future<PixivHttpResponse> Function(String url);

/// Pixiv 网络通道：
///
/// 1. 真机上优先用 Headless WebView 在 `https://www.pixiv.net/` 里执行
///    `fetch(path, {credentials: 'include'})`，直接复用系统原生网络栈（系统代理、
///    真实 TLS 指纹、完整 Cookie），彻底绕开 Dart HttpClient 的 SNI 握手失败；
/// 2. WebView 不可用或失败时回退到 `http.Client`，配合全局 HttpOverrides 的系统代理，
///    并使用标准浏览器 UA。
class PixivHttpBridge {
  PixivHttpBridge({
    http.Client? client,
    PixivWebFetch? webViewFetch,
    PixivWebFetch? Function()? defaultWebViewFetch,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _webViewFetch = webViewFetch ??
            (client == null ? defaultWebViewFetch?.call() : null);

  final http.Client _client;
  final bool _ownsClient;
  final PixivWebFetch? _webViewFetch;

  /// 当前是否走原生 WebView 通道（用于界面提示和测试断言）。
  bool get usesWebView => _webViewFetch != null;

  static const int _maxBridgeResponseBytes = 16 * 1024 * 1024;

  Future<PixivHttpResponse> get(
    String path, {
    String cookie = '',
    String referer = pixivWebReferer,
    bool Function()? stillNeeded,
    Future<void>? abortTrigger,
  }) async {
    final uri = _resolve(path);
    var externallyAborted = false;
    final localAbort = Completer<void>();
    if (abortTrigger != null) {
      unawaited(abortTrigger.then((_) {
        externallyAborted = true;
        if (!localAbort.isCompleted) localAbort.complete();
      }));
    }
    bool active() => !externallyAborted && (stillNeeded?.call() ?? true);
    if (!active()) throw http.RequestAbortedException(uri);

    final webFetch = _webViewFetch;
    if (webFetch != null) {
      try {
        final pendingWeb =
            webFetch(uri.toString()).timeout(const Duration(seconds: 25));
        unawaited(pendingWeb.then<void>((_) {}, onError: (Object _) {}));
        final result = await Future.any<PixivHttpResponse?>([
          pendingWeb,
          localAbort.future.then<PixivHttpResponse?>((_) => null),
        ]);
        if (result == null || !active()) {
          throw http.RequestAbortedException(uri);
        }
        if (result.isOk || result.isAuthFailure) {
          return PixivHttpResponse(
            statusCode: result.statusCode,
            body: result.body,
            viaWebView: true,
          );
        }
      } on http.RequestAbortedException {
        rethrow;
      } catch (_) {
        // WebView 未挂载、页面没加载出来或平台不支持时，走下面的 http 回退。
      }
    }
    // 取消或外层超时后绝不因迟到的 WebView 失败而启动带 Cookie 的 HTTP 回退请求。
    if (!active()) throw http.RequestAbortedException(uri);

    final request =
        http.AbortableRequest('GET', uri, abortTrigger: localAbort.future)
          ..headers.addAll({
            'Accept': 'application/json',
            'User-Agent': pixivApiUserAgent,
            'Referer': referer,
            if (cookie.trim().isNotEmpty) 'Cookie': cookie.trim(),
          });
    final http.StreamedResponse streamed;
    try {
      streamed = await sendWithTimeout(
        _client,
        request,
        timeout: const Duration(seconds: 25),
      );
    } on TimeoutException {
      if (!localAbort.isCompleted) localAbort.complete();
      if (!active()) throw http.RequestAbortedException(uri);
      rethrow;
    }
    if (!active()) {
      if (!localAbort.isCompleted) localAbort.complete();
      discardHttpResponse(streamed);
      throw http.RequestAbortedException(uri);
    }
    final List<int> bodyBytes;
    try {
      bodyBytes = await readBoundedHttpBytes(
        streamed,
        maxBytes: _maxBridgeResponseBytes,
        chunkTimeout: const Duration(seconds: 25),
        cancelTrigger: localAbort.future,
      );
    } catch (_) {
      if (!localAbort.isCompleted) localAbort.complete();
      if (!active()) throw http.RequestAbortedException(uri);
      rethrow;
    }
    if (!active()) throw http.RequestAbortedException(uri);

    return PixivHttpResponse(
      statusCode: streamed.statusCode,
      body: utf8.decode(bodyBytes),
    );
  }

  Uri _resolve(String path) {
    final parsed = Uri.tryParse(path);
    if (parsed != null && parsed.hasScheme) return parsed;
    final normalized = path.startsWith('/') ? path : '/$path';
    // 用 Uri.parse 而不是 Uri.https(host, path)：后者会把路径里的 `?` 编码掉，
    // 导致 Pixiv 的分页 / 模式查询参数全部丢失。
    return Uri.parse('https://www.pixiv.net$normalized');
  }

  void close() {
    if (_ownsClient) _client.close();
  }

  /// 释放桥接持有的自有客户端；外部注入的 [client] 不会关闭。
  void dispose() => close();
}
