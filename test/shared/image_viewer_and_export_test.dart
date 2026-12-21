import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_image_preview.dart';
import 'package:hako/features/discover/feed_original_image.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/save_image_action.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:hako/shared/local_media_exporter.dart';
import 'package:hako/shared/media/media_action_copy.dart';

import '../support/plugin_save_fixture.dart';

/// 1x1 透明 PNG 像素，用于测试中真实解码的本地图片。
final Uint8List _samplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// 30x90 的确定性长图（3:1 竖图），用于验证详情预览按真实宽高比展开。
final Uint8List _tallPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAB4AAABaCAIAAAAgm3GPAAAAPUlEQVR42u3MMQEAMAgAIF0SoxnF6DtN4AcByOqJGy/OqNVqtVqtVqvVarVarVar1Wq1Wq1Wq9VqtVqtXh9dbwG03iz1SwAAAABJRU5ErkJggg==',
);

FeedItem _feedItem({
  required String author,
  MediaKind kind = MediaKind.image,
  String? thumbnailUrl,
}) {
  return FeedItem(
    id: 'test:$author',
    source: SourceId.danbooru,
    kind: kind,
    rating: ContentRating.general,
    mediaUrl: kind == MediaKind.video
        ? 'https://cdn.example.test/$author.mp4'
        : 'https://cdn.example.test/$author.png',
    thumbnailUrl: thumbnailUrl,
    pageUrl: 'https://example.test/posts/$author',
    authorName: author,
    title: '作品-$author',
    tags: const ['anime', 'original'],
    publishedAt: DateTime.utc(2026, 12, 9),
  );
}

class _FakeSource extends FeedSource {
  _FakeSource(this.items);

  final List<FeedItem> items;

  @override
  SourceId get id => SourceId.danbooru;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: items);
}

Future<SavedRepository> _openSavedRepository(
  WidgetTester tester,
  List<FeedItem> items, {
  Uint8List? bytes,
}) async {
  final repo = await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('viewer_export_test_');
    final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
    final repository = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    for (final item in items) {
      await repository.save(item: item, bytes: bytes ?? _samplePngBytes);
    }
    return repository;
  });
  return repo!;
}

