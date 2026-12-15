import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../../video/hanime_video_stream.dart';
import '../model/feed_item.dart';
import 'content_rules.dart';
import 'hanime_feed_failure.dart';

const hanimeHost = 'hanime1.me';
final _idPattern = RegExp(r'^[1-9][0-9]{0,17}$');

bool isHanimeId(String id) => _idPattern.hasMatch(id);

Uri hanimeWatchUri(String id) => Uri.https(hanimeHost, '/watch', {'v': id});

String? hanimeVideoId(Uri? uri) {
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != hanimeHost ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.path != '/watch') {
    return null;
  }
  final ids = uri.queryParametersAll['v'];
  return ids != null && ids.length == 1 && isHanimeId(ids.single)
      ? ids.single
      : null;
}

Uri? _resolve(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final url = Uri.tryParse(value.trim());
  return url == null ? null : Uri.https(hanimeHost).resolveUri(url);
}

/// 站方播放器使用的媒体域名；只放行这两个域及其子域。
bool _isHanimeMediaHost(String host) =>
    host == hanimeHost ||
    host.endsWith('.$hanimeHost') ||
    host == 'vdownload.hembed.com' ||
    host.endsWith('.vdownload.hembed.com');

/// 480p 起播最快，720p 次之；未知清晰度放最后。
int _streamRank(int? size) => switch (size) {
      480 => 0,
      720 => 1,
      1080 => 2,
      2160 => 3,
      _ => 4,
    };

const _challengeSelector =
    '#challenge-form, #cf-challenge-running, .cf-turnstile';
const _tagSelector = '.video-tags-wrapper .single-video-tag a';
const _genreSelector =
    '.video-description-panel a[href*="genre"], .video-details a[href*="genre"], '
    '#video-detail a[href*="genre"]';
const _genreLinkSelector = 'a[href*="genre"]';
const _artistSelector = '#video-artist-name';
const _canonicalSelector = 'link[rel="canonical"]';

Document _document(String body) {
  final doc = html.parse(body);
  if (doc.querySelector(_challengeSelector) != null ||
      doc
              .querySelector('title')
              ?.text
              .toLowerCase()
              .contains('just a moment') ==
          true) {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.accessDenied);
  }
  return doc;
}

typedef HanimeIndex = ({List<String> ids, bool more});

HanimeIndex parseHanimeIndex(String body, int page) {
  final doc = _document(body);
  const containers =
      '.content-padding-new, .content-padding, .home-rows-videos-wrapper';
  if (doc.querySelector(containers) == null) {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
  }
  final ids = <String>{};
  final cards = doc.querySelectorAll(
    '.content-padding-new .horizontal-card, .content-padding .horizontal-card, '
    '.home-rows-videos-wrapper > *',
  );
  for (final card in cards) {
    final href = card.querySelector('a[href*="watch?"]')?.attributes['href'] ??
        card.attributes['data-href'] ??
        card.attributes['href'];
    final id = hanimeVideoId(_resolve(href));
    if (id != null) ids.add(id);
  }
  final more =
      doc.querySelectorAll('ul.pagination a.page-link, a[rel="next"]').any((a) {
    final url = _resolve(a.attributes['href']);
    final number = int.tryParse(url?.queryParameters['page'] ?? a.text.trim());
    return number != null && number > page;
  });
  return (ids: ids.toList(), more: more && ids.isNotEmpty);
}

/// 搜索页上的一张卡片。标签仍然只能从 watch 页拿到，这里只保留轻量元数据。
typedef HanimeCard = ({
  String id,
  String? title,
  String? thumbnailUrl,
  String? authorName,
});

typedef HanimeCardPage = ({List<HanimeCard> cards, bool more});

