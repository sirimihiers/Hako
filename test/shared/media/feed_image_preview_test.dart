import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart' show sensitiveBlurEnabled;
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/data/pixiv_original_resolver.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/feed_original_image.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/plugin_work_access.dart';
import 'package:hako/features/discover/original_request_queue.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:hako/shared/media/image_view_load_issue.dart';
import 'package:hako/shared/media/media_thumbnail.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _thumbnail =
    'https://i.pximg.net/c/240x480/img-master/img/2026/12/01/00/00/00/1_p0_square1200.jpg';
const _master =
    'https://i.pximg.net/img-master/img/2026/12/01/00/00/00/1_p0_master1200.jpg';

FeedItem _item({
  String id = 'pixiv:1',
  String thumbnail = _thumbnail,
  String master = _master,
  MediaKind kind = MediaKind.image,
}) =>
    FeedItem(
      id: id,
      source: SourceId.custom,
      kind: kind,
      rating: ContentRating.general,
      mediaUrl: master,
      pageUrl: 'https://www.pixiv.net/artworks/1',
      thumbnailUrl: thumbnail,
      authorName: 'Synthetic fixture',
      tags: const [],
      publishedAt: DateTime.utc(2026),
      width: 1400,
      height: 2000,
    );

class _PendingImage extends ImageProvider<_PendingImage> {
  final source = Completer<ImageInfo>();
  int loads = 0;

  @override
  Future<_PendingImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
      _PendingImage key, ImageDecoderCallback decode) {
    loads++;
    return OneFrameImageStreamCompleter(source.future);
  }
}

RawImage _rendered(WidgetTester tester, Finder parent) => find
    .descendant(of: parent, matching: find.byType(RawImage))
    .evaluate()
    .where((element) => (element.widget as RawImage).image != null)
    .last
    .widget as RawImage;

