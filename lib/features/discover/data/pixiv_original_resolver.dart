import 'dart:convert';

import '../model/feed_item.dart';
import '../original_request_queue.dart';
import 'feed_diagnostic_log.dart';
import 'pixiv_http_bridge.dart';
import 'pixiv_webview_fetcher.dart';

/// Uses the same first-party artwork-pages response as the existing in-app
/// Pixiv artwork scan. Never derive an original URL from the thumbnail path.
String? pixivOriginalUrl(Object? value) {
  if (value is! String) return null;
  final url = value.trim();
  final uri = Uri.tryParse(url);
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host == 'i.pximg.net' &&
          uri.userInfo.isEmpty &&
          uri.path.startsWith('/img-original/')
      ? url
      : null;
}

/// Bounded, account-scoped, transient metadata resolver shared by the two feeds.
class PixivOriginalResolver {
  PixivOriginalResolver({PixivHttpBridge? bridge, FeedDiagnosticLog? log})
      : _bridge = bridge ??
            PixivHttpBridge(defaultWebViewFetch: defaultPixivWebFetch),
        _ownsBridge = bridge == null,
        _log = log ?? FeedDiagnosticLog.shared;

  final PixivHttpBridge _bridge;
  final bool _ownsBridge;
  final FeedDiagnosticLog _log;
  final _finished = <String, List<String?>>{};
  final _pending = <String,
      ({
    Future<List<String?>?> result,
    List<({bool Function() needed, bool foreground})> consumers
  })>{};
  final _queue = OriginalRequestQueue(maxWaiting: 12);
  bool _disposed = false;

  Future<String?> resolve(
    FeedItem item, {
    required String cookie,
    required bool Function() stillNeeded,
    bool refresh = false,
    bool foreground = false,
  }) async {
    final existing = pixivOriginalUrl(item.mediaUrl);
    if (existing != null && !refresh) return existing;
    final pages = await resolvePages(
      item,
      cookie: cookie,
      stillNeeded: stillNeeded,
      refresh: refresh,
      foreground: foreground,
    );
    return pages?.first;
  }

  /// Null entries retain the source order when one original is unavailable.
  Future<List<String?>?> resolvePages(
    FeedItem item, {
    required String cookie,
    required bool Function() stillNeeded,
    bool refresh = false,
    bool foreground = false,
  }) async {
    final id = RegExp(r'^pixiv:(\d+)$').firstMatch(item.id)?.group(1);
    if (_disposed ||
        id == null ||
        !stillNeeded() ||
        item.kind != MediaKind.image ||
        cookie.trim().isEmpty) {
      return null;
    }
    final cached = _finished.remove(id);
    if (cached != null && !refresh) {
      _finished[id] = cached;
      return cached;
    }
    final active = _pending[id];
    if (active != null) {
      active.consumers.add((needed: stillNeeded, foreground: foreground));
      if (foreground) _queue.reconsider();
      return active.result;
    }

    final consumers = [(needed: stillNeeded, foreground: foreground)];
    final future = _queue.schedule(
      () => _query(id, cookie),
      foreground: () =>
          consumers.any((consumer) => consumer.foreground && consumer.needed()),
      needed: () =>
          !_disposed && consumers.any((consumer) => consumer.needed()),
      dropped: () => null,
    );
    _pending[id] = (result: future, consumers: consumers);
    try {
      final resolved = await future;
      if (!_disposed &&
          resolved != null &&
          resolved.any((url) => url != null)) {
        _finished[id] = resolved;
        if (_finished.length > 128) _finished.remove(_finished.keys.first);
      }
      return resolved;
    } finally {
      _pending.remove(id);
    }
  }

  Future<List<String?>?> _query(String id, String cookie) async {
    final stopwatch = Stopwatch()..start();
    // 只记录固定的状态文案：不带作品地址、Cookie 或原始异常。
    void recordFailure({int? httpStatus, bool unavailable = false}) {
      _log.add(
        FeedDiagnosticEntry(
          time: DateTime.now(),
          sourceLabel: 'Pixiv 原图',
          operation: '发现 · 解析原图',
          statusLabel: switch (httpStatus) {
            401 => '需要登录或授权已失效',
            403 => '站点拒绝访问',
            429 => '请求过于频繁',
            _ => unavailable ? '来源读取失败' : '站点返回错误',
          },
          elapsedMs: stopwatch.elapsedMilliseconds,
          httpStatus: httpStatus,
          isFailure: true,
        ),
      );
    }

    try {
      final response = await _bridge.get(
        '/ajax/illust/$id/pages',
        cookie: cookie,
        referer: 'https://www.pixiv.net/artworks/$id',
      );
      if (!response.isOk) {
        recordFailure(httpStatus: response.statusCode);
        return null;
      }
      final payload = jsonDecode(response.body);
      if (payload is! Map || payload['error'] == true) {
        recordFailure(unavailable: true);
        return null;
      }
      final pages = payload['body'];
      if (pages is! List || pages.isEmpty) {
        recordFailure(unavailable: true);
        return null;
      }
      return List<String?>.unmodifiable(
        pages.map((page) {
          final urls = page is Map ? page['urls'] : null;
          return urls is Map ? pixivOriginalUrl(urls['original']) : null;
        }),
      );
    } catch (_) {
      recordFailure(unavailable: true);
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    _queue.reconsider();
    _finished.clear();
    if (_ownsBridge) _bridge.close();
  }
}
