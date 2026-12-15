import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../video/video_link.dart';

/// A button-time snapshot of the browser's existing top-level Resource Timing
/// buffer. Do not install onLoadResource, request interception, or a JS bridge.
const _loadedMediaScript = r'''
((expected) => {
  if (window !== window.top || location.href !== new URL(expected).href ||
      typeof performance.getEntriesByType !== 'function') return null;
  const entries = performance.getEntriesByType('resource');
  const media = [];
  const seen = new Set();
  const extensions =
    /\.(png|jpe?g|gif|webp|avif|bmp|heic|heif|jxl|svg|ico|mp4|webm|mov|m4v|ogv)$/i;
  for (let i = entries.length - 1;
       i >= Math.max(0, entries.length - 400) && media.length < 200; i--) {
    const entry = entries[i];
    if (typeof entry.name !== 'string' || entry.name.length > 8192) continue;
    let url;
    try { url = new URL(entry.name); } catch (_) { continue; }
    if ((url.protocol !== 'http:' && url.protocol !== 'https:') ||
        url.username || url.password) continue;
    const initiatorType = entry.initiatorType;
    if (typeof initiatorType !== 'string') continue;
    if (initiatorType !== 'img' && initiatorType !== 'image' &&
        !extensions.test(url.pathname)) continue;
    // Redact signed queries and fragments before sending anything to Dart.
    const clean = url.origin + url.pathname;
    const key = clean + '\n' + initiatorType;
    if (clean.length > 1024 || seen.has(key)) continue;
    seen.add(key);
    media.push({url: clean, initiatorType});
  }
  return JSON.stringify({pageUrl: location.href, entries: media});
})
''';

/// Refuses specialized pages before asking the WebView to evaluate anything.
/// The script also checks the exact top-level URL before reading its buffer.
String? loadedMediaSnapshotScriptFor(Uri? page) {
  if (!supportsLoadedMediaSnapshot(page)) return null;
  return '$_loadedMediaScript(${jsonEncode(page.toString())})';
}

enum LoadedMediaKind { image, video }

/// Read-only diagnostic row. No media pathname, query, fragment, or actionable
/// locator survives parsing (even ordinary-looking path segments can be secrets).
@immutable
class LoadedMediaLabel {
  const LoadedMediaLabel._({
    required this.host,
    required this.kind,
    this.extension,
  });

  final String host;
  final LoadedMediaKind kind;
  final String? extension;
}

@immutable
class LoadedMediaSnapshot {
  LoadedMediaSnapshot._(List<LoadedMediaLabel> entries)
      : entries = List.unmodifiable(entries);

  final List<LoadedMediaLabel> entries;
}

final _hostLabel = RegExp(r'^[a-zA-Z0-9.:-]+$');
final _userinfoSyntax = RegExp(r'^https?://[^/?#]*@', caseSensitive: false);
final _fileExtension = RegExp(r'\.([a-zA-Z0-9]{1,12})$');
const _imageExtensions = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'avif',
  'bmp',
  'heic',
  'heif',
  'jxl',
  'svg',
  'ico',
};
const _videoExtensions = {'mp4', 'webm', 'mov', 'm4v', 'ogv'};
final _adaptivePathComponent = RegExp(
  r'^(segments?|chunks?|fragments?|dash|hls)$',
  caseSensitive: false,
);
const _nonStandaloneMedia = {
  'm3u',
  'm3u8',
  'mpd',
  'ism',
  'isml',
  'ts',
  'm2ts',
  'm4s',
  'cmfa',
  'cmfv',
  'm4a',
  'mp3',
  'aac',
  'vtt',
  'srt',
  'key',
};

String _host(Uri uri) =>
    uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');

bool _matchesDomain(String host, String domain) =>
    host == domain || host.endsWith('.$domain');

bool _isWebUrl(Uri? uri) =>
    uri != null &&
    (uri.scheme == 'http' || uri.scheme == 'https') &&
    uri.hasAuthority &&
    !uri.authority.contains('@') &&
    uri.host.length <= 253 &&
    _hostLabel.hasMatch(_host(uri));

