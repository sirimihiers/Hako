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
