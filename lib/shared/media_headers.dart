/// Pixiv 原站地址，i.pximg.net 的图片必须带它作 Referer，否则 403。
const String pixivWebReferer = 'https://www.pixiv.net/';

/// Hanime1 网页请求使用的浏览器 UA。
const String hakoBrowserUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

const String hakoUserAgent = 'hako/0.1 (personal anime archive)';

bool _isPixivHost(String host) {
  final lower = host.toLowerCase();
  return lower == 'pixiv.net' ||
      lower.endsWith('.pixiv.net') ||
      lower == 'pximg.net' ||
      lower.endsWith('.pximg.net');
}

/// 为图片/视频请求生成请求头：
/// - 用 Hako UA 标识客户端；
/// - Pixiv 的 i.pximg.net 图片自动带 `Referer: https://www.pixiv.net/`；
/// - 其他站点仍用作品页地址作 Referer。
Map<String, String> networkMediaHeaders({
  required String mediaUrl,
  String? pageUrl,
}) {
  final headers = <String, String>{'User-Agent': hakoUserAgent};
  final mediaHost = Uri.tryParse(mediaUrl)?.host ?? '';
  if (_isPixivHost(mediaHost)) {
    headers['Referer'] = pixivWebReferer;
    return headers;
  }
  final page = pageUrl?.trim() ?? '';
  if (page.isNotEmpty) {
    final pageHost = Uri.tryParse(page)?.host ?? '';
    headers['Referer'] = _isPixivHost(pageHost) ? pixivWebReferer : page;
  }
  return headers;
}

/// 普通浏览器网页媒体的最小必要请求头。
///
/// 只发送完成请求所必需的 `Referer`：
/// - Pixiv / pximg 媒体主机或页面主机维持固定主站 Referer；
/// - 私有地址、本地主机、非 http(s) 或无法验证的来源不发送 Referer；
/// - HTTPS 页面请求 HTTP 媒体（协议降级）不发送 Referer；
/// - 同源公开页面只保留路径，去掉查询参数、片段与用户信息；
/// - 跨域公开页面只发送公开 origin（`scheme://host[:port]/`）。
Map<String, String> browserMediaHeaders({
  required String mediaUrl,
  String? pageUrl,
}) {
  final headers = <String, String>{'User-Agent': hakoUserAgent};
  final referer = _browserMediaReferer(mediaUrl, pageUrl);
  if (referer != null) headers['Referer'] = referer;
  return headers;
}

/// 预览图（如 `Image.network` 自动跟随重定向、无法逐跳拦截）的请求头。
///
/// 非 Pixiv 媒体最多只发送公开页面 origin，绝不携带同源页面路径、查询、
/// 片段或私有地址，避免自动重定向把页面路径带到跨域目标。
Map<String, String> browserPreviewHeaders({
  required String mediaUrl,
  String? pageUrl,
}) {
  final headers = <String, String>{'User-Agent': hakoUserAgent};
  final referer = _browserMediaReferer(mediaUrl, pageUrl, previewOnly: true);
  if (referer != null) headers['Referer'] = referer;
  return headers;
}

String? _browserMediaReferer(
  String mediaUrl,
  String? pageUrl, {
  bool previewOnly = false,
}) {
  final media = Uri.tryParse(mediaUrl.trim());
  if (media == null || !_isPublicWebUri(media)) return null;
  if (_isPixivHost(media.host)) return pixivWebReferer;

  final rawPage = pageUrl?.trim() ?? '';
  if (rawPage.isEmpty) return null;
  final page = Uri.tryParse(rawPage);
  if (page == null || !_isPublicWebUri(page)) return null;
  if (_isPixivHost(page.host)) return pixivWebReferer;

  // 降级到明文 HTTP 时不携带页面地址。
  if (page.scheme.toLowerCase() == 'https' &&
      media.scheme.toLowerCase() == 'http') {
    return null;
  }
  if (_sameOrigin(page, media)) {
    return previewOnly ? _publicOrigin(page) : _publicPagePath(page);
  }
  return _publicOrigin(page);
}

bool _isPublicWebUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  return !_isPrivateOrLocalHost(host);
}

