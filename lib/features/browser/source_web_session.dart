import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../discover/data/pixiv_session_check.dart';
import '../discover/sources_store.dart' show SourceSessionSite;

const xLoginUrl = 'https://x.com/i/flow/login';

/// 清除内置浏览器中登录所用的 Cookie，限定在对应站点的域名范围内。
Future<bool> clearSourceWebSession(
  SourceSessionSite site, {
  CookieManager? cookieManager,
}) async {
  final manager = cookieManager ?? CookieManager.instance();
  final (domains, locations) = switch (site) {
    SourceSessionSite.pixiv => (
        ['pixiv.net', 'pximg.net'],
        [
          'https://www.pixiv.net/',
          'https://accounts.pixiv.net/',
          'https://touch.pixiv.net/',
          // 绘图 CDN 的 Cookie 也要一起清掉，否则下载/缩略图仍带着旧会话。
          'https://i.pximg.net/',
          pixivLoginUrl,
        ],
      ),
    SourceSessionSite.x => (
        ['x.com', 'twitter.com'],
        ['https://x.com/', 'https://twitter.com/', xLoginUrl],
      ),
  };

  String normalize(String domain) =>
      domain.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
  bool belongsToSite(Cookie cookie) {
    final domain = cookie.domain;
    if (domain == null) return true; // 旧版 Android 仅返回指定 URL 的 Cookie。
    final name = normalize(domain);
    return domains.any((base) => name == base || name.endsWith('.$base'));
  }

  var cleared = true;
  for (final location in locations) {
    final url = WebUri(location);
    final root = domains
        .firstWhere((base) => url.host == base || url.host.endsWith('.$base'));
    final cookies = await manager.getCookies(url: url);
    for (final cookie in cookies.where(belongsToSite)) {
      final domain = cookie.domain;
      final path = cookie.path;
      if (domain != null && path != null) {
        final removed = await manager.deleteCookie(
            url: url, name: cookie.name, domain: domain, path: path);
        cleared = cleared && removed;
      } else {
        // 旧版 Android 缺少范围元数据，尝试当前主机及所属站点的路径。
        final paths = ['/'];
        var prefix = '';
        for (final segment
            in url.pathSegments.where((part) => part.isNotEmpty)) {
          prefix = '$prefix/$segment';
          paths.add(prefix);
        }
        for (final path in paths) {
          for (final domain in {null, url.host, root}) {
            await manager.deleteCookie(
                url: url, name: cookie.name, domain: domain, path: path);
          }
        }
      }
    }
  }

  for (final location in locations) {
    final remaining = await manager.getCookies(url: WebUri(location));
    if (remaining.any(belongsToSite)) return false;
  }
  return cleared;
}
