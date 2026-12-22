import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/feed_original_image.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:hako/shared/media/image_view_load_issue.dart';
import 'package:material_ui/material_ui.dart';

/// A provider with no chunk/progress stream, just like FeedOriginalImage.
class _Cold extends ImageProvider<_Cold> {
  final _requests = <Completer<ImageInfo>>[];
  int get loads => _requests.length;
  void fail() => _requests.last.completeError(StateError('fixture denied'));
  Future<void> deliver(WidgetTester tester, int width) async {
    final frame =
        await tester.runAsync(() => createTestImage(width: width, height: 16));
    _requests.last.complete(ImageInfo(image: frame!));
    await tester.pump();
    await tester.pump();
  }

  @override
  Future<_Cold> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Cold key, ImageDecoderCallback decode) {
    final request = Completer<ImageInfo>();
    _requests.add(request);
    return OneFrameImageStreamCompleter(request.future);
  }
}

List<int> _frames(WidgetTester tester) => [
      for (final image in tester.widgetList<RawImage>(find.byType(RawImage)))
        if (image.image != null) image.image!.width,
    ];

Widget _viewer(_Cold low, _Cold high, {bool reduced = false}) => MaterialApp(
      home: Builder(
          builder: (context) => MediaQuery(
                data:
                    MediaQuery.of(context).copyWith(disableAnimations: reduced),
                child: ChannelImageViewerPage(
                    imageProvider: high, previewImageProvider: low),
              )),
    );

FeedItem _item({String id = 'danbooru:12'}) => FeedItem(
      id: id,
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://example.test/content/12.png',
      pageUrl: 'https://example.test/work/12',
      thumbnailUrl: 'https://example.test/thumb/12.jpg',
      authorName: 'Fixture',
      tags: const [],
      publishedAt: DateTime.utc(2026),
      width: 480,
      height: 640,
    );

