import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../model/plugin_work_access.dart';
import '../../feed_original_image.dart';

/// ImageProvider for a plugin media handle.
///
/// Plugin rows intentionally keep opaque handles in [FeedItem] instead of
/// exposing a remote URL to widgets. The live access object performs the
/// allow-list check and fetches bytes through the pinned plugin transport.
final class PluginImageProvider extends FeedOriginalImage {
  PluginImageProvider(
    this.access,
    String handle, {
    this.stillNeeded,
    this.foreground = false,
  }) : super(handle, headers: const {});

  final PluginWorkAccess access;
  final bool Function()? stillNeeded;
  final bool foreground;

  bool _needed() => stillNeeded?.call() ?? true;

  @override
  Future<PluginImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    FeedOriginalImage key,
    ImageDecoderCallback decode,
  ) {
    final pluginKey = key is PluginImageProvider ? key : this;
    return MultiFrameImageStreamCompleter(
      codec: _decode(pluginKey, decode),
      scale: 1,
    );
  }

  Future<ui.Codec> _decode(
    PluginImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    if (!key.access.active || !key._needed()) {
      throw const PluginImageUnavailable();
    }
    final bytes = await key.access.readImage(key.url, key._needed);
    if (!key.access.active || !key._needed()) {
      throw const PluginImageUnavailable();
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is PluginImageProvider &&
      identical(other.access, access) &&
      other.url == url;

  @override
  int get hashCode => Object.hash(identityHashCode(access), url);
}

final class PluginImageUnavailable implements Exception {
  const PluginImageUnavailable();
}
