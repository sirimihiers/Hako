import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/data/plugins/install/source_installations.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:hako/features/discover/data/plugins/network/plugin_transport.dart';
import 'package:hako/features/discover/data/plugins/plugin_feed_source.dart';
import 'package:hako/features/discover/data/plugins/plugin_image_provider.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/source_request_queue.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/video/video_download_catalog.dart';

void main() {
  test('native key, grouping and default capabilities stay unchanged', () {
    const prefs = SourcesPreferences(
      enableHanime: true,
      enableDanbooru: true,
      customSources: [
        CustomSourceConfig(
          id: 'id-42',
          name: 'Gallery',
          type: CustomSourceType.danbooru,
          host: 'danbooru.donmai.us',
        ),
      ],
    );
    final sources = prefs.buildSources();
    addTearDown(() {
      for (final source in sources) {
        source.dispose();
      }
    });
    expect(sources.map((source) => source.key), [
      SourceId.hanime.name,
      SourceId.danbooru.name,
      'custom:id-42',
    ]);
    final descriptor = SourceRegistry.describe(sources.last);
    expect(descriptor.channelKey('test', 'latest'), 'custom:id-42');
    expect(descriptor.siteKey, sources[1].requestSiteKey);
    expect(descriptor.channels.single.features,
        contains(SourcePluginFeature.search));
  });

  test('identity is distinct from channel and version', () {
    SourceDescriptor descriptor(String host, String version) =>
        SourceDescriptor(
          pluginId: 'org.example.site',
          version: version,
          protocol: SourcePluginProtocol.json,
          siteKey: host,
          requestHosts: [host],
          channels: [
            SourceChannel('latest', [SourcePluginFeature.browse])
          ],
        );
    final a = descriptor('gallery.example', '1.0.0');
    final b = descriptor('gallery.example', '1.0.1');
    expect(a.channelKey('one', 'latest'), isNot(a.channelKey('two', 'latest')));
    expect(a.workId('item:42'), b.workId('item:42'));
    expect(a.workId('item:42'),
        isNot(descriptor('other.example', '1.0.0').workId('item:42')));
    expect(() => a.requestHosts.add('other.example'), throwsUnsupportedError);
  });

  test('PluginPage marks incomplete without blocking continuation', () {
    const evidence = FeedSafetyEvidence(
      itemId: 'plugin:org.example.site:gallery.example:abc',
      tags: ['strict'],
      rating: ContentRating.adult,
      hasExplicitAdultRating: true,
    );
    final incomplete = PluginPage(
      items: const [],
      detachedEvidence: const [evidence],
      cursor: 'next',
      incomplete: true,
    ).toFeedPage();
    expect(incomplete.availability, FeedAvailability.incomplete);
    expect(incomplete.partialFailure, isNull);
    expect(incomplete.nextCursor, 'next');
    expect(incomplete.detachedEvidence, [evidence]);

    final failed = PluginPage(
      items: const [],
      detachedEvidence: const [evidence],
      failure: const PluginDocumentError('分页游标重复或超过上限。'),
    ).toFeedPage();
    expect(failed.availability, FeedAvailability.incomplete);
    expect(failed.partialFailure, isA<PluginDocumentError>());
    expect(failed.nextCursor, isNull);

    expect(PluginPage(items: const []).toFeedPage().availability,
        FeedAvailability.upstreamEmpty);
    expect(
      PluginPage(items: const [], detachedEvidence: const [evidence])
          .toFeedPage()
          .availability,
      FeedAvailability.candidates,
    );
  });

  test('image plugins keep media opaque and use the host image provider',
      () async {
    final manifest = _manifest('image');
    final runtime = _runtime(
      manifest,
      jsonEncode({
        'items': [
          {
            'id': '42',
            'media': 'https://gallery.example/image.jpg',
            'tags': ['landscape'],
            'rating': 'g',
          },
        ],
      }),
    );
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final page = await source.fetchPage();
    final item = page.items.single;

    expect(item.kind, MediaKind.image);
    expect(item.mediaUrl, startsWith('hako-plugin-image:'));
    expect(feedImageProvider(item, item.mediaUrl), isA<PluginImageProvider>());
    expect(item.pluginAccess!.canSaveLocally, isTrue);
    source.dispose();
    runtime.dispose();
  });

  test('video plugins expose a direct media URL to the existing player path',
      () async {
    final manifest = _manifest('video');
    final runtime = _runtime(
      manifest,
      jsonEncode({
        'items': [
          {
            'id': '7',
            'media': 'https://gallery.example/video.mp4',
            'download_url': 'https://gallery.example/video.mp4',
            'tags': ['animation'],
            'rating': 'g',
          },
        ],
      }),
    );
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final page = await source.fetchPage();
    final item = page.items.single;

    expect(item.kind, MediaKind.video);
    expect(item.mediaUrl, 'https://gallery.example/video.mp4');
    expect(source.capabilities.supportsVideoMedia, isTrue);
    expect(source.capabilities.supportsImageMedia, isFalse);
    expect(item.pluginAccess!.canSaveLocally, isTrue);
    final client = http.Client();
    addTearDown(client.close);
    final options = await VideoDownloadCatalog(
      client: client,
      enabled: () => true,
      rules: () => const ContentRules(),
    ).options(item);
    expect(options.single.quality, 'mp4:original');
    expect(options.single.url.toString(), item.mediaUrl);
    source.dispose();
    runtime.dispose();
  });

  test('manifest rejects unsupported media kinds', () {
    expect(
      () => SourceManifest.fromBytes(utf8.encode(jsonEncode({
        ..._manifestJson('audio'),
      }))),
      throwsA(isA<SourceManifestProblem>()),
    );
  });

  test('plugin installation persists version history and supports rollback',
      () async {
    final directory = await Directory.systemTemp.createTemp('hako-plugin-');
    addTearDown(() => directory.delete(recursive: true));
    final installations = SourceInstallations(
      directory: () async => directory,
    );
    await installations.load();

    final first = _manifest('image', version: '1.0.0');
    await installations.install(installations.preview(first));
    expect(installations.snapshot.sources, hasLength(1));

    final second = _manifest('image', version: '1.1.0');
    await installations.install(installations.preview(second));
    final installed = installations.snapshot.sources.values.single;
    expect(installed.current.version, '1.1.0');
    expect(installed.previous?.version, '1.0.0');

    await installations.rollback(first.id);
    expect(
        installations.snapshot.sources.values.single.current.version, '1.0.0');
    await installations.setEnabled(first.id, false);
    expect(installations.snapshot.sources.values.single.enabled, isFalse);
    await installations.uninstall(first.id);
    expect(installations.snapshot.sources, isEmpty);
  });

  test('Discover and Search share site and global limits; queued work cancels',
      () async {
    final queue = SourceRequestQueue(globalLimit: 4, siteLimit: 2);
    final requests = <String>[];
    final a = _PausedSource('a', 'same', requests);
    final b = _PausedSource('b', 'same', requests);
    final c = _PausedSource('c', 'same', requests);
    final d = _PausedSource('d', 'other1', requests);
    final e = _PausedSource('e', 'other2', requests);
    final f = _PausedSource('f', 'other3', requests);
    final discover = FeedController(sources: [a, b], requestQueue: queue);
    final search = FeedController(sources: [c, d, e, f], requestQueue: queue);
    final p = discover.refresh();
    final q = search.refresh();
    expect(requests, ['a', 'b', 'd', 'e']);
    search.dispose();
    await q;
    a.finish();
    b.finish();
    await p;
    await Future<void>.delayed(Duration.zero);
    expect(requests, ['a', 'b', 'd', 'e']);
    expect([d.closed, e.closed], everyElement(isTrue));
    discover.dispose();
  });
}