/// 解析搜索页的卡片列表；只保留本站 watch 链接，自动过滤赞助卡和重复项。
HanimeCardPage parseHanimeCards(String body, int page) {
  final doc = _document(body);
  const containers =
      '.content-padding-new, .content-padding, .home-rows-videos-wrapper';
  if (doc.querySelector(containers) == null) {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
  }
  final seen = <String>{};
  final cards = <HanimeCard>[];
  final nodes = doc.querySelectorAll(
    '.content-padding-new .horizontal-card, .content-padding .horizontal-card, '
    '.home-rows-videos-wrapper > *',
  );
  for (final node in nodes) {
    final href = node.querySelector('a[href*="watch?"]')?.attributes['href'] ??
        node.attributes['data-href'] ??
        node.attributes['href'];
    final id = hanimeVideoId(_resolve(href));
    if (id == null || !seen.add(id)) continue;
    String? clean(String? value) {
      final text = value?.trim();
      return text == null || text.isEmpty ? null : text;
    }

    cards.add((
      id: id,
      title: clean(node.querySelector('.title')?.text),
      thumbnailUrl:
          clean(node.querySelector('img.main-thumb')?.attributes['src']),
      authorName: clean(node.querySelector('.subtitle a')?.text),
    ));
  }
  final more =
      doc.querySelectorAll('ul.pagination a.page-link, a[rel="next"]').any((a) {
    final url = _resolve(a.attributes['href']);
    final number = int.tryParse(url?.queryParameters['page'] ?? a.text.trim());
    return number != null && number > page;
  });
  if (cards.isEmpty && nodes.isNotEmpty) {
    // A recognized container with unreadable cards is not proof of no matches.
    throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
  }
  return (cards: cards, more: more);
}

const _animated = {
  '裏番',
  '里番',
  '泡麵番',
  '泡面番',
  'motion anime',
  '3dcg',
  '2d動畫',
  '2d动画',
  'mmd',
  '2.5d',
};

// Hanime1 标签区内的投票/添加按钮会附带 Material Icon 文本，不能当作作品标签。
const _ignoredIconTagTokens = {
  'add',
  'remove',
  'add_circle',
  'remove_circle',
  'close',
  'check',
  'edit',
  'more_horiz',
  'more_vert',
};

// 站内繁简中文别名也必须经过永久规则，不将统计数字视为标签。
const _excluded = {
  '正太',
  '蘿莉',
  '萝莉',
  '幼女',
  '幼男',
  '幼童',
  '兒童',
  '儿童',
  '未成年人',
  '未滿18歲',
  '未满18岁',
  '開大車',
  '开大车',
  '攝影',
  '摄影',
  '實寫',
  '实写',
  '真人版',
  '寫真',
  '写眞',
  '角色扮演',
};

bool _isBlockedHanimeToken(String tag) {
  final normalized = ContentRules.normalizeTag(tag);
  return _excluded.contains(normalized) || ContentRules.isBlockedTag(normalized);
}

bool eligibleHanimeTags(Iterable<String> tags) {
  final normalized = tags.map(ContentRules.normalizeTag).toSet();
  return normalized.any(_animated.contains) &&
      normalized.any((tag) => tag.isNotEmpty && !_animated.contains(tag)) &&
      !normalized.any(_isBlockedHanimeToken);
}

typedef HanimeDetail = ({FeedItem item, List<Uri> streams});
typedef _TagLink = ({String? href, String text});

String _genreName(_TagLink link) =>
    (_resolve(link.href)?.queryParameters['genre'] ?? link.text).trim();

// The mixed 2.5D taxonomy exception requires explicit same-site category
// links, not link text, metadata/title, or freeform tags.
String? _explicitSiteGenre(_TagLink link) {
  final uri = _resolve(link.href);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != hanimeHost ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      uri.path != '/search') {
    return null;
  }
  final values = uri.queryParametersAll['genre'];
  return values?.length == 1 ? values!.single.trim().toLowerCase() : null;
}

List<String>? _parseTags(Iterable<_TagLink> links, Iterable<_TagLink> genres) {
  final tags = <String>{};
  for (final link in links) {
    final params = _resolve(link.href)?.queryParametersAll;
    final text = link.text.replaceFirst(RegExp(r'\s*\(\d+\)\s*$'), '').trim();
    for (final tag in [...?params?['tags[]'], ...?params?['tag'], text]) {
      final clean = tag.trim().replaceFirst(RegExp(r'^#+'), '').trim();
      if (clean.isEmpty ||
          int.tryParse(clean) != null ||
          _ignoredIconTagTokens.contains(clean.toLowerCase())) {
        continue;
      }
      tags.add(clean);
    }
  }
  if (tags.isEmpty || genres.isEmpty) return null;
  var hasSupportedAnimation = false;
  for (final genre in genres) {
    final value = _genreName(genre);
    final normalized = ContentRules.normalizeTag(value);
    if (normalized.isEmpty) continue;
    if (_isBlockedHanimeToken(normalized)) return null;
    if (_animated.contains(normalized)) {
      if (_explicitSiteGenre(genre) == normalized) {
        hasSupportedAnimation = true;
        tags.add(value);
      }
    }
  }
  if (!hasSupportedAnimation) return null;
  return eligibleHanimeTags(tags) ? List.unmodifiable(tags) : null;
}

