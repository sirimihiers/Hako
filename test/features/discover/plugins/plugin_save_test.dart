import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:hako/features/discover/image_saver.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/save_image_action.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/video_download_exception.dart';
import 'package:hako/features/video/video_saver.dart';
import 'package:hako/shared/local_media_exporter.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/plugin_save_fixture.dart';

void main() {
  late Directory root;
  late SavedRepository repo;
  late PluginFixture fixture;
  late LibraryDownloadExecutor executor;
  late DownloadManager manager;
  late CustomBlockedTagsStore blocked;
  late FeedImageSaver images;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('plugin-save-');
    repo = SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: Directory('${root.path}/library')..createSync());
    fixture = PluginFixture(videoBytes: const [
      0,
      0,
      0,
      24,
      102,
      116,
      121,
      112,
      105,
      115,
      111,
      109
    ]);
    final unused = MockClient((_) async => fail('不能用普通网络客户端获取插件资源'));
    addTearDown(unused.close);
    blocked = CustomBlockedTagsStore.memory();
    executor = LibraryDownloadExecutor(
        repository: () async => repo,
        sourcesStore: fixture.store,
        client: unused,
        customBlockedTagsStore: blocked);
    manager = DownloadManager(executor: executor);
    images = FeedImageSaver(
        repository: repo, client: unused, customBlockedTagsStore: blocked);
  });
  tearDown(() async {
    LocalMediaExporter.override = null;
    manager.dispose();
    executor.close();
    images.close();
    fixture.store.dispose();
    blocked.dispose();
    await repo.database.close();
    await root.delete(recursive: true);
  });

  Future<DownloadTask> settle(FeedItem item,
      {String quality = 'mp4:original'}) async {
    final task = await manager.enqueue(item, videoQuality: quality);
    final completed = Completer<DownloadTask>();
    void check() {
      final current = manager.tasks.singleWhere((t) => t.id == task.id);
      if (!current.isActive && !completed.isCompleted) {
        completed.complete(current);
      }
    }

    manager.addListener(check);
    check();
    try {
      return await completed.future.timeout(const Duration(seconds: 8));
    } finally {
      manager.removeListener(check);
    }
  }

  test('搜索多图导出第二张，详情替换封面，原图与收藏文件均可读回', () async {
    final item = await fixture.install('image', withDetail: true, search: true);
    final pages = await item.pluginAccess!.gallery(() => true);
    final downloads = Directory('${root.path}/downloads');
    LocalMediaExporter.override = LocalMediaExporter(
        isMobileOverride: false,
        downloadsDirectoryProvider: () async => downloads);
    await exportFeedImage(item,
        knownOriginalUrl: pages.last, canAccess: () => true);
    expect(fixture.requests.map((u) => u.path),
        ['/search', '/art/42', '/second.png']);
    final exported = downloads.listSync().single as File;
    expect(exported.path, endsWith('.png'));
    expect(exported.readAsBytesSync(), samplePluginImage);
    expect(await images.save(item), SaveOutcome.saved);
    expect(await images.save(item), SaveOutcome.alreadySaved);
    expect(fixture.requests.map((u) => u.path),
        ['/search', '/art/42', '/second.png', '/first.png']);
    final row = (await repo.database.watchActive().first).single;
    expect(row.mediaUrl, 'https://image.example/first.png');
    expect(jsonDecode(row.tags), containsAll(['sky', 'painting']));
    expect(File(repo.filePathOf(row)).readAsBytesSync(), samplePluginImage);
  });

  test('未核验的图页和缩略图不能替代原图，临时查询参数不入库', () async {
    fixture.overrides['media'] = '/original.png?expires=42';
    final item = await fixture.install('image');
    for (final handle in [
      item.thumbnailUrl!,
      'https://image.example/other.png'
    ]) {
      await expectLater(
          exportFeedImage(item,
              knownOriginalUrl: handle, canAccess: () => true),
          throwsA(isA<ImageDownloadException>()));
    }
    expect(fixture.requests, hasLength(1));
    await images.save(item);
    final row = (await repo.database.watchActive().first).single;
    expect(row.mediaUrl, isNot(contains('expires')));
    expect(row.mediaUrl, isNot(contains('hako-plugin-image')));
  });

  testWidgets('ImageBookmark.submit 在无稳定作品页和临时原图参数时走 offlineHash 优先回执',
      (tester) async {
    fixture.overrides
      ..['page'] = null
      ..['media'] = '/original.png?expires=42';
    final item = (await tester.runAsync(() => fixture.install('image')))!;
    expect(item.pageUrl, isEmpty);
    late BuildContext hostContext;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          hostContext = context;
          return const SizedBox();
        }),
      ),
    ));
    final bookmark = ImageBookmark(
      item: item,
      repository: () async => repo,
      canAccess: () => true,
      knownOriginalUrl: () => item.mediaUrl,
      blockedTagsStore: blocked,
    );
    addTearDown(bookmark.dispose);

    final message = await tester.runAsync(() => bookmark.submit(hostContext));
    expect(message, isNotNull);
    expect(bookmark.receipt?.status, BookmarkStatus.added);
    final rows =
        (await tester.runAsync(() => repo.database.watchActive().first))!;
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(bookmark.receipt?.itemId, row.id);
    expect(row.isOnlineReference, isNot(true));
    expect(File(repo.filePathOf(row)).readAsBytesSync(), samplePluginImage);
    for (final value in [
      row.mediaUrl,
      row.pageUrl,
      row.onlineImageUrl ?? '',
      row.onlinePreviewUrl ?? '',
      row.tags,
    ]) {
      expect(value, isNot(contains('expires')));
      expect(value, isNot(contains('hako-plugin-image')));
    }
  });

  testWidgets('插件多图连续收藏各自独立回执与收藏夹归属，保存中滑页不串状态', (tester) async {
    fixture.imageBytesFor = (uri) =>
        uri.path == '/second.png' ? samplePluginImageAlt : samplePluginImage;
    final item = (await tester
        .runAsync(() => fixture.install('image', withDetail: true)))!;
    final pages =
        (await tester.runAsync(() => item.pluginAccess!.gallery(() => true)))!;
    expect(pages, hasLength(2));

    final firstGate = Completer<void>();
    var imageHits = 0;
    fixture.onImage = () async {
      imageHits++;
      if (imageHits == 1) await firstGate.future;
    };

    final (folderA, folderB) = (await tester.runAsync(() async {
      final a = await repo.database.createCollection('夹A');
      final b = await repo.database.createCollection('夹B');
      return (a, b);
    }))!;

    var activeIndex = 0;
    final bookmark = ImageBookmark(
      item: item,
      repository: () async => repo,
      canAccess: () => true,
      knownOriginalUrl: () => pages[activeIndex],
      blockedTagsStore: blocked,
    );
    addTearDown(bookmark.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SaveImageAction(
            bookmark: bookmark,
            onExportToLocal: () async => null,
            onMessage: (_) {},
          ),
        ),
      ),
    ));

    Future<void> waitFor(bool Function() ready) async {
      for (var i = 0; i < 80 && !ready(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle();
    }

    // 在第 1 张发起收藏，阻塞下载期间切到第 2 张，状态不得串联。
    await tester.tap(find.text('收藏图片'));
    await tester.pump();
    expect(find.text('收藏中…'), findsOneWidget);

    activeIndex = 1;
    bookmark.syncTarget();
    await tester.pump();
    expect(find.text('收藏中…'), findsNothing);
    expect(find.text('收藏图片'), findsOneWidget);
    expect(bookmark.archived, isFalse);

    // 放行第 1 张完成：第 2 张仍保持未收藏，可继续独立收藏。
    firstGate.complete();
    await waitFor(() =>
        find.text('已收藏。').evaluate().isNotEmpty ||
        find.text('加入收藏夹').evaluate().isNotEmpty);
    expect(find.text('收藏图片'), findsOneWidget);
    expect(bookmark.archived, isFalse);

    // 独立收藏第 2 张。
    await tester.tap(find.text('收藏图片'));
    await tester.pump();
    await waitFor(() => !bookmark.busy && bookmark.archived);
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);
    final secondId = bookmark.receipt!.itemId;

    // 切回第 1 张核验独立回执并分别归入不同收藏夹。
    activeIndex = 0;
    bookmark.syncTarget();
    await tester.pumpAndSettle();
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);
    final firstId = bookmark.receipt!.itemId;
    expect(firstId, isNot(secondId));

    await tester.tap(find.text('已收藏 · 收藏夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夹A'));
    await tester.pump();
    await tester.tap(find.text('完成'));
    await waitFor(() => find.text('已更新收藏夹。').evaluate().isNotEmpty);

    activeIndex = 1;
    bookmark.syncTarget();
    await tester.pumpAndSettle();
    await tester.tap(find.text('已收藏 · 收藏夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('夹B'));
    await tester.pump();
    await tester.tap(find.text('完成'));
    await waitFor(() => find.text('已更新收藏夹。').evaluate().isNotEmpty);

    final rows =
        (await tester.runAsync(() => repo.database.watchActive().first))!;
    expect(rows, hasLength(2));
    expect(
      await tester
          .runAsync(() => repo.database.getCollectionIdsForItem(firstId)),
      {folderA},
    );
    expect(
      await tester
          .runAsync(() => repo.database.getCollectionIdsForItem(secondId)),
      {folderB},
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  test('详情新增个人屏蔽词时，未取原图也未落盘', () async {
    final item = await fixture.install('image', withDetail: true);
    await blocked.add('painting');
    await expectLater(
        images.save(item), throwsA(isA<ImageDownloadException>()));
    expect(fixture.requests.map((u) => u.path), ['/list', '/art/42']);
    expect(await repo.database.watchActive().first, isEmpty);
  });

  test('下载图片期间新增屏蔽标签，禁止最终落盘', () async {
    final item = await fixture.install('image');
    fixture.onImage = () async {
      await blocked.add('sky');
    };
    await expectLater(
        images.save(item), throwsA(isA<ImageDownloadException>()));
    expect(await repo.database.watchActive().first, isEmpty);
    expect(repo.filesDirectory.listSync(), isEmpty);
  });

  test('下载队列保留实时授权，完成后释放，序列化任务不能重新授权', () async {
    final item = await fixture.install('video');
    final task = await settle(item);
    expect(task.status, DownloadTaskStatus.completed,
        reason: task.errorMessage);
    expect(task.pluginAccess, isNull);
    expect(fixture.requests.map((u) => u.path), ['/list', '/movie.mp4']);
    final row = (await repo.database.watchActive().first).single;
    expect(File(repo.filePathOf(row)).readAsBytesSync(), fixture.videoBytes);
    expect(task.savedItemId, row.id.toString());
    final reloaded =
        DownloadTask.fromJson(jsonDecode(jsonEncode(task.toJson())))!;
    await expectLater(
        executor.download(
            reloaded, DownloadTaskControl(onProgress: (_, __) {})),
        throwsA(isA<DownloadTaskFailure>()));
    expect(fixture.requests, hasLength(2));
  });

  test('WebM 从搜索结果下载，禁用再启用也不复用旧授权', () async {
    fixture.overrides
        .addAll({'media': '/movie.webm', 'download_url': '/movie.webm'});
    fixture.videoType = 'video/webm';
    final item = await fixture.install('video', search: true);
    final task = await settle(item, quality: 'webm:original');
    expect(task.status, DownloadTaskStatus.completed,
        reason: task.errorMessage);
    await fixture.store.enablePlugin('org.example.video', false);
    await fixture.store.enablePlugin('org.example.video', true);
    await expectLater(
        executor.videoOptions(item), throwsA(isA<DownloadTaskFailure>()));
    expect((await repo.database.watchActive().first).single.mediaUrl,
        endsWith('movie.webm'));
  });

  test('详情确认原始视频后才可下载，传输期间分级变严则丢弃文件', () async {
    fixture.detail
        .addAll({'media': '/movie.mp4', 'download_url': '/movie.mp4'});
    final item = await fixture.install('video', withDetail: true);
    final choices = await executor.videoOptions(item);
    expect(choices.single.item.tags, contains('painting'));
    fixture.onVideo = () async {
      fixture.detail['rating'] = 'e';
    };
    expect((await settle(item)).status, DownloadTaskStatus.failed);
    expect(await repo.database.watchActive().first, isEmpty);
    expect(repo.tempDirectory.listSync().where((f) => f.path.endsWith('.part')),
        isEmpty);
  });

  test('下载过程中停用插件，不保留媒体或临时文件', () async {
    final item = await fixture.install('video');
    fixture.onVideo =
        () => fixture.store.enablePlugin('org.example.video', false);
    expect((await settle(item)).status, DownloadTaskStatus.failed);
    expect(await repo.database.watchActive().first, isEmpty);
    expect(repo.filesDirectory.listSync(), isEmpty);
    expect(repo.tempDirectory.listSync().where((f) => f.path.endsWith('.part')),
        isEmpty);
  });

  test('只有播放链接、声明禁下或下载链接不匹配时，不能下载', () async {
    for (final overrides in [
      {'download_url': null},
      {'downloadable': false},
      {'download_url': '/other.mp4'},
      {'media': '/live.m3u8', 'download_url': '/live.m3u8'},
      {'rating': 'e'},
    ]) {
      fixture.overrides
        ..clear()
        ..addAll(overrides);
      final item = await fixture.install('video');
      expect(item.pluginAccess!.canSaveLocally, isFalse);
      await expectLater(
          executor.videoOptions(item), throwsA(isA<DownloadTaskFailure>()));
    }
    expect(fixture.requests.every((uri) => uri.path == '/list'), isTrue);
  });

  test('不能替换视频地址，不能用直连保存入口改写目标', () async {
    final item = await fixture.install('video');
    final alternate = item.copyWithMediaUrl('https://video.example/other.mp4');
    await expectLater(
        executor.videoOptions(alternate), throwsA(isA<DownloadTaskFailure>()));
    final saver = VideoSaver(repository: repo);
    addTearDown(saver.close);
    await expectLater(
        saver.save(item, transferUrl: Uri.parse(alternate.mediaUrl)),
        throwsA(isA<VideoDownloadException>()));
    expect(fixture.requests, hasLength(1));
  });

  test('伪装成视频的播放列表、重定向和错误内容不会入库', () async {
    final item = await fixture.install('video');
    for (final response in [
      (302, 'video/mp4'),
      (200, 'application/vnd.apple.mpegurl'),
      (200, 'text/html')
    ]) {
      fixture.videoStatus = response.$1;
      fixture.videoType = response.$2;
      expect((await settle(item)).status, DownloadTaskStatus.failed);
    }
    expect(await repo.database.watchActive().first, isEmpty);
  });

  test('嵌入站点、短链和 Hanime1 均不能作为插件站点或媒体域名', () {
    for (final host in [
      'youtu.be',
      'www.youtube.com',
      'b23.tv',
      'player.bilibili.com',
      'nico.ms',
      'www.nicovideo.jp',
      'hanime1.me'
    ]) {
      for (final key in ['baseUrl', 'mediaHosts']) {
        final manifest = pluginManifest('video')
          ..[key] = key == 'baseUrl' ? 'https://$host' : [host];
        expect(
            () => SourceManifest.fromBytes(utf8.encode(jsonEncode(manifest))),
            throwsA(isA<SourceManifestProblem>()));
      }
    }
  });

  testWidgets('未确认原图或站方禁下时禁止收藏与导出预览图', (tester) async {
    final item = FeedItem(
      id: 'plugin:org.example.booru:booru.example:1',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://booru.example/sample.jpg',
      thumbnailUrl: 'https://booru.example/sample.jpg',
      pageUrl: 'https://booru.example/post/show/1',
      authorName: '',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
      hasVerifiedOriginal: false,
    );
    var exportCalls = 0;
    final messages = <String>[];
    final bookmark = ImageBookmark(
      item: item,
      repository: () async => repo,
      canAccess: () => true,
      knownOriginalUrl: () => item.mediaUrl,
      blockedTagsStore: blocked,
    );
    addTearDown(bookmark.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SaveImageAction(
          bookmark: bookmark,
          onExportToLocal: () async {
            exportCalls++;
            return 'exported';
          },
          onMessage: messages.add,
        ),
      ),
    ));
    await tester.tap(find.text('收藏图片'));
    await tester.pumpAndSettle();
    expect(bookmark.receipt, isNull);
    expect(messages, [unverifiedOriginalImageMessage]);
    expect(await tester.runAsync(() => repo.database.watchActive().first),
        isEmpty);

    await tester.tap(find.text('下载原图'));
    await tester.pumpAndSettle();
    expect(exportCalls, 0);
    expect(messages, [
      unverifiedOriginalImageMessage,
      unverifiedOriginalImageMessage,
    ]);
  });
}