Future<void> _settleSaved(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  tearDown(() {
    LocalMediaExporter.override = null;
  });

  test('导出只展示明确的已知错误，未知的原生异常、路径和网址始终脱敏', () {
    for (final error in <Object>[
      const LocalMediaExportException('没有相册写入权限 https://example.test/?token=secret'),
      const LocalMediaExportException('磁盘空间不足 /private/file.jpg'),
      StateError('https://example.test/?token=secret'),
    ]) {
      expect(MediaActionCopy.exportFailure(error), '导出失败，请重试。');
    }
  });

  group('发现页单击预览大图与下到本地', () {
    testWidgets('点开图片详情后单击预览图可打开全屏大图页，点击返回正常关闭', (tester) async {
      final controller = FeedController(
        sources: [
          _FakeSource([_feedItem(author: 'artist-preview')]),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: DiscoverPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('artist-preview'));
      await tester.pumpAndSettle();

      expect(find.text('查看大图'), findsNothing);

      await tester.tap(find.bySemanticsLabel('查看大图'));
      await tester.pumpAndSettle();

      expect(find.byType(ChannelImageViewerPage), findsOneWidget);
      expect(find.byTooltip('返回'), findsOneWidget);
      expect(find.text('保存到相册'), findsOneWidget);

      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      expect(find.byType(ChannelImageViewerPage), findsNothing);
      expect(find.text('artist-preview').last, findsOneWidget);
    });

    testWidgets('全屏收藏失败脱敏，重试后详情共享成功状态且不重复写入', (tester) async {
      var attempts = 0;
      final controller = FeedController(
        sources: [
          _FakeSource([_feedItem(author: 'artist-archive')]),
        ],
      );
      await tester.pumpWidget(MaterialApp(
        home: DiscoverPage(
          controller: controller,
          onSaveImage: (item) async {
            if (++attempts == 1) throw StateError('token=secret');
            return const BookmarkResult(47, BookmarkStatus.existing);
          },
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('artist-archive'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('查看大图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(find.text('收藏失败，请重试。'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      expect(find.text('已收藏'), findsNothing);
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);
      expect(find.text('收藏图片'), findsNothing);
      expect(attempts, 2);
    });

    testWidgets('详情页和大图页里的下到本地按钮会触发导出并显示成功/失败反馈', (tester) async {
      final exported = <FeedItem>[];
      var shouldFail = false;
      final controller = FeedController(
        sources: [
          _FakeSource([_feedItem(author: 'artist-export')]),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DiscoverPage(
            controller: controller,
            onExportToLocal: (item) async {
              exported.add(item);
              if (shouldFail) {
                throw const LocalMediaExportException('没有相册写入权限');
              }
              return '已保存图片到手机相册。';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('artist-export'));
      await tester.pumpAndSettle();

      // 1. 详情页点击「下载原图」成功。
      expect(find.text('下载原图'), findsOneWidget);
      await tester.tap(find.text('下载原图'));
      await tester.pumpAndSettle();
      expect(exported, hasLength(1));
      expect(find.text('已保存图片到手机相册。'), findsOneWidget);

      // 2. 打开全屏大图页，点击「保存到本地」触发失败反馈。
      shouldFail = true;
      await tester.tap(find.bySemanticsLabel('查看大图'));
      await tester.pumpAndSettle();
      expect(find.byType(ChannelImageViewerPage), findsOneWidget);

      await tester.tap(find.text('保存到相册'));
      await tester.pumpAndSettle();
      expect(exported, hasLength(2));
      expect(find.text('导出失败：没有相册写入权限'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('未传 onExportToLocal 时走 LocalMediaExporter.override 导出',
        (tester) async {
      String? capturedUrl;
      String? capturedReferer;
      LocalMediaExporter.override = LocalMediaExporter(
        onSaveNetworkImage: (url, {referer}) async {
          capturedUrl = url;
          capturedReferer = referer;
          return const LocalExportResult(
            savedToGallery: true,
            message: '已通过导出器写入相册。',
          );
        },
      );

      final controller = FeedController(
        sources: [
          _FakeSource([_feedItem(author: 'artist-override')]),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: DiscoverPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('artist-override'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('下载原图'));
      await tester.pumpAndSettle();

      expect(capturedUrl, 'https://cdn.example.test/artist-override.png');
      expect(capturedReferer, 'https://example.test/posts/artist-override');
      expect(find.text('已通过导出器写入相册。'), findsOneWidget);
    });
  });

  group('已保存页单击预览大图与下到本地', () {
    testWidgets('点开已保存图片详情后单击预览图打开全屏大图页，可返回且可导出到本地', (tester) async {
      final repository = await _openSavedRepository(tester, [
        _feedItem(author: '本地画师'),
      ]);
      try {
        final exportedPaths = <String>[];

        await tester.pumpWidget(
          MaterialApp(
            home: SavedPage(
              repository: repository,
              onExportToLocal: (item, path) async {
                exportedPaths.add(path);
                return '已保存本地图片到手机相册。';
              },
            ),
          ),
        );
        await _settleSaved(tester);

        await tester.tap(find.text('本地画师'));
        await tester.pumpAndSettle();

        expect(find.text('查看大图'), findsNothing);
        expect(find.text('保存到相册'), findsOneWidget);

        // 详情页滚到操作区并点击「下到本地」导出。
        await tester.ensureVisible(find.text('保存到相册'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存到相册'));
        await tester.pumpAndSettle();
        expect(exportedPaths, hasLength(1));
        expect(find.text('已保存本地图片到手机相册。'), findsOneWidget);

        // 滚回预览图并单击进入全屏大图页。
        await tester.ensureVisible(find.bySemanticsLabel('查看大图'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('查看大图'));
        await tester.pumpAndSettle();
        expect(find.byType(ChannelImageViewerPage), findsOneWidget);
        final viewer = tester.widget<ChannelImageViewerPage>(
          find.byType(ChannelImageViewerPage),
        );
        expect(viewer.imageProvider, isA<FileImage>());

        // 点返回关闭大图页。
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(find.byType(ChannelImageViewerPage), findsNothing);
      } finally {
        await tester.runAsync(() => repository.database.close());
      }
    });

    testWidgets('已保存视频详情也支持点击下到本地并展示失败反馈', (tester) async {
      final repository = await _openSavedRepository(tester, [
        _feedItem(author: '本地视频画师', kind: MediaKind.video),
      ]);
      try {
        final exportedPaths = <String>[];
        var failNext = false;

        await tester.pumpWidget(
          MaterialApp(
            home: SavedPage(
              repository: repository,
              onExportToLocal: (item, path) async {
                exportedPaths.add(path);
                if (failNext) {
                  throw const LocalMediaExportException('磁盘空间不足');
                }
                return '已保存视频到手机相册。';
              },
            ),
          ),
        );
        await _settleSaved(tester);

        await tester.tap(find.text('本地视频画师'));
        await tester.pumpAndSettle();

        // 视频详情没有「查看大图」徽章，但有「下到本地」按钮。
        expect(find.text('查看大图'), findsNothing);
        expect(find.text('保存到相册'), findsOneWidget);

        await tester.ensureVisible(find.text('保存到相册'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存到相册'));
        await tester.pumpAndSettle();
        expect(exportedPaths, hasLength(1));
        expect(find.text('已保存视频到手机相册。'), findsOneWidget);

        failNext = true;
        await tester.tap(find.text('保存到相册'));
        await tester.pumpAndSettle();
        expect(exportedPaths, hasLength(2));
        expect(find.text('导出失败：磁盘空间不足'), findsOneWidget);
      } finally {
        await tester.runAsync(() => repository.database.close());
      }
    });
  });

  group('详情页图片按原比例完整展示并可滚动', () {
    testWidgets('本地长图铺满可用宽度、高度超过原 240 限制，滚动可见图底与详情，点击可进全屏', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final item = _feedItem(author: '本地长图');
      final repository = await _openSavedRepository(
        tester,
        [item],
        bytes: _tallPngBytes,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(home: SavedPage(repository: repository)),
        );
        await _settleSaved(tester);

        await tester.tap(find.text('本地长图'));
        await tester.pumpAndSettle();

        final preview = find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Image),
        );
        expect(preview, findsOneWidget);

        // 先真实解码 30x90 的 fixture，再按实际布局尺寸断言宽高比。
        await tester.runAsync(() async {
          final savedFile = File(
            p.join(
              repository.filesDirectory.path,
              crypto.sha256.convert(_tallPngBytes).toString(),
            ),
          );
          await precacheImage(
            FileImage(savedFile),
            tester.element(preview),
          );
        });
        await tester.pumpAndSettle();

        final size = tester.getSize(preview);
        expect(size.height, greaterThan(240));
        expect(size.height / size.width, closeTo(90 / 30, 0.01));

        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(SingleChildScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        // 初始时下方作者信息在长图之外，未进入可视区域。
        expect(tester.getRect(find.text('本地长图').last).top, greaterThan(600));

        final rect = tester.getRect(preview);
        final visiblePoint = Offset(rect.center.dx, rect.top + 40);

        // 单击图片仍可进入已有全屏查看页。
        await tester.tapAt(visiblePoint);
        await tester.pumpAndSettle();
        expect(find.byType(ChannelImageViewerPage), findsOneWidget);
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(find.byType(ChannelImageViewerPage), findsNothing);

        // 在图上单指上下滑动时优先滚动详情，不会误开大图或关闭弹窗。
        for (var i = 0;
            i < 8 &&
                scrollable.position.pixels <
                    scrollable.position.maxScrollExtent;
            i++) {
          await tester.dragFrom(visiblePoint, const Offset(0, -500));
          await tester.pumpAndSettle();
          expect(find.byType(ChannelImageViewerPage), findsNothing);
        }
        expect(
          scrollable.position.pixels,
          closeTo(scrollable.position.maxScrollExtent, 0.01),
        );

        // 滚到底后长图底部与下方作者、操作都在可见范围内。
        expect(tester.getRect(preview).bottom, lessThanOrEqualTo(600));
        expect(find.text('本地长图').last, findsOneWidget);
        expect(find.text('保存到相册'), findsOneWidget);
      } finally {
        await tester.runAsync(() => repository.database.close());
      }
    });

    testWidgets('发现页图片详情请求完整原图，加载时保留网格预览，并按可用宽度布局', (tester) async {
      final controller = FeedController(
        sources: [
          _FakeSource([
            _feedItem(
              author: 'artist-full',
              thumbnailUrl: 'https://cdn.example.test/artist-full-thumb.png',
            ),
          ]),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(home: DiscoverPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('artist-full'));
      await tester.pumpAndSettle();

      final detailImage = find.byType(ProgressiveFeedImage).last;
      final preview = find.descendant(
        of: detailImage,
        matching: find.byType(Image),
      );
      final images = tester.widgetList<Image>(preview).toList();
      final image =
          images.singleWhere((image) => image.image is FeedOriginalImage);
      final provider = image.image as FeedOriginalImage;
      final placeholder = images.firstWhere(
        (image) =>
            image.image is ResizeImage &&
            (image.image as ResizeImage).imageProvider is NetworkImage &&
            ((image.image as ResizeImage).imageProvider as NetworkImage).url ==
                'https://cdn.example.test/artist-full-thumb.png',
      );
      final previewProvider =
          (placeholder.image as ResizeImage).imageProvider as NetworkImage;
      expect(previewProvider.url,
          'https://cdn.example.test/artist-full-thumb.png');
      expect(placeholder.excludeFromSemantics, isTrue);
      expect(provider.url, 'https://cdn.example.test/artist-full.png');
      expect(provider.headers['Referer'],
          'https://example.test/posts/artist-full');
      expect(image.width, double.infinity);
      expect(image.fit, BoxFit.contain);
    });
  });

  group('ChannelImageViewerPage 交互', () {
    testWidgets('单击画面切换顶底操作浮层显隐，双击可放大与还原', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ChannelImageViewerPage(
            imageProvider: MemoryImage(_samplePngBytes),
            authorName: '画师A',
            title: '测试插画',
            onSaveToGallery: () async => '已保存',
          ),
        ),
      );
      await tester.pumpAndSettle();

      AnimatedOpacity topOpacity() => tester
          .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
          .first;

      expect(topOpacity().opacity, 1.0);

      // 单击画面中心隐藏浮层（注意等待双击判定超时）。
      final center = tester.getCenter(find.byType(InteractiveViewer));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(topOpacity().opacity, 0.0);

      // 再单击一次恢复显示浮层。
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(topOpacity().opacity, 1.0);

      // 双击放大至 2.5 倍，再次双击还原为 1.0 倍。
      final viewer =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      expect(viewer.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(1.0, 0.01));

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(viewer.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(2.5, 0.05));

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(viewer.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(1.0, 0.01));
    });

    testWidgets('多页图集支持从指定页打开并导出当前页', (tester) async {
      final exportedPages = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ChannelImageViewerPage(
            imageProvider: MemoryImage(_samplePngBytes),
            initialIndex: 1,
            initialGalleryPages: [
              MemoryImage(_samplePngBytes),
              MemoryImage(_tallPngBytes),
            ],
            onSavePageToGallery: (pageIndex) async {
              exportedPages.add(pageIndex);
              return '已保存第 ${pageIndex + 1} 页';
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2/2'), findsOneWidget);
      await tester.tap(find.text('保存到相册'));
      await tester.pumpAndSettle();
      expect(exportedPages, [1]);
      expect(find.text('已保存第 2 页'), findsOneWidget);
    });
  });

  group('LocalMediaExporter 单元测试', () {
    test('Danbooru 原图通过 MethodChannel 导出并清理下载临时文件', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('hako/local_media_export_test');
      const original = 'https://cdn.donmai.us/original/art.png';
      const referer = 'https://danbooru.donmai.us/posts/101';
      final calls = <MethodCall>[];
      String? tempPathSeenByNative;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        final args = Map<String, dynamic>.from(call.arguments as Map);
        tempPathSeenByNative = args['path'] as String?;
        expect(File(tempPathSeenByNative!).readAsBytesSync(), _samplePngBytes);
        return {'saved': true};
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final client = MockClient((request) async {
        expect(request.url, Uri.parse(original));
        expect(request.headers['Referer'], referer);
        if (request.headers['User-Agent'] !=
            'hako/0.1 (personal anime archive)') {
          return http.Response('Challenge', 403);
        }
        return http.Response.bytes(
          _samplePngBytes,
          200,
          headers: {'content-type': 'image/png'},
        );
      });
      addTearDown(client.close);

      final exporter = LocalMediaExporter(
        channel: channel,
        isMobileOverride: true,
      );
      final result = await exporter.saveNetworkImageToGallery(
        original,
        referer: referer,
        client: client,
      );

      expect(result.savedToGallery, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'saveToGallery');
      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      expect(args['isVideo'], isFalse);
      expect(args['fileName'], 'art.png');
      // 导出完成后临时文件已被清理。
      expect(File(tempPathSeenByNative!).existsSync(), isFalse);
    });

    test('桌面端回退复制到下载目录并返回保存路径', () async {
      final tempRoot = await Directory.systemTemp.createTemp('hako_desk_');
      addTearDown(() async {
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      });
      final sourceFile = File(p.join(tempRoot.path, 'sample.png'))
        ..writeAsBytesSync(_samplePngBytes);
      final downloadsDir = Directory(p.join(tempRoot.path, 'Downloads'));

      final exporter = LocalMediaExporter(
        downloadsDirectoryProvider: () async => downloadsDir,
        isMobileOverride: false,
      );
      final result = await exporter.saveLocalFileToGallery(
        sourceFile.path,
        isVideo: false,
      );

      expect(result.savedToGallery, isFalse);
      expect(result.savedPath, isNotNull);
      expect(File(result.savedPath!).existsSync(), isTrue);
      expect(File(result.savedPath!).readAsBytesSync(), _samplePngBytes);
    });
  });

  group('全屏插件多图目标同步', () {
    testWidgets('全屏切页同步独立收藏状态，缺页目标不复用首页回执', (tester) async {
      final fixture = PluginFixture(
        imageBytesFor: (uri) => uri.path == '/second.png'
            ? samplePluginImageAlt
            : samplePluginImage,
      );
      addTearDown(fixture.store.dispose);
      final pluginItem = (await tester
          .runAsync(() => fixture.install('image', withDetail: true)))!;
      final pages = (await tester
          .runAsync(() => pluginItem.pluginAccess!.gallery(() => true)))!;
      final db = SavedDatabase(NativeDatabase.memory());
      final dir = Directory.systemTemp.createTempSync('viewer-plugin-sync-');
      final repo = SavedRepository(database: db, filesDirectory: dir);
      final bookmark = ImageBookmark(
        item: pluginItem,
        repository: () async => repo,
        canAccess: () => true,
        knownOriginalUrl: () => pages.first,
      );
      addTearDown(bookmark.dispose);
      bookmark.setViewerTarget(pages.first);

      await tester.pumpWidget(MaterialApp(
        home: ChannelImageViewerPage(
          imageProvider: MemoryImage(_samplePngBytes),
          initialGalleryPages: [
            MemoryImage(_samplePngBytes),
            MemoryImage(_samplePngBytes),
          ],
          onPageChanged: (index) => bookmark.setViewerTarget(pages[index]),
          archive: bookmark,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('收藏'));
      for (var i = 0; i < 80 && (bookmark.busy || !bookmark.archived); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2/2'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('已收藏'), findsNothing);

      // 缺页目标不能回退到首页或复用首页回执。
      bookmark.setViewerTarget(null);
      await tester.pumpAndSettle();
      expect(bookmark.archived, isFalse);
      final missingMsg = await tester.runAsync(
        () => bookmark.submit(tester.element(find.byType(Scaffold))),
      );
      expect(missingMsg, '这张原图暂不可用，请先重试。');

      bookmark.setViewerTarget(pages.last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏'));
      for (var i = 0; i < 80 && (bookmark.busy || !bookmark.archived); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);

      final rows = (await tester.runAsync(() => db.watchActive().first))!;
      expect(rows, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      dir.deleteSync(recursive: true);
    });
  });
}
