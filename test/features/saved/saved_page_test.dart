import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/generated/libmpv/bindings.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import 'package:hako/design_system/tokens/hako_colors.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/browse_history_page.dart';
import 'package:hako/features/saved/collections_page.dart';
import 'package:hako/features/saved/download_manager_page.dart';
import 'package:hako/features/saved/trash_page.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_media_detail.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:hako/features/video/video_progress_store.dart';
import 'package:hako/shared/channel/channel_filter_bubble.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:hako/shared/local_media_exporter.dart';
import 'package:hako/shared/media/channel_media_detail.dart';
import 'package:hako/shared/media/media_action_copy.dart';

FeedItem _item({
  required String author,
  required ContentRating rating,
  required String pageUrl,
  MediaKind kind = MediaKind.image,
  List<String> tags = const ['anime'],
}) {
  return FeedItem(
    id: 'bluesky:$pageUrl',
    source: SourceId.bluesky,
    kind: kind,
    rating: rating,
    hasExplicitAdultRating: rating == ContentRating.adult,
    mediaUrl: '$pageUrl/full.jpg',
    pageUrl: pageUrl,
    authorName: author,
    tags: tags,
    publishedAt: DateTime.utc(2026, 12, 8),
  );
}

/// 用真实的内存数据库和临时目录创建收藏库（测试中用 runAsync 执行真实的异步 IO）。
Future<SavedRepository> _openRepository(
  WidgetTester tester,
  List<FeedItem> items,
) async {
  final repository = await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('saved_page_test_');
    final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    for (var i = 0; i < items.length; i++) {
      await repo.save(
        item: items[i],
        bytes: Uint8List.fromList(utf8.encode('content-$i')),
      );
    }
    return repo;
  });
  return repository!;
}