const _embeddedContent = 'frame, iframe, embed, object, fencedframe, portal';
const _webPolicyId = 'hako-hanime-content-policy';
// 站点视频实际由 vdownload.hembed.com 提供；帧和对象仍全部禁止。
const _webPolicy = "frame-src 'none'; object-src 'none'; "
    'media-src https://$hanimeHost https://*.$hanimeHost '
    'https://vdownload.hembed.com https://*.vdownload.hembed.com';

/// Windows 缺少子框架导航回调，Android 上原生回调也无法覆盖所有加载方式。
const hanimeWebPolicyScript = '''
(() => {
  function install() {
    if (!document.head) return false;
    const policy = document.createElement('meta');
    policy.id = '$_webPolicyId';
    policy.httpEquiv = 'Content-Security-Policy';
    policy.content = "$_webPolicy";
    document.head.prepend(policy);
    return true;
  }
  if (install()) return;
  const observer = new MutationObserver(() => {
    if (install()) observer.disconnect();
  });
  observer.observe(document, {childList: true, subtree: true});
})();
''';

/// 读取主文档的分级元素与嵌入门禁状态。
const hanimeWebTagsScript = '''
(() => {
  const policy = document.head?.querySelector('meta#$_webPolicyId');
  if (policy?.httpEquiv !== 'Content-Security-Policy' ||
      policy.content !== "$_webPolicy" ||
      document.querySelector('$_challengeSelector') ||
      document.title.toLowerCase().includes('just a moment')) return null;
  const mediaHosts = ['$hanimeHost', 'vdownload.hembed.com'];
  const isMediaHost = (hostname) =>
      mediaHosts.some((host) => hostname === host || hostname.endsWith('.' + host));
  for (const media of document.querySelectorAll('video, audio')) {
    if (media.srcObject) return null;
    if (!media.currentSrc) continue;
    const url = new URL(media.currentSrc);
    if (url.protocol !== 'https:' || url.port || url.username || url.password ||
        !isMediaHost(url.hostname)) {
      return null;
    }
  }
  const readLink = (link) => ({href: link.getAttribute('href'), text: link.textContent});
  const genres = Array.from(document.querySelectorAll('$_genreSelector'), readLink);
  const artistGenre = document.querySelector('$_artistSelector')?.parentElement
      ?.querySelector('$_genreLinkSelector');
  if (artistGenre) genres.push(readLink(artistGenre));
  return JSON.stringify({
    url: location.href,
    canonical: document.querySelector('$_canonicalSelector')?.getAttribute('href') ?? null,
    tags: Array.from(document.querySelectorAll('$_tagSelector'), readLink),
    genres,
    // frame-src 'none' 已经拦死 iframe 内容，广告 iframe 的空壳不再算门禁。
    hasEmbeddedContent:
        document.querySelector('embed, object, fencedframe, portal') !== null,
  });
})()
''';

const hanimeWebReviewHandler = 'hakoReviewHanimePage';

