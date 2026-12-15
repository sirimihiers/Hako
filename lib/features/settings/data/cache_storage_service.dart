import 'package:flutter/painting.dart' show ImageCache, PaintingBinding;

import '../../discover/data/hanime_feed_cache.dart';
import '../../discover/feed_original_image.dart';

enum CacheStorageCategory { imageMemory, hanimeMetadata }

class ImageMemoryUsage {
  const ImageMemoryUsage({
    required this.encodedBytes,
    required this.decodedBytes,
  });

  /// Bytes in the app's compressed originals cache, not bytes in transit.
  final int encodedBytes;

  /// Flutter keep-alive decoded cache only; excludes pinned/live image frames.
  final int decodedBytes;

  int get totalBytes => encodedBytes + decodedBytes;
}

class CacheStorageSnapshot {
  const CacheStorageSnapshot({
    required this.imageMemory,
    required this.hanimeMetadataBytes,
  });

  final ImageMemoryUsage imageMemory;

  /// Logical file size; null when the size cannot be measured.
  final int? hanimeMetadataBytes;
}

/// User-triggered cache operations; never scans or deletes a directory.
/// Does not access the collection database, saved files, sessions, or WebView.
class CacheStorageService {
  CacheStorageService({
    HanimeFeedCache? hanimeCache,
    ImageCache Function()? decodedCache,
    int Function()? readEncodedBytes,
    void Function()? clearEncoded,
  })  : _hanime = hanimeCache ?? HanimeFeedCache.shared,
        _decodedCache =
            decodedCache ?? (() => PaintingBinding.instance.imageCache),
        _readEncodedBytes =
            readEncodedBytes ?? (() => FeedOriginalImage.cachedEncodedBytes),
        _clearEncoded = clearEncoded ?? FeedOriginalImage.clearEncodedCache;

  static final shared = CacheStorageService();

  final HanimeFeedCache _hanime;
  final ImageCache Function() _decodedCache;
  final int Function() _readEncodedBytes;
  final void Function() _clearEncoded;

  Future<CacheStorageSnapshot> inspect() async {
    final disk = await _hanime.diskBytes();
    return CacheStorageSnapshot(
      imageMemory: ImageMemoryUsage(
        encodedBytes: _readEncodedBytes(),
        decodedBytes: _decodedCache().currentSizeBytes,
      ),
      hanimeMetadataBytes: disk,
    );
  }

  Future<CacheStorageSnapshot> clear(CacheStorageCategory category) async {
    switch (category) {
      case CacheStorageCategory.imageMemory:
        _clearEncoded();
        _decodedCache().clear();
      case CacheStorageCategory.hanimeMetadata:
        await _hanime.clearStorage();
    }
    return inspect();
  }
}
