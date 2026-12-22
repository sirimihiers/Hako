import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:hako/shared/local_media_exporter.dart';
import 'package:hako/shared/media/channel_detail_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/actions/online_media_actions.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_item_access_guard.dart';
import 'package:hako/features/discover/image_saver.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/original_request_queue.dart';
import 'package:hako/features/discover/save_image_action.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/browse_history_store.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/discover/data/plugins/plugin_image_provider.dart';
import 'package:hako/features/search/online/online_item_actions.dart';
import 'package:hako/features/search/online/online_search_session.dart';
import 'package:hako/features/video/inline_video_preview.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:hako/design_system/primitives/hako_panel.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/plugin_save_fixture.dart';

/// 直接返回固定条目的假来源，测试动作器时不走网络。
class _FixtureSource extends FeedSource {
  _FixtureSource(this.item);

  final FeedItem item;

  @override
  SourceId get id => item.source;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: [item]);
}

FeedItem _imageItem() => FeedItem(
      id: 'fixture:image',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://cdn.example.test/image.jpg',
      pageUrl: 'https://danbooru.example.test/posts/1',
      authorName: '画师甲',
      authorRole: FeedAuthorRole.artist,
      originSourceUrl: 'https://creator.example.test/1',
      tags: const ['landscape'],
      publishedAt: DateTime.utc(2026, 12, 13),
      width: 800,
      height: 600,
    );

FeedItem _videoItem() => FeedItem(
      id: 'fixture:video',
      source: SourceId.bluesky,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: 'https://video.example.test/clip.m3u8',
      thumbnailUrl: 'https://cdn.example.test/clip.jpg',
      pageUrl: 'https://bsky.example.test/post/1',
      authorName: '画师乙',
      tags: const ['sakuga'],
      publishedAt: DateTime.utc(2026, 12, 13),
    );

FeedItem _hanimeItem() => FeedItem(
      id: 'hanime:421',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: '',
      thumbnailUrl: 'https://cdn.example.test/hanime.jpg',
      pageUrl: 'https://hanime1.me/watch?v=421',
      authorName: '画师丙',
      tags: const ['MMD'],
      publishedAt: DateTime.utc(2026, 12, 13),
    );

Future<FeedController> _loadedController(FeedItem item) async {
  final controller = FeedController(sources: [_FixtureSource(item)]);
  await controller.refresh();
  return controller;
}

OnlineMediaActions _actionsFor(
  FeedController controller, {
  SourcesStore? sourcesStore,
  NsfwFilter filter = NsfwFilter.sfwOnly,
  Future<BookmarkResult> Function(FeedItem item)? onSaveImage,
  Future<String?> Function(FeedItem item)? onExportToLocal,
  BrowseHistoryStore? history,
}) {
  return OnlineMediaActions(
    controllerRef: FeedControllerReference(controller),
    nsfwFilter: () => filter,
    sourcesStore: sourcesStore,
    onSaveImage: onSaveImage,
    onExportToLocal: onExportToLocal,
    browseHistoryStore: history,
  );
}

Future<BuildContext> _hostContext(WidgetTester tester) async {
  late BuildContext captured;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return captured;
}

