import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart'
    show ImageCache, ImageConfiguration, ImageInfo, ImageStreamListener;
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/hanime_feed_cache.dart';
import 'package:hako/features/discover/feed_original_image.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/settings/data/cache_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class _DecodedCache extends ImageCache {
  int bytes = 64;
  int clears = 0;

  @override
  int get currentSizeBytes => bytes;

  @override
  void clear() {
    clears++;
    bytes = 0;
  }
}

FeedItem _item(String id) => FeedItem(
      id: 'hanime:$id',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.adult,
      mediaUrl: '',
      pageUrl: 'https://example.test/watch/$id',
      authorName: 'Synthetic fixture',
      tags: const [],
      publishedAt: DateTime.utc(2026),
    );

void main() {
  late Directory sandbox;
  late File metadata;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('hako_owned_cache_test_');
    metadata = File(p.join(sandbox.path, 'hanime_feed_cache.json'));
  });
  tearDown(() => sandbox.delete(recursive: true));

  test('image memory clears separately and reports retained size', () async {
    await metadata.writeAsBytes(List.filled(23, 0));
    final decoded = _DecodedCache();
    var encoded = 8;
    final service = CacheStorageService(
      hanimeCache: HanimeFeedCache(resolveFile: () async => metadata),
      decodedCache: () => decoded,
      readEncodedBytes: () => encoded,
      clearEncoded: () => encoded = 0,
    );
    final before = await service.inspect();
    expect(before.hanimeMetadataBytes, 23);
    expect(before.imageMemory.encodedBytes, 8);
    expect(before.imageMemory.decodedBytes, 64);
    expect(before.imageMemory.totalBytes, 72);

    final after = await service.clear(CacheStorageCategory.imageMemory);
    expect(after.hanimeMetadataBytes, 23);
    expect(after.imageMemory.totalBytes, 0);
    expect(decoded.clears, 1);
    expect(await metadata.length(), 23);
  });

  testWidgets('clearing real image memory does not interrupt ongoing loads',
      (tester) async {
    final decoded = _DecodedCache();
    final service = CacheStorageService(
      hanimeCache: HanimeFeedCache(resolveFile: () async => metadata),
      decodedCache: () => decoded,
    );
    await tester.runAsync(() async {
      FeedOriginalImage.clearEncodedCache();
      final pixels = await createTestImage(width: 4, height: 2);
      final png = (await pixels.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
      pixels.dispose();

      final fetching = Completer<void>();
      final release = Completer<void>();
      Future<void> load(String file) async {
        final stream = FeedOriginalImage(
          'https://example.test/$file.png',
          headers: const {},
        ).resolve(const ImageConfiguration());
        final painted = Completer<ImageInfo>();
        final listener = ImageStreamListener(
          (image, _) => painted.complete(image),
          onError: (Object error, StackTrace? stack) {
            painted.completeError(error, stack);
          },
        );
        stream.addListener(listener);
        try {
          final image = await painted.future;
          expect(image.image.width, 4);
          image.dispose();
        } finally {
          stream.removeListener(listener);
        }
      }

      await http.runWithClient(() async {
        await load('first');
        expect((await service.inspect()).imageMemory.encodedBytes, png.length);
        final pending = load('delayed');
        await fetching.future;

        final after = await service.clear(CacheStorageCategory.imageMemory);
        expect(after.imageMemory.totalBytes, 0);
        release.complete();
        await pending;
        // The pending request yielded a frame but did not re-seed old cache.
        expect((await service.inspect()).imageMemory.encodedBytes, 0);

        await load('new-request');
        expect((await service.inspect()).imageMemory.encodedBytes, png.length);
        await service.clear(CacheStorageCategory.imageMemory);
      },
          () => MockClient((request) async {
                if (request.url.path == '/delayed.png') {
                  fetching.complete();
                  await release.future;
                }
                return http.Response.bytes(png, 200);
              }));
    });
  });

  test('Hanime metadata clear removes only named cache, never saved files',
      () async {
    final cache = HanimeFeedCache(resolveFile: () async => metadata);
    final preserved = <File>[
      File(p.join(sandbox.path, 'saved.sqlite')),
      File(p.join(sandbox.path, 'saved_tmp', 'active.part')),
      File(p.join(sandbox.path, 'Downloads', 'user-image.jpg')),
      File(p.join(sandbox.path, 'saved', 'collection-picture.jpg')),
      File(p.join(sandbox.path, 'sessions.json')),
    ];
    for (final file in preserved) {
      await file.create(recursive: true);
      await file.writeAsString('fixture sentinel');
    }
    final decoded = _DecodedCache();
    final service = CacheStorageService(
      hanimeCache: cache,
      decodedCache: () => decoded,
      readEncodedBytes: () => 9,
      clearEncoded: () => fail('Unrelated memory cache must not be cleared'),
    );
    expect((await service.inspect()).hanimeMetadataBytes, 0);
    final firstWrite = cache.write(_item('old'));
    final clear = service.clear(CacheStorageCategory.hanimeMetadata);
    await firstWrite; // A write which was queued before clear can't restore it.
    final after = await clear;
    expect(after.hanimeMetadataBytes, 0);
    expect(after.imageMemory.totalBytes, 73);
    expect(decoded.clears, 0);
    expect(await metadata.exists(), isFalse);
    expect(cache.read('hanime:old'), isNull);
    for (final file in preserved) {
      expect(await file.readAsString(), 'fixture sentinel');
    }
    await cache.write(_item('new'));
    expect(await cache.diskBytes(), greaterThan(0));
    expect(cache.read('hanime:new'), isNotNull);
  });

  test('an older asynchronous read cannot restore cleared metadata', () async {
    final stale = File(p.join(sandbox.path, 'stale-copy.json'));
    await HanimeFeedCache(resolveFile: () async => stale).write(_item('stale'));
    final pending = Completer<File>();
    var calls = 0;
    final cache = HanimeFeedCache(
      resolveFile: () => ++calls == 1 ? pending.future : Future.value(metadata),
    );
    final load = cache.load();
    await cache.clearStorage();
    pending.complete(stale);
    await load;
    expect(cache.read('hanime:stale'), isNull);
    expect(await stale.exists(), isTrue);
  });

  test('unavailable path stays unknown rather than zero; clear reports error',
      () async {
    final service = CacheStorageService(
      hanimeCache: HanimeFeedCache(
        resolveFile: () async => throw const FileSystemException('unavailable'),
      ),
      decodedCache: () => _DecodedCache(),
      readEncodedBytes: () => 0,
    );
    expect((await service.inspect()).hanimeMetadataBytes, isNull);
    await expectLater(
      service.clear(CacheStorageCategory.hanimeMetadata),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('symlink is not measured, loaded, overwritten, or cleared', () async {
    final target = File(p.join(sandbox.path, 'saved.sqlite'));
    await target.writeAsString('do not delete');
    final link = Link(metadata.path);
    await link.create(target.path);
    final cache = HanimeFeedCache(resolveFile: () async => metadata);
    expect(await cache.diskBytes(), isNull);
    await cache.load();
    await cache.write(_item('replacement'));
    await expectLater(
        cache.clearStorage(), throwsA(isA<FileSystemException>()));
    expect(await link.exists(), isTrue);
    expect(await target.readAsString(), 'do not delete');
  }, skip: Platform.isWindows ? 'Symbolic links may require elevation' : false);
}
