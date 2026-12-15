import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../shared/media/image_view_load_issue.dart';
import 'original_request_queue.dart';

/// Shares source bytes between grid and detail decodes, without a disk cache.
/// The URL and exact request headers are part of the image identity.
class FeedOriginalImage extends ImageProvider<FeedOriginalImage> {
  FeedOriginalImage(
    this.url, {
    required Map<String, String> headers,
    bool Function()? stillNeeded,
    bool foreground = false,
  })  : headers = Map.unmodifiable(headers),
        _stillNeeded = stillNeeded,
        _foreground = foreground;

  final String url;
  final Map<String, String> headers;
  final bool Function()? _stillNeeded;
  final bool _foreground;
  static final _bytes = _EncodedImages();

  /// Completed compressed image bytes retained for reuse, not disk usage.
  static int get cachedEncodedBytes => _bytes.cachedBytes;

  /// Drop cached compressed bytes without interrupting any visible image.
  static void clearEncodedCache() => _bytes.clear();

  @override
  Future<FeedOriginalImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture((_stillNeeded == null && !_foreground)
          ? this
          : FeedOriginalImage(url, headers: headers));

  @override
  ImageStreamCompleter loadImage(
    FeedOriginalImage key,
    ImageDecoderCallback decode,
  ) =>
      MultiFrameImageStreamCompleter(
        codec: _decode(key, decode),
        scale: 1,
      );

  Future<ui.Codec> _decode(
    FeedOriginalImage key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await _bytes.load(
      (url: key.url, headers: key.headers),
      _stillNeeded,
      _foreground,
    );
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  void evictEncoded() => _bytes.evict(_RequestKey(url, headers));

  @override
  bool operator ==(Object other) =>
      other is FeedOriginalImage &&
      url == other.url &&
      mapEquals(headers, other.headers);

  @override
  int get hashCode => Object.hash(
        url,
        Object.hashAllUnordered(
          headers.entries.map((entry) => Object.hash(entry.key, entry.value)),
        ),
      );
}

// Keep transient visibility predicates out of the completed cache keys.
class _RequestKey {
  _RequestKey(this.url, this.headers);

  final String url;
  final Map<String, String> headers;

  @override
  bool operator ==(Object other) =>
      other is _RequestKey &&
      url == other.url &&
      mapEquals(headers, other.headers);

  @override
  int get hashCode => Object.hash(
        url,
        Object.hashAllUnordered(
          headers.entries.map((entry) => Object.hash(entry.key, entry.value)),
        ),
      );
}

typedef _PendingBytes = ({
  Future<Uint8List> bytes,
  List<({bool Function()? needed, bool foreground})> consumers,
});

class _EncodedImages {
  static const _cacheLimit = 20 * 1024 * 1024;
  static const _responseLimit = 40 * 1024 * 1024;
  final _finished = <_RequestKey, Uint8List>{};
  final _pending = <_RequestKey, _PendingBytes>{};
  final _queue = OriginalRequestQueue(maxWaiting: 18);
  int _cachedBytes = 0;
  int _cacheGeneration = 0;

  int get cachedBytes => _cachedBytes;

  void clear() {
    _cacheGeneration++;
    _finished.clear();
    _cachedBytes = 0;
  }

  void evict(_RequestKey key) {
    _cachedBytes -= _finished.remove(key)?.length ?? 0;
  }

  Future<Uint8List> load(
    ({String url, Map<String, String> headers}) request,
    bool Function()? stillNeeded,
    bool foreground,
  ) async {
    final key = _RequestKey(request.url, request.headers);
    final cached = _finished.remove(key);
    if (cached != null) {
      _finished[key] = cached;
      return cached;
    }
    final pending = _pending[key];
    if (pending != null) {
      pending.consumers.add((needed: stillNeeded, foreground: foreground));
      if (foreground) _queue.reconsider();
      return pending.bytes;
    }
    final consumers = [(needed: stillNeeded, foreground: foreground)];
    final cacheGeneration = _cacheGeneration;
    final next = _queue.schedule(
      () => _download(key, cacheGeneration),
      foreground: () => consumers.any((consumer) =>
          consumer.foreground && (consumer.needed?.call() ?? true)),
      needed: () =>
          consumers.any((consumer) => consumer.needed?.call() ?? true),
      dropped: () => throw StateError('Image is no longer queued or visible'),
    );
    _pending[key] = (bytes: next, consumers: consumers);
    try {
      return await next;
    } finally {
      _pending.remove(key);
    }
  }

  Future<Uint8List> _download(_RequestKey key, int cacheGeneration) async {
    http.Client? client;
    try {
      client = http.Client();
      final response = await client
          .send(http.Request('GET', Uri.parse(key.url))
            ..headers.addAll(key.headers))
          .timeout(const Duration(seconds: 25));
      if (response.statusCode != 200) {
        throw NetworkImageLoadException(
          statusCode: response.statusCode,
          uri: Uri.parse(key.url),
        );
      }
      if ((response.contentLength ?? 0) > _responseLimit) {
        throw ImageViewLoadIssue.tooLarge;
      }
      final buffer = BytesBuilder(copy: false);
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 25))) {
        if (buffer.length + chunk.length > _responseLimit) {
          throw ImageViewLoadIssue.tooLarge;
        }
        buffer.add(chunk);
      }
      final data = buffer.takeBytes();
      final cacheControl = response.headers['cache-control'] ?? '';
      if (_cacheGeneration == cacheGeneration &&
          data.length <= _cacheLimit &&
          !cacheControl.toLowerCase().contains('no-store')) {
        while (_finished.isNotEmpty &&
            (_cachedBytes + data.length > _cacheLimit ||
                _finished.length >= 16)) {
          _cachedBytes -= _finished.remove(_finished.keys.first)!.length;
        }
        _finished[key] = data;
        _cachedBytes += data.length;
      }
      return data;
    } finally {
      client?.close();
    }
  }
}
