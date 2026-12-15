import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/primitives/hako_panel.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _first = 'https://i.pximg.net/img-original/fixture/14_p0.png';

class _GallerySource extends FeedSource {
  _GallerySource({this.mediaUrl = _first, this.pageCount = 2});

  final String mediaUrl;
  final int pageCount;

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'pixiv:tag_search';

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: [
        FeedItem(
          id: 'pixiv:14',
          source: SourceId.custom,
          sourceLabelOverride: 'Pixiv',
          kind: MediaKind.image,
          rating: ContentRating.general,
          mediaUrl: mediaUrl,
          pageUrl: 'https://www.pixiv.net/artworks/14',
          authorName: 'Gallery Fixture',
          tags: const ['landscape'],
          publishedAt: DateTime.utc(2026),
          width: 460,
          height: 280,
          pixivPageCount: pageCount,
        ),
      ]);
}

class _SlowOriginalStore extends SourcesStore {
  _SlowOriginalStore() : super.memory();

  final detailLookup = Completer<String?>();
  var foregroundLookups = 0;

  @override
  Future<String?> resolvePixivOriginal(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    if (!foreground) return null;
    expect(stillNeeded(), isTrue);
    foregroundLookups++;
    return detailLookup.future;
  }
}

Future<Uint8List> _imageBytes(WidgetTester tester, int w, int h) async =>
    (await tester.runAsync(() async {
      final frame = await createTestImage(width: w, height: h);
      final data = await frame.toByteData(format: ui.ImageByteFormat.png);
      frame.dispose();
      return data!.buffer.asUint8List();
    }))!;

bool _hasDecoded(Finder images, {int? width}) => images.evaluate().any((e) {
      final image = (e.widget as RawImage).image;
      return image != null && (width == null || image.width == width);
    });