/// 桥接只通知变化，Dart 直接读取主文档。
String hanimeWebGuardScript(int generation) => '''
(() => {
  const bridge = window.flutter_inappwebview;
  if (typeof bridge?.callHandler !== 'function') return false;

  window.hakoStopHanimeReview?.();
  const readTags = () => $hanimeWebTagsScript;
  const mediaSelector = 'video, audio, source, $_embeddedContent';
  let lastTags;
  let lastMedia = [];
  let revision = 0;
  let active = true;
  let coveredRoot;
  let opacity;
  let opacityPriority;
  let approved = false;
  const mediaHosts = ['$hanimeHost', 'vdownload.hembed.com'];
  const isAllowedMedia = (src) => {
    if (!src) return false;
    try {
      const url = new URL(src);
      return url.protocol === 'https:' && !url.port && !url.username &&
          !url.password &&
          mediaHosts.some((host) => url.hostname === host ||
              url.hostname.endsWith('.' + host));
    } catch (_) {
      return false;
    }
  };

  function reveal() {
    if (!coveredRoot) return;
    coveredRoot.style.setProperty('opacity', opacity, opacityPriority);
    coveredRoot = null;
    approved = true;
  }

  function conceal() {
    const root = document.documentElement;
    if (!root) return;
    if (coveredRoot !== root) {
      reveal();
      coveredRoot = root;
      opacity = root.style.getPropertyValue('opacity');
      opacityPriority = root.style.getPropertyPriority('opacity');
    }
    root.style.setProperty('opacity', '0', 'important');
    approved = false;
  }

  function verify(force = false) {
    const tags = readTags();
    const media = Array.from(document.querySelectorAll(mediaSelector), (node) => ({
      node,
      source: node.currentSrc,
      srcObject: node.srcObject,
      attributes: ['src', 'srcdoc', 'data'].map((name) => node.getAttribute(name)),
    }));
    if (!force && tags === lastTags && media.length === lastMedia.length &&
        media.every(({node, source, srcObject, attributes}, i) => {
          const previous = lastMedia[i];
          return node === previous.node && source === previous.source &&
              srcObject === previous.srcObject &&
              attributes.every((value, j) => value === previous.attributes[j]);
        })) return;

    lastTags = tags;
    lastMedia = media;
    const current = ++revision;
    conceal();
    if (document.fullscreenElement) document.exitFullscreen()?.catch(() => {});
    for (const media of document.querySelectorAll('video, audio')) {
      if (!media.paused) media.pause();
      if (media.webkitDisplayingFullscreen) media.webkitExitFullscreen?.();
    }
    bridge.callHandler('$hanimeWebReviewHandler', $generation, current)
      .then((allowed) => {
        if (active && allowed === true && revision === current) reveal();
      }, () => {});
  }

  const observer = new MutationObserver(() => verify());
  const mediaChanged = (event) => {
    const node = event.target;
    if (!node.matches?.(mediaSelector)) return;
    // 已批准的页面里，允许的媒体源换源/起播不再打断；导航或非白名单源仍复核。
    const src = node.currentSrc ||
        node.closest?.('video, audio')?.currentSrc || '';
    if (approved && isAllowedMedia(src)) return;
    verify(true);
  };
  const mediaPlaying = (event) => {
    if (!event.target.matches?.('video, audio')) return;
    if (approved && isAllowedMedia(event.target.currentSrc)) return;
    verify();
    if (coveredRoot) event.target.pause();
  };
  observer.observe(document, {
    subtree: true, childList: true, characterData: true, attributes: true,
    attributeFilter: ['id', 'class', 'href', 'rel', 'src', 'srcdoc', 'data',
        'content', 'http-equiv'],
  });
  document.addEventListener('loadstart', mediaChanged, true);
  document.addEventListener('emptied', mediaChanged, true);
  document.addEventListener('load', mediaChanged, true);
  document.addEventListener('play', mediaPlaying, true);
  verify(true);
  window.hakoStopHanimeReview = () => {
    active = false;
    observer.disconnect();
    document.removeEventListener('loadstart', mediaChanged, true);
    document.removeEventListener('emptied', mediaChanged, true);
    document.removeEventListener('load', mediaChanged, true);
    document.removeEventListener('play', mediaPlaying, true);
    reveal();
  };
  return true;
})()
''';

List<String>? parseHanimeWebTags(Object? scan, String page) {
  final id = hanimeVideoId(Uri.tryParse(page));
  if (id == null ||
      scan is! Map<String, dynamic> ||
      scan['url'] != page ||
      scan['hasEmbeddedContent'] != false ||
      !_matchesCanonical(scan['canonical'], id)) {
    return null;
  }
  final links = _scannedLinks(scan['tags']);
  final genres = _scannedLinks(scan['genres']);
  return links == null || genres == null ? null : _parseTags(links, genres);
}

bool _matchesCanonical(Object? canonical, String id) =>
    canonical == null ||
    (canonical is String && hanimeVideoId(_resolve(canonical)) == id);

List<_TagLink>? _scannedLinks(Object? value) {
  if (value is! List) return null;
  final links = <_TagLink>[];
  for (final entry in value) {
    if (entry case {'href': final String? href, 'text': final String text}) {
      links.add((href: href, text: text));
    } else {
      return null;
    }
  }
  return links;
}

