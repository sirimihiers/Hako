/// 只能在线观看的视频站：YouTube、Bilibili、niconico。
///
/// 这三个站只走它们自己的官方嵌入播放器，不下载、不取视频地址、不保存。
/// 这里负责两件事：把视频链接换成官方嵌入地址，以及判断一个页面属于这几个站。
enum VideoSite {
  youtube('YouTube'),
  bilibili('Bilibili'),
  niconico('niconico');

  const VideoSite(this.label);

  final String label;
}

/// YouTube 要求嵌入播放器的请求带上 Referer 来标明调用方，缺了会报 153。
/// 官方对不带本地网页的 App 的做法：Referer 用 `https://` 加小写的 bundle id。
/// 三个平台的应用标识都是这个。
const youtubeEmbedReferer = 'https://dev.hako.app';

/// 在页面上显示的提示：这几个站的页面不提供保存。
const streamingOnlyMessage = '这个站的视频只能在线观看，不提供保存。';

class VideoEmbed {
  const VideoEmbed({
    required this.site,
    required this.embedUrl,
    this.headers = const {},
  });

  final VideoSite site;

  /// 官方嵌入播放器的地址。
  final Uri embedUrl;

  /// 加载嵌入地址时要带的请求头。
  final Map<String, String> headers;
}

String _normalizedHost(Uri url) {
  final lower = url.host.toLowerCase();
  var end = lower.length;
  while (end > 0 && lower.codeUnitAt(end - 1) == 0x2e /* '.' */) {
    end--;
  }
  return end == lower.length ? lower : lower.substring(0, end);
}

/// 把视频链接换成官方嵌入播放器。不是这三个站的视频页，或者认不出视频 id 时返回 null。
VideoEmbed? videoEmbedFor(Uri url) {
  final host = _normalizedHost(url);
  if (_youtubeHosts.contains(host)) return _youtubeEmbed(url);
  if (host == 'youtu.be') {
    return _youtubeEmbedOf(_firstSegment(url));
  }
  if (_bilibiliHosts.contains(host)) return _bilibiliEmbed(url);
  if (_niconicoHosts.contains(host)) return _niconicoEmbed(url);
  if (host == 'nico.ms') return _niconicoEmbedOf(_firstSegment(url));
  return null;
}

/// 这些来源（含短链接和子域名，以及带 DNS 末尾点的主机名）不允许通过通用网页扫描保存。
bool isStreamingOnlySite(Uri url) {
  final host = _normalizedHost(url);
  if (host.isEmpty) return false;
  return _streamingOnlyDomains.any(
    (domain) => host == domain || host.endsWith('.$domain'),
  );
}

const _streamingOnlyDomains = [
  'hanime1.me',
  'youtube.com',
  'youtu.be',
  'bilibili.com',
  'b23.tv',
  'nicovideo.jp',
  'nico.ms',
];

const _youtubeHosts = {'youtube.com', 'www.youtube.com', 'm.youtube.com'};
const _bilibiliHosts = {'bilibili.com', 'www.bilibili.com', 'm.bilibili.com'};
const _niconicoHosts = {'nicovideo.jp', 'www.nicovideo.jp', 'sp.nicovideo.jp'};

String? _firstSegment(Uri url) {
  final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
  return segments.isEmpty ? null : segments.first;
}

final _youtubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');

VideoEmbed? _youtubeEmbed(Uri url) {
  final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return null;
  if (segments.first == 'watch') {
    return _youtubeEmbedOf(url.queryParameters['v']);
  }
  const idPrefixes = {'shorts', 'live', 'embed', 'v'};
  if (idPrefixes.contains(segments.first) && segments.length == 2) {
    return _youtubeEmbedOf(segments[1]);
  }
  return null;
}

VideoEmbed? _youtubeEmbedOf(String? id) {
  if (id == null || !_youtubeId.hasMatch(id)) return null;
  return VideoEmbed(
    site: VideoSite.youtube,
    embedUrl: Uri.https('www.youtube.com', '/embed/$id'),
    headers: const {'Referer': youtubeEmbedReferer},
  );
}

final _bilibiliVideoPath = RegExp(r'^/video/(BV[0-9A-Za-z]{10}|[aA][vV]\d+)/?$');

VideoEmbed? _bilibiliEmbed(Uri url) {
  final match = _bilibiliVideoPath.firstMatch(url.path);
  if (match == null) return null;
  final id = match.group(1)!;
  final page = int.tryParse(url.queryParameters['p'] ?? '');
  final query = {
    if (id.startsWith('BV')) 'bvid': id else 'aid': id.substring(2),
    'p': '${page != null && page > 0 ? page : 1}',
  };
  return VideoEmbed(
    site: VideoSite.bilibili,
    embedUrl: Uri.https('player.bilibili.com', '/player.html', query),
  );
}

final _niconicoId = RegExp(r'^((?:sm|nm|so)\d+|\d+)$');

VideoEmbed? _niconicoEmbed(Uri url) {
  final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.length != 2 || segments.first != 'watch') return null;
  return _niconicoEmbedOf(segments[1]);
}

VideoEmbed? _niconicoEmbedOf(String? id) {
  if (id == null || !_niconicoId.hasMatch(id)) return null;
  return VideoEmbed(
    site: VideoSite.niconico,
    embedUrl: Uri.https('embed.nicovideo.jp', '/watch/$id'),
  );
}
