// Pixiv 作品页的专用读取逻辑。
//
// Pixiv 作品页不一定提供 meta keywords 和 rel="tag"，多页作品也可能只渲染第一页，
// 通用的 scanPageScript 读不到标签，也拿不到全部页面。
// 所以在作品页里改为调用 Pixiv 自己的作品接口：同源请求，带着页面的登录状态，
// 一次拿到标签、作者和每一页的原图地址。

/// 从网址里取出 Pixiv 作品 id。不是 Pixiv 作品页时返回 null。
///
/// 支持带语言前缀的地址，例如 /en/artworks/123、/zh_tw/artworks/123。
String? pixivArtworkId(Uri url) {
  if (url.host != 'www.pixiv.net' && url.host != 'pixiv.net') return null;
  final match = _artworkPath.firstMatch(url.path);
  return match?.group(1);
}

final _artworkPath = RegExp(r'^/(?:[a-z]{2}(?:_[a-z]{2})?/)?artworks/(\d+)/?$');

/// 交给 callAsyncJavaScript 的函数体，参数 id 是作品 id。返回 JSON 字符串。
///
/// 返回的格式和 `scanPageScript` 一致（tags、images），另外多一个 author：
/// - 只在当前网页确实渲染了匹配作品 ID 的 Pixiv 图片后读取同源资料。
///   图片未显示不等于需要登录，短暂等待后返回 artwork_not_visible。
/// - 读取失败时返回一个通用错误码，不向 Flutter 返回站点详情。
/// 标签同时收 Pixiv 的原文和英文译名，黑名单两种写法都能匹配。
const pixivScanFunctionBody = r'''
try {
  const origin = location.origin;
  const path = location.pathname;
  const current = /^\/(?:[a-z]{2}(?:_[a-z]{2})?\/)?artworks\/(\d+)\/?$/.exec(path);
  if ((origin !== 'https://www.pixiv.net' && origin !== 'https://pixiv.net') ||
      !current || current[1] !== id) {
    return JSON.stringify({ error: 'wrong_document' });
  }
  const samePage = () => location.origin === origin && location.pathname === path;
  const fileName = new RegExp('^' + id + '_p0(?:_[a-z0-9]+)*\\.(?:jpe?g|png|gif|webp|avif)$', 'i');
  const hasVisibleArtwork = () => Array.from(document.images).some((image) => {
    if (!image.complete || image.naturalWidth <= 1 || !image.getClientRects().length ||
        getComputedStyle(image).visibility !== 'visible') return false;
    try {
      const source = new URL(image.currentSrc || image.src);
      return source.origin === 'https://i.pximg.net' &&
          fileName.test(source.pathname.split('/').pop());
    } catch (_) { return false; }
  });
  // On mobile the work image can be outside <main> and its actual URL can be
  // carried by srcset. Wait briefly for normal page rendering, not for login.
  for (let i = 0; i < 8 && samePage() && !hasVisibleArtwork(); i++) {
    await new Promise((resolve) => setTimeout(resolve, 180));
  }
  if (!samePage()) return JSON.stringify({ error: 'wrong_document' });
  if (!hasVisibleArtwork()) {
    return JSON.stringify({ error: 'artwork_not_visible' });
  }
  const read = async (endpoint) => {
    if (!samePage()) throw new Error('wrong_document');
    const response = await fetch(endpoint, { credentials: 'include' });
    if (!response.ok) {
      const status = response.status;
      throw new Error([401, 403, 429].includes(status) ? 'http_' + status : 'request_failed');
    }
    const json = await response.json();
    if (json.error) throw new Error('request_failed');
    return json.body;
  };
  const detail = await read('/ajax/illust/' + id);
  const pages = await read('/ajax/illust/' + id + '/pages');
  if (!samePage()) return JSON.stringify({ error: 'wrong_document' });
  const tags = [];
  ((detail.tags || {}).tags || []).forEach((item) => {
    tags.push(item.tag);
    if (item.translation && item.translation.en) tags.push(item.translation.en);
  });
  const images = pages.map((page) => ({
    src: page.urls.original,
    width: page.width,
    height: page.height,
  }));
  return JSON.stringify({ tags: tags, images: images, author: detail.userName });
} catch (error) {
  const known = ['wrong_document', 'http_401', 'http_403', 'http_429'];
  return JSON.stringify({
    error: known.includes(error?.message) ? error.message : 'request_failed',
  });
}
''';
