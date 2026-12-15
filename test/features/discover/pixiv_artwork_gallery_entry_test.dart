import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/original_request_queue.dart';

const _first = 'https://i.pximg.net/img-original/fixture/14_p0.png';
const _second = 'https://i.pximg.net/img-original/fixture/14_p1.png';

class _GalleryFixtureStore extends SourcesStore {
  _GalleryFixtureStore() : super.memory();
  var galleryCalls = 0;

  @override
  Future<List<String?>?> resolvePixivArtworkPages(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    expect(item.id, 'pixiv:14');
    expect(stillNeeded(), isTrue);
    galleryCalls++;
    return [_first, _second];
  }
}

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

class _DetailHandoffStore extends SourcesStore {
  _DetailHandoffStore() : super.memory();

  static const resolved = '$_first?case=primed-detail';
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
    return resolved;
  }
}

Future<void> _openAndSwipe(
    WidgetTester tester, _GalleryFixtureStore store) async {
  expect(find.byType(FeedChannelCard), findsOneWidget);
  expect(find.text('1/2'), findsOneWidget);
  expect(store.galleryCalls, 0);
  await tester.tap(find.text('1/2'));
  await tester.pumpAndSettle();
  expect(store.galleryCalls, 1,
      reason: 'Opening the detail sheet loads pages for inline swiping');
  expect(find.descendant(of: find.byType(PageView), matching: find.byType(Image)),
      findsWidgets);
  await tester.drag(find.byType(PageView), const Offset(-260, 0));
  await tester.pumpAndSettle();
  expect(find.text('2/2'), findsOneWidget);
  await tester.tap(find.bySemanticsLabel('查看大图'));
  await tester.pumpAndSettle();
  expect(store.galleryCalls, 1,
      reason: 'Fullscreen reuses already resolved gallery pages');
  expect(find.byType(ChannelImageViewerPage), findsOneWidget);
  expect(find.text('2/2'), findsOneWidget);
  await tester.drag(find.byType(InteractiveViewer), const Offset(220, 0));
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.text('1/2'), findsOneWidget);
}

void main() {
  testWidgets('Discover opens one Pixiv card into its in-app gallery',
      (tester) async {
    final store = _GalleryFixtureStore();
    final controller = FeedController(sources: [_GallerySource()]);
    addTearDown(controller.dispose);
    addTearDown(store.dispose);
    await tester.pumpWidget(MaterialApp(
        home: DiscoverPage(controller: controller, sourcesStore: store)));
    await tester.pumpAndSettle();
    await _openAndSwipe(tester, store);
  });

  testWidgets('online tag search opens its Pixiv card into the same gallery',
      (tester) async {
    final store = _GalleryFixtureStore();
    final db = SavedDatabase(NativeDatabase.memory());
    final dir = Directory.systemTemp.createTempSync();
    final repository = SavedRepository(database: db, filesDirectory: dir);
    addTearDown(store.dispose);
    addTearDown(db.close);
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        repository: repository,
        sourcesStore: store,
        onlineSourcesBuilder: (_) => [_GallerySource()],
      ),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'landscape');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await _openAndSwipe(tester, store);
  });

  testWidgets('rendered Pixiv original carries into fullscreen without waiting',
      (tester) async {
    final store = _DetailHandoffStore();
    const master = 'https://i.pximg.net/img-master/fixture/14_p0.jpg';
    final controller = FeedController(
        sources: [_GallerySource(mediaUrl: master, pageCount: 1)]);
    addTearDown(controller.dispose);
    addTearDown(store.dispose);

    final bytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 180, height: 20);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
    final calls = <String>[];

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
          home: DiscoverPage(controller: controller, sourcesStore: store)));
      await tester.pumpAndSettle();
      expect(OriginalImageFocus.isFocused, isFalse);
      await tester.tap(find.text('Gallery Fixture'));
      await tester.pumpAndSettle();
      expect(OriginalImageFocus.isFocused, isTrue);
      final detail = find.byType(ProgressiveFeedImage);
      final detailRaw =
          find.descendant(of: detail, matching: find.byType(RawImage));
      for (int i = 0; i < 12; ++i) {
        if (detailRaw.evaluate().isNotEmpty &&
            tester.widget<RawImage>(detailRaw).image != null) {
          break;
        }
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      final decoded = tester.widget<RawImage>(detailRaw).image;
      expect(decoded?.width, 180);
      expect(calls.where((url) => url == _DetailHandoffStore.resolved),
          hasLength(1));
      expect(store.foregroundLookups, 1);

      await tester.tap(find.bySemanticsLabel('查看大图'));
      await tester.pump();
      await tester.pumpAndSettle();
      final fullscreen = find.byType(ChannelImageViewerPage);
      final viewer = tester.widget<ChannelImageViewerPage>(fullscreen);
      expect(viewer.resolveOriginalOnOpen, isFalse);
      expect(find.text('正在获取原图…'), findsNothing);
      final fullRaw =
          find.descendant(of: fullscreen, matching: find.byType(RawImage));
      expect(
          tester.widget<RawImage>(fullRaw).image?.isCloneOf(decoded!), isTrue,
          reason: 'the first fullscreen frame reuses the detail decode');
      expect(calls.where((url) => url == _DetailHandoffStore.resolved),
          hasLength(1));
      expect(store.foregroundLookups, 1);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(OriginalImageFocus.isFocused, isTrue);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(OriginalImageFocus.isFocused, isFalse);
    },
        () => MockClient((request) async {
              calls.add(request.url.toString());
              return request.url.toString() == _DetailHandoffStore.resolved
                  ? http.Response.bytes(bytes, 200)
                  : http.Response('fixture preview unavailable', 404);
            }));
  });
}