/// 等待数据库的流把结果送进界面：真实异步执行一小段时间，再推进测试时钟。
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  testWidgets('显示保存的内容，敏感内容默认模糊，点一下才揭开', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/1',
      ),
      _item(
        author: '画师乙',
        rating: ContentRating.sensitive,
        pageUrl: 'https://example.test/2',
      ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.text('画师甲').last, findsOneWidget);
    expect(find.text('画师乙'), findsOneWidget);
    expect(find.byType(ImageFiltered), findsOneWidget);

    await tester.tap(find.text('画师乙'));
    await tester.pump();

    expect(find.byType(ImageFiltered), findsNothing);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('点开普通内容显示作者、来源和网址', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/1',
      ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    await tester.tap(find.text('画师甲'));
    await tester.pumpAndSettle();

    expect(find.text('画师甲').last, findsOneWidget);
    expect(find.text('Bluesky').last, findsOneWidget);
    expect(find.text('https://example.test/1').last, findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('视频条目显示时长且不显示封面播放三角，缩略图取自缩略图文件', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/1',
        kind: MediaKind.video,
      ),
      _item(
        author: '画师乙',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/2',
      ),
    ]);
    final rows =
        (await tester.runAsync(() => repository.database.watchActive().first))!;
    final video = rows.firstWhere((row) => row.kind == 'video');
    final image = rows.firstWhere((row) => row.kind == 'image');

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.byIcon(Icons.play_circle_fill), findsNothing);
    expect(find.text('Vid.'), findsOneWidget);
    final shownFiles = [
      for (final widget in tester.widgetList<Image>(find.byType(Image)))
        if (widget.image case ResizeImage(:final FileImage imageProvider))
          imageProvider.file.path
        else if (widget.image case FileImage image)
          image.file.path,
    ];
    expect(
      shownFiles,
      unorderedEquals([
        repository.thumbnailPathOf(video),
        repository.filePathOf(image),
      ]),
    );
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('视频没有缩略图时显示占位图标', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/1',
        kind: MediaKind.video,
      ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('点开视频的详情有播放按钮，点播放用本地视频文件播放', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/1',
        kind: MediaKind.video,
      ),
    ]);
    final video =
        (await tester.runAsync(() => repository.database.watchActive().first))!
            .single;
    final played = <(SavedItem, String)>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SavedPage(
          repository: repository,
          onPlayVideo: (item, path) => played.add((item, path)),
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.text('画师甲'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();

    expect(played, hasLength(1));
    expect(played.single.$1.sha256, video.sha256);
    expect(played.single.$2, repository.filePathOf(video));
    // 详情已经关掉。
    expect(find.text('播放'), findsNothing);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('图片的详情没有播放按钮', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/1',
      ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    await tester.tap(find.text('画师甲'));
    await tester.pumpAndSettle();

    expect(find.text('画师甲').last, findsOneWidget);
    expect(find.text('播放'), findsNothing);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('没有保存内容时显示空状态', (tester) async {
    final repository = await _openRepository(tester, const []);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.textContaining('暂无收藏'), findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('空库仍能往返三个快捷入口与回收站', (tester) async {
    final repository = await _openRepository(tester, const []);
    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);
    for (final (entry, page) in [
      (find.text('收藏夹'), CollectionsPage),
      (find.text('浏览历史'), BrowseHistoryPage),
      (find.text('下载管理'), DownloadManagerPage),
      (find.byTooltip('回收站'), TrashPage),
    ]) {
      await tester.tap(entry);
      await _settle(tester);
      await tester.pumpAndSettle();
      expect(find.byType(page), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('暂无收藏'), findsOneWidget);
    }
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('收藏库窄屏大字与暗色：无内容时仍可操作新增和排序', (tester) async {
    final repository = await _openRepository(tester, const []);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
          builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.6)),
                child: SavedPage(repository: repository),
              )),
    ));
    await _settle(tester);
    expect(find.text('下载管理').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('新增'));
    await tester.tap(find.text('新增'));
    await tester.pumpAndSettle();
    expect(find.text('新建收藏夹'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(find.text('最早'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('收藏库媒体条直接切类型，排序以收藏时间为准，不用标签充当标题', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师图片',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/pic',
        kind: MediaKind.image,
      ),
      _item(
        author: '画师视频',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/vid',
        kind: MediaKind.video,
      ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.text('画师图片'), findsOneWidget);
    expect(find.text('画师视频'), findsOneWidget);

    expect(find.text('#anime'), findsNothing);
    expect(tester.getTopLeft(find.text('画师视频')).dx,
        lessThan(tester.getTopLeft(find.text('画师图片')).dx));
    await tester.tap(find.text('最新'));
    await tester.pumpAndSettle();
    expect(find.text('最早'), findsOneWidget);
    expect(tester.getTopLeft(find.text('画师图片')).dx,
        lessThan(tester.getTopLeft(find.text('画师视频')).dx));
    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();
    expect(find.text('画师图片'), findsOneWidget);
    expect(find.text('画师视频'), findsNothing);
    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(find.text('画师图片'), findsNothing);
    expect(find.text('画师视频'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('画师图片'), findsOneWidget);
    expect(find.text('画师视频'), findsOneWidget);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('未分类、长按追加与回收站不揭开敏感图，批量取消不变', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
          author: '甲',
          rating: ContentRating.general,
          pageUrl: 'https://example.test/pic'),
      _item(
          author: '乙',
          rating: ContentRating.sensitive,
          pageUrl: 'https://example.test/other'),
    ]);
    final db = repository.database;
    final (a, b, one, two) = (await tester.runAsync(() async {
      final a = await db.createCollection('A');
      final b = await db.createCollection('B');
      final items = await db.watchActive().first;
      final one = items.singleWhere((item) => item.authorName == '甲');
      final two = items.singleWhere((item) => item.authorName == '乙');
      await repository.setItemCollections(one.id, {a});
      return (a, b, one, two);
    }))!;
    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);
    await tester.tap(find.text('未分类'));
    await _settle(tester);
    expect(find.text('甲'), findsNothing);
    expect(find.text('乙'), findsOneWidget);
    await tester.tap(find.text('全部收藏'));
    await _settle(tester);
    await tester.longPress(find.text('乙'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    final selectedCheck = tester.widget<Icon>(
      find.byIcon(Icons.check_circle_outline),
    );
    expect(selectedCheck.color, HakoColors.onAccent);
    expect(find.byType(ImageFiltered), findsOneWidget);
    await tester.tap(find.text('甲'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2'), findsOneWidget);
    await tester.tap(find.text('加入收藏夹'));
    await _settle(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('B'));
    await tester.pump();
    await tester.tap(find.text('完成'));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => db.getCollectionIdsForItem(one.id)),
        {a, b});
    expect(
        await tester.runAsync(() => db.getCollectionIdsForItem(two.id)), {b});
    expect(find.text('已选 2'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('甲'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('乙'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageFiltered), findsOneWidget);
    await tester.tap(find.text('移入回收站'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(find.text('已选 2'), findsOneWidget);
    expect(await tester.runAsync(db.getDeleted), isEmpty);
    await tester.tap(find.text('移入回收站'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入'));
    await _settle(tester);
    expect(await tester.runAsync(db.getDeleted), hasLength(2));
    await tester.runAsync(() => repository.restoreFromTrash(one));
    await _settle(tester);
    expect(await tester.runAsync(() => db.getCollectionIdsForItem(one.id)),
        {a, b});
    expect(find.text('甲'), findsOneWidget);
    expect(find.text('乙'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });

  testWidgets('收藏库深滚双击顶栏回顶，切类型不会批量处理不可见项', (tester) async {
    final repository = await _openRepository(tester, [
      for (var i = 0; i < 22; i++)
        _item(
            author: '作者$i',
            rating: ContentRating.general,
            pageUrl: 'https://example.test/$i'),
    ]);
    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    scroll.jumpTo(500);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    final title = tester.getCenter(find.text('收藏库'));
    await tester.tapAt(title);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(title);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    await tester.longPress(find.text('作者21'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsNothing);
    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsNothing);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('已保存页顶栏 NSFW 按钮可切换显示成人内容与仅看 NSFW', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师全年龄',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/general',
      ),
      _item(
        author: '画师成人',
        rating: ContentRating.adult,
        pageUrl: 'https://example.test/adult',
      ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.text('画师全年龄'), findsOneWidget);
    expect(find.text('画师成人'), findsNothing);

    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pumpAndSettle();
    expect(find.text('画师全年龄'), findsOneWidget);
    expect(find.text('画师成人'), findsOneWidget);
    expect(find.text('NSFW'), findsOneWidget);

    await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.pumpAndSettle();
    expect(find.text('画师全年龄'), findsNothing);
    expect(find.text('画师成人'), findsOneWidget);

    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('收藏库滚过媒体条后轻回不浮出，左下角气泡循环筛选并在回顶后隐藏', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = await _openRepository(tester, [
      for (var i = 0; i < 24; i++)
        _item(
          author: '画师$i',
          rating: ContentRating.general,
          pageUrl: 'https://example.test/$i',
          kind: i.isEven ? MediaKind.image : MediaKind.video,
        ),
    ]);

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    expect(find.byType(ChannelFilterBubble), findsNothing);
    final list = find.byType(CustomScrollView);
    final scroll = tester.widget<CustomScrollView>(list).controller!;

    await tester.timedDrag(
        list, const Offset(0, -420), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(300));
    expect(find.byKey(const ValueKey('channel-kind-image')).hitTestable(),
        findsNothing);
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.byType(ChannelFilterBubble)).dx, 14);

    // 轻微回滑不再重新浮出顶部筛选条
    await tester.timedDrag(
        list, const Offset(0, 32), const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('channel-kind-image')).hitTestable(),
        findsNothing);
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);

    await tester.tap(find.byType(ChannelFilterBubble));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChannelFilterBubble>(find.byType(ChannelFilterBubble))
            .selected,
        MediaKind.image);

    await tester.tap(find.byType(ChannelFilterBubble));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChannelFilterBubble>(find.byType(ChannelFilterBubble))
            .selected,
        MediaKind.video);

    final title = tester.getCenter(find.text('收藏库'));
    await tester.tapAt(title);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(title);
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(0, 0.01));
    expect(find.byType(ChannelFilterBubble), findsNothing);
    expect(
        tester
            .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
            .selected,
        MediaKind.video);

    await tester.tap(find.byKey(const ValueKey('channel-kind-all')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
            .selected,
        isNull);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('收藏库卡片右上角：单图显示收藏日期，多图显示 1/图数，视频显示时长且均不显示收藏日期', (tester) async {
    final savedAt = DateTime(2026, 3, 9, 12, 0);
    final db = SavedDatabase(NativeDatabase.memory());
    final dir = Directory.systemTemp.createTempSync('hako-saved-meta-');
    final repository = SavedRepository(database: db, filesDirectory: dir);
    addTearDown(() async {
      await db.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      await db.insertItem(SavedItemsCompanion.insert(
        sha256: 'a' * 64,
        pageUrl: 'https://example.test/single',
        source: SourceId.danbooru.name,
        mediaUrl: 'https://example.test/single.png',
        authorName: '单图作者',
        kind: MediaKind.image.name,
        rating: ContentRating.general.name,
        tags: '["solo"]',
        savedAt: savedAt,
      ));
      await db.insertItem(SavedItemsCompanion.insert(
        sha256: 'b' * 64,
        pageUrl: 'https://www.pixiv.net/artworks/88',
        source: SourceId.custom.name,
        mediaUrl: 'https://example.test/multi.png',
        authorName: '多图作者',
        kind: MediaKind.image.name,
        rating: ContentRating.general.name,
        pageCount: const Value(5),
        tags: '["multi"]',
        savedAt: savedAt,
      ));
      await db.insertItem(SavedItemsCompanion.insert(
        sha256: 'c' * 64,
        pageUrl: 'https://example.test/video-with-dur',
        source: SourceId.sakugabooru.name,
        mediaUrl: 'https://example.test/video1.mp4',
        authorName: '有时长视频作者',
        kind: MediaKind.video.name,
        rating: ContentRating.general.name,
        durationSeconds: const Value(125),
        tags: '["video"]',
        savedAt: savedAt,
      ));
      await db.insertItem(SavedItemsCompanion.insert(
        sha256: 'd' * 64,
        pageUrl: 'https://example.test/video-no-dur',
        source: SourceId.sakugabooru.name,
        mediaUrl: 'https://example.test/video2.mp4',
        authorName: '无时长视频作者',
        kind: MediaKind.video.name,
        rating: ContentRating.general.name,
        tags: '["video"]',
        savedAt: savedAt,
      ));
    });

    await tester
        .pumpWidget(MaterialApp(home: SavedPage(repository: repository)));
    await _settle(tester);

    // 4 张卡片中只有单图显示 03/09，多图与两张视频均不显示收藏日期
    expect(find.text('03/09'), findsOneWidget);
    expect(find.text('1/5'), findsOneWidget);
    expect(find.text('02:05'), findsOneWidget);
    await tester.runAsync(db.close);
  });

  testWidgets('本地记录统一受黑名单、个人屏蔽和加载状态限制，且不删本地文件', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '允许画师',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/ok',
      ),
      _item(
        author: '黑名单画师',
        rating: ContentRating.adult,
        pageUrl: 'https://example.test/blocked',
        tags: const ['#REAL_PERSON'],
      ),
      _item(
        author: '个人屏蔽画师',
        rating: ContentRating.sensitive,
        pageUrl: 'https://example.test/custom',
        tags: const ['blue sky'],
      ),
    ]);
    final rows =
        (await tester.runAsync(() => repository.database.watchActive().first))!;
    final blackRow = rows.singleWhere((r) => r.authorName == '黑名单画师');
    final blocked = (await tester.runAsync(() async => CustomBlockedTagsStore(
          resolveFile: () async =>
              File(p.join(repository.filesDirectory.path, 'missing.json')),
        )))!;
    addTearDown(blocked.dispose);

    await tester.pumpWidget(MaterialApp(
      home: SavedPage(repository: repository, customBlockedTagsStore: blocked),
    ));
    await _settle(tester);
    expect(find.text('允许画师'), findsNothing);
    expect(find.text('黑名单画师'), findsNothing);

    await tester.runAsync(blocked.load);
    await _settle(tester);
    expect(find.text('允许画师'), findsOneWidget);
    expect(find.text('个人屏蔽画师'), findsOneWidget);
    expect(find.text('黑名单画师'), findsNothing);

    // 切换 includeNsfw 与 nsfwOnly 均不能绕过永久黑名单，也不自动删除文件。
    await tester.tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
    await tester.pumpAndSettle();
    expect(find.text('黑名单画师'), findsNothing);
    await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.pumpAndSettle();
    expect(find.text('黑名单画师'), findsNothing);
    expect(File(repository.filePathOf(blackRow)).existsSync(), isTrue);

    // 揭开后收紧分级或变更规则，揭示状态必须撤销。
    await tester.tap(find.byTooltip('NSFW：仅看 NSFW（点击隐藏）'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageFiltered), findsOneWidget);
    await tester.tap(find.text('个人屏蔽画师'));
    await tester.pump();
    expect(find.byType(ImageFiltered), findsNothing);

    await tester.tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('NSFW：仅看 NSFW（点击隐藏）'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageFiltered), findsOneWidget);

    await tester.tap(find.text('个人屏蔽画师'));
    await tester.pump();
    expect(find.byType(ImageFiltered), findsNothing);
    await tester.runAsync(() => blocked.add('#BLUE__SKY'));
    await _settle(tester);
    expect(find.text('个人屏蔽画师'), findsNothing);
    await tester.runAsync(() => blocked.remove('#BLUE__SKY'));
    await _settle(tester);
    expect(find.text('个人屏蔽画师'), findsOneWidget);
    expect(find.byType(ImageFiltered), findsOneWidget);

    // 损坏标签 JSON 也被暂停访问。
    await tester.runAsync(() =>
        (repository.database.update(repository.database.savedItems)
              ..where((t) => t.authorName.equals('允许画师')))
            .write(const SavedItemsCompanion(tags: Value('not-json'))));
    await _settle(tester);
    expect(find.text('允许画师'), findsNothing);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地视频详情在运行时新增屏蔽词后拦截播放与导出', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '视频画师',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/video',
        kind: MediaKind.video,
        tags: const ['blue sky'],
      ),
    ]);
    final video =
        (await tester.runAsync(() => repository.database.watchActive().first))!
            .single;
    final blocked = CustomBlockedTagsStore.memory();
    addTearDown(blocked.dispose);
    var played = 0;
    var exported = 0;
    late ChannelMediaDetail detail;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          detail = buildSavedMediaDetail(
            context,
            repository: repository,
            item: video,
            customBlockedTagsStore: blocked,
            onPlayVideo: (_, __) => played++,
            onExportToLocal: (_, __) async {
              exported++;
              return 'ok';
            },
          )!;
          return detail.customActionsWidget!;
        }),
      ),
    ));
    await blocked.add('blue_sky');
    detail.onPlayVideo!();
    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pump();
    expect(find.text('内容已被屏蔽。'), findsOneWidget);
    expect(played, 0);
    expect(exported, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地视频播放中新增屏蔽词时即时撤权停播', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '视频画师',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/video-revoke',
        kind: MediaKind.video,
        tags: const ['blue sky'],
      ),
    ]);
    final video =
        (await tester.runAsync(() => repository.database.watchActive().first))!
            .single;
    final blocked = CustomBlockedTagsStore.memory();
    addTearDown(blocked.dispose);
    final backend = _LocalNativeBackend();
    late ChannelMediaDetail detail;
    VideoPlayerPage? pushedPlayer;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          detail = buildSavedMediaDetail(
            context,
            repository: repository,
            item: video,
            customBlockedTagsStore: blocked,
            buildVideoPlayer: (page) {
              pushedPlayer = page;
              return VideoPlayerPage(
                url: page.url,
                title: page.title,
                progressKey: page.progressKey,
                progressStore: VideoProgressStore(),
                customBlockedTagsStore: page.customBlockedTagsStore,
                canAccess: page.canAccess,
                accessChanges: page.accessChanges,
                onPlaybackStarted: page.onPlaybackStarted,
                createController: () => _LocalVideoController(backend),
              );
            },
          )!;
          return const SizedBox.shrink();
        }),
      ),
    ));
    detail.onPlayVideo!();
    await tester.pumpAndSettle();
    expect(pushedPlayer?.canAccess, isNotNull);
    expect(identical(pushedPlayer?.accessChanges, blocked), isTrue);
    expect(backend.openCalls, 1);

    await tester.runAsync(() => blocked.add('blue_sky'));
    await tester.pumpAndSettle();
    expect(backend.stops, greaterThanOrEqualTo(1));
    expect(find.text('这条内容已被屏蔽。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('SavedPage 承接 initialNsfwFilter 且默认仍为 sfwOnly', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '画师全年龄',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/init-sfw',
      ),
      _item(
        author: '画师成人',
        rating: ContentRating.adult,
        pageUrl: 'https://example.test/init-nsfw',
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: SavedPage(
          repository: repository,
          initialNsfwFilter: NsfwFilter.includeNsfw,
        ),
      ),
    );
    await _settle(tester);

    expect(find.text('画师全年龄'), findsOneWidget);
    expect(find.text('画师成人'), findsOneWidget);
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('批量选择全选仅勾选可见项，收藏夹内可移出当前夹并保留原作品', (tester) async {
    final repository = await _openRepository(tester, [
      _item(
        author: '可见甲',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/vis-1',
      ),
      _item(
        author: '可见乙',
        rating: ContentRating.general,
        pageUrl: 'https://example.test/vis-2',
      ),
      _item(
        author: '隐藏成人',
        rating: ContentRating.adult,
        pageUrl: 'https://example.test/hidden-adult',
      ),
    ]);
    final db = repository.database;
    final (colId, vis1, vis2, adult) = (await tester.runAsync(() async {
      final rows = await db.watchActive().first;
      final vis1 = rows.singleWhere((r) => r.authorName == '可见甲');
      final vis2 = rows.singleWhere((r) => r.authorName == '可见乙');
      final adult = rows.singleWhere((r) => r.authorName == '隐藏成人');
      final colId = await db.createCollection('夹A');
      await repository.addItemsToCollections(
        {vis1.id, vis2.id, adult.id},
        {colId},
      );
      return (colId, vis1, vis2, adult);
    }))!;

    await tester.pumpWidget(
      MaterialApp(home: SavedPage(repository: repository)),
    );
    await _settle(tester);

    await tester.tap(find.text('夹A (3)'));
    await _settle(tester);
    expect(find.text('可见甲'), findsOneWidget);
    expect(find.text('可见乙'), findsOneWidget);
    expect(find.text('隐藏成人'), findsNothing);

    await tester.longPress(find.text('可见甲'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);

    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    // 仅勾选可见的 2 项，绝不勾选被 sfwOnly 隐藏的成人项。
    expect(find.text('已选 2'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);

    await tester.tap(find.text('移出当前夹'));
    await _settle(tester);
    await tester.pumpAndSettle();

    expect(find.text('已选 2'), findsNothing);
    expect(
      await tester.runAsync(() => db.getCollectionIdsForItem(vis1.id)),
      isEmpty,
    );
    expect(
      await tester.runAsync(() => db.getCollectionIdsForItem(vis2.id)),
      isEmpty,
    );
    // 被隐藏的成人项未受影响，仍在夹A内。
    expect(
      await tester.runAsync(() => db.getCollectionIdsForItem(adult.id)),
      {colId},
    );
    // 原作品未被删除，切回全部收藏仍能看到。
    await tester.tap(find.text('全部收藏'));
    await _settle(tester);
    expect(find.text('可见甲'), findsOneWidget);
    expect(find.text('可见乙'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });

  testWidgets('收藏库多图在线作品缺失页不回退首页导出，全屏重试恢复后导出实际第 2 页地址', (tester) async {
    const p0 = 'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/901_p0.png';
    const p1 = 'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/901_p1.png';
    const workPage = 'https://www.pixiv.net/artworks/901';
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6kwAAAAASUVORK5CYII=',
    );

    final db = SavedDatabase(NativeDatabase.memory());
    final tempDir = Directory.systemTemp.createTempSync('hako_saved_gallery_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final repository = SavedRepository(database: db, filesDirectory: tempDir);
    await tester.runAsync(() => repository.bookmarkImage(
          FeedItem(
            id: 'pixiv:901',
            source: SourceId.custom,
            sourceLabelOverride: 'Pixiv',
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: p0,
            pageUrl: workPage,
            authorName: '多图画师',
            tags: const ['sky'],
            publishedAt: DateTime.utc(2026),
            pixivPageCount: 2,
          ),
          knownOriginalUrl: p0,
        ));
    final savedItem =
        (await tester.runAsync(() => db.watchActive().first))!.single;

    final store = _RetryingPixivGalleryStore(p0: p0, p1: p1);
    addTearDown(store.dispose);

    final exported = <(String url, String? referer)>[];
    final prevExporter = LocalMediaExporter.override;
    LocalMediaExporter.override = LocalMediaExporter(
      onSaveNetworkImage: (url, {referer}) async {
        exported.add((url, referer));
        return const LocalExportResult(
          savedToGallery: true,
          message: '已保存到相册',
        );
      },
    );
    addTearDown(() => LocalMediaExporter.override = prevExporter);

    late ChannelMediaDetail detail;
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) {
            detail = buildSavedMediaDetail(
              context,
              repository: repository,
              item: savedItem,
              sourcesStore: store,
            )!;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(height: 220, child: detail.preview!),
                  detail.customActionsWidget!,
                ],
              ),
            );
          }),
        ),
      ));
      await tester.pumpAndSettle();

      // 详情切到缺失的第 2 页并点击下载原图：禁止回退导出首页 p0。
      await tester.drag(find.byType(PageView), const Offset(-260, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载原图'));
      await tester.pumpAndSettle();
      expect(exported, isEmpty);
      expect(find.text('这张原图暂不可用，请先重试。'), findsOneWidget);

      // 进入全屏第 2 页 -> 点击重试原图恢复 p1 -> 导出应使用实际第 2 页地址 p1。
      detail.onOpenFullImage!();
      await tester.pumpAndSettle();
      expect(find.byType(ChannelImageViewerPage), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
      expect(find.text('这张原图暂时无法加载'), findsOneWidget);

      await tester.tap(find.text('重试原图'));
      await tester.pumpAndSettle();
      expect(find.text('这张原图暂时无法加载'), findsNothing);

      final exportLabel = MediaActionCopy.exportLabel(
        tester.element(find.byType(ChannelImageViewerPage)),
      );
      await tester.tap(find.text(exportLabel));
      await tester.pumpAndSettle();
      expect(exported, hasLength(1));
      expect(exported.single.$1, p1);
      expect(exported.single.$2, workPage);
    }, () => MockClient((request) async {
          return http.Response.bytes(pngBytes, 200);
        }));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
  });

  testWidgets('多图在线作品全屏重试后重开若解析失败，顶栏仍显示重试组图并可重新触发解析', (tester) async {
    const p0 =
        'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/902_p0.png';
    const p1 =
        'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/902_p1.png';
    const workPage = 'https://www.pixiv.net/artworks/902';
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6kwAAAAASUVORK5CYII=',
    );

    final db = SavedDatabase(NativeDatabase.memory());
    final tempDir =
        Directory.systemTemp.createTempSync('hako_saved_gallery_hint_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    final repository = SavedRepository(database: db, filesDirectory: tempDir);
    await tester.runAsync(() => repository.bookmarkImage(
          FeedItem(
            id: 'pixiv:902',
            source: SourceId.custom,
            sourceLabelOverride: 'Pixiv',
            kind: MediaKind.image,
            rating: ContentRating.general,
            mediaUrl: p0,
            pageUrl: workPage,
            authorName: '多图画师',
            tags: const ['sky'],
            publishedAt: DateTime.utc(2026),
            pixivPageCount: 2,
          ),
          knownOriginalUrl: p0,
        ));
    final savedItem =
        (await tester.runAsync(() => db.watchActive().first))!.single;

    final store = _ReopenFailingPixivGalleryStore(p0: p0, p1: p1);
    addTearDown(store.dispose);

    late ChannelMediaDetail detail;
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) {
            detail = buildSavedMediaDetail(
              context,
              repository: repository,
              item: savedItem,
              sourcesStore: store,
            )!;
            return SizedBox(height: 220, child: detail.preview!);
          }),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(PageView), const Offset(-260, 0));
      await tester.pumpAndSettle();

      detail.onOpenFullImage!();
      await tester.pumpAndSettle();
      expect(find.byType(ChannelImageViewerPage), findsOneWidget);
      expect(find.text('重试原图'), findsOneWidget);

      await tester.tap(find.text('重试原图'));
      await tester.pumpAndSettle();
      expect(store.refreshCalls, 1);
      expect(find.text('重试原图'), findsNothing);

      // 退出后再次打开：已清空的 providers 触发二次解析且返回 null，应展示「重试组图」。
      Navigator.of(tester.element(find.byType(ChannelImageViewerPage))).pop();
      await tester.pumpAndSettle();

      detail.onOpenFullImage!();
      await tester.pumpAndSettle();
      expect(find.byType(ChannelImageViewerPage), findsOneWidget);
      expect(find.text('重试组图'), findsOneWidget);

      await tester.tap(find.text('重试组图'));
      await tester.pumpAndSettle();
      expect(store.refreshCalls, 2);
      expect(find.text('重试组图'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ChannelImageViewerPage),
          matching: find.text('2/2'),
        ),
        findsOneWidget,
      );
    },
        () => MockClient((request) async {
              return http.Response.bytes(pngBytes, 200);
            }));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
  });
}