HanimeDetail? parseHanimeDetail(String body, String id,
    {bool playback = false}) {
  final detail = parseHanimeDetailWithQualities(body, id, playback: playback);
  if (detail == null) return null;
  return (
    item: detail.item,
    streams: detail.streams.map((s) => s.uri).toList()
  );
}

typedef HanimeDetailWithQualities = ({
  FeedItem item,
  List<HanimeVideoStream> streams,
  Set<String> genres,
});

HanimeDetailWithQualities? parseHanimeDetailWithQualities(
  String body,
  String id, {
  bool playback = false,
  bool requireRecognizedWatchPage = false,
}) {
  if (!isHanimeId(id)) return null;
  final doc = _document(body);
  final canonical =
      _resolve(doc.querySelector(_canonicalSelector)?.attributes['href']);
  if (canonical != null && hanimeVideoId(canonical) != id) {
    if (requireRecognizedWatchPage) {
      throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
    }
    return null;
  }
  if (requireRecognizedWatchPage &&
      doc.querySelector(
              'video#player, .video-tags-wrapper, .video-description-panel') ==
          null) {
    throw const HanimeFeedFailure(HanimeFeedFailureKind.pageFormat);
  }
  final artist = doc.querySelector(_artistSelector);
  final genre = artist?.parent?.querySelector(_genreLinkSelector);
  final genres = [
    ...doc.querySelectorAll(_genreSelector),
    if (genre != null) genre
  ];
  _TagLink readLink(Element link) =>
      (href: link.attributes['href'], text: link.text);
  final genreLinks = genres.map(readLink).toList();
  final tags = _parseTags(
    doc.querySelectorAll(_tagSelector).map(readLink),
    genreLinks,
  );
  if (tags == null) return null;
  String? meta(String name) => doc
      .querySelector('meta[property="$name"]')
      ?.attributes['content']
      ?.trim();
  final player = doc.querySelector('video#player');
  final image = _resolve(player?.attributes['poster'] ?? meta('og:image'));
  final date = meta('video:release_date') ??
      meta('article:published_time') ??
      doc.querySelector('time[datetime]')?.attributes['datetime'] ??
      RegExp(r'\d{4}-\d{2}-\d{2}')
          .firstMatch(
              doc.querySelector('.video-description-panel .hidden-xs')?.text ??
                  '')
          ?.group(0);
  final streams = <Uri, int?>{};
  if (playback && player != null) {
    // 只接受站方播放器公开的 HTTPS 媒体；480/720 优先，4K 放最后。
    for (final node in [player, ...player.querySelectorAll('source[src]')]) {
      final uri = _resolve(node.attributes['src']);
      if (uri != null &&
          uri.scheme == 'https' &&
          uri.userInfo.isEmpty &&
          uri.port == 443 &&
          _isHanimeMediaHost(uri.host) &&
          RegExp(r'\.(mp4|webm|m3u8)$', caseSensitive: false)
              .hasMatch(uri.path)) {
        final height = int.tryParse(node.attributes['size'] ?? '');
        final declaredHeight =
            height != null && height > 0 && height <= 8640 ? height : null;
        // The video element itself may list a URL before its labelled source.
        streams[uri] ??= declaredHeight;
      }
    }
  }
  final orderedStreams = streams.entries.toList()
    ..sort((a, b) => _streamRank(a.value).compareTo(_streamRank(b.value)));
  final resolvedGenres = Set<String>.unmodifiable(genreLinks.map(_genreName));
  return (
    item: FeedItem(
      id: 'hanime:$id',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      hasExplicitAdultRating: tags.any(ContentRules.isR18Tag),
      mediaUrl: '',
      pageUrl: hanimeWatchUri(id).toString(),
      thumbnailUrl: image?.scheme == 'https' &&
              image!.userInfo.isEmpty &&
              image.host.isNotEmpty
          ? image.toString()
          : null,
      authorName: artist?.text.trim() ?? 'Hanime1',
      title: meta('og:title') ?? doc.querySelector('title')?.text.trim(),
      tags: tags,
      publishedAt: DateTime.tryParse(date ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    ),
    genres: resolvedGenres,
    streams: [
      for (final entry in orderedStreams)
        HanimeVideoStream(uri: entry.key, height: entry.value),
    ],
  );
}