Future<ImageInfo> _frame(WidgetTester tester, int width) async =>
    (await tester.runAsync(() async =>
        ImageInfo(image: await createTestImage(width: width, height: 2))))!;

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  const original =
      'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/1_p0.png';

  test('Pixiv card labels only source-confirmed multi-image works', () {
    FeedItem parsed(Map<String, Object> extra) => parsePixivIllustMap({
          'id': '1',
          'url': _thumbnail,
          ...extra,
        })!;
    expect(feedMediaCardData(parsed({}), revealed: false).metaRight, isNull);
    expect(
        feedMediaCardData(parsed({'pageCount': 1}), revealed: false).metaRight,
        isNull);
    final multi = parsed({'illust_page_count': '3'}).withRatingEvidence(
        rating: ContentRating.sensitive,
        pixivXRestrict: null,
        hasExplicitAdultRating: false);
    expect(feedMediaCardData(multi, revealed: false).metaRight, '1/3');
  });

  test('formatMediaDuration and feedMediaCardData metaRight rules', () {
    expect(formatMediaDuration(null), isNull);
    expect(formatMediaDuration(0), isNull);
    expect(formatMediaDuration(-10), isNull);
    expect(formatMediaDuration(5), '00:05');
    expect(formatMediaDuration(225), '03:45');
    expect(formatMediaDuration(3600), '1:00:00');
    expect(formatMediaDuration(3725), '1:02:05');

    final timedVideo = FeedItem(
      id: 'danbooru:99',
      source: SourceId.danbooru,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: 'https://cdn.example.test/v.mp4',
      pageUrl: 'https://danbooru.donmai.us/posts/99',
      authorName: 'Video Author',
      tags: const [],
      publishedAt: DateTime.utc(2026),
      durationSeconds: 225,
    );
    expect(feedMediaCardData(timedVideo, revealed: false).metaRight, '03:45');

    final untimedVideo = FeedItem(
      id: 'bluesky:99',
      source: SourceId.bluesky,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: 'https://video.example.test/v.m3u8',
      pageUrl: 'https://bsky.app/profile/a/post/1',
      authorName: 'Video Author',
      tags: const [],
      publishedAt: DateTime.utc(2026),
    );
    expect(feedMediaCardData(untimedVideo, revealed: false).metaRight, isNull);
  });

  test('gallery keeps Pixiv order, missing slots and original-only URLs',
      () async {
    const third =
        'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/1_p2.png';
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/ajax/illust/1/pages');
      return http.Response(
          jsonEncode({
            'error': false,
            'body': [
              {
                'urls': {'original': original}
              },
              {
                'urls': {'original': 'https://other.invalid/img-original/x.png'}
              },
              {
                'urls': {'original': third}
              },
            ],
          }),
          200);
    });
    final resolver =
        PixivOriginalResolver(bridge: PixivHttpBridge(client: client));
    addTearDown(resolver.dispose);
    final results = await Future.wait<Object?>([
      resolver.resolve(_item(), cookie: 'fixture=1', stillNeeded: () => true),
      resolver.resolvePages(_item(),
          cookie: 'fixture=1', stillNeeded: () => true),
    ]);
    expect(results, [
      original,
      [original, null, third]
    ]);
    expect(calls, 1);
  });

  testWidgets('artwork gallery swipes in order without loading unviewed pages',
      (tester) async {
    final first = _PendingImage();
    final second = _PendingImage();
    final third = _PendingImage();
    var metadataCalls = 0;
    await tester.pumpWidget(_host(ChannelImageViewerPage(
      imageProvider: first,
      loadGallery: (_, __, ___, {retryPage}) async {
        metadataCalls++;
        return [first, second, third];
      },
    )));
    await tester.pump();
    first.source.complete(await _frame(tester, 2));
    await tester.pump();
    expect(metadataCalls, 1);
    expect(find.text('1/3'), findsOneWidget);
    expect(second.loads, 0);
    expect(third.loads, 0);
    final canvas = find.byType(InteractiveViewer);
    await tester.drag(canvas, const Offset(-220, 0));
    await tester.pump();
    expect(find.text('2/3'), findsOneWidget);
    expect(second.loads, 1);
    expect(third.loads, 0);
    second.source.complete(await _frame(tester, 3));
    await tester.pump();
    await tester.drag(canvas, const Offset(0, -160));
    await tester.pump();
    expect(find.text('2/3'), findsOneWidget);
    await tester.drag(canvas, const Offset(-220, 0));
    await tester.pump();
    expect(find.text('3/3'), findsOneWidget);
    expect(third.loads, 1);
    third.source.complete(await _frame(tester, 4));
    await tester.pump();
    await tester.drag(canvas, const Offset(220, 0));
    await tester.pump();
    expect(find.text('2/3'), findsOneWidget);
    expect(metadataCalls, 1);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('missing original retries only after request and keeps its page',
      (tester) async {
    final first = _PendingImage();
    final second = _PendingImage();
    final retries = <bool>[];
    await tester.pumpWidget(_host(ChannelImageViewerPage(
      imageProvider: first,
      loadGallery: (retry, __, ___, {retryPage}) async {
        retries.add(retry);
        return [first, retry ? second : null];
      },
    )));
    first.source.complete(await _frame(tester, 2));
    await tester.pump();
    await tester.drag(find.byType(InteractiveViewer), const Offset(-220, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('这张原图暂时无法加载'), findsOneWidget);
    expect(retries, [false]);
    await tester.tap(find.text('重试原图'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(retries, [false, true]);
    second.source.complete(await _frame(tester, 3));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    expect(find.text('这张原图暂时无法加载'), findsNothing);
  });

  test('grid prefers the exact source original, decodes to its display budget',
      () {
    expect(feedImageDecodeWidth(180, 1), 256);
    expect(feedImageDecodeWidth(180, 3), 640);
    expect(feedImageDecodeWidth(800, 3), 2048);
    expect(feedImageDecodeWidth(double.infinity, 3), 384);
    expect(bestFeedImageUrl(_item()), _master);
    expect(bestFeedImageUrl(_item(master: original)), original);
    expect(bestFeedImageUrl(_item(kind: MediaKind.video)), isNull);
    final resized =
        feedGridImage(_item(), original, 1280, original: true) as ResizeImage;
    expect((resized.imageProvider as FeedOriginalImage).url, original);
    expect(resized.width, 1280);
    expect(resized.height, 2560);
    expect(resized.allowUpscaling, isFalse);
    expect(resized.policy, ResizeImagePolicy.fit);
  });

  test('Pixiv metadata uses its authoritative URL, ordered pages and dedupe',
      () async {
    final calls = <String>[];
    final response = Completer<http.Response>();
    final client = MockClient((request) {
      calls.add(request.url.path);
      return response.future;
    });
    final resolver =
        PixivOriginalResolver(bridge: PixivHttpBridge(client: client));
    addTearDown(client.close);
    addTearDown(resolver.dispose);
    final first = resolver.resolve(_item(),
        cookie: 'synthetic_session', stillNeeded: () => true);
    final duplicate = resolver.resolve(_item(),
        cookie: 'synthetic_session', stillNeeded: () => true);
    response.complete(http.Response(
        jsonEncode({
          'body': [
            {
              'urls': {'original': original}
            },
          ],
        }),
        200));
    expect(await first, original);
    expect(await duplicate, original);
    expect(calls, ['/ajax/illust/1/pages']);
    expect(await resolver.resolve(_item(), cookie: '', stillNeeded: () => true),
        isNull);
    expect(
        await resolver.resolve(_item(id: 'pixiv:2'),
            cookie: 'synthetic_session', stillNeeded: () => false),
        isNull);
    expect(calls, hasLength(1));

    final item = parsePixivIllustMap({
      'id': '1',
      'url': _thumbnail,
      'urls': {'original': original}
    });
    expect(item?.mediaUrl, original);
    expect(item?.thumbnailUrl, _thumbnail);
    expect(pixivOriginalUrl('https://invalid.example/img-original/file.png'),
        isNull);
  });

  test('fullscreen does not mistake Pixiv master for an original', () async {
    final thumbnail = feedGridImage(_item(), _thumbnail, 384);
    final requests = <bool>[];
    final plan = feedFullscreenImagePlan(
      _item(),
      visibleOriginalUrl: _master,
      visiblePreview: thumbnail,
      resolveOriginal: (_, needs, {refresh = false}) async {
        expect(needs(), isTrue);
        requests.add(refresh);
        return refresh ? original : null;
      },
    );
    expect(plan.resolveOnOpen, isTrue);
    expect(plan.preview, same(thumbnail));
    await expectLater(plan.resolve!(false, () => true),
        throwsA(ImageViewLoadIssue.originalUnavailable));
    final resolved = await plan.resolve!(true, () => true) as FeedOriginalImage;
    expect(resolved.url, original);
    expect(resolved.headers['Referer'], 'https://www.pixiv.net/');
    expect(resolved.headers['Cookie'], isNull);
    expect(requests, [false, true]);
  });

  test('explicit refresh re-reads Pixiv pages instead of stale cached metadata',
      () async {
    var requests = 0;
    final alternate = original.replaceFirst('1_p0.png', '1_p0.jpg');
    final client = MockClient((request) async {
      expect(request.url.path, '/ajax/illust/1/pages');
      return http.Response(
          jsonEncode({
            'body': [
              {
                'urls': {'original': requests++ == 0 ? original : alternate}
              }
            ],
          }),
          200);
    });
    final resolver =
        PixivOriginalResolver(bridge: PixivHttpBridge(client: client));
    addTearDown(resolver.dispose);
    addTearDown(client.close);
    Future<String?> lookup({bool refresh = false}) => resolver.resolve(
          _item(),
          cookie: 'synthetic-session',
          stillNeeded: () => true,
          refresh: refresh,
        );
    expect(await lookup(), original);
    expect(await lookup(), original);
    expect(await lookup(refresh: true), alternate);
    expect(await lookup(), alternate);
    expect(requests, 2);
  });

  testWidgets('fullscreen keeps preview on HTTP 403 and can retry original',
      (tester) async {
    final initial = _PendingImage();
    final thumbnail = _PendingImage();
    final retriedOriginal = _PendingImage();
    final lowFrame = await _frame(tester, 32);
    final highFrame = await _frame(tester, 96);
    var retries = 0;
    await tester.pumpWidget(_host(ChannelImageViewerPage(
      imageProvider: initial,
      previewImageProvider: thumbnail,
      resolveOriginal: (retry, stillOpen) async {
        expect(retry, isTrue);
        expect(stillOpen(), isTrue);
        retries++;
        return retriedOriginal;
      },
    )));
    thumbnail.source.complete(lowFrame);
    await tester.pumpAndSettle();
    initial.source.completeError(NetworkImageLoadException(
      statusCode: 403,
      uri: Uri.parse('https://i.pximg.net/img-original/private-path.png'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('原图访问被拒绝（HTTP 403） · 预览'), findsOneWidget);
    expect(find.textContaining('private-path'), findsNothing);
    expect(
        tester.widget<RawImage>(find.byType(RawImage).last).image?.width, 32);
    await tester.tap(find.text('重试原图'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(retries, 1);
    retriedOriginal.source.complete(highFrame);
    await tester.pumpAndSettle();
    expect(find.text('重试原图'), findsNothing);
    expect(
        tester.widget<RawImage>(find.byType(RawImage).last).image?.width, 96);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同作品仅补元数据时不丢进行中的原图，也不重新解析', (tester) async {
    final pending = Completer<String?>();
    var requests = 0;
    late bool Function() needed;
    Widget card(FeedItem item) => _host(Center(
          child: SizedBox(
            width: 160,
            child: FeedChannelCard(
              item: item,
              revealed: false,
              resolveOriginal: (_, check) {
                requests++;
                needed = check;
                return pending.future;
              },
              onTap: (_, __, ___) {},
            ),
          ),
        ));
    final initial = _item();
    final detail = parsePixivIllustMap({
      'id': '1',
      'pageCount': 3,
      'title': 'New title',
      'url': _thumbnail,
    })!;
    final enriched = initial.fillMissingMetadata(detail);
    expect(enriched.pixivPageCount, 3);
    await tester.pumpWidget(card(initial));
    expect(requests, 1);
    await tester.pumpWidget(card(enriched));
    expect(needed(), isTrue);
    pending.complete(original);
    await tester.pumpAndSettle();
    final tile = tester.widget<MediaThumbnail>(find.byType(MediaThumbnail));
    final provider = (tile.image! as ResizeImage).imageProvider;
    expect(provider, isA<FeedOriginalImage>());
    expect((provider as FeedOriginalImage).url, original);
    expect(requests, 1);
  });

  testWidgets('切换作品、收紧模糊、重进和卸载均阻断旧回调', (tester) async {
    final previous = sensitiveBlurEnabled.value;
    sensitiveBlurEnabled.value = true;
    addTearDown(() => sensitiveBlurEnabled.value = previous);
    final pending = <Completer<String?>>[];
    final checks = <bool Function()>[];
    Widget card(FeedItem item, {bool revealed = false}) => _host(Center(
          child: SizedBox(
            width: 160,
            child: FeedChannelCard(
              item: item,
              revealed: revealed,
              resolveOriginal: (_, check) {
                checks.add(check);
                pending.add(Completer<String?>());
                return pending.last.future;
              },
              onTap: (_, __, ___) {},
            ),
          ),
        ));
    final first = _item();
    await tester.pumpWidget(card(first));
    await tester.pumpWidget(card(_item(id: 'pixiv:2')));
    expect(checks.first(), isFalse);
    await tester.pumpWidget(card(first));
    expect(checks.first(), isFalse, reason: '相同 ID 返回不能复用旧请求');
    final restricted = first.withRatingEvidence(
      rating: ContentRating.sensitive,
      pixivXRestrict: null,
      hasExplicitAdultRating: false,
    );
    await tester.pumpWidget(card(restricted));
    expect(pending, hasLength(3));
    expect(checks.last(), isFalse);
    for (final request in pending) {
      request.complete(original);
    }
    await tester.pumpAndSettle();
    final tile = tester.widget<MediaThumbnail>(find.byType(MediaThumbnail));
    expect((tile.image! as ResizeImage).imageProvider, isA<NetworkImage>());
    await tester.pumpWidget(card(restricted, revealed: true));
    expect(pending, hasLength(4));
    expect(checks.last(), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(checks.last(), isFalse);
    pending.last.complete(original);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('only painted tiles ask for Pixiv originals with a scroll cache',
      (tester) async {
    final originalLookups = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView.builder(
            scrollCacheExtent: const ScrollCacheExtent.pixels(1500),
            itemCount: 20,
            itemExtent: 250,
            itemBuilder: (_, i) => Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 120,
                child: FeedChannelCard(
                  item: _item(id: 'pixiv:$i'),
                  revealed: false,
                  resolveOriginal: (item, _) async {
                    originalLookups.add(item.id);
                    return original;
                  },
                  onTap: (_, __, ___) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(originalLookups, contains('pixiv:0'));
    expect(originalLookups, isNot(contains('pixiv:5')));
    await tester.drag(find.byType(ListView), const Offset(0, -1280));
    await tester.pumpAndSettle();
    expect(originalLookups, contains('pixiv:5'));
  });

  testWidgets('Danbooru detail and fullscreen decode the exact original',
      (tester) async {
    const original = 'https://cdn.donmai.us/original/fixture.png';
    const sample = 'https://cdn.donmai.us/sample/sample-fixture.jpg';
    final item = parseDanbooruPosts([
      {
        'id': 101,
        'file_ext': 'png',
        'rating': 'g',
        'file_url': original,
        'large_file_url': sample,
      },
    ]).single;
    final bytes = (await tester.runAsync(() async {
      final frame = await createTestImage(width: 120, height: 60);
      final data = await frame.toByteData(format: ui.ImageByteFormat.png);
      frame.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final requests = <Uri>[];

    await http.runWithClient(() async {
      Future<void> expectOriginal(Widget child) async {
        await tester.pumpWidget(_host(child));
        for (var i = 0; i < 20; i++) {
          final images = tester.widgetList<RawImage>(find.byType(RawImage));
          if (images.any((image) => image.image?.width == 120)) return;
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        fail('Expected a decoded Danbooru original frame');
      }

      await expectOriginal(feedDetailPreview(item, null, null)!);
      final plan = feedFullscreenImagePlan(
        item,
        visibleOriginalUrl: null,
        visiblePreview: null,
      );
      await plan.initial.evict();
      await expectOriginal(ChannelImageViewerPage(imageProvider: plan.initial));
      expect(requests, [Uri.parse(original), Uri.parse(original)]);
    },
        () => MockClient((request) async {
              requests.add(request.url);
              expect(request.headers['Referer'], item.pageUrl);
              if (request.headers['User-Agent'] !=
                  'hako/0.1 (personal anime archive)') {
                return http.Response('Challenge', 403,
                    headers: {'cf-mitigated': 'challenge'});
              }
              return http.Response.bytes(bytes, 200, headers: {
                'cache-control': 'no-store',
                'content-type': 'image/png'
              });
            }));

    expect(feedNetworkImage(item, sample).headers, {
      'User-Agent': 'hako/0.1 (personal anime archive)',
      'Referer': 'https://danbooru.donmai.us/posts/101',
    });
  });

  testWidgets('resized grid and full-size detail share original response bytes',
      (tester) async {
    final bytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 180, height: 5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final requests = <Uri>[];
    const directOriginal = 'https://images.example.test/source-native.png';

    await http.runWithClient(() async {
      final original = FeedOriginalImage(directOriginal, headers: const {});
      Future<void> render(ImageProvider<Object> provider) async {
        final decoded = Completer<void>();
        await tester.pumpWidget(_host(Image(
          image: provider,
          frameBuilder: (_, child, f, synchronous) {
            if ((f != null || synchronous) && !decoded.isCompleted) {
              decoded.complete();
            }
            return child;
          },
        )));
        for (var i = 0; i < 12 && !decoded.isCompleted; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        expect(decoded.isCompleted, isTrue);
      }

      await render(ResizeImage(original, width: 90));
      expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 90);
      await render(original);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 180);
      expect(requests, [Uri.parse(directOriginal)]);
    },
        () => MockClient((request) async {
              requests.add(request.url);
              return http.Response.bytes(bytes, 200);
            }));
  });

  testWidgets('foreground bytes promote the same queued cover without waiting',
      (tester) async {
    final bytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 180, height: 5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final calls = <int>[];
    final blockers = List.generate(3, (_) => Completer<void>());
    final client = MockClient((request) async {
      final index = int.parse(request.url.path.substring(1));
      calls.add(index);
      if (index < 3) await blockers[index].future;
      return http.Response.bytes(bytes, 200);
    });
    final listeners = <void Function()>[];
    addTearDown(() {
      for (final cleanUp in listeners) {
        cleanUp();
      }
    });
    Future<void> listen(ImageProvider<Object> provider) {
      final stream = provider.resolve(ImageConfiguration.empty);
      final complete = Completer<void>();
      final listener = ImageStreamListener(
        (frame, _) {
          frame.dispose();
          if (!complete.isCompleted) complete.complete();
        },
        onError: (error, stack) {
          if (!complete.isCompleted) complete.completeError(error, stack);
        },
      );
      stream.addListener(listener);
      listeners.add(() => stream.removeListener(listener));
      return complete.future;
    }

    ImageProvider<Object> provider(int id, {bool foreground = false}) =>
        FeedOriginalImage('https://images.example.test/$id',
            headers: const {}, foreground: foreground);

    await http.runWithClient(() async {
      final stalled = [for (int i = 0; i < 3; i++) listen(provider(i))];
      final blocked = listen(ResizeImage(provider(3), width: 90));
      final pendingSame = listen(ResizeImage(provider(4), width: 90));
      await tester.pump();
      expect(calls, [0, 1, 2]);
      final focus = OriginalImageFocus();
      addTearDown(focus.close);
      final full = listen(provider(4, foreground: true));
      await tester.pump();
      expect(calls, [0, 1, 2, 4]);
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await Future.wait([full, pendingSame]);
      blockers.first.complete();
      var oldestComplete = false;
      unawaited(stalled.first.then((_) => oldestComplete = true));
      for (var i = 0; i < 15 && !oldestComplete; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(oldestComplete, isTrue);
      expect(calls, [0, 1, 2, 4],
          reason: 'detail blocks new background starts');
      focus.close();
      await tester.pump();
      expect(calls, [0, 1, 2, 4, 3]);
      blockers[1].complete();
      blockers[2].complete();
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await Future.wait([blocked, ...stalled]);
    }, () => client);
  });

  testWidgets('detail paints cached thumbnail before deferred HD frame',
      (tester) async {
    final thumbnail = _PendingImage();
    final hd = _PendingImage();
    final lowFrame = await _frame(tester, 30);
    final hdFrame = await _frame(tester, 90);
    await tester
        .pumpWidget(_host(MediaThumbnail(isVideo: false, image: thumbnail)));
    thumbnail.source.complete(lowFrame);
    await tester.pumpAndSettle();
    expect(_rendered(tester, find.byType(MediaThumbnail)).image?.width, 30);

    await tester.pumpWidget(_host(ProgressiveFeedImage(
      image: hd,
      placeholder: thumbnail,
      aspectRatio: 1,
    )));
    await tester.pump();
    final detail = find.byType(ProgressiveFeedImage);
    expect(_rendered(tester, detail).image?.width, 30);
    expect(thumbnail.loads, 1);
    expect(hd.loads, 1);

    hd.source.complete(hdFrame);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final opacities = find
        .descendant(of: detail, matching: find.byType(Opacity))
        .evaluate()
        .map((element) => (element.widget as Opacity).opacity);
    expect(
      opacities.any((opacity) => opacity > 0 && opacity < 1),
      isTrue,
      reason: 'current fade opacities: $opacities',
    );
    expect(
      find.descendant(of: detail, matching: find.byType(RawImage)),
      findsNWidgets(2),
      reason: 'the decoded original fades over the still-mounted preview',
    );
    await tester.pumpAndSettle();
    expect(_rendered(tester, detail).image?.width, 90);
    expect(
      find.descendant(of: detail, matching: find.byType(RawImage)),
      findsOneWidget,
    );
  });

  testWidgets('synchronously cached detail image renders fully opaque',
      (tester) async {
    Future<MemoryImage> memoryImage(int width) async =>
        (await tester.runAsync(() async {
          final image = await createTestImage(width: width, height: 40);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          return MemoryImage(data!.buffer.asUint8List());
        }))!;

    final original = await memoryImage(90);
    final preview = await memoryImage(30);
    await tester.pumpWidget(_host(const SizedBox()));
    final context = tester.element(find.byType(Scaffold));
    await tester.runAsync(() => precacheImage(original, context));
    await tester.pump();

    await tester.pumpWidget(_host(ProgressiveFeedImage(
      image: original,
      placeholder: preview,
      aspectRatio: 2.25,
    )));
    await tester.pump();

    final detail = find.byType(ProgressiveFeedImage);
    expect(_rendered(tester, detail).image?.width, 90);
    expect(
      find.descendant(of: detail, matching: find.byType(Opacity)),
      findsNothing,
      reason: 'a hot cache hit should not run the asynchronous fade',
    );
    await tester.pump();
    expect(
      find.descendant(of: detail, matching: find.byType(RawImage)),
      findsOneWidget,
    );
  });

  testWidgets('failed high quality grid and detail retain original thumbnail',
      (tester) async {
    final thumbnail = _PendingImage();
    final gridUpgrade = _PendingImage();
    final hd = _PendingImage();
    final lowFrame = await _frame(tester, 30);
    var fallbacks = 0;
    await tester.pumpWidget(_host(MediaThumbnail(
      isVideo: false,
      image: gridUpgrade,
      fallbackImage: thumbnail,
      onUseFallback: () => fallbacks++,
    )));
    gridUpgrade.source.completeError(StateError('synthetic CDN failure'));
    await tester.pump();
    thumbnail.source.complete(lowFrame);
    await tester.pumpAndSettle();
    expect(fallbacks, greaterThan(0));
    expect(_rendered(tester, find.byType(MediaThumbnail)).image?.width, 30);

    await tester.pumpWidget(_host(ProgressiveFeedImage(
      image: hd,
      placeholder: thumbnail,
      aspectRatio: 1,
    )));
    hd.source.completeError(StateError('synthetic HD failure'));
    await tester.pumpAndSettle();
    expect(
        _rendered(tester, find.byType(ProgressiveFeedImage)).image?.width, 30);
    expect(thumbnail.loads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'cold path placeholder respects known clamped aspectRatio and falls back to 140 when unknown',
      (tester) async {
    final pending = _PendingImage();
    await tester.pumpWidget(_host(SizedBox(
      width: 200,
      child: ProgressiveFeedImage(
        image: pending,
        aspectRatio: 0.25, // 应被 clamp 到 0.45 -> 高度 = 200 / 0.45
        hasKnownDimensions: true,
      ),
    )));
    await tester.pumpAndSettle();
    final knownHeight =
        tester.getSize(find.byType(ProgressiveFeedImage)).height;
    expect(knownHeight, closeTo(200 / 0.45, 0.1));

    await tester.pumpWidget(_host(SizedBox(
      width: 200,
      child: ProgressiveFeedImage(
        image: pending,
        aspectRatio: 0.85,
        hasKnownDimensions: false,
      ),
    )));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(ProgressiveFeedImage)).height, 140);
  });

  testWidgets(
      'detail ProgressiveFeedImage preserves FeedOriginalImage provider for zero-wait fullscreen handoff',
      (tester) async {
    final bytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 240, height: 120);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    const url = 'https://images.example.test/4k-detail.png';
    ImageProvider<Object>? renderedFrame;

    await http.runWithClient(() async {
      final original = FeedOriginalImage(url, headers: const {});
      await tester.pumpWidget(_host(ProgressiveFeedImage(
        image: original,
        aspectRatio: 2.0,
        onRenderedFrame: (provider) => renderedFrame = provider,
      )));
      for (var i = 0; i < 20 && renderedFrame == null; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(renderedFrame, same(original));
      expect(_rendered(tester, find.byType(ProgressiveFeedImage)).image?.width,
          240);
    }, () => MockClient((_) async => http.Response.bytes(bytes, 200)));
  });

  testWidgets(
      'FeedChannelCard retains already-loaded fullUrl when scrolled slightly off-viewport',
      (tester) async {
    final bytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 120, height: 120);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    var full0Requests = 0;
    final items = List.generate(
      12,
      (i) => FeedItem(
        id: 'danbooru:$i',
        source: SourceId.danbooru,
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://images.example.test/full_$i.png',
        thumbnailUrl: 'https://images.example.test/thumb_$i.png',
        pageUrl: 'https://danbooru.donmai.us/posts/$i',
        authorName: 'Author $i',
        tags: const ['original'],
        publishedAt: DateTime.utc(2026),
        width: 120,
        height: 120,
      ),
    );
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ListView.builder(
            scrollCacheExtent: const ScrollCacheExtent.pixels(800),
            itemCount: items.length,
            itemExtent: 260,
            itemBuilder: (_, i) => Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 160,
                child: FeedChannelCard(
                  key: ValueKey(items[i].id),
                  item: items[i],
                  revealed: false,
                  onTap: (_, __, ___) {},
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      // 向下滚动约 1 个卡片高度让第 0 项离开可视区但仍在缓存区内，再回滚回来。
      await tester.drag(find.byType(ListView), const Offset(0, -280));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 280));
      await tester.pumpAndSettle();
    },
        () => MockClient((request) async {
              if (request.url.path.contains('full_0')) full0Requests++;
              return http.Response.bytes(bytes, 200);
            }));
    expect(full0Requests, 1);
  });

  testWidgets(
      'portrait placeholder fills full card width without 220px narrow-strip squeeze',
      (tester) async {
    final thumbFrame = await _frame(tester, 40);
    final pendingThumb = _PendingImage()..source.complete(thumbFrame);
    final pendingOriginal = _PendingImage();

    // Known extreme portrait (0.35 < 0.45): clamped to 0.45 at full 320px width.
    await tester.pumpWidget(_host(SingleChildScrollView(
      child: SizedBox(
        width: 320,
        child: ProgressiveFeedImage(
          image: pendingOriginal,
          placeholder: pendingThumb,
          aspectRatio: 0.35,
          hasKnownDimensions: true,
          uncappedPlaceholder: false,
        ),
      ),
    )));
    await tester.pump();
    final knownSize = tester.getSize(find.byType(ProgressiveFeedImage));
    expect(knownSize.width, 320);
    expect(knownSize.height, closeTo(320 / 0.45, 0.5));

    // Unknown dimensions with a decoded 1:3 portrait thumbnail: fills full 320px width.
    final tallBytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 30, height: 90);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final tallThumb = MemoryImage(tallBytes);
    await tester.pumpWidget(_host(const SizedBox()));
    await tester.runAsync(() =>
        precacheImage(tallThumb, tester.element(find.byType(Scaffold))));
    await tester.pumpWidget(_host(SingleChildScrollView(
      child: SizedBox(
        width: 320,
        child: ProgressiveFeedImage(
          image: pendingOriginal,
          placeholder: tallThumb,
          aspectRatio: 1.0,
          hasKnownDimensions: false,
          uncappedPlaceholder: false,
        ),
      ),
    )));
    await tester.pump();
    final unknownSize = tester.getSize(find.byType(ProgressiveFeedImage));
    expect(unknownSize.width, 320);
    expect(unknownSize.height, closeTo(960, 1.0));
  });

  testWidgets(
      'ChannelImageViewerPage honors initialIndex and initialGalleryPages without refetching',
      (tester) async {
    final p0 = _PendingImage();
    final p1 = _PendingImage();
    final p2 = _PendingImage();
    p0.source.complete(await _frame(tester, 20));
    p1.source.complete(await _frame(tester, 40));
    p2.source.complete(await _frame(tester, 60));
    var loadGalleryCalls = 0;
    final savedPages = <int>[];

    await tester.pumpWidget(_host(ChannelImageViewerPage(
      imageProvider: p0,
      initialIndex: 1,
      initialGalleryPages: [p0, p1, p2],
      loadGallery: (_, __, ___, {retryPage}) async {
        loadGalleryCalls++;
        return [p0, p1, p2];
      },
      onSavePageToGallery: (pageIndex) async {
        savedPages.add(pageIndex);
        return '已导出第 ${pageIndex + 1} 页';
      },
    )));
    await tester.pumpAndSettle();

    expect(loadGalleryCalls, 0);
    expect(find.text('2/3'), findsOneWidget);
    expect(_rendered(tester, find.byType(InteractiveViewer)).image?.width, 40);

    await tester.tap(find.text('保存到相册'));
    await tester.pumpAndSettle();
    expect(savedPages, [1]);
    expect(find.text('已导出第 2 页'), findsOneWidget);

    await tester.drag(find.byType(InteractiveViewer), const Offset(220, 0));
    await tester.pumpAndSettle();
    expect(find.text('1/3'), findsOneWidget);
    expect(_rendered(tester, find.byType(InteractiveViewer)).image?.width, 20);
  });

  testWidgets('FeedDetailGalleryPreview 在 pluginAccess 对象更换时重置旧图集与忽略过期回调',
      (tester) async {
    final pngBytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 24, height: 24);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final accessA =
        _StubPluginAccess('plugin:org.example.p:p.example:1', pngBytes);
    final accessB =
        _StubPluginAccess('plugin:org.example.p:p.example:1', pngBytes);
    const handle0 = 'hako-plugin-image:p0';
    const handle1 = 'hako-plugin-image:p1';
    final firstCompleter = Completer<List<String?>?>();
    var resolveCalls = 0;

    FeedItem pluginItem(PluginWorkAccess access) => FeedItem(
          id: 'plugin:org.example.p:p.example:1',
          source: SourceId.custom,
          kind: MediaKind.image,
          rating: ContentRating.general,
          mediaUrl: handle0,
          pageUrl: 'https://p.example/1',
          authorName: '',
          tags: const ['sky'],
          publishedAt: DateTime.utc(2026),
          pluginAccess: access,
        );

    Widget buildPreview(PluginWorkAccess access) => _host(
          FeedDetailGalleryPreview(
            item: pluginItem(access),
            gridImage: null,
            resolvePages: (item, stillNeeded, {refresh = false}) {
              resolveCalls++;
              if (identical(item.pluginAccess, accessA)) {
                return firstCompleter.future;
              }
              return Future.value([handle0, handle1]);
            },
          ),
        );

    await tester.pumpWidget(buildPreview(accessA));
    await tester.pump();
    expect(resolveCalls, 1);

    await tester.pumpWidget(buildPreview(accessB));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(resolveCalls, 2);
    expect(find.text('1/2'), findsOneWidget);

    firstCompleter.complete(
        [handle0, 'hako-plugin-image:stale1', 'hako-plugin-image:stale2']);
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('1/3'), findsNothing);
    expect(accessB.reads, contains(handle0));
  });

  testWidgets('feedFullscreenGallery 重试仅影响重试页，在途重试期间横滑冷缓存插件邻页正常解码',
      (tester) async {
    final pngBytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 24, height: 24);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final access =
        _StubPluginAccess('plugin:org.example.p:p.example:9', pngBytes);
    const handle0 = 'hako-plugin-image:g0';
    const handle1 = 'hako-plugin-image:g1';
    const handle2 = 'hako-plugin-image:g2';
    final retryCompleter = Completer<List<String?>?>();

    final item = FeedItem(
      id: 'plugin:org.example.p:p.example:9',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: handle0,
      pageUrl: 'https://p.example/9',
      authorName: '',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
      pluginAccess: access,
    );

    final galleryLoader = feedFullscreenGallery(
      item,
      canAccess: () => true,
      resolvePages: (target, stillNeeded, {refresh = false}) {
        if (!refresh) return Future.value([handle0, null, handle2]);
        return retryCompleter.future;
      },
    )!;

    await tester.pumpWidget(_host(ChannelImageViewerPage(
      imageProvider: feedImageProvider(item, handle0),
      loadGallery: galleryLoader,
    )));
    await tester.pumpAndSettle();
    expect(find.text('1/3'), findsOneWidget);
    expect(access.reads, [handle0]);

    // 切到缺失第 2 页并触发重试（在途未完成）。
    await tester.drag(find.byType(PageView), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('这张原图暂时无法加载'), findsOneWidget);

    await tester.tap(find.text('重试原图'));
    await tester.pump();

    // 重试在途期间慢拖到冷缓存第 3 页（PluginImageProvider）：不得抛 PluginImageUnavailable。
    final pageViewFinder = find.byType(PageView);
    final gesture = await tester.startGesture(tester.getCenter(pageViewFinder));
    for (var i = 0; i < 16; i++) {
      await gesture.moveBy(const Offset(-26, 0));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.text('3/3'), findsOneWidget);
    expect(access.reads, contains(handle2));
    expect(find.text('这张原图暂时无法加载'), findsNothing);
    expect(find.text('重试原图'), findsNothing);

    // 完成第 2 页重试后切回第 2 页正常读取。
    retryCompleter.complete([handle0, handle1, handle2]);
    await tester.pumpAndSettle();
    await tester.drag(pageViewFinder, const Offset(260, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/3'), findsOneWidget);
    expect(access.reads, contains(handle1));
    expect(find.text('这张原图暂时无法加载'), findsNothing);
  });
}

final class _StubPluginAccess implements PluginWorkAccess {
  _StubPluginAccess(this.workId, this.bytes);

  @override
  final String workId;
  final Uint8List bytes;
  final reads = <String>[];

  @override
  bool get active => true;
  @override
  List<String> get detailTags => const [];
  @override
  String? originalImageUrl(String handle) => null;
  @override
  Future<void> verifyVideoDownload() async {}
  @override
  http.Client openVideoClient() => throw UnimplementedError();
  @override
  bool get canBookmark => false;
  @override
  bool get canSaveLocally => false;
  @override
  String? get reusableMediaUrl => null;
  @override
  String? get reusablePreviewUrl => null;
  @override
  Object get cacheScope => this;
  @override
  bool get hasGallery => true;
  @override
  Future<Uint8List> readImage(
      String handle, bool Function() stillNeeded) async {
    reads.add(handle);
    return bytes;
  }

  @override
  Future<List<String>> gallery(bool Function() stillNeeded) async => const [];
}
