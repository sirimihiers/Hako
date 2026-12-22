import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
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
import 'package:hako/features/video/online_video.dart';
import 'package:hako/features/video/video_download_catalog.dart';
import 'package:hako/features/video/video_player_page.dart';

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

  test(
      'video plugins keep cover opaque, expose download URL and block direct remote play',
      () async {
    final manifest = _manifest('video', withPreview: true);
    final runtime = _runtime(
      manifest,
      jsonEncode({
        'items': [
          {
            'id': '7',
            'media': 'https://gallery.example/video.mp4',
            'preview': 'https://gallery.example/poster.jpg',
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
    expect(item.thumbnailUrl, startsWith('hako-plugin-image:'));
    expect(
      feedImageProvider(item, item.thumbnailUrl!),
      isA<PluginImageProvider>(),
    );
    expect(
      await item.pluginAccess!.readImage(item.thumbnailUrl!, () => true),
      isNotEmpty,
    );
    await expectLater(
      item.pluginAccess!.readImage(item.mediaUrl, () => true),
      throwsA(isA<PluginDocumentError>()),
    );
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
    await expectLater(
      item.pluginAccess!.readImage(item.thumbnailUrl!, () => true),
      throwsA(isA<PluginCancelled>()),
    );
  });

  testWidgets(
      'openOnlineVideo and VideoPlayerPage block unisolated plugin video URLs',
      (tester) async {
    final manifest = _manifest('video', withPreview: true);
    final runtime = _runtime(
      manifest,
      jsonEncode({
        'items': [
          {
            'id': '8',
            'media': 'https://gallery.example/video.mp4',
            'preview': 'https://gallery.example/poster.jpg',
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
    addTearDown(() {
      source.dispose();
      runtime.dispose();
    });
    final item =
        (await tester.runAsync(() => source.fetchPage()))!.items.single;
    expect(videoHint(item), pluginVideoDirectPlayBlockedMessage);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openOnlineVideo(
                context,
                item,
                nsfwFilter: NsfwFilter.sfwOnly,
              ),
              child: const Text('播放'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerPage), findsNothing);
    expect(find.text(pluginVideoDirectPlayBlockedMessage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    var controllerCreated = false;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          url: item.mediaUrl,
          item: item,
          createController: () {
            controllerCreated = true;
            throw StateError(
                'should never create controller for plugin remote URL');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controllerCreated, isFalse);
    expect(find.text(pluginVideoDirectPlayBlockedMessage), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  test(
      'booru image plugins require verified file_url and respect no-download flags',
      () async {
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'org.example.booru',
      'name': 'Booru',
      'version': '1.0.0',
      'type': 'booru',
      'template': 'moebooru',
      'baseUrl': 'https://booru.example',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse', 'bookmark']
        }
      ],
    })));
    final runtime = _runtime(
      manifest,
      jsonEncode([
        {
          'id': 1,
          'rating': 's',
          'tags': 'sky',
          'file_url': 'https://booru.example/1.png',
          'sample_url': 'https://booru.example/1-sample.jpg',
        },
        {
          'id': 2,
          'rating': 's',
          'tags': 'sky',
          'sample_url': 'https://booru.example/2-sample.jpg',
        },
        {
          'id': 3,
          'rating': 's',
          'tags': 'sky',
          'file_url': 'https://booru.example/3.png',
          'sample_url': 'https://booru.example/3-sample.jpg',
          'is_banned': true,
        },
        {
          'id': 4,
          'rating': 's',
          'tags': 'sky',
          'file_url': 'https://booru.example/4.png',
          'sample_url': 'https://booru.example/4-sample.jpg',
          'downloadable': false,
        },
      ]),
    );
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      source.dispose();
      runtime.dispose();
    });
    final items = (await source.fetchPage()).items;
    expect(items, hasLength(4));
    expect(items[0].hasVerifiedOriginal, isTrue);
    expect(items[0].pluginAccess!.canSaveLocally, isTrue);
    for (final item in items.skip(1)) {
      expect(item.hasVerifiedOriginal, isFalse);
      expect(item.pluginAccess!.canSaveLocally, isFalse);
    }
  });

  test(
      'html single-node multi-tag cannot bypass permanent blacklist in FeedController',
      () async {
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'org.example.htmlblock',
      'name': 'HTML Block',
      'version': '1.0.0',
      'type': 'html',
      'baseUrl': 'https://html.example',
      'media': ['image'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        }
      ],
      'rules': {
        'browse': '/posts',
        'items': '.post',
        'fields': {
          'id': '.id',
          'media': 'img@src',
          'tags': '.tags',
          'rating': '.rating',
        },
        'pagination': 'none',
      },
    })));
    final runtime = _runtime(
      manifest,
      '''
        <div class="post">
          <span class="id">1</span>
          <img src="https://html.example/1.jpg" />
          <div class="tags">loli, anime</div>
          <span class="rating">g</span>
        </div>
        <div class="post">
          <span class="id">2</span>
          <img src="https://html.example/2.jpg" />
          <span class="tags">real_person 1girl</span>
          <span class="rating">g</span>
        </div>
        <div class="post">
          <span class="id">3</span>
          <img src="https://html.example/3.jpg" />
          <span class="tags">safe</span>
          <span class="rating">g</span>
        </div>
        <div class="post">
          <span class="id">3</span>
          <img src="https://html.example/3b.jpg" />
          <div class="tags">1girl loli, cute</div>
          <span class="rating">g</span>
        </div>
      ''',
    );
    final source = PluginFeedSource(
      runtime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    final controller = FeedController(sources: [source]);
    addTearDown(() {
      controller.dispose();
      source.dispose();
      runtime.dispose();
    });
    await controller.refresh();
    expect(controller.items, isEmpty);
  });

  test(
      'duplicate plugin video rows disable download regardless of allowed/forbidden order',
      () async {
    final manifest = SourceManifest.fromBytes(utf8.encode(jsonEncode({
      'schemaVersion': 1,
      'id': 'org.example.dupvideo',
      'name': 'Dup Video',
      'version': '1.0.0',
      'type': 'html',
      'baseUrl': 'https://dupvideo.example',
      'media': ['video'],
      'channels': [
        {
          'id': 'latest',
          'features': ['browse']
        }
      ],
      'rules': {
        'browse': '/videos',
        'items': '.item',
        'fields': {
          'id': '.id',
          'media': 'video@src',
          'tags': '.tags',
          'rating': '.rating',
        },
        'pagination': 'none',
      },
    })));
    const allowedRow = '''
      <div class="item">
        <span class="id">v1</span>
        <video src="https://dupvideo.example/clip.mp4"></video>
        <a download href="https://dupvideo.example/clip.mp4">Download</a>
        <span class="tags">sky</span>
        <span class="rating">g</span>
      </div>
    ''';
    const forbiddenRow = '''
      <div class="item">
        <span class="id">v1</span>
        <video src="https://dupvideo.example/clip.mp4"></video>
        <span class="tags">sky</span>
        <span class="rating">g</span>
      </div>
    ''';
    final allowedOnlyRuntime = _runtime(manifest, allowedRow);
    final allowedOnlySource = PluginFeedSource(
      allowedOnlyRuntime,
      manifest.descriptor.channels.single,
      const PluginQuery(),
    );
    addTearDown(() {
      allowedOnlySource.dispose();
      allowedOnlyRuntime.dispose();
    });
    final allowedItem = (await allowedOnlySource.fetchPage()).items.single;
    expect(allowedItem.hasVerifiedOriginal, isTrue);
    expect(allowedItem.pluginAccess?.canSaveLocally, isTrue);
    expect(
      VideoDownloadCatalog.allowsPlugin(allowedItem, const ContentRules()),
      isTrue,
    );

    for (final html in [allowedRow + forbiddenRow, forbiddenRow + allowedRow]) {
      final runtime = _runtime(manifest, html);
      final source = PluginFeedSource(
        runtime,
        manifest.descriptor.channels.single,
        const PluginQuery(),
      );
      addTearDown(() {
        source.dispose();
        runtime.dispose();
      });
      final items = (await source.fetchPage()).items;
      expect(items, hasLength(1));
      final item = items.single;
      expect(item.hasVerifiedOriginal, isFalse);
      expect(item.pluginAccess?.canSaveLocally, isFalse);
      expect(
        VideoDownloadCatalog.allowsPlugin(item, const ContentRules()),
        isFalse,
      );
    }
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

Map<String, Object?> _manifestJson(
  String media, {
  String version = '1.0.0',
  bool withPreview = false,
}) =>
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
          if (withPreview) 'preview': 'preview',
          'tags': 'tags',
          'rating': 'rating',
        },
        'pagination': 'none',
      },
    };

SourceManifest _manifest(
  String media, {
  String version = '1.0.0',
  bool withPreview = false,
}) =>
    SourceManifest.fromBytes(utf8.encode(jsonEncode(
        _manifestJson(media, version: version, withPreview: withPreview))));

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
