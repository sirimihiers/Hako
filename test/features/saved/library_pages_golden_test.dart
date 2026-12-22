import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/search/search_page.dart';

import '../../support/hosted_mac_golden.dart';

const _viewport = Key('library-golden-viewport');
const _sampleAuthor = 'Fixture artist';

class _FixtureDatabase implements SavedDatabase {
  const _FixtureDatabase(this.item);

  final SavedItem item;

  @override
  Stream<List<SavedItem>> watchActive({int? collectionId}) =>
      Stream.value([item]);

  @override
  Stream<List<CollectionSummary>> watchCollectionsWithCount() =>
      Stream.value(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ui.Image _makePreview() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xFF4C6A78), BlendMode.src);
  canvas.drawCircle(
    const Offset(90, 50),
    32,
    Paint()..color = const Color(0xFF8CC5C0),
  );
  final picture = recorder.endRecording();
  final raster = picture.toImageSync(144, 104);
  picture.dispose();
  return raster;
}

Widget _app(Widget page) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: HakoApp.buildTheme(
        Brightness.light,
        platform: TargetPlatform.android,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: RepaintBoundary(key: _viewport, child: child!),
      ),
      home: page,
    );

Future<void> _waitForSample(WidgetTester tester) async {
  final author = find.text(_sampleAuthor);
  for (var i = 0; i < 20 && author.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(author, findsOneWidget);
  await tester.pumpAndSettle();
}

Future<void> _expectFrame(String name) => expectLater(
      find.byKey(_viewport),
      matchesGoldenFile('goldens/$name.png'),
    );

void main() {
  useHostedMacGoldenComparator();
  testWidgets('收藏、详情、搜索本地结果的固定样本视觉基线', (tester) async {
    tester.view.physicalSize = const Size(430, 790);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final preview = _makePreview();
    final directory = Directory.systemTemp.createTempSync('hako_golden_');
    final file = File('${directory.path}/fixture-image');
    await tester.runAsync(() async {
      final png = (await preview.toByteData(format: ui.ImageByteFormat.png))!;
      await file.writeAsBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    });
    final provider = FileImage(file);
    final resizedProvider = ResizeImage(
      provider,
      width: 256,
      height: 2560,
      policy: ResizeImagePolicy.fit,
    );
    final resizedKey =
        await resizedProvider.obtainKey(ImageConfiguration.empty);
    PaintingBinding.instance.imageCache.putIfAbsent(
      provider,
      () =>
          OneFrameImageStreamCompleter(Future.value(ImageInfo(image: preview))),
    );
    PaintingBinding.instance.imageCache.putIfAbsent(
      resizedKey,
      () =>
          OneFrameImageStreamCompleter(Future.value(ImageInfo(image: preview))),
    );
    addTearDown(() => PaintingBinding.instance.imageCache.evict(resizedKey));
    final repository = SavedRepository(
      database: _FixtureDatabase(
        SavedItem(
          id: 1,
          sha256: 'fixture-image',
          pageUrl: 'https://fixture.invalid/illustration',
          source: SourceId.bluesky.name,
          mediaUrl: 'https://fixture.invalid/illustration.png',
          authorName: _sampleAuthor,
          kind: MediaKind.image.name,
          rating: ContentRating.general.name,
          tags: '["landscape","original"]',
          savedAt: DateTime(2026, 12, 1, 12, 30),
        ),
      ),
      filesDirectory: directory,
    );
    try {
      await tester.pumpWidget(_app(SavedPage(repository: repository)));
      await _waitForSample(tester);
      await tester.pumpAndSettle();
      await _expectFrame('saved_offline');
      await tester.tap(find.text(_sampleAuthor));
      await tester.pumpAndSettle();
      expect(find.text(_sampleAuthor).last, findsOneWidget);
      await _expectFrame('saved_offline_detail');

      // Unmount the Saved route and its open sheet before testing Search.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_app(SearchPage(repository: repository)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏库'));
      await _waitForSample(tester);
      // The hosted macOS renderer rounds a small set of edge pixels
      // differently. Keep separate baselines rather than raising tolerance.
      final hostedMac = Platform.isMacOS &&
          Platform.environment['GITHUB_ACTIONS'] == 'true';
      await _expectFrame(
        hostedMac ? 'search_local_offline_github_macos' : 'search_local_offline',
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      PaintingBinding.instance.imageCache.evict(provider);
      directory.deleteSync(recursive: true);
    }
  });
}
