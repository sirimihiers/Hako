import 'dart:convert';

const maxVisiblePixivWorks = 16;

bool isPixivArtworkSite(Uri uri) =>
    uri.scheme == 'https' &&
    (uri.host == 'www.pixiv.net' || uri.host == 'pixiv.net') &&
    uri.port == 443 &&
    uri.userInfo.isEmpty;

bool isPixivLoginSite(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'accounts.pixiv.net' &&
    uri.port == 443;

enum PixivWorkListStatus { ready, restricted }

typedef VisiblePixivWorks = ({PixivWorkListStatus status, List<String> ids});

final _artworkId = RegExp(r'^[1-9][0-9]{0,17}$');

bool isPickerArtworkId(String id) => _artworkId.hasMatch(id);

/// WebView platforms may supply an object, a JSON string, or a JSON-encoded
/// string. No other serialization or arbitrary object coercion is accepted.
Map<String, dynamic>? decodeBrowserScanObject(Object? value,
    {int max = 2000000}) {
  for (var depth = 0; depth < 2 && value is String; depth++) {
    if (value.length > max) return null;
    try {
      value = jsonDecode(value);
    } on FormatException {
      return null;
    }
  }
  if (value is! Map || value.keys.any((key) => key is! String)) return null;
  return Map<String, dynamic>.from(value);
}

VisiblePixivWorks? parseVisiblePixivWorks(Object? raw, Uri current) {
  final data = decodeBrowserScanObject(raw, max: 12000);
  if (data == null || !isPixivArtworkSite(current)) return null;
  final origin = data['origin'];
  if (origin != current.origin) return null;
  switch (data['status']) {
    case 'restricted':
      return (status: PixivWorkListStatus.restricted, ids: const []);
    case 'ready':
      final works = data['ids'];
      if (works is! List || works.length > maxVisiblePixivWorks) return null;
      final ids = <String>{};
      for (final id in works) {
        if (id is! String || !isPickerArtworkId(id)) return null;
        ids.add(id);
      }
      return (
        status: PixivWorkListStatus.ready,
        ids: ids.toList(growable: false)
      );
    default:
      return null;
  }
}

/// Read only rendered links in the current document, including scrollable
/// content beyond the viewport. No network request, asset
/// enumeration, page text, title, tokens or artwork thumbnails are returned.
const visiblePixivWorksScript = r'''
(() => {
  const origin = location.origin;
  if (origin !== 'https://www.pixiv.net' && origin !== 'https://pixiv.net') {
    return null;
  }
  const blocked = document.querySelectorAll(
    'form[action*="/login"], input[type="password"], #challenge-form, ' +
    '#cf-challenge-running, iframe[src*="challenges.cloudflare.com"]'
  );
  const documentRoot = document.scrollingElement || document.documentElement;
  const hardClip = (overflow) => overflow === 'hidden' || overflow === 'clip';
  const rootStyle = getComputedStyle(documentRoot);
  const docBounds = {
    left: hardClip(rootStyle.overflowX) ? 0 : -scrollX,
    top: hardClip(rootStyle.overflowY) ? 0 : -scrollY,
    right: hardClip(rootStyle.overflowX) ? innerWidth
      : Math.max(innerWidth, documentRoot.scrollWidth) - scrollX,
    bottom: hardClip(rootStyle.overflowY) ? innerHeight
      : Math.max(innerHeight, documentRoot.scrollHeight) - scrollY,
  };
  const scrollable = (overflow) => /^(auto|scroll|overlay)$/.test(overflow);
  const zeroClip = (css) => {
    const clip = css.clip || '';
    const rect = /^rect\(\s*(-?[\d.]+)px[ ,]+(-?[\d.]+)px[ ,]+(-?[\d.]+)px[ ,]+(-?[\d.]+)px\s*\)$/.exec(clip);
    if (rect && (Number(rect[2]) <= Number(rect[4]) ||
                 Number(rect[3]) <= Number(rect[1]))) return true;
    const path = css.clipPath || '';
    return /^(?:circle|ellipse)\(\s*0(?:px|%)?(?:\s|\))/.test(path) ||
        /^inset\(\s*50%\s*(?:round .*|\))/.test(path);
  };
  // For an ordinary nested scroll container, project a box into its reachable
  // viewport before comparing against outer clips. No scrolling is performed.
  const restrict = (start, end, edge, size, overflow, offset, extent) => {
    if (hardClip(overflow)) {
      return [Math.max(start, edge), Math.min(end, edge + size)];
    }
    if (scrollable(overflow) && extent > size) {
      if (end <= edge - offset || start >= edge - offset + extent) return [0, 0];
      return [edge, edge + size];
    }
    return [start, end];
  };
  const renderedBox = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width <= 0 || r.height <= 0) return null;
    if (typeof el.checkVisibility === 'function' &&
        !el.checkVisibility({opacityProperty: true, visibilityProperty: true})) {
      return null;
    }
    let {left, top, right, bottom} = r;
    for (let node = el; node; node = node.parentElement) {
      if (node.hidden || node.getAttribute('aria-hidden') === 'true') return null;
      const css = getComputedStyle(node);
      if (css.display === 'none' || css.visibility !== 'visible' ||
          css.contentVisibility === 'hidden' || Number(css.opacity) === 0 ||
          zeroClip(css)) return null;
      if (node === el || node === documentRoot || node === document.body) continue;
      const clip = hardClip(css.overflowX) || hardClip(css.overflowY);
      const scroll = scrollable(css.overflowX) || scrollable(css.overflowY);
      if (!clip && !scroll) continue;
      const ancestor = node.getBoundingClientRect();
      [left, right] = restrict(left, right, ancestor.left + node.clientLeft,
        node.clientWidth, css.overflowX, node.scrollLeft, node.scrollWidth);
      [top, bottom] = restrict(top, bottom, ancestor.top + node.clientTop,
        node.clientHeight, css.overflowY, node.scrollTop, node.scrollHeight);
      if (right <= left || bottom <= top) return null;
    }
    if (Math.min(right, docBounds.right) <= Math.max(left, docBounds.left) ||
        Math.min(bottom, docBounds.bottom) <= Math.max(top, docBounds.top)) {
      return null;
    }
    return {left, top, right, bottom};
  };
  // A distant sign-in link must not suppress an otherwise browsable page.
  const shown = (el) => {
    const r = renderedBox(el);
    return r && r.right > 0 && r.bottom > 0 && r.left < innerWidth &&
        r.top < innerHeight;
  };
  if (Array.prototype.some.call(blocked, shown)) {
    return {origin, status: 'restricted'};
  }
  const candidates = new Map();
  const anchors = document.querySelectorAll('a[href]');
  for (let i = 0; i < anchors.length && i < 4096; i++) {
    const anchor = anchors[i];
    let url;
    try { url = new URL(anchor.href, location.href); } catch (_) { continue; }
    if (url.origin !== origin || url.username || url.password) continue;
    const artwork = /^\/(?:[a-z]{2}(?:_[a-z]{2})?\/)?artworks\/([1-9][0-9]{0,17})\/?$/
      .exec(url.pathname);
    if (!artwork) continue;
    const boxes = [anchor, ...Array.prototype.slice.call(anchor.children, 0, 6)];
    let distance = Infinity;
    for (const box of boxes) {
      const r = renderedBox(box);
      if (!r) continue;
      distance = Math.min(distance,
        Math.max(0, -r.right, r.left - innerWidth) +
        Math.max(0, -r.bottom, r.top - innerHeight));
      if (distance === 0) break;
    }
    const previous = candidates.get(artwork[1]) ?? Infinity;
    if (distance < previous) candidates.set(artwork[1], distance);
  }
  const ids = [...candidates.entries()]
    .sort((a, b) => a[1] - b[1]).slice(0, 16).map(entry => entry[0]);
  return {origin, status: 'ready', ids};
})()
''';
