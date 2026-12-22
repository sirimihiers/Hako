import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/feed_original_image.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/media/media_card_data.dart';
import 'package:hako/shared/media/media_masonry_grid.dart';
import 'package:hako/shared/media/media_thumbnail.dart';
import 'package:hako/shared/media_headers.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('masonry keeps shortest-column order and home for appended items', () {
    const sizes = [2.0, 1.0, 2.0, 1.0];
    final (left, right) = splitMediaMasonryColumns([0, 1, 2], (i) => sizes[i]);
    expect(left, [0]);
    expect(right, [1, 2]);

    final (appendedLeft, appendedRight) =
        splitMediaMasonryColumns([0, 1, 2, 3], (i) => sizes[i]);
    expect(appendedLeft, [0, 3]);
    expect(appendedRight, right);
  });

  test('feed projection preserves video metadata, source and sensitive badge',
      () {
    final item = FeedItem(
      id: 'fixture:1',
      source: SourceId.custom,
      kind: MediaKind.video,
      rating: ContentRating.sensitive,
      authorName: '测试作者',
      title: '固定素材',
      tags: const [],
      publishedAt: DateTime.utc(2026),
      mediaUrl: 'https://media.example.test/video.mp4',
      pageUrl: 'https://example.test/posts/1',
      sourceLabelOverride: '本地测试',
      width: 4000,
      height: 200,
    );
    final data = feedMediaCardData(item, revealed: false);
    expect(data.isVideo, isTrue);
    expect(data.title, '固定素材');
    expect(data.sourceLabel, '本地测试');
    expect(data.authorName, '测试作者');
    expect(data.sensitive, isTrue);
    expect(data.blurred, isTrue);
    expect(data.badgeLabel, '敏感');
    expect(feedMediaCardData(item, revealed: true).blurred, isFalse);
    expect(feedMediaCardHeight(item), closeTo(1 / 1.55 + 0.55, 0.001));
  });

  testWidgets('聚合站不借用上传者头像，缺署名留白；头像加载失败时不占间距', (tester) async {
    FeedItem credit(FeedAuthorRole role) => FeedItem(
          id: 'danbooru:1',
          source: SourceId.danbooru,
          kind: MediaKind.image,
          rating: ContentRating.general,
          authorName: '画师甲',
          authorRole: role,
          authorAvatarUrl: 'https://cdn.bsky.app/img/avatar/other',
          sourceLabelOverride: 'token=secret',
          originSourceUrl: 'https://origin.test/path?token=secret',
          mediaUrl: 'https://example.test/1.jpg',
          pageUrl: 'https://example.test/posts/1',
          tags: const [],
          publishedAt: DateTime.utc(2026),
        );
    final anonymous =
        feedMediaCardData(credit(FeedAuthorRole.unknown), revealed: true);
    expect(anonymous.authorName, isEmpty);
    expect(anonymous.authorAvatarUrl, isNull);
    expect(anonymous.sourceLabel, 'Danbooru');
    expect(credit(FeedAuthorRole.artist).displayOrigin, isNull);
    expect(credit(FeedAuthorRole.circle).authorCaption, '社团 · 画师甲');
    final data =
        feedMediaCardData(credit(FeedAuthorRole.artist), revealed: true);
    expect(data.authorName, '画师甲');
    expect(data.authorAvatarUrl, isNull);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 240,
                child: ChannelMediaCard.fromData(
                    data: data,
                    media: const ColoredBox(color: Colors.white),
                    onTap: () {})))));
    expect(find.byType(ChannelAvatar), findsNothing);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: Row(children: [
      ChannelAvatar.byline(
          url: 'https://i.pximg.net/404.jpg', size: 34, gap: 10),
      Text('作者'),
    ]))));
    await tester.pumpAndSettle();
    expect(find.text('作'), findsNothing);
    expect(tester.getTopLeft(find.text('作者')).dx, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('feed image keeps source-specific preview headers',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final item = FeedItem(
      id: 'fixture:headers',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      authorName: '测试作者',
      tags: const [],
      publishedAt: DateTime.utc(2026),
      mediaUrl: 'https://www.pixiv.net/image.jpg',
      thumbnailUrl: 'https://i.pximg.net/fixture.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/1',
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 240,
          child: FeedChannelCard(
              item: item, revealed: false, onTap: (_, __, ___) {}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final thumbnail =
        tester.widget<MediaThumbnail>(find.byType(MediaThumbnail));
    final resized = thumbnail.image! as ResizeImage;
    final provider = resized.imageProvider as FeedOriginalImage;
    final fallback = thumbnail.fallbackImage! as ResizeImage;
    expect((fallback.imageProvider as NetworkImage).url, item.thumbnailUrl);
    expect(resized.width, 256);
    expect(resized.allowUpscaling, isFalse);

    expect(provider.url, item.mediaUrl);
    expect(provider.headers['Referer'], pixivWebReferer);
    expect(provider.headers['User-Agent'], hakoUserAgent);
  });

  testWidgets('missing thumbnail does not start an Image load', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MediaThumbnail(isVideo: true),
    ));

    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('failed thumbnail falls back and exposes an optional retry',
      (tester) async {
    var retries = 0;
    await tester.pumpWidget(MaterialApp(
      home: MediaThumbnail(
        isVideo: true,
        image: const AssetImage('assets/fixture-does-not-exist.png'),
        onRetry: () => retries++,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.broken_image_outlined));
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blurred preview stays out of the semantics tree',
      (tester) async {
    final handle = tester.ensureSemantics();
    try {
      var opens = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: ChannelMediaCard.fromData(
                data: const MediaCardData(
                  isVideo: false,
                  aspectRatio: 1,
                  authorName: '测试作者',
                  sourceLabel: '本地测试',
                  sensitive: true,
                  blurred: true,
                ),
                media:
                    Semantics(label: '预览专属描述', child: const SizedBox.expand()),
                onTap: () => opens++,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Pic.'), findsOneWidget);
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('预览专属描述')), findsNothing);
      await tester.tapAt(tester.getCenter(find.byType(ImageFiltered)));
      expect(opens, 1);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('sensitive card gains its Hero only after reveal',
      (tester) async {
    final previousBlurSetting = sensitiveBlurEnabled.value;
    sensitiveBlurEnabled.value = true;
    addTearDown(() => sensitiveBlurEnabled.value = previousBlurSetting);

    Widget card({required bool blurred}) => SizedBox(
          width: 240,
          child: ChannelMediaCard.fromData(
            data: MediaCardData(
              isVideo: false,
              aspectRatio: 1,
              authorName: '测试作者',
              sourceLabel: '本地测试',
              sensitive: true,
              badgeLabel: '敏感',
              blurred: blurred,
            ),
            media: const ColoredBox(color: Colors.black),
            motionTag: 'sensitive-preview',
            onTap: () {},
          ),
        );

    await tester
        .pumpWidget(MaterialApp(home: Scaffold(body: card(blurred: true))));
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(Hero), findsNothing);

    await tester
        .pumpWidget(MaterialApp(home: Scaffold(body: card(blurred: false))));
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(Hero), findsOneWidget);
  });

  testWidgets('重开全局模糊后异步重建仍保持模糊，同位置换作品立即取消揭开动画', (tester) async {
    final previousBlurSetting = sensitiveBlurEnabled.value;
    sensitiveBlurEnabled.value = false;
    addTearDown(() => sensitiveBlurEnabled.value = previousBlurSetting);

    var tick = 0;
    var revealed = false;
    var identity = 'work-1';
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return SizedBox(
                width: 240,
                child: ChannelMediaCard.fromData(
                  data: const MediaCardData(
                    isVideo: false,
                    aspectRatio: 1,
                    authorName: '测试作者',
                    sourceLabel: '本地测试',
                    sensitive: true,
                    badgeLabel: '敏感',
                    // 模拟在模糊关闭期间构造出来的旧 blurred: false 属性。
                    blurred: false,
                  ),
                  revealed: revealed,
                  itemIdentity: identity,
                  media: ColoredBox(
                    key: ValueKey(tick),
                    color: Colors.black,
                  ),
                  onTap: () {},
                ),
              );
            },
          ),
        ),
      ),
    );
    expect(find.byType(ImageFiltered), findsNothing);

    // 重新开启全局模糊：首帧恢复模糊。
    sensitiveBlurEnabled.value = true;
    await tester.pump();
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    // 模拟缩略图异步回调触发内部 rebuild，旧 blurred 仍为 false，但 revealed 仍为 false：
    // 必须继续保持模糊，不得误启动揭开动画。
    hostSetState(() => tick++);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    // 用户主动揭开 work-1：进入揭开过渡动画。
    hostSetState(() => revealed = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(BackdropFilter), findsOneWidget);

    // 动画进行中同位置切换为未揭开的新作品 work-2：立即取消旧动画并恢复模糊。
    hostSetState(() {
      identity = 'work-2';
      revealed = false;
    });
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ImageFiltered), findsOneWidget);
  });
}
