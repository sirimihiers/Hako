import 'dart:convert';

import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/network/plugin_transport.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final samplePluginImage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

final samplePluginImageAlt = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC',
);

Map<String, Object?> pluginManifest(String media, {bool detail = false}) => {
      'schemaVersion': 1,
      'id': 'org.example.$media',
      'name': 'Test $media',
      'version': '1.0.0',
      'type': 'json',
      'baseUrl': 'https://$media.example',
      'media': [media],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse', 'search', if (detail) 'detail']
        },
      ],
      'rules': {
        'browse': '/list',
        'search': '/search?q={query}',
        'items': 'items',
        'fields': {
          'id': 'id',
          'media': 'media',
          'tags': 'tags',
          'rating': 'rating',
          'page': 'page',
          'preview': 'preview',
        },
        if (detail) ...{
          'detail': '/art/{id}',
          'detailFields': {
            'id': 'id',
            if (media == 'video') 'media': 'media' else 'images': 'images',
            'tags': 'tags',
            'rating': 'rating',
          },
        },
        'pagination': 'none',
      },
    };

/// Only network responses are synthetic. Install, normalization, file writes
/// and queue execution all run through the app.
final class PluginFixture implements PluginTransport, PluginVideoTransport {
  PluginFixture({this.videoBytes = const [], this.imageBytesFor});

  final List<int> videoBytes;
  List<int> Function(Uri uri)? imageBytesFor;
  final requests = <Uri>[];
  final overrides = <String, Object?>{};
  final detail = <String, Object?>{
    'id': '42',
    'images': ['/first.png', '/second.png'],
    'tags': ['painting'],
    'rating': 'g',
  };
  Future<void> Function()? onImage;
  Future<void> Function()? onVideo;
  String videoType = 'video/mp4';
  int videoStatus = 200;

  late final store = SourcesStore.memory(pluginTransport: (_) => this);

  Future<FeedItem> install(String kind,
      {bool withDetail = false, bool search = false}) async {
    await store.load();
    final data =
        utf8.encode(jsonEncode(pluginManifest(kind, detail: withDetail)));
    await store.installPlugin(await store.previewPlugin(data), enableNew: true);
    final sources = search
        ? store.prefs.buildTagSearchSources('sky')
        : store.prefs.buildSources();
    try {
      final source = sources
          .singleWhere((s) => s.key.startsWith('plugin:org.example.$kind:'));
      return (await source.fetchPage()).items.single;
    } finally {
      for (final s in sources) {
        s.dispose();
      }
    }
  }

  @override
  Future<PluginResponse> fetch(
      PluginRequest request, PluginCancellation token) async {
    final uri = request.uri;
    requests.add(uri);
    if (request.kind == PluginRequestKind.image) {
      await onImage?.call();
      return PluginResponse(
          uri, 200, imageBytesFor?.call(uri) ?? samplePluginImage);
    }
    final video = uri.host == 'video.example';
    final row = {
      'id': '42',
      'rating': 'g',
      'tags': ['sky'],
      'page': '/works/42',
      'media': video ? '/movie.mp4' : '/original.png',
      'preview': '/preview.jpg',
      if (video) 'download_url': '/movie.mp4',
      ...overrides,
    };
    return PluginResponse(
        uri,
        200,
        utf8.encode(jsonEncode(
          uri.path.startsWith('/art/')
              ? detail
              : {
                  'items': [row]
                },
        )));
  }

  @override
  http.Client videoClient(Uri file) => MockClient((request) async {
        if (request.url != file ||
            request.followRedirects ||
            request.headers.containsKey('Cookie') ||
            request.headers.containsKey('Referer')) {
          throw StateError('Unexpected plugin video request');
        }
        requests.add(request.url);
        await onVideo?.call();
        final bytes = videoType == 'video/webm'
            ? [0x1a, 0x45, 0xdf, 0xa3, ...videoBytes]
            : videoBytes;
        return http.Response.bytes(bytes, videoStatus,
            headers: {'content-type': videoType});
      });
}