Future<void> _waitForFrame(WidgetTester tester, Finder images,
    {int? width}) async {
  for (var i = 0; i < 30 && !_hasDecoded(images, width: width); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(_hasDecoded(images, width: width), isTrue);
}

void main() {
  for (final reduceMotion in [false, true]) {
    testWidgets(
        'Discover: ${reduceMotion ? 'reduced motion uses a static sheet' : 'decoded card flies in and drags back without reloading'}',
        (tester) async {
      final controller = FeedController(sources: [
        _GallerySource(mediaUrl: '$_first?motion=$reduceMotion', pageCount: 1)
      ]);
      addTearDown(controller.dispose);
      final bytes = (await tester.runAsync(() async {
        final image = await createTestImage(width: 160, height: 120);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return data!.buffer.asUint8List();
      }))!;
      final calls = <String>[];
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: DiscoverPage(controller: controller),
        ));
        await tester.pumpAndSettle();
        final card = find.byType(FeedChannelCard);
        final cardRaw =
            find.descendant(of: card, matching: find.byType(RawImage));
        final sourceHero = find.descendant(
          of: card,
          matching: find.byType(Hero),
        );
        bool readyToOpen() =>
            _hasDecoded(cardRaw) &&
            (reduceMotion || sourceHero.evaluate().isNotEmpty);
        // The image decode first paints a RawImage, then its post-frame
        // notification arms the source Hero in a separate build.
        for (var i = 0; i < 60 && !readyToOpen(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(_hasDecoded(cardRaw), isTrue,
            reason: 'start on an actually decoded card');
        expect(sourceHero, reduceMotion ? findsNothing : findsOneWidget,
            reason: 'start after the decoded frame arms the expected motion');
        final heroTag =
            reduceMotion ? null : tester.widget<Hero>(sourceHero).tag;
        final cardPosition = tester.getTopLeft(card);
        final queriesBeforeOpen = calls.length;
        await tester.tap(card);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final dragHandle = find.byType(ChannelSheetHandle);
        if (!reduceMotion) {
          // Both endpoints have the same source identity. Their retained
          // children may be offstage; the shuttle stays visible meanwhile.
          expect(
            find.byWidgetPredicate(
                (widget) => widget is Hero && widget.tag == heroTag,
                skipOffstage: false),
            findsNWidgets(2),
          );
          expect(find.byType(BottomSheet), findsNothing);
          final visibleFlight = find
              .byType(RawImage)
              .evaluate()
              .where((e) => (e.widget as RawImage).image?.width == 160);
          expect(visibleFlight, isNotEmpty);
        } else {
          expect(find.byType(Hero, skipOffstage: false), findsNothing);
          expect(find.byType(BottomSheet), findsOneWidget);
        }
        await tester.pumpAndSettle();
        if (!reduceMotion) {
          final start = tester.getCenter(dragHandle);
          final gesture = await tester.startGesture(start);
          await gesture.moveBy(const Offset(0, 55));
          await gesture.moveBy(const Offset(0, 65));
          await tester.pump();
          expect(tester.getCenter(dragHandle).dy, greaterThan(start.dy + 60));
          await gesture.up();
        } else {
          await tester.tap(find.byTooltip('关闭'));
        }
        await tester.pumpAndSettle();
        expect(dragHandle, findsNothing);
        expect(tester.getTopLeft(card), cardPosition);
        expect(calls, hasLength(queriesBeforeOpen),
            reason: 'detail and the shuttle reuse the same original bytes');
      },
          () => MockClient((request) async {
                calls.add(request.url.toString());
                return http.Response.bytes(bytes, 200);
              }));
    });
  }

  testWidgets('cold original waits until cached preview Hero lands',
      (tester) async {
    const master = 'https://i.pximg.net/img-master/synthetic/cold_p0.jpg';
    const original = 'https://i.pximg.net/img-original/synthetic/cold_p0.png';
    final store = _SlowOriginalStore();
    final controller = FeedController(sources: [
      _GallerySource(mediaUrl: master, pageCount: 1),
    ]);
    addTearDown(controller.dispose);
    addTearDown(store.dispose);
    final masterBytes = await _imageBytes(tester, 230, 140);
    final originalBytes = await _imageBytes(tester, 460, 280);
    final bytesGate = Completer<void>();
    final fetched = <String>[];

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: DiscoverPage(controller: controller, sourcesStore: store),
      ));
      await tester.pumpAndSettle();
      final card = find.byType(FeedChannelCard);
      await _waitForFrame(
          tester, find.descendant(of: card, matching: find.byType(RawImage)),
          width: 230);
      await tester.pump();
      expect(fetched, [master]);
      expect(find.descendant(of: card, matching: find.byType(Hero)),
          findsOneWidget);

      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.byType(Hero, skipOffstage: false), findsNWidgets(2));
      expect(_hasDecoded(find.byType(RawImage), width: 230), isTrue);
      expect(store.foregroundLookups, 0);
      expect(fetched, [master]);

      await tester.pumpAndSettle();
      expect(store.foregroundLookups, 1);
      expect(fetched, [master],
          reason: 'authoritative metadata is still pending');
      final detail = find.byType(ProgressiveFeedImage);
      final detailRaw =
          find.descendant(of: detail, matching: find.byType(RawImage));
      expect(_hasDecoded(detailRaw, width: 230), isTrue);
      final mediaGeometry = tester.getRect(detail);
      final header = tester.getCenter(find.byType(ChannelSheetHandle));
      store.detailLookup.complete(original);
      await tester.pumpAndSettle();
      expect(fetched, [master, original]);
      expect(_hasDecoded(detailRaw, width: 230), isTrue,
          reason: 'a slow original does not take away the existing preview');
      bytesGate.complete();
      await _waitForFrame(tester, detailRaw, width: 460);
      expect(tester.getRect(detail), mediaGeometry);
      expect(tester.getCenter(find.byType(ChannelSheetHandle)), header);
    },
        () => MockClient((request) async {
              final url = request.url.toString();
              fetched.add(url);
              if (url == master) return http.Response.bytes(masterBytes, 200);
              expect(url, original);
              await bytesGate.future;
              return http.Response.bytes(originalBytes, 200);
            }));
  });

  testWidgets(
      'unloaded card opens ordinary detail without awaiting image bytes',
      (tester) async {
    const image = 'https://i.pximg.net/img-original/synthetic/empty_p0.png';
    final controller = FeedController(sources: [
      _GallerySource(mediaUrl: image, pageCount: 1),
    ]);
    addTearDown(controller.dispose);
    final gate = Completer<void>();
    var fetchCount = 0;
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: DiscoverPage(controller: controller),
      ));
      await tester.pumpAndSettle();
      final card = find.byType(FeedChannelCard);
      final thumbnailHero =
          find.descendant(of: card, matching: find.byType(Hero));
      expect(thumbnailHero, findsNothing);
      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(ChannelSheetHandle), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.byType(Hero, skipOffstage: false), findsNothing);
      expect(
          _hasDecoded(find.descendant(
              of: find.byType(ProgressiveFeedImage),
              matching: find.byType(RawImage))),
          isFalse);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(fetchCount, 1);
      gate.complete();
      await tester.pumpAndSettle();
    },
        () => MockClient((request) async {
              fetchCount++;
              await gate.future;
              return http.Response('synthetic upstream unavailable', 503);
            }));
  });

  testWidgets(
      'drag-back pop shuttle reuses decoded HD detail frame instead of low-res grid frame',
      (tester) async {
    const thumb = 'https://i.pximg.net/img-master/synthetic/pop_thumb.jpg';
    const full = 'https://i.pximg.net/img-original/synthetic/pop_full.png';
    final thumbBytes = await _imageBytes(tester, 120, 120);
    final fullBytes = await _imageBytes(tester, 360, 220);

    final controller = FeedController(sources: [
      _GallerySource(mediaUrl: full, pageCount: 1),
    ]);
    // 覆盖一个带方图 thumb 和清晰原图 full 的条目。
    final customController = FeedController(sources: [
      _CustomThumbSource(thumb: thumb, full: full),
    ]);
    controller.dispose();
    addTearDown(customController.dispose);

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: DiscoverPage(controller: customController),
      ));
      await tester.pumpAndSettle();
      final card = find.byType(FeedChannelCard);
      await _waitForFrame(
          tester, find.descendant(of: card, matching: find.byType(RawImage)));

      await tester.tap(card);
      await tester.pumpAndSettle();
      final detailRaw = find.descendant(
        of: find.byType(ProgressiveFeedImage),
        matching: find.byType(RawImage),
      );
      await _waitForFrame(tester, detailRaw, width: 360);

      // 开始拖返关闭，检查飞行中的 Hero Shuttle 使用的是 360px 的高清帧而非 120px 低清帧。
      final dragHandle = find.byType(ChannelSheetHandle);
      final start = tester.getCenter(dragHandle);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(0, 120));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final popFlight = find
          .byType(RawImage)
          .evaluate()
          .where((e) => (e.widget as RawImage).image?.width == 360);
      expect(popFlight, isNotEmpty);
      await tester.pumpAndSettle();
    },
        () => MockClient((request) async {
              final url = request.url.toString();
              return http.Response.bytes(
                  url == thumb ? thumbBytes : fullBytes, 200);
            }));
  });

  testWidgets(
      'multi-image Pixiv card defers gallery lookup until Hero lands and then enables inline swipe',
      (tester) async {
    const second = 'https://i.pximg.net/img-original/fixture/14_p1.png';
    final store = _DeferredGalleryStore([_first, second]);
    final controller = FeedController(sources: [_GallerySource(pageCount: 2)]);
    addTearDown(controller.dispose);
    addTearDown(store.dispose);
    final p0Bytes = await _imageBytes(tester, 200, 120);
    final p1Bytes = await _imageBytes(tester, 240, 140);

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: DiscoverPage(controller: controller, sourcesStore: store),
      ));
      await tester.pumpAndSettle();

      final card = find.byType(FeedChannelCard);
      expect(find.text('1/2'), findsOneWidget);
      await _waitForFrame(
        tester,
        find.descendant(of: card, matching: find.byType(RawImage)),
        width: 200,
      );
      await tester.pump();
      expect(find.descendant(of: card, matching: find.byType(Hero)),
          findsOneWidget);

      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Hero 飞行期间尚未触发多图页解析。
      expect(store.galleryCalls, 0);

      await tester.pumpAndSettle();
      expect(store.galleryCalls, 1);
      expect(find.byType(PageView), findsOneWidget);
      expect(find.bySemanticsLabel('第 1 页，共 2 页'), findsOneWidget);

      await tester.drag(find.byType(PageView), const Offset(-300, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await _waitForFrame(
        tester,
        find.descendant(
          of: find.byType(PageView),
          matching: find.byType(RawImage),
        ),
        width: 240,
      );
      expect(find.bySemanticsLabel('第 2 页，共 2 页'), findsOneWidget);
    },
        () => MockClient((request) async {
              return http.Response.bytes(
                  request.url.toString() == second ? p1Bytes : p0Bytes, 200);
            }));
  });
}

class _DeferredGalleryStore extends SourcesStore {
  _DeferredGalleryStore(this.pages) : super.memory();

  final List<String?> pages;
  int galleryCalls = 0;

  @override
  Future<List<String?>?> resolvePixivArtworkPages(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    expect(stillNeeded(), isTrue);
    galleryCalls++;
    return pages;
  }
}

class _CustomThumbSource extends FeedSource {
  _CustomThumbSource({required this.thumb, required this.full});

  final String thumb;
  final String full;

  @override
  SourceId get id => SourceId.danbooru;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: [
        FeedItem(
          id: 'danbooru:pop-test',
          source: SourceId.danbooru,
          kind: MediaKind.image,
          rating: ContentRating.general,
          mediaUrl: full,
          thumbnailUrl: thumb,
          pageUrl: 'https://danbooru.donmai.us/posts/1',
          authorName: 'Pop Shuttle Fixture',
          tags: const ['landscape'],
          publishedAt: DateTime.utc(2026),
          width: 360,
          height: 220,
        ),
      ]);
}
