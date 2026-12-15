import 'dart:convert';

import 'package:http/http.dart' as http;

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

  Future<PixivHttpResponse> get(
    String path, {
    String cookie = '',
    String referer = pixivWebReferer,
  }) async {
    final uri = _resolve(path);
    final webFetch = _webViewFetch;
    if (webFetch != null) {
      try {
        final result =
            await webFetch(uri.toString()).timeout(const Duration(seconds: 25));
        if (result.isOk || result.isAuthFailure) {
          return PixivHttpResponse(
            statusCode: result.statusCode,
            body: result.body,
            viaWebView: true,
          );
        }
      } catch (_) {
        // WebView 未挂载、页面没加载出来或平台不支持时，走下面的 http 回退。
      }
    }

    final response = await _client.get(
      uri,
      headers: {
        'Accept': 'application/json',
        'User-Agent': pixivApiUserAgent,
        'Referer': referer,
        if (cookie.trim().isNotEmpty) 'Cookie': cookie.trim(),
      },
    ).timeout(const Duration(seconds: 25));

    return PixivHttpResponse(
      statusCode: response.statusCode,
      body: utf8.decode(response.bodyBytes),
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
}
