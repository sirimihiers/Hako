import '../discover/data/content_rules.dart';

/// 在网页里执行的脚本，返回 JSON 字符串：标签、图片候选和视频候选。
///
/// - 标签：meta keywords、article:tag 和 rel="tag" 链接
/// - 图片：img 的全部懒加载属性、srcset 里最大的一张、picture > source[srcset]、
///   内联与样式表里的 background-image，以及 og:image
/// - 视频：video / source 元素、og:video 元标签，以及直指 mp4/webm/m3u8 的链接
/// - 开放 shadowRoot 会递归遍历，覆盖动态挂载的组件
const scanPageScript = r'''
(() => {
  const tags = new Set();
  const addTag = (value) => {
    const text = String(value || '').trim();
    if (text) tags.add(text);
  };
  document
    .querySelectorAll('meta[name="keywords"], meta[property="article:tag"]')
    .forEach((meta) => String(meta.content || '').split(/[,，、]/).forEach((t) => addTag(t)));
  document.querySelectorAll('[rel~="tag"]').forEach((el) => addTag(el.textContent));

  const images = [];
  const seenImages = new Set();
  const addImage = (src, width, height) => {
    const text = String(src || '').trim();
    if (!text || seenImages.has(text)) return;
    seenImages.add(text);
    images.push({ src: text, width: width || 0, height: height || 0 });
  };

  const videos = [];
  const seenVideos = new Set();
  const addVideo = (src, poster, width, height) => {
    const text = String(src || '').trim();
    if (!text || seenVideos.has(text)) return;
    seenVideos.add(text);
    videos.push({ src: text, poster: poster || '', width: width || 0, height: height || 0 });
  };

  // srcset 里挑最大的一张：优先按宽度描述符，其次按倍图。
  const bestOfSrcset = (value) => {
    if (!value) return null;
    let best = null;
    let bestScore = -1;
    String(value).split(',').forEach((part) => {
      const pieces = part.trim().split(/\s+/);
      const url = pieces[0];
      if (!url) return;
      const descriptor = (pieces[1] || '').toLowerCase();
      let score = 1;
      let width = 0;
      const widthMatch = /^(\d+)w$/.exec(descriptor);
      const densityMatch = /^(\d+(?:\.\d+)?)x$/.exec(descriptor);
      if (widthMatch) {
        width = Number(widthMatch[1]);
        score = width;
      } else if (densityMatch) {
        score = Number(densityMatch[1]) * 10000;
      }
      if (score > bestScore) {
        bestScore = score;
        best = { src: url, width: width };
      }
    });
    return best;
  };

  const cssUrl = (value) => {
    const match = /url\(\s*['"]?([^'")]+)['"]?\s*\)/i.exec(String(value || ''));
    if (!match) return null;
    const url = match[1].trim();
    return /^https?:\/\//i.test(url) ? url : null;
  };

  const sizeOf = (el) => [
    el.naturalWidth || el.clientWidth || 0,
    el.naturalHeight || el.clientHeight || 0,
  ];

  const collectImage = (el) => {
    const [width, height] = sizeOf(el);
    const current = el.currentSrc || el.getAttribute('src') || '';
    if (current) addImage(current, width, height);
    ['data-src', 'data-original', 'data-lazy-src', 'data-lazy', 'data-url'].forEach((name) => {
      const value = el.getAttribute(name);
      if (value) addImage(value, width, height);
    });
    const best = bestOfSrcset(el.getAttribute('data-srcset') || el.getAttribute('srcset'));
    if (best) addImage(best.src, best.width || width, height);
  };

  const collectSource = (el) => {
    const best = bestOfSrcset(el.getAttribute('srcset') || el.getAttribute('data-srcset'));
    if (best) addImage(best.src, best.width, 0);
    const direct = el.getAttribute('src');
    if (direct && /\.(mp4|webm|m3u8|mov|m4v)(\?.*)?$/i.test(direct)) {
      addVideo(direct, '', 0, 0);
    }
  };

  const collectVideo = (el) => {
    const poster = el.poster || '';
    const width = el.videoWidth || 0;
    const height = el.videoHeight || 0;
    const direct = el.currentSrc || el.getAttribute('src') || '';
    if (direct) addVideo(direct, poster, width, height);
    el.querySelectorAll('source').forEach((source) => {
      const src = source.src || source.getAttribute('src') || '';
      if (src) addVideo(src, poster, width, height);
    });
  };

  const collectBackground = (el) => {
    let style;
    try {
      style = window.getComputedStyle(el);
    } catch (_) {
      return;
    }
    if (!style || !/url\(/i.test(style.backgroundImage || '')) return;
    const url = cssUrl(style.backgroundImage);
    if (!url) return;
    const [width, height] = sizeOf(el);
    addImage(url, width, height);
  };

  // 遍历文档与开放 shadowRoot；动态组件常用后者挂懒加载图片。
  const walk = (root) => {
    Array.from(root.querySelectorAll('*')).forEach((el) => {
      const name = el.tagName.toUpperCase();
      if (name === 'IMG') collectImage(el);
      else if (name === 'SOURCE') collectSource(el);
      else if (name === 'VIDEO') collectVideo(el);
      collectBackground(el);
      if (el.shadowRoot) walk(el.shadowRoot);
    });
  };
  walk(document);

  const og = document.querySelector('meta[property="og:image"]');
  if (og && og.content) addImage(og.content, 0, 0);

  document
    .querySelectorAll('meta[property="og:video"], meta[property="og:video:url"], meta[property="og:video:secure_url"]')
    .forEach((meta) => {
      if (meta.content) addVideo(meta.content, og ? og.content : '', 0, 0);
    });
  document.querySelectorAll('a[href]').forEach((a) => {
    const href = a.href || '';
    if (/\.(mp4|webm|m3u8|mov|m4v)(\?.*)?$/i.test(href)) {
      addVideo(href, og ? og.content : '', 0, 0);
    }
  });

  return JSON.stringify({ tags: Array.from(tags), images: images, videos: videos });
})()
''';