Future<void> _settleFolders(WidgetTester tester) async {
  for (var i = 0; i < 80; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 40));
    if (i >= 11 && find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('真实收藏回执支持详情上层 Snackbar、快捷追加、编辑及权限失效', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = SavedDatabase(NativeDatabase.memory());
    final folder = Directory.systemTemp.createTempSync('l1-folders-');
    final repo = SavedRepository(database: db, filesDirectory: folder);
    final folders = (await tester.runAsync(() async {
      final ids = [
        for (var i = 1; i <= 4; i++) await db.createCollection('夹$i')
      ];
      final prior = await repo.bookmarkImage(FeedItem(
          id: 'b',
          source: SourceId.bluesky,
          kind: MediaKind.image,
          rating: ContentRating.general,
          authorName: 'B',
          mediaUrl: 'https://cdn.example.test/b.jpg',
          pageUrl: 'https://example.test/post/b',
          tags: const ['outside'],
          publishedAt: DateTime.utc(2026)));
      for (final id in ids) {
        await repo.addItemsToCollections({prior.itemId}, {id});
      }
      return ids;
    }))!;
    var canAccess = true;
    var ownerCalls = 0;
    final archive = ImageBookmark(
      item: _imageItem(),
      repository: () async {
        ownerCalls++;
        return repo;
      },
      canAccess: () => canAccess,
      knownOriginalUrl: () => null,
    );
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showChannelDetailSheet(context,
                        authorName: '甲',
                        sourceLabel: '示例',
                        pageUrl: 'https://example.test/1',
                        isVideo: false,
                        extraActions: SaveImageAction(
                            bookmark: archive,
                            onExportToLocal: () =>
                                throw StateError('unexpected export'),
                            onMessage: fail)),
                    child: const Text('打开'))))));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('收藏图片'));
    await tester.tap(find.text('收藏图片'));
    await _settleFolders(tester);
    final id = archive.receipt!.itemId;
    expect(ownerCalls, 1);
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('夹1'), findsNothing);
    expect(find.byType(ActionChip), findsNWidgets(3));
    expect(find.byType(SnackBarAction).hitTestable(), findsOneWidget);
    await tester.tap(find.byType(SnackBarAction));
    await _settleFolders(tester);
    await tester.tap(find.text('夹1'));
    await tester.pump();
    await tester.tap(find.text('完成'));
    await _settleFolders(tester);
    expect(await tester.runAsync(() => db.getCollectionIdsForItem(id)),
        {folders.first});
    await tester.ensureVisible(find.text('夹4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('recent-folder-${folders.last}')));
    await _settleFolders(tester);
    expect(await tester.runAsync(() => db.getCollectionIdsForItem(id)),
        {folders.first, folders.last});
    expect(find.text('夹4'), findsOneWidget);
    expect(find.text('夹1'), findsOneWidget);
    expect(find.text('夹2'), findsNothing);
    await tester.ensureVisible(find.text('已收藏 · 收藏夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已收藏 · 收藏夹'));
    await _settleFolders(tester);
    expect(
        tester
            .widget<CheckboxListTile>(
                find.byKey(ValueKey('collection-picker-${folders.last}')))
            .value,
        true);
    await tester.tap(find.text('取消'));
    await _settleFolders(tester);
    canAccess = false;
    await tester.ensureVisible(find.text('夹3'));
    await tester.tap(find.byKey(ValueKey('recent-folder-${folders[2]}')));
    await _settleFolders(tester);
    expect(await tester.runAsync(() => db.getCollectionIdsForItem(id)),
        {folders.first, folders.last});
    expect(folder.listSync(), isEmpty);
    expect(ownerCalls, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _settleFolders(tester);
    archive.dispose();
    await tester.runAsync(db.close);
    folder.deleteSync(recursive: true);
  });

  testWidgets('图片详情按能力给出收藏/导出动作，没有播放与视频提示', (tester) async {
    final item = _imageItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final saved = <FeedItem>[];
    final exported = <FeedItem>[];
    final actions = _actionsFor(
      controller,
      onSaveImage: (item) async {
        saved.add(item);
        return const BookmarkResult(41, BookmarkStatus.added);
      },
      onExportToLocal: (item) async {
        exported.add(item);
        return '已导出。';
      },
    );
    final context = await _hostContext(tester);
    final gridImage = NetworkImage('https://cdn.example.test/grid.jpg');

    final session = actions.buildDetail(
      context,
      item,
      gridImage: gridImage,
      originalUrl: item.mediaUrl,
      motionTag: 'hero-tag',
    );
    expect(session, isNotNull);
    final detail = session!.detail;

    expect(detail.isVideo, isFalse);
    expect(detail.previewIsPlayer, isFalse);
    expect(detail.onOpenFullImage, isNotNull);
    expect(detail.onPlayVideo, isNull);
    expect(detail.footerHint, isNull);
    expect(detail.sourceLabel, item.displaySourceLabel);
    expect(detail.authorName, '画师甲');
    expect(detail.authorAvatarUrl, isNull);
    expect(detail.originSourceUrl, 'https://creator.example.test/1');
    expect(detail.pageUrl, item.pageUrl);
    // 共享元素动效沿用列表缩略图与 Hero 标签。
    expect(detail.motion, isNotNull);
    expect(detail.motion!.tag, 'hero-tag');
    expect(detail.motion!.frame, same(gridImage));
    expect(detail.motion!.wrapFrame, isNotNull);

    // 图片详情走收藏 + 导出按钮组，而不是在线书签。
    final action = detail.customActionsWidget;
    expect(action, isA<SaveImageAction>());
    final bookmark = (action! as SaveImageAction).bookmark;
    expect(await bookmark.submit(context), '已加入收藏库。');
    expect(bookmark.receipt?.itemId, 41);
    expect(bookmark.receipt?.status, BookmarkStatus.added);
    expect(await (action as SaveImageAction).onExportToLocal(), '已导出。');
    expect(saved, [item]);
    expect(exported, [item]);

    session.release();
  });

  testWidgets('没有列表缩略图时不配置共享元素动效', (tester) async {
    final item = _imageItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller);
    final context = await _hostContext(tester);

    final session = actions.buildDetail(context, item);
    expect(session, isNotNull);
    expect(session!.detail.motion, isNull);
    session.release();
  });

  testWidgets('普通视频详情内联播放，不提供在线书签', (tester) async {
    final item = _videoItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller);
    final context = await _hostContext(tester);

    final session = actions.buildDetail(context, item);
    expect(session, isNotNull);
    final detail = session!.detail;

    expect(detail.isVideo, isTrue);
    expect(detail.previewIsPlayer, isTrue);
    final preview = detail.preview;
    expect(preview, isA<InlineVideoPreview>());
    expect((preview! as InlineVideoPreview).url, item.mediaUrl);
    expect((preview as InlineVideoPreview).resolveStreams, isNull);
    expect(detail.onPlayVideo, isNotNull);
    expect(detail.onOpenFullImage, isNull);
    expect(detail.footerHint, videoHint(item));
    // Bluesky 没有在线书签能力。
    expect(detail.customActionsWidget, isNull);
    // 视频详情不占用原图焦点。
    expect(session.focus, isNull);

    session.release();
  });

  testWidgets('Hanime 视频延迟解析播放，并在有订阅源时提供在线书签', (tester) async {
    final item = _hanimeItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    // Hanime1 条目在「隐藏 NSFW」下不可见，详情只在含 NSFW 时构造。
    final actions = _actionsFor(
      controller,
      sourcesStore: store,
      filter: NsfwFilter.includeNsfw,
    );
    final context = await _hostContext(tester);

    final session = actions.buildDetail(context, item);
    expect(session, isNotNull);
    final detail = session!.detail;

    expect(detail.previewIsPlayer, isTrue);
    final preview = detail.preview! as InlineVideoPreview;
    // Hanime 只有作品页地址，点播放时才解析清晰度。
    expect(preview.url, isNull);
    expect(preview.resolveStreams, isNotNull);
    expect(preview.canAccess, isNotNull);
    expect(detail.footerHint, videoHint(item));
    expect(detail.customActionsWidget, isNotNull);

    session.release();
  });

  testWidgets('没有订阅源时 Hanime 详情不给在线书签按钮', (tester) async {
    final item = _hanimeItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller, filter: NsfwFilter.includeNsfw);
    final context = await _hostContext(tester);

    final session = actions.buildDetail(context, item);
    expect(session, isNotNull);
    expect(session!.detail.customActionsWidget, isNull);
    session.release();
  });

  testWidgets('控制器里没有的条目不构造详情，也不占用原图焦点', (tester) async {
    final controller = await _loadedController(_imageItem());
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller);
    final context = await _hostContext(tester);

    expect(OriginalImageFocus.isFocused, isFalse);
    expect(actions.buildDetail(context, _videoItem()), isNull);
    expect(OriginalImageFocus.isFocused, isFalse);
  });

  testWidgets('图片详情占用原图焦点，释放后归还且可重复释放', (tester) async {
    final item = _imageItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller);
    final context = await _hostContext(tester);

    expect(OriginalImageFocus.isFocused, isFalse);
    final session = actions.buildDetail(context, item);
    expect(session, isNotNull);
    expect(session!.focus, isNotNull);
    expect(session.focus!.isOpen, isTrue);
    expect(OriginalImageFocus.isFocused, isTrue);

    session.release();
    expect(session.focus!.isOpen, isFalse);
    expect(OriginalImageFocus.isFocused, isFalse);
    session.release();
    expect(OriginalImageFocus.isFocused, isFalse);
  });

  testWidgets('详情弹窗关闭后释放原图焦点', (tester) async {
    final item = _imageItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller);
    final context = await _hostContext(tester);

    final opened = actions.showDetail(context, item);
    await tester.pumpAndSettle();
    expect(find.byType(ChannelSheetHandle), findsOneWidget);
    expect(OriginalImageFocus.isFocused, isTrue);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await opened;

    expect(find.byType(ChannelSheetHandle), findsNothing);
    expect(OriginalImageFocus.isFocused, isFalse);
  });

  testWidgets('打开图片详情会写入统一浏览历史', (tester) async {
    final item = _imageItem();
    final controller = await _loadedController(item);
    addTearDown(controller.dispose);
    final history = BrowseHistoryStore(resolveFile: () async => null);
    final actions = _actionsFor(controller, history: history);
    final context = await _hostContext(tester);

    final opened = actions.showDetail(context, item);
    await tester.pumpAndSettle();
    expect(history.length, 1);
    final entry = history.entries.single;
    expect(entry.itemId, item.id);
    expect(entry.kind, MediaKind.image);
    expect(entry.source, item.source);
    expect(entry.title, item.title ?? '');
    expect(entry.pageUrl, item.pageUrl);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await opened;

    // 关闭详情不会重复记录。
    expect(history.length, 1);
  });

  testWidgets('多图详情页内支持直接滑动、实时 1/N 指示器、按当前页进全屏且按当前页导出与收藏',
      (tester) async {
    const p0 = 'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/77_p0.png';
    const p1 = 'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/77_p1.png';
    final pixivItem = FeedItem(
      id: 'pixiv:77',
      source: SourceId.custom,
      sourceLabelOverride: 'Pixiv',
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: p0,
      pageUrl: 'https://www.pixiv.net/artworks/77',
      authorName: 'Pixiv画师',
      tags: const ['landscape'],
      publishedAt: DateTime.utc(2026, 12, 13),
      width: 900,
      height: 1200,
      pixivPageCount: 3,
    );
    final store = _MultiPageFixtureStore([p0, p1, null]);
    addTearDown(store.dispose);
    final controller = await _loadedController(pixivItem);
    addTearDown(controller.dispose);

    final exportedUrls = <String>[];
    LocalMediaExporter.override = LocalMediaExporter(
      onSaveNetworkImage: (url, {referer}) async {
        exportedUrls.add(url);
        return LocalExportResult(savedToGallery: true, message: '已保存 $url');
      },
    );
    addTearDown(() => LocalMediaExporter.override = null);

    final db = SavedDatabase(NativeDatabase.memory());
    final folder = Directory.systemTemp.createTempSync('multi-page-save-');
    final repo = SavedRepository(database: db, filesDirectory: folder);

    final pngBytes = (await tester.runAsync(() async {
      final image = await createTestImage(width: 24, height: 32);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;

    await http.runWithClient(() async {
      final actions = OnlineMediaActions(
        controllerRef: FeedControllerReference(controller),
        nsfwFilter: () => NsfwFilter.sfwOnly,
        sourcesStore: store,
        repository: () async => repo,
      );
      final context = await _hostContext(tester);

      final opened = actions.showDetail(context, pixivItem);
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(store.galleryCalls, 1);
      expect(find.byType(PageView), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget);
      expect(find.bySemanticsLabel('第 1 页，共 3 页'), findsOneWidget);

      // 滑到第 2 页：更新 2/3 并按第 2 页导出，且收藏仍可成功落库。
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('2/3'), findsOneWidget);
      expect(find.bySemanticsLabel('第 2 页，共 3 页'), findsOneWidget);

      await tester.ensureVisible(find.text('下载原图'));
      await tester.tap(find.text('下载原图'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(exportedUrls, [p1]);

      // 点击全屏看图应直接停在第 2 页（2/3）且不重复请求页列表。
      await tester.ensureVisible(find.byType(PageView));
      await tester.tap(find.bySemanticsLabel('查看大图'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(ChannelImageViewerPage), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ChannelImageViewerPage),
          matching: find.text('2/3'),
        ),
        findsOneWidget,
      );
      expect(store.galleryCalls, 1);

      await tester.tap(find.text('保存到相册'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(exportedUrls, [p1, p1]);

      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();

      // 缺页不会误存首页或把预览当原图；收藏仍然以作品为单位。
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('3/3'), findsOneWidget);

      await tester.ensureVisible(find.text('下载原图'));
      await tester.tap(find.text('下载原图'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(exportedUrls, [p1, p1]);

      await tester.tap(find.text('收藏图片'));
      await _settleFolders(tester);
      expect(find.text('已收藏 · 收藏夹'), findsOneWidget);

      // 就地补齐第 3 页；重试不得把当前页重置为第 1 页。
      const p2 = 'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/77_p2.png';
      store.pages[2] = p2;
      await tester.ensureVisible(find.text('重试原图'));
      await tester.tap(find.text('重试原图'));
      await tester.pumpAndSettle();
      expect(store.galleryCalls, 2);
      expect(find.text('3/3'), findsOneWidget);
      await tester.ensureVisible(find.text('下载原图'));
      await tester.tap(find.text('下载原图'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(exportedUrls, [p1, p1, p2]);
      expect(find.text('已收藏 · 收藏夹'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await opened;
    }, () => MockClient((_) async => http.Response.bytes(pngBytes, 200)));
    await tester.pumpWidget(const SizedBox());
    await _settleFolders(tester);
    await tester.runAsync(db.close);
    folder.deleteSync(recursive: true);
  });

  testWidgets('插件多图详情与全屏看图同步各页独立收藏状态，切页不串回执', (tester) async {
    final fixture = PluginFixture(
      imageBytesFor: (uri) =>
          uri.path == '/second.png' ? samplePluginImageAlt : samplePluginImage,
    );
    addTearDown(fixture.store.dispose);
    final pluginItem = (await tester
        .runAsync(() => fixture.install('image', withDetail: true)))!;
    final controller = await _loadedController(pluginItem);
    addTearDown(controller.dispose);

    final db = SavedDatabase(NativeDatabase.memory());
    final folder = Directory.systemTemp.createTempSync('plugin-sync-');
    final repo = SavedRepository(database: db, filesDirectory: folder);

    final actions = OnlineMediaActions(
      controllerRef: FeedControllerReference(controller),
      nsfwFilter: () => NsfwFilter.sfwOnly,
      sourcesStore: fixture.store,
      repository: () async => repo,
    );
    final context = await _hostContext(tester);

    final opened = actions.showDetail(context, pluginItem);
    await _settleFolders(tester);
    expect(find.text('1/2'), findsOneWidget);

    await tester.ensureVisible(find.text('收藏图片'));
    await tester.tap(find.text('收藏图片'));
    await _settleFolders(tester);
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);

    await tester.ensureVisible(find.byType(PageView));
    await tester.tap(find.bySemanticsLabel('查看大图'));
    await _settleFolders(tester);
    expect(find.byType(ChannelImageViewerPage), findsOneWidget);
    expect(find.text('已收藏'), findsOneWidget);

    // 切换到第 2 张：全屏按钮应立即恢复为未收藏并可独立收藏。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _settleFolders(tester);
    expect(
      find.descendant(
        of: find.byType(ChannelImageViewerPage),
        matching: find.text('2/2'),
      ),
      findsOneWidget,
    );
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('已收藏'), findsNothing);

    await tester.tap(find.text('收藏'));
    await _settleFolders(tester);
    expect(find.text('已收藏'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await _settleFolders(tester);
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await _settleFolders(tester);
    await opened;

    final rows = (await tester.runAsync(() => db.watchActive().first))!;
    expect(rows, hasLength(2));
    expect(
      rows.map((r) => r.mediaUrl).toSet(),
      {'https://image.example/first.png', 'https://image.example/second.png'},
    );

    await tester.pumpWidget(const SizedBox());
    await _settleFolders(tester);
    await tester.runAsync(db.close);
    folder.deleteSync(recursive: true);
  });

  testWidgets('插件视频详情不挂载直连 InlineVideoPreview 且保留插件封面句柄与提示', (tester) async {
    final fixture = PluginFixture();
    addTearDown(fixture.store.dispose);
    final videoItem = (await tester.runAsync(() => fixture.install('video')))!;
    final controller = await _loadedController(videoItem);
    addTearDown(controller.dispose);
    final actions = _actionsFor(controller, sourcesStore: fixture.store);
    final context = await _hostContext(tester);

    final session = actions.buildDetail(context, videoItem);
    expect(session, isNotNull);
    final detail = session!.detail;

    expect(detail.isVideo, isTrue);
    expect(detail.previewIsPlayer, isFalse);
    expect(detail.preview, isA<Image>());
    expect(
      (detail.preview! as Image).image,
      isA<PluginImageProvider>(),
    );
    expect(detail.onPlayVideo, isNull);
    expect(detail.footerHint, pluginVideoDirectPlayBlockedMessage);
    expect(find.byType(InlineVideoPreview), findsNothing);
    session.release();
  });

  testWidgets('exportToLocal 拒绝导出未确认原图或禁下的预览图', (tester) async {
    final unverified = FeedItem(
      id: 'custom:booru:99',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://booru.example.test/sample.jpg',
      thumbnailUrl: 'https://booru.example.test/sample.jpg',
      pageUrl: 'https://booru.example.test/post/show/99',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
      hasVerifiedOriginal: false,
    );
    final controller = await _loadedController(unverified);
    addTearDown(controller.dispose);
    var exportCalls = 0;
    final actions = _actionsFor(
      controller,
      onExportToLocal: (_) async {
        exportCalls++;
        return 'exported';
      },
    );
    final msg = await actions.exportToLocal(unverified, () => true);
    expect(msg, unverifiedOriginalImageMessage);
    expect(exportCalls, 0);
  });

  testWidgets('详情打开后另一频道回传同 ID 禁下记录时，旧详情的导出与收藏复核均失效', (tester) async {
    final allowed = FeedItem(
      id: 'danbooru:505',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      hasVerifiedOriginal: true,
      mediaUrl: 'https://cdn.donmai.us/original/505.png',
      pageUrl: 'https://danbooru.donmai.us/posts/505',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
    );
    final forbidden = FeedItem(
      id: 'danbooru:505',
      source: SourceId.danbooru,
      kind: MediaKind.image,
      rating: ContentRating.general,
      hasVerifiedOriginal: false,
      mediaUrl: 'https://cdn.donmai.us/sample/505.jpg',
      pageUrl: 'https://danbooru.donmai.us/posts/505',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
    );
    final chA = _PagedFixtureSource('chA', [allowed]);
    final chB = _PagedFixtureSource('chB', const [], nextPage: [forbidden]);
    final controller = FeedController(sources: [chA, chB]);
    addTearDown(controller.dispose);
    await controller.refresh();

    var exportCalls = 0;
    final actions = _actionsFor(
      controller,
      onExportToLocal: (_) async {
        exportCalls++;
        return 'exported';
      },
    );
    final context = await _hostContext(tester);
    final session = actions.buildDetail(context, allowed)!;
    addTearDown(session.release);
    final saveAction = session.detail.customActionsWidget! as SaveImageAction;

    // 打开详情时尚允许下载；随后另一频道分页回传同 ID 禁下记录。
    await controller.loadMore();
    expect(controller.items.single.hasVerifiedOriginal, isFalse);

    // 1. 详情内导出入口（仍持有旧 item 引用）复核后拒绝导出。
    final exportMessage = await saveAction.onExportToLocal();
    expect(exportMessage, unverifiedOriginalImageMessage);
    expect(exportCalls, 0);

    // 2. 直接经 actions.exportToLocal 传旧 item 同样拒绝导出。
    final directMessage = await actions.exportToLocal(allowed, () => true);
    expect(directMessage, unverifiedOriginalImageMessage);
    expect(exportCalls, 0);

    // 3. 已打开详情关联的收藏句柄同步撤销保存访问。
    expect(session.bookmark!.canAccess(), isFalse);
  });

  testWidgets('视频详情进入播放器时动态传递 canDownload，撤权后隐藏下载但保留播放', (tester) async {
    final allowed = FeedItem(
      id: 'danbooru:606',
      source: SourceId.danbooru,
      kind: MediaKind.video,
      rating: ContentRating.general,
      hasVerifiedOriginal: true,
      mediaUrl: 'https://cdn.donmai.us/original/606.mp4',
      pageUrl: 'https://danbooru.donmai.us/posts/606',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
    );
    final forbidden = FeedItem(
      id: 'danbooru:606',
      source: SourceId.danbooru,
      kind: MediaKind.video,
      rating: ContentRating.general,
      hasVerifiedOriginal: false,
      mediaUrl: 'https://cdn.donmai.us/sample/606.mp4',
      pageUrl: 'https://danbooru.donmai.us/posts/606',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
    );
    final chA = _PagedFixtureSource('chA', [allowed]);
    final chB = _PagedFixtureSource('chB', const [], nextPage: [forbidden]);
    final controller = FeedController(sources: [chA, chB]);
    addTearDown(controller.dispose);
    await controller.refresh();

    VideoPlayerPage? pushed;
    final observer = _VideoPageCaptureObserver((page) => pushed = page);
    final actions = _actionsFor(controller);
    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: Scaffold(
          body: Builder(builder: (context) {
            hostContext = context;
            return const SizedBox.shrink();
          }),
        ),
      ),
    );
    final session = actions.buildDetail(hostContext, allowed)!;
    addTearDown(session.release);
    session.detail.onPlayVideo!();
    await tester.pump();
    expect(pushed, isNotNull);
    expect(pushed!.canAccess!(), isTrue);
    expect(pushed!.canDownload!(), isTrue);

    // 另一频道分页回传禁下记录：播放仍允许，但播放器动态下载授权立即变为 false。
    await controller.loadMore();
    expect(pushed!.canAccess!(), isTrue);
    expect(pushed!.canDownload!(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('异步导出中途另一频道回传禁下记录时，在落盘前通过动态复核中止导出', (tester) async {
    final allowed = FeedItem(
      id: 'pixiv:707',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      hasVerifiedOriginal: true,
      mediaUrl: 'https://i.pximg.net/img-master/707_p0_master1200.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/707',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
    );
    final forbidden = FeedItem(
      id: 'pixiv:707',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      hasVerifiedOriginal: false,
      mediaUrl: 'https://i.pximg.net/img-master/707_p0_master1200.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/707',
      authorName: '画师',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
    );
    final chA = _PagedFixtureSource('chA', [allowed]);
    final chB = _PagedFixtureSource('chB', const [], nextPage: [forbidden]);
    final controller = FeedController(sources: [chA, chB]);
    addTearDown(controller.dispose);
    await controller.refresh();

    bool? beforeRevoke;
    bool? afterRevoke;
    final store = _MidFlightRevokingStore(
      onResolve: (stillNeeded) async {
        beforeRevoke = stillNeeded();
        await controller.loadMore();
        afterRevoke = stillNeeded();
        return 'https://i.pximg.net/img-original/707_p0.png';
      },
    );
    addTearDown(store.dispose);
    final actions = _actionsFor(controller, sourcesStore: store);

    await expectLater(
      actions.exportToLocal(allowed, () => true),
      throwsA(isA<ImageDownloadException>()),
    );
    expect(beforeRevoke, isTrue);
    expect(afterRevoke, isFalse);
  });

  group('OnlineItemActions 委托一致性', () {
    OnlineSearchSession sessionFor(FeedController controller) {
      final session = OnlineSearchSession(
        customBlockedTagsStore: null,
        diagnosticFilter: () => NsfwFilter.sfwOnly,
      );
      final initial = session.controller;
      session.reference.value = controller;
      initial.dispose();
      return session;
    }

    testWidgets('onTapItem 对敏感条目先触发揭开，揭开后再打开详情', (tester) async {
      final sensitive = FeedItem(
        id: 'danbooru:808',
        source: SourceId.danbooru,
        kind: MediaKind.image,
        rating: ContentRating.sensitive,
        hasVerifiedOriginal: true,
        mediaUrl: 'https://cdn.donmai.us/original/808.png',
        pageUrl: 'https://danbooru.donmai.us/posts/808',
        authorName: '画师',
        tags: const ['sky'],
        publishedAt: DateTime.utc(2026),
      );
      final controller = await _loadedController(sensitive);
      final session = sessionFor(controller);
      addTearDown(session.dispose);
      final db = SavedDatabase(NativeDatabase.memory());
      final folder = Directory.systemTemp.createTempSync('item-actions-tap-');
      final repo = SavedRepository(database: db, filesDirectory: folder);
      final revealed = <String>[];
      final itemActions = OnlineItemActions(
        session: session,
        repository: Future.value(repo),
        sourcesStore: null,
        customBlockedTagsStore: null,
        nsfwFilter: () => NsfwFilter.includeNsfw,
        onSaveImage: null,
        onTagSelected: (_) {},
        onReveal: (id) {
          revealed.add(id);
          session.reveal(id);
        },
        browseHistoryStore: BrowseHistoryStore(resolveFile: () async => null),
      );
      final context = await _hostContext(tester);

      itemActions.onTapItem(context, sensitive, null, null, null);
      await tester.pump();
      expect(revealed, [sensitive.id]);
      expect(find.byType(ChannelSheetHandle), findsNothing);

      itemActions.onTapItem(context, sensitive, null, null, null);
      await tester.pumpAndSettle();
      expect(find.byType(ChannelSheetHandle), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      folder.deleteSync(recursive: true);
    });

    testWidgets('共享动态下载撤权：搜索侧导出复核与播放器 canDownload 同步失效', (tester) async {
      final allowedVideo = FeedItem(
        id: 'danbooru:909',
        source: SourceId.danbooru,
        kind: MediaKind.video,
        rating: ContentRating.general,
        hasVerifiedOriginal: true,
        mediaUrl: 'https://cdn.donmai.us/original/909.mp4',
        pageUrl: 'https://danbooru.donmai.us/posts/909',
        authorName: '画师',
        tags: const ['sky'],
        publishedAt: DateTime.utc(2026),
      );
      final forbiddenVideo = FeedItem(
        id: 'danbooru:909',
        source: SourceId.danbooru,
        kind: MediaKind.video,
        rating: ContentRating.general,
        hasVerifiedOriginal: false,
        mediaUrl: 'https://cdn.donmai.us/sample/909.mp4',
        pageUrl: 'https://danbooru.donmai.us/posts/909',
        authorName: '画师',
        tags: const ['sky'],
        publishedAt: DateTime.utc(2026),
      );
      final chA = _PagedFixtureSource('chA', [allowedVideo]);
      final chB =
          _PagedFixtureSource('chB', const [], nextPage: [forbiddenVideo]);
      final controller = FeedController(sources: [chA, chB]);
      final session = sessionFor(controller);
      addTearDown(session.dispose);
      await controller.refresh();

      final db = SavedDatabase(NativeDatabase.memory());
      final folder = Directory.systemTemp.createTempSync('item-actions-video-');
      final repo = SavedRepository(database: db, filesDirectory: folder);
      VideoPlayerPage? pushed;
      final observer = _VideoPageCaptureObserver((page) => pushed = page);
      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: Scaffold(
            body: Builder(builder: (context) {
              hostContext = context;
              return const SizedBox.shrink();
            }),
          ),
        ),
      );
      final itemActions = OnlineItemActions(
        session: session,
        repository: Future.value(repo),
        sourcesStore: null,
        customBlockedTagsStore: null,
        nsfwFilter: () => NsfwFilter.sfwOnly,
        onSaveImage: null,
        onTagSelected: (_) {},
        onReveal: (_) {},
        browseHistoryStore: BrowseHistoryStore(resolveFile: () async => null),
      );
      final opened =
          itemActions.showDetail(hostContext, allowedVideo, null, null, null);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('播放'));
      await tester.tap(find.text('播放'));
      await tester.pump();
      expect(pushed, isNotNull);
      expect(pushed!.canAccess!(), isTrue);
      expect(pushed!.canDownload!(), isTrue);

      await controller.loadMore();
      expect(pushed!.canAccess!(), isTrue);
      expect(pushed!.canDownload!(), isFalse);
      expect(
        await itemActions.exportImage(allowedVideo, () => true),
        unverifiedOriginalImageMessage,
      );

      Navigator.of(hostContext).pop();
      await tester.pumpAndSettle();
      if (Navigator.of(hostContext).canPop()) {
        Navigator.of(hostContext).pop();
        await tester.pumpAndSettle();
      }
      await opened;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(db.close);
      folder.deleteSync(recursive: true);
    });

    testWidgets('搜索侧异步导出中途被撤权时在落盘前中止', (tester) async {
      final allowed = FeedItem(
        id: 'pixiv:910',
        source: SourceId.custom,
        kind: MediaKind.image,
        rating: ContentRating.general,
        hasVerifiedOriginal: true,
        mediaUrl: 'https://i.pximg.net/img-master/910_p0_master1200.jpg',
        pageUrl: 'https://www.pixiv.net/artworks/910',
        authorName: '画师',
        tags: const ['sky'],
        publishedAt: DateTime.utc(2026),
      );
      final forbidden = FeedItem(
        id: 'pixiv:910',
        source: SourceId.custom,
        kind: MediaKind.image,
        rating: ContentRating.general,
        hasVerifiedOriginal: false,
        mediaUrl: 'https://i.pximg.net/img-master/910_p0_master1200.jpg',
        pageUrl: 'https://www.pixiv.net/artworks/910',
        authorName: '画师',
        tags: const ['sky'],
        publishedAt: DateTime.utc(2026),
      );
      final chA = _PagedFixtureSource('chA', [allowed]);
      final chB = _PagedFixtureSource('chB', const [], nextPage: [forbidden]);
      final controller = FeedController(sources: [chA, chB]);
      final session = sessionFor(controller);
      addTearDown(session.dispose);
      await controller.refresh();

      bool? beforeRevoke;
      bool? afterRevoke;
      final store = _MidFlightRevokingStore(
        onResolve: (stillNeeded) async {
          beforeRevoke = stillNeeded();
          await controller.loadMore();
          afterRevoke = stillNeeded();
          return 'https://i.pximg.net/img-original/910_p0.png';
        },
      );
      addTearDown(store.dispose);
      final db = SavedDatabase(NativeDatabase.memory());
      final folder = Directory.systemTemp.createTempSync('item-actions-exp-');
      final repo = SavedRepository(database: db, filesDirectory: folder);
      final itemActions = OnlineItemActions(
        session: session,
        repository: Future.value(repo),
        sourcesStore: store,
        customBlockedTagsStore: null,
        nsfwFilter: () => NsfwFilter.sfwOnly,
        onSaveImage: null,
        onTagSelected: (_) {},
        onReveal: (_) {},
      );

      await expectLater(
        itemActions.exportImage(allowed, () => true),
        throwsA(isA<ImageDownloadException>()),
      );
      expect(beforeRevoke, isTrue);
      expect(afterRevoke, isFalse);
      await tester.runAsync(db.close);
      folder.deleteSync(recursive: true);
    });
  });
}

class _MidFlightRevokingStore extends SourcesStore {
  _MidFlightRevokingStore({required this.onResolve}) : super.memory();

  final Future<String?> Function(bool Function() stillNeeded) onResolve;

  @override
  Future<String?> resolvePixivOriginal(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) =>
      onResolve(stillNeeded);
}

class _VideoPageCaptureObserver extends NavigatorObserver {
  _VideoPageCaptureObserver(this.onPush);
  final void Function(VideoPlayerPage) onPush;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is MaterialPageRoute) {
      final built = route.builder(navigator!.context);
      if (built is VideoPlayerPage) onPush(built);
    }
  }
}

class _PagedFixtureSource extends FeedSource {
  _PagedFixtureSource(this.key, this.firstPage, {this.nextPage});

  @override
  final String key;
  final List<FeedItem> firstPage;
  final List<FeedItem>? nextPage;

  @override
  SourceId get id => SourceId.danbooru;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    if (cursor == null) {
      return FeedPage(
        items: firstPage,
        nextCursor: nextPage == null ? null : 'p2',
      );
    }
    return FeedPage(items: nextPage ?? const []);
  }
}

class _MultiPageFixtureStore extends SourcesStore {
  _MultiPageFixtureStore(this.pages) : super.memory();

  final List<String?> pages;
  int galleryCalls = 0;

  @override
  Future<List<String?>?> resolvePixivArtworkPages(
    FeedItem item,
    bool Function() stillNeeded, {
    bool refresh = false,
    bool foreground = false,
  }) async {
    galleryCalls++;
    return pages;
  }
}