bool _isSpecializedHost(Uri uri) {
  final host = _host(uri);
  const specializedHosts = {
    'pixiv.net',
    'pximg.net',
    'googlevideo.com',
    'ytimg.com',
    'bilivideo.com',
    'bilivideo.cn',
    'biliapi.net',
    'biliapi.com',
    'nimg.jp',
    'dmc.nico',
    'hembed.com',
  };
  return isStreamingOnlySite(uri.replace(host: host)) ||
      specializedHosts.any((domain) => _matchesDomain(host, domain));
}

/// Keep ordinary page diagnostics separate from Pixiv and dedicated streaming
/// sites. This never participates in candidate validation or saving.
bool supportsLoadedMediaSnapshot(Uri? uri) =>
    _isWebUrl(uri) && !_isSpecializedHost(uri!);

({LoadedMediaKind kind, String? extension})? _classify(
  Uri uri,
  String initiatorType,
) {
  final path = uri.path.toLowerCase();
  // HTML/CSS image initiators can be extensionless. Without MIME, never infer
  // an extensionless video, manifest, or segments from initiator alone.
  final extension = _fileExtension.firstMatch(path)?.group(1);
  if (_nonStandaloneMedia.contains(extension)) return null;
  if (_imageExtensions.contains(extension)) {
    return (kind: LoadedMediaKind.image, extension: extension);
  }
  if (_videoExtensions.contains(extension)) {
    if (initiatorType != 'video' && initiatorType != 'other') return null;
    if (uri.pathSegments.any(_adaptivePathComponent.hasMatch)) return null;
    return (kind: LoadedMediaKind.video, extension: extension);
  }
  if (initiatorType == 'img' || initiatorType == 'image') {
    return (kind: LoadedMediaKind.image, extension: null);
  }
  return null;
}

/// Per-WebView generation guard. Call [invalidate] synchronously on navigation,
/// recreation and history changes. Call [startCapture] before querying the
/// current URL; pass both native URL samples to [accept] after evaluation.
class LoadedMediaCapture extends ChangeNotifier {
  int _generation = 0;
  bool _closed = false;

  int startCapture() {
    invalidate();
    return _generation;
  }

  bool isCurrent(int ticket) => !_closed && ticket == _generation;

  void invalidate() {
    if (_closed) return;
    _generation++;
    notifyListeners();
  }

  Uri? _documentUrl(Uri? uri) =>
      uri != null && uri.path.isEmpty ? uri.replace(path: '/') : uri;

  LoadedMediaSnapshot? accept(
    int ticket, {
    required Uri? before,
    required Uri? after,
    required Object? payload,
  }) {
    // Full href comparison, including query and fragment, is intentional; URL
    // strings are used for validation only and are not kept on the controller.
    final confirmedUrl = _documentUrl(before);
    if (!isCurrent(ticket) ||
        !supportsLoadedMediaSnapshot(before) ||
        confirmedUrl != _documentUrl(after)) {
      return null;
    }
    for (var depth = 0; depth < 2 && payload is String; depth++) {
      if (payload.length > 280 * 1024) return null;
      try {
        payload = jsonDecode(payload);
      } on FormatException {
        return null;
      }
    }
    if (payload is! Map) return null;
    final page = payload['pageUrl'];
    final raw = payload['entries'];
    if (page is! String ||
        page.length > 8192 ||
        _documentUrl(Uri.tryParse(page)) != confirmedUrl ||
        raw is! List) {
      return null;
    }
    final entries = <LoadedMediaLabel>[];
    final seen = <(Uri, LoadedMediaKind)>{};
    for (final entry in raw.take(200)) {
      if (entry is! Map) continue;
      final candidate = entry['url'];
      final initiator = entry['initiatorType'];
      if (candidate is! String ||
          candidate.length > 1024 ||
          _userinfoSyntax.hasMatch(candidate) ||
          initiator is! String ||
          initiator.length > 24) {
        continue;
      }
      final uri = Uri.tryParse(candidate);
      if (!supportsLoadedMediaSnapshot(uri)) continue;
      final media = _classify(uri!, initiator.toLowerCase());
      if (media == null) continue;
      // Strip again for defense in depth. Suppress query-variant duplicates;
      // the opaque dedup key dies before returning the read-only labels.
      final key = uri.removeFragment().replace(query: '');
      if (!seen.add((key, media.kind))) continue;
      entries.add(
        LoadedMediaLabel._(
          host: _host(uri),
          kind: media.kind,
          extension: media.extension,
        ),
      );
    }
    return LoadedMediaSnapshot._(entries);
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