void main() {
  testWidgets(
      'cold viewer keeps the actual preview through the first-frame handoff without reloading or resetting zoom',
      (tester) async {
    final low = _Cold();
    final high = _Cold();
    await tester.pumpWidget(_viewer(low, high));
    await low.deliver(tester, 24);
    await tester.pump(const Duration(milliseconds: 220));
    expect(_frames(tester), [24]);
    expect(find.textContaining('正在获取原图'), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('正在获取原图… · 预览'), findsOneWidget);
    final zoom = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    zoom.value = Matrix4.diagonal3Values(2, 2, 1);
    await high.deliver(tester, 120);
    await tester.pump(const Duration(milliseconds: 95));
    expect(_frames(tester), [24, 120]);
    expect(find.textContaining('正在获取原图'), findsNothing);
    final fade = find.descendant(
        of: find.byType(InteractiveViewer), matching: find.byType(Opacity));
    expect(tester.widget<Opacity>(fade).opacity, inExclusiveRange(0.0, 1.0));
    await tester.pumpAndSettle();
    expect(_frames(tester), [120]);
    expect(zoom.value.getMaxScaleOnAxis(), 2);
    expect([low.loads, high.loads], [1, 1]);
  });

  testWidgets(
      'no progress flash on fast first frame; reduced motion swaps immediately',
      (tester) async {
    final low = _Cold();
    final high = _Cold();
    await tester.pumpWidget(_viewer(low, high, reduced: true));
    await low.deliver(tester, 30);
    await tester.pump(const Duration(milliseconds: 50));
    await high.deliver(tester, 100);
    expect(_frames(tester), [100]);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('正在获取原图'), findsNothing);
    expect([low.loads, high.loads], [1, 1]);
  });

  testWidgets(
      'zooming a pending photo leaves the retry in reach; no resolver required',
      (tester) async {
    final low = _Cold();
    final high = _Cold();
    await tester.pumpWidget(_viewer(low, high));
    await low.deliver(tester, 28);
    final zoom = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    zoom.value = Matrix4.diagonal3Values(3, 3, 1);
    high.fail();
    await tester.pumpAndSettle();
    expect(find.text('原图加载失败 · 预览'), findsOneWidget);
    expect(_frames(tester), [28]);
    await tester.tap(find.text('重试原图'));
    await tester.pumpAndSettle();
    expect(_frames(tester), [28]);
    expect([low.loads, high.loads], [1, 2]);
    await high.deliver(tester, 128);
    await tester.pumpAndSettle();
    expect(_frames(tester), [128]);
    expect(zoom.value.getMaxScaleOnAxis(), 3);
  });

  testWidgets(
      'a failed detail decode retries in place while retaining the visible frame and geometry',
      (tester) async {
    final low = _Cold();
    final high = _Cold();
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: GestureDetector(
      onTap: () => opened++,
      child: SizedBox(
          width: 260,
          child: ProgressiveFeedImage(
            image: high,
            placeholder: low,
            aspectRatio: 1,
          )),
    ))));
    await low.deliver(tester, 16);
    final before = tester.getRect(find.byType(ProgressiveFeedImage));
    high.fail();
    await tester.pumpAndSettle();
    expect(_frames(tester), [16]);
    expect(tester.getRect(find.byType(ProgressiveFeedImage)), before);
    await tester.tap(find.text('重试原图'));
    await tester.pumpAndSettle();
    expect(_frames(tester), [16]);
    expect(opened, 0);
    expect([low.loads, high.loads], [1, 2]);
    await high.deliver(tester, 90);
    await tester.pumpAndSettle();
    expect(_frames(tester), [90]);
    expect(find.text('重试原图'), findsNothing);
  });

  testWidgets(
      'a missing second gallery page never displays or exports the first-page preview',
      (tester) async {
    final first = _Cold();
    final preview = _Cold();
    final second = _Cold();
    final exports = <int>[];
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: ChannelImageViewerPage(
        imageProvider: first,
        previewImageProvider: preview,
        initialIndex: 1,
        initialGalleryPages: [first, null],
        loadGallery: (retry, _, __, {retryPage}) async => [first, second],
        onSavePageToGallery: (index) async {
          exports.add(index);
          return 'fixture';
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect([first.loads, preview.loads], [0, 0]);
    await tester.tap(find.text('保存到相册'));
    await tester.pumpAndSettle();
    expect(exports, isEmpty);
    await tester.tap(find.text('重试原图'));
    await tester.pumpAndSettle();
    expect(_frames(tester), isEmpty);
    await second.deliver(tester, 80);
    expect(_frames(tester), [80]);
    expect([first.loads, preview.loads, second.loads], [0, 0, 1]);
    await tester.tap(find.text('保存到相册'));
    await tester.pumpAndSettle();
    expect(exports, [1]);
  });

  test(
      'ordinary feed accepts only matching visible previews, not unrelated or uncached originals',
      () async {
    final item = _item();
    var allowed = true;
    FeedFullscreenImagePlan plan(ImageProvider<Object>? image) =>
        feedFullscreenImagePlan(
          item,
          visibleOriginalUrl: item.mediaUrl,
          visiblePreview: image,
          canAccess: () => allowed,
        );
    final thumb = feedGridImage(item, item.thumbnailUrl!, 256);
    final original = feedGridImage(item, item.mediaUrl, 256, original: true);
    final visible = plan(thumb);
    expect(visible.preview, same(thumb));
    expect((visible.initial as FeedOriginalImage).url, item.mediaUrl);
    expect(
        plan(feedGridImage(item, 'https://example.test/thumb/other.jpg', 256))
            .preview,
        isNull);
    expect(plan(original).preview, isNull);
    allowed = false;
    expect(plan(thumb).preview, isNull);
    await expectLater(visible.resolve!(true, () => true),
        throwsA(ImageViewLoadIssue.originalUnavailable));
  });

  testWidgets(
      'failed Pixiv metadata cannot turn a master preview into a claimed original',
      (tester) async {
    final low = _Cold();
    final requests = <bool>[];
    var frames = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: feedDetailPreview(
      _item(id: 'pixiv:12'),
      low,
      null,
      resolveOriginal: (item, needed, {refresh = false}) async {
        requests.add(refresh);
        return null;
      },
      onFullFrame: (_) => frames++,
    ))));
    await low.deliver(tester, 30);
    await tester.pumpAndSettle();
    expect(_frames(tester), [30]);
    expect(requests, [false]);
    await tester.tap(find.text('重试原图'));
    await tester.pumpAndSettle();
    expect(requests, [false, true]);
    expect(_frames(tester), [30]);
    expect(frames, 0);
    expect(low.loads, 1);
  });
}
