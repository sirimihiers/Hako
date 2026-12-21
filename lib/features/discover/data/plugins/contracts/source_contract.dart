import 'dart:convert';
import 'dart:typed_data';

import '../../../model/feed_item.dart';
import '../../../model/source_capabilities.dart';
import '../../feed_source.dart';

enum SourcePluginProtocol { builtin, booru, json, html }

enum SourcePluginFeature { browse, search, detail, bookmark }

enum SourcePluginMediaKind { image, video }

/// Stable external channels belong to an installed plugin, not to SourceId.
final class SourceChannel {
  SourceChannel(this.id, Iterable<SourcePluginFeature> features)
      : features = Set.unmodifiable(features);

  final String id;
  final Set<SourcePluginFeature> features;
}

final class SourceDescriptor {
  SourceDescriptor({
    required this.pluginId,
    required this.version,
    required this.protocol,
    required this.siteKey,
    required Iterable<String> requestHosts,
    Iterable<String> mediaHosts = const [],
    required Iterable<SourceChannel> channels,
    this.nativeKey,
  })  : requestHosts = Set.unmodifiable(requestHosts),
        mediaHosts = Set.unmodifiable(mediaHosts),
        channels = List.unmodifiable(channels);

  factory SourceDescriptor.builtin(FeedSource source) => SourceDescriptor(
        pluginId: 'hako.builtin.${source.requestSiteKey}',
        version: 'builtin',
        protocol: SourcePluginProtocol.builtin,
        siteKey: source.requestSiteKey,
        requestHosts: const [],
        channels: [
          SourceChannel(source.key, [
            SourcePluginFeature.browse,
            if (source.capabilities.supportsRemoteTagSearch)
              SourcePluginFeature.search,
          ]),
        ],
        nativeKey: source.key,
      );

  final String pluginId;
  final String version;
  final SourcePluginProtocol protocol;
  final String siteKey;
  final Set<String> requestHosts;
  final Set<String> mediaHosts;
  final List<SourceChannel> channels;
  final String? nativeKey;

  String channelKey(String subscription, String channel) =>
      nativeKey ?? 'plugin:$pluginId:$subscription:$channel';

  /// Do not put the channel, version, title or media URL into a work identity.
  String workId(String remoteId) =>
      'plugin:$pluginId:$siteKey:${base64Url.encode(utf8.encode(remoteId)).replaceAll('=', '')}';
}

/// Only the host may grant features which have an end-to-end policy path.
SourceCapabilities pluginCapabilities({
  required SourceChannel channel,
  required SourcePluginMediaKind mediaKind,
  required SourcePaginationMode pagination,
  required bool implementsSearch,
  required bool implementsDetail,
  required bool allowsBookmark,
}) =>
    SourceCapabilities(
      presentation: SourcePresentation.aggregate,
      requiresSourceOrder: true,
      paginationMode: pagination,
      supportsRemoteTagSearch: implementsSearch &&
          channel.features.contains(SourcePluginFeature.search),
      supportsServerRating: false,
      supportsImageMedia: mediaKind == SourcePluginMediaKind.image,
      supportsLazyOriginalResolution: implementsDetail &&
          mediaKind == SourcePluginMediaKind.image &&
          channel.features.contains(SourcePluginFeature.detail),
      supportsVideoMedia: mediaKind == SourcePluginMediaKind.video,
      isOnlineOnly: false,
      supportsLocalSave: true,
      supportsOnlineBookmarks: allowsBookmark &&
          channel.features.contains(SourcePluginFeature.bookmark),
      supportsPartialAvailability: true,
    );

/// Preserve the exact condition sent to a remote site and the local filter.
final class PluginQuery {
  const PluginQuery({this.remote = '', this.local = ''});
  final String remote;
  final String local;
}

enum PluginRequestKind { document, image }

final class PluginRequest {
  const PluginRequest(this.uri, this.kind);
  final Uri uri;
  final PluginRequestKind kind;
}

final class PluginResponse {
  PluginResponse(this.uri, this.status, List<int> bytes)
      : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
  final Uri uri;
  final int status;
  final Uint8List bytes;
}

final class PluginDocumentError extends FeedSourceException {
  const PluginDocumentError(super.message,
      {super.failureKind = FeedFailureKind.parseError});
}

/// Immutable output independent of the request transport.
final class PluginPage {
  PluginPage({
    required Iterable<FeedItem> items,
    Iterable<FeedSafetyEvidence> detachedEvidence = const [],
    this.cursor,
    this.failure,
    this.incomplete = false,
  })  : items = List.unmodifiable(items),
        detachedEvidence = List.unmodifiable(detachedEvidence);

  final List<FeedItem> items;
  final List<FeedSafetyEvidence> detachedEvidence;
  final String? cursor;
  final FeedSourceException? failure;

  /// 页面含无法核验的残缺条目：标记结果不完整，但不阻断续页。
  final bool incomplete;

  FeedPage toFeedPage() => FeedPage(
        items: items,
        detachedEvidence: detachedEvidence,
        nextCursor: cursor,
        partialFailure: failure,
        availability: failure != null || incomplete
            ? FeedAvailability.incomplete
            : items.isEmpty && detachedEvidence.isEmpty
                ? FeedAvailability.upstreamEmpty
                : FeedAvailability.candidates,
      );
}

final class SourceInstallation<T> {
  const SourceInstallation({
    required this.current,
    this.previous,
    required this.enabled,
  });

  final T current;
  final T? previous;
  final bool enabled;
}