class _ReopenFailingPixivGalleryStore extends SourcesStore {
  _ReopenFailingPixivGalleryStore({required this.p0, required this.p1})
      : super.memory();

  final String p0;
  final String p1;
  int nonRefreshCalls = 0;
  int refreshCalls = 0;

  @override
  Future<List<String?>?> resolvePixivArtworkPages(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    if (refresh) {
      refreshCalls++;
      return [p0, p1];
    }
    nonRefreshCalls++;
    if (nonRefreshCalls == 1) return [p0, null];
    return null;
  }
}

class _RetryingPixivGalleryStore extends SourcesStore {
  _RetryingPixivGalleryStore({required this.p0, required this.p1})
      : super.memory();

  final String p0;
  final String p1;

  @override
  Future<List<String?>?> resolvePixivArtworkPages(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    return refresh ? [p0, p1] : [p0, null];
  }
}

class _LocalBackendEvents extends PlatformPlayer {
  _LocalBackendEvents() : super(configuration: const PlayerConfiguration());
}

class _LocalNativeBackend implements NativePlayer {
  final _events = _LocalBackendEvents();
  int openCalls = 0;
  int stops = 0;

  @override
  PlayerConfiguration get configuration => _events.configuration;
  @override
  PlayerState get state => _events.state;
  @override
  PlayerStream get stream => _events.stream;

  @override
  Future<void> observeEvent(
    int event,
    Future<void> Function(Pointer<mpv_event>) listener, {
    bool waitForInitialization = true,
  }) async {
    expect(event, mpv_event_id.MPV_EVENT_END_FILE);
  }

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    openCalls++;
  }

  @override
  Future<void> stop({
    bool open = false,
    bool notify = true,
    bool synchronized = true,
  }) async {
    stops++;
  }

  @override
  Future<void> dispose({bool synchronized = true}) async {
    await _events.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LocalVideoController implements VideoController {
  _LocalVideoController(_LocalNativeBackend backend)
      : player = Player(platformPlayer: backend);

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  @override
  Future<void> get waitUntilFirstFrameRendered => Future.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
