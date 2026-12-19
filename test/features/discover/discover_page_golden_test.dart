import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/discover/channel_source_menu.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/media_headers.dart';

import '../../support/hosted_mac_golden.dart';

const _fixtureOrigin = 'https://fixture.invalid';
const _surface = Key('discover-golden-surface');

class _OfflineSource extends FeedSource {
  @override
  SourceId get id => SourceId.danbooru;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(
        items: [
          _fixtureItem('pic', MediaKind.image),
          _fixtureItem('vid', MediaKind.video),
        ],
      );
}

FeedItem _fixtureItem(String id, MediaKind kind) => FeedItem(
      id: id,
      source: SourceId.danbooru,
      kind: kind,
      rating: ContentRating.general,
      thumbnailUrl: '$_fixtureOrigin/$id.png',
      mediaUrl: '$_fixtureOrigin/$id.media',
      pageUrl: '$_fixtureOrigin/$id',
      authorName: 'Fixture $id',
      tags: const ['original', 'landscape'],
      publishedAt: DateTime.utc(2026, 12, 1, kind == MediaKind.image ? 2 : 1),
    );

/// Populate the normal provider keys with synthetic pixels, not HTTP requests.
Future<void> _seedThumbnail(String id, Color primary, Color secondary) async {
  final url = '$_fixtureOrigin/$id.png';
  final network = NetworkImage(
    url,
    headers: networkMediaHeaders(mediaUrl: url, pageUrl: '$_fixtureOrigin/$id'),
  );
  // At this fixture's 430 @ 1x viewport the image card uses a 256 px
  // decode bucket. Video thumbnails retain their unwrapped provider key.
  final ImageProvider<Object> provider = id == 'pic'
      ? ResizeImage(
          network,
          width: 256,
          height: 2560,
          policy: ResizeImagePolicy.fit,
        )
      : network;
  final key = await provider.obtainKey(ImageConfiguration.empty);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(primary, BlendMode.src);
  canvas.drawCircle(
    const Offset(55, 36),
    24,
    Paint()..color = secondary,
  );
  final picture = recorder.endRecording();
  final image = picture.toImageSync(96, 72);
  picture.dispose();
  PaintingBinding.instance.imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(
      Future.value(ImageInfo(image: image)),
    ),
  );
  addTearDown(() => PaintingBinding.instance.imageCache.evict(key));
}

void main() {
  useHostedMacGoldenComparator();
  testWidgets('发现页固定数据与来源弹窗视觉基线', (tester) async {
    tester.view.physicalSize = const Size(430, 790);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _seedThumbnail(
        'pic', const Color(0xFF456C81), const Color(0xFFCAD8DB));
    await _seedThumbnail(
        'vid', const Color(0xFF6F5C5C), const Color(0xFFD7AC72));

    final controller = FeedController(sources: [_OfflineSource()]);
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        enableDanbooru: true,
        customSources: [
          CustomSourceConfig(
            id: 'goldenfixture',
            name: 'Fixture source',
            type: CustomSourceType.gelbooru,
            host: 'fixture.invalid',
            enabled: true,
          ),
        ],
      ),
    );
    addTearDown(controller.dispose);
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: HakoApp.buildTheme(
          Brightness.light,
          platform: TargetPlatform.android,
        ),
        builder: (context, child) => RepaintBoundary(
          key: _surface,
          child: child!,
        ),
        home: DiscoverPage(controller: controller, sourcesStore: store),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/images/source_emblem.png'),
        tester.element(find.byKey(_surface)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Fixture pic'), findsOneWidget);
    expect(find.text('Fixture vid'), findsOneWidget);
    await expectLater(
      find.byKey(_surface),
      matchesGoldenFile('goldens/discover_offline.png'),
    );

    await tester.tap(find.byType(ChannelSourceSummary));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(ChannelSourceMenu), matching: find.text('全部来源')),
        findsOneWidget);
    expect(find.text('Fixture source'), findsOneWidget);
    await expectLater(
      find.byKey(_surface),
      matchesGoldenFile('goldens/discover_offline_source_picker.png'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
