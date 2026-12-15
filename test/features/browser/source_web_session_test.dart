import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/source_web_session.dart';
import 'package:hako/features/discover/sources_store.dart';

void main() {
  test('Pixiv 会话按准确域和路径清理，保留其他来源的 Cookie', () async {
    final cookies = _CookieStore([
      Cookie(name: 'session', domain: '.pixiv.net', path: '/'),
      Cookie(name: 'login', domain: 'accounts.pixiv.net', path: '/login'),
      Cookie(name: 'touch', domain: '.touch.pixiv.net', path: '/'),
      Cookie(name: 'cdn', domain: 'i.pximg.net', path: '/'),
      Cookie(name: 'session', domain: '.x.com', path: '/'),
      Cookie(name: 'unrelated', domain: 'notpixiv.net', path: '/'),
    ]);
    final result = await clearSourceWebSession(SourceSessionSite.pixiv,
        cookieManager: CookieManager.fromPlatform(cookies));
    expect(result, isTrue);
    expect(cookies.cookies.map((cookie) => cookie.domain),
        ['.x.com', 'notpixiv.net']);
    expect(cookies.removals, [
      ('session', '.pixiv.net', '/'),
      ('login', 'accounts.pixiv.net', '/login'),
      ('touch', '.touch.pixiv.net', '/'),
      ('cdn', 'i.pximg.net', '/'),
    ]);
  });

  test('X 会话仍残留时报告失败', () async {
    final cookies = _CookieStore([
      Cookie(name: 'session', domain: '.x.com', path: '/'),
      Cookie(name: 'session', domain: '.twitter.com', path: '/'),
      Cookie(name: 'session', domain: '.pixiv.net', path: '/'),
    ], retainDomain: '.twitter.com');
    final result = await clearSourceWebSession(SourceSessionSite.x,
        cookieManager: CookieManager.fromPlatform(cookies));
    expect(result, isFalse);
    expect(cookies.cookies.map((cookie) => cookie.domain),
        ['.twitter.com', '.pixiv.net']);
  });
}

class _CookieStore extends PlatformCookieManager {
  _CookieStore(this.cookies, {this.retainDomain})
      : super.implementation(const PlatformCookieManagerCreationParams());

  final List<Cookie> cookies;
  final String? retainDomain;
  final removals = <(String, String?, String)>[];

  @override
  Future<List<Cookie>> getCookies({
    required WebUri url,
    PlatformInAppWebViewController? iosBelow11WebViewController,
    PlatformInAppWebViewController? webViewController,
  }) async =>
      List.of(cookies);

  @override
  Future<bool> deleteCookie({
    required WebUri url,
    required String name,
    String path = '/',
    String? domain,
    PlatformInAppWebViewController? iosBelow11WebViewController,
    PlatformInAppWebViewController? webViewController,
  }) async {
    removals.add((name, domain, path));
    if (domain != retainDomain) {
      cookies.removeWhere((cookie) =>
          cookie.name == name &&
          cookie.domain == domain &&
          cookie.path == path);
    }
    return true;
  }
}