bool _isPrivateOrLocalHost(String rawHost) {
  var host = rawHost.toLowerCase();
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.isEmpty) return true;
  if (host == 'localhost' || host.endsWith('.localhost')) return true;
  if (host == 'local' || host.endsWith('.local')) return true;

  final zone = host.indexOf('%');
  if (zone >= 0) host = host.substring(0, zone);
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }

  final ipv4 = _parseIpv4(host);
  if (ipv4 != null) return _isPrivateIpv4(ipv4);
  if (host.contains(':')) return _isPrivateIpv6(host);
  // 纯数字/十六进制或非法 IPv4 形式不当作可验证的公网域名。
  if (RegExp(r'^[0-9.]+$').hasMatch(host)) return true;
  // 单标签主机名（内网短域名）无法验证为公网来源。
  return !host.contains('.');
}

List<int>? _parseIpv4(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return null;
  final values = <int>[];
  for (final part in parts) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(part)) return null;
    if (part.length > 1 && part.startsWith('0')) return null;
    final value = int.parse(part);
    if (value > 255) return null;
    values.add(value);
  }
  return values;
}

bool _isPrivateIpv4(List<int> octets) {
  final a = octets[0];
  final b = octets[1];
  if (a == 0) return true; // 0.0.0.0/8
  if (a == 10) return true; // 10.0.0.0/8
  if (a == 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10
  if (a == 127) return true; // 127.0.0.0/8
  if (a == 169 && b == 254) return true; // 169.254.0.0/16
  if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
  if (a == 192 && b == 168) return true; // 192.168.0.0/16
  if (a == 192 && b == 0 && (octets[2] == 0 || octets[2] == 2)) return true;
  if (a == 198 && (b == 18 || b == 19)) return true; // 198.18.0.0/15
  if (a == 198 && b == 51 && octets[2] == 100) return true;
  if (a == 203 && b == 0 && octets[2] == 113) return true;
  if (a >= 224) return true; // 组播、保留与广播地址
  return false;
}

bool _isPrivateIpv6(String host) {
  final lower = host.toLowerCase();
  if (lower == '::' || lower == '::1') return true;
  if (lower.startsWith('fe8') ||
      lower.startsWith('fe9') ||
      lower.startsWith('fea') ||
      lower.startsWith('feb')) {
    return true; // fe80::/10 链路本地
  }
  if (lower.startsWith('fc') || lower.startsWith('fd')) return true; // fc00::/7
  if (lower.startsWith('ff')) return true; // 组播
  if (lower.startsWith('fec') ||
      lower.startsWith('fed') ||
      lower.startsWith('fee') ||
      lower.startsWith('fef')) {
    return true; // fec0::/10 站点本地
  }
  final mapped = RegExp(r'^::ffff:(\d+\.\d+\.\d+\.\d+)$').firstMatch(lower);
  if (mapped != null) {
    final ipv4 = _parseIpv4(mapped.group(1)!);
    if (ipv4 != null) return _isPrivateIpv4(ipv4);
  }
  if (lower.startsWith('::ffff:')) {
    final hex = lower.substring('::ffff:'.length).split(':');
    if (hex.length == 2) {
      final hi = int.tryParse(hex[0], radix: 16);
      final lo = int.tryParse(hex[1], radix: 16);
      if (hi != null && lo != null) {
        return _isPrivateIpv4([
          (hi >> 8) & 0xff,
          hi & 0xff,
          (lo >> 8) & 0xff,
          lo & 0xff,
        ]);
      }
    }
  }
  return false;
}

bool _sameOrigin(Uri a, Uri b) {
  return a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      _effectivePort(a) == _effectivePort(b);
}

int _effectivePort(Uri uri) {
  if (uri.hasPort) return uri.port;
  return uri.scheme.toLowerCase() == 'https' ? 443 : 80;
}

String _publicOrigin(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final hostPart = host.contains(':') ? '[$host]' : host;
  final port = _effectivePort(uri);
  final defaultPort = scheme == 'https' ? 443 : 80;
  final portPart = port == defaultPort ? '' : ':$port';
  return '$scheme://$hostPart$portPart/';
}

String _publicPagePath(Uri page) {
  final origin = _publicOrigin(page);
  final path = page.path;
  if (path.isEmpty || path == '/') return origin;
  return path.startsWith('/') ? '$origin${path.substring(1)}' : '$origin$path';
}