/// 页面上的一张图片候选。宽或高为 0、缺失时表示尺寸未知。
class ImageCandidate {
  const ImageCandidate({required this.url, this.width, this.height});

  final Uri url;
  final int? width;
  final int? height;
}

/// 页面上的一条视频候选（支持直链 mp4/webm 和 HLS m3u8）。
class VideoCandidate {
  const VideoCandidate({
    required this.url,
    this.posterUrl,
    this.width,
    this.height,
  });

  final Uri url;
  final Uri? posterUrl;
  final int? width;
  final int? height;
}

/// 一次扫描的结果。
class PageScan {
  const PageScan({
    required this.pageUrl,
    required this.tags,
    required this.images,
    this.videos = const [],
    this.authorName,
  });

  final Uri pageUrl;

  /// 页面标签，已去掉空白，并且忽略大小写重复。
  final List<String> tags;
  final List<ImageCandidate> images;
  final List<VideoCandidate> videos;

  /// 作者名。通用扫描读不到，只有 Pixiv 这类专门适配的页面才有。
  final String? authorName;

  /// 解析 [scanPageScript] 返回的 JSON 对象。格式不对的字段直接忽略。
  /// Pixiv 的专用脚本多返回一个 author 字段。
  factory PageScan.fromJson(Map<String, Object?> json, {required Uri pageUrl}) {
    final tags = <String>[];
    final seenTags = <String>{};
    for (final raw in _listOf(json['tags'])) {
      if (raw is! String) continue;
      final tag = raw.trim();
      if (tag.isEmpty) continue;
      if (!seenTags.add(ContentRules.normalizeTag(tag))) continue;
      tags.add(tag);
    }

    final images = <ImageCandidate>[];
    final seenUrls = <String>{};
    for (final raw in _listOf(json['images'])) {
      if (raw is! Map) continue;
      final src = raw['src'];
      if (src is! String) continue;
      final url = _httpUrl(src, base: pageUrl);
      if (url == null || !seenUrls.add(url.toString())) continue;
      images.add(
        ImageCandidate(
          url: url,
          width: _positiveInt(raw['width']),
          height: _positiveInt(raw['height']),
        ),
      );
    }

    final videos = <VideoCandidate>[];
    final seenVideoUrls = <String>{};
    for (final raw in _listOf(json['videos'])) {
      if (raw is! Map) continue;
      final src = raw['src'];
      if (src is! String) continue;
      final url = _httpUrl(src, base: pageUrl);
      if (url == null || !seenVideoUrls.add(url.toString())) continue;
      final posterRaw = raw['poster'];
      final posterUrl =
          posterRaw is String ? _httpUrl(posterRaw, base: pageUrl) : null;
      videos.add(
        VideoCandidate(
          url: url,
          posterUrl: posterUrl,
          width: _positiveInt(raw['width']),
          height: _positiveInt(raw['height']),
        ),
      );
    }

    final author = json['author'];
    final authorName = author is String && author.trim().isNotEmpty
        ? author.trim()
        : null;

    return PageScan(
      pageUrl: pageUrl,
      tags: tags,
      images: images,
      videos: videos,
      authorName: authorName,
    );
  }
}

List<Object?> _listOf(Object? value) {
  return value is List ? value.cast<Object?>() : const <Object?>[];
}

/// 只接受 http 和 https 地址；data:、blob:、javascript: 等一律丢弃。
Uri? _httpUrl(String raw, {required Uri base}) {
  final parsed = Uri.tryParse(raw.trim());
  if (parsed == null) return null;
  final resolved = base.resolveUri(parsed);
  if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
  if (resolved.host.isEmpty) return null;
  return resolved;
}

int? _positiveInt(Object? value) {
  if (value is! num || value <= 0) return null;
  return value.toInt();
}