Map<String, Object?> _manifestJson(String media, {String version = '1.0.0'}) =>
    {
      'schemaVersion': 1,
      'id': 'org.example.gallery',
      'name': 'Gallery',
      'version': version,
      'type': 'json',
      'baseUrl': 'https://gallery.example',
      'media': [media],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        }
      ],
      'rules': {
        'browse': '/posts',
        'items': 'items',
        'fields': {
          'id': 'id',
          'media': 'media',
          'tags': 'tags',
          'rating': 'rating',
        },
        'pagination': 'none',
      },
    };

SourceManifest _manifest(String media, {String version = '1.0.0'}) =>
    SourceManifest.fromBytes(
        utf8.encode(jsonEncode(_manifestJson(media, version: version))));

PluginRuntime _runtime(SourceManifest manifest, String body) => PluginRuntime(
      manifest,
      SourceRequestQueue(),
      (_) => _StaticPluginTransport(body),
    );

final class _StaticPluginTransport implements PluginTransport {
  _StaticPluginTransport(this.body);
  final String body;

  @override
  Future<PluginResponse> fetch(
    PluginRequest request,
    PluginCancellation token,
  ) async {
    token.check();
    return PluginResponse(request.uri, 200, utf8.encode(body));
  }
}

final class _PausedSource extends FeedSource {
  _PausedSource(this.key, this.requestSiteKey, this.calls);
  final List<String> calls;
  final _active = Completer<FeedPage>();
  bool closed = false;
  @override
  final String key;
  @override
  final String requestSiteKey;
  @override
  SourceId get id => SourceId.custom;
  @override
  Future<FeedPage> fetchPage({String? cursor}) {
    calls.add(key);
    return _active.future;
  }

  void finish() {
    if (!_active.isCompleted) _active.complete(const FeedPage(items: []));
  }

  @override
  void dispose() {
    closed = true;
    finish();
  }
}
