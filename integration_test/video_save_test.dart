import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/video/video_download_action.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:hako/features/video/video_progress_store.dart';
import 'package:hako/features/video/video_saver.dart';
import 'package:hako/shared/media/media_action_copy.dart';

import 'support/video_fixtures.dart';
import 'support/video_server.dart';
import 'support/video_test_helpers.dart';

/// 模拟器上的保存视频测试：真实的 media_kit、真实的 HTTP 下载、真实的文件和数据库，
/// 只有视频来源是本机的小服务。
///
/// 流程：在播放页点保存 → 下载 HLS 并拼成一个文件 → 去已保存页点开播放 → 本地文件真的能播。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  late Directory tempDir;
  late SavedRepository repository;
  late VideoServer server;
  late http.Client client;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('video_save_test_');
    final filesDir = Directory(p.join(tempDir.path, 'saved_files'))
      ..createSync(recursive: true);
    repository = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    server = await startVideoServer();
    client = http.Client();
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
    await repository.database.close();
    await tempDir.delete(recursive: true);
  });

  FeedItem videoItem(String mediaUrl) => FeedItem(
        id: 'test:$mediaUrl',
        source: SourceId.bluesky,
        kind: MediaKind.video,
        rating: ContentRating.general,
        mediaUrl: mediaUrl,
        thumbnailUrl: server.url('/thumb.png'),
        pageUrl: 'https://example.test/post/1',
        authorName: 'artist-video',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 9),
        width: sampleVideoWidth,
        height: sampleVideoHeight,
      );

  Widget playerPage(FeedItem item, {String? playbackUrl}) => MaterialApp(
        home: VideoPlayerPage(
          url: playbackUrl ?? item.mediaUrl,
          title: '测试',
          item: item,
          saver: VideoSaver(repository: repository, client: client),
          progressStore: VideoProgressStore(),
        ),
      );

  testWidgets('站方授权夹具经下载管理入库，断开资源后仍能播放实际 MP4', (tester) async {
    const page = 'https://danbooru.donmai.us/posts/41';
    const url = 'https://cdn.donmai.us/video.mp4';
    var reviews = 0;
    final transport = MockClient((request) async {
      if (request.url.toString() == page) {
        reviews++;
        return http.Response('''
        <section class="image-container" data-id="41" data-width="160" data-height="120" data-rating="g" data-tags="music"></section>
        <li id="post-option-download"><a download href="$url?signature=fixture">Download</a></li>
        ''', 200);
      }
      if (request.url.path == '/video.mp4' &&
          request.url.queryParameters['signature'] == 'fixture') {
        return http.Response.bytes(sampleMp4, 200,
            headers: {'content-type': 'video/mp4'});
      }
      return http.Response('', 404);
    });
    final store = SourcesStore.memory(
        initial: const SourcesPreferences(enableDanbooru: true));
    final executor = LibraryDownloadExecutor(
        repository: () async => repository,
        sourcesStore: store,
        client: transport);
    final manager = DownloadManager(executor: executor);
    addTearDown(manager.dispose);
    addTearDown(store.dispose);
    final item = FeedItem(
        id: 'danbooru:41',
        source: SourceId.danbooru,
        kind: MediaKind.video,
        rating: ContentRating.general,
        mediaUrl: url,
        pageUrl: page,
        authorName: 'artist',
        tags: const ['music'],
        publishedAt: DateTime.utc(2026));
    await tester.pumpWidget(MaterialApp(
        home:
            Scaffold(body: VideoDownloadAction(item: item, manager: manager))));
    await waitUntil(tester, () => find.text('下载视频').evaluate().isNotEmpty,
        what: '按本作品许可显示下载入口');
    await tester.tap(find.text('下载视频'));
    await waitUntil(
        tester, () => manager.completedCount == 1 || manager.failedCount == 1,
        what: '下载入库');
    expect(manager.completedCount, 1);
    expect(reviews, greaterThanOrEqualTo(4));
    expect(manager.tasks.single.videoQuality, 'mp4:160x120');
    expect(manager.tasks.single.mediaUrl, isNot(contains('fixture')));
    final row = (await repository.database.watchActive().first).single;
    final file = File(repository.filePathOf(row));
    expect(file.readAsBytesSync(), sampleMp4);
    transport.close();
    await tester.pumpWidget(
        MaterialApp(home: VideoPlayerPage(url: file.uri.toString())));
    await expectPlaying(tester);
    await closePage(tester);
  });

  testWidgets('播放页点保存：选最高画质下载并拼成一个文件，再从已保存页播放这个本地文件', (tester) async {
    final item = videoItem(server.url('/hls/master.m3u8'));

    await tester.pumpWidget(playerPage(item));
    await waitForVideoPlayer(tester);
    expect(find.byTooltip(MediaActionCopy.collectVideo), findsOneWidget);

    await tester.tap(find.byTooltip(MediaActionCopy.collectVideo));
    await tester.pump();
    await waitUntil(
      tester,
      () => find.byTooltip(MediaActionCopy.collected).evaluate().isNotEmpty,
      what: '保存完成，按钮变成「已收藏」',
    );

    // 库里有一条记录，文件是两个分片按顺序拼起来的，缩略图存在旁边。
    final row = (await repository.database.watchActive().first).single;
    expect(row.kind, 'video');
    expect(row.mediaUrl, item.mediaUrl);
    expect(row.authorName, 'artist-video');
    expect(
      File(repository.filePathOf(row)).readAsBytesSync(),
      [...sampleHlsSegment0, ...sampleHlsSegment1],
    );
    expect(File(repository.thumbnailPathOf(row)).readAsBytesSync(), samplePng);
    expect(repository.tempDirectory.listSync(), isEmpty);
    expect(find.text(MediaActionCopy.addedToLibrary), findsOneWidget);
    await closePage(tester);

    // 已保存页：显示视频，点开详情，点播放，用本地文件真实播放。
    await tester.pumpWidget(
      MaterialApp(home: SavedPage(repository: repository)),
    );
    await waitUntil(
      tester,
      () => find.text('artist-video').evaluate().isNotEmpty,
      what: '已保存页出现这条视频',
    );
    await tester.tap(find.text('artist-video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(VideoPlayerPage), findsOneWidget);
    final restart = find.text('从头播放');
    await waitUntil(
      tester,
      () =>
          restart.evaluate().isNotEmpty ||
          find.byTooltip('播放速度').evaluate().isNotEmpty,
      what: '本地播放器或续播选择打开',
    );
    if (restart.evaluate().isNotEmpty) await tester.tap(restart);
    await expectPlaying(tester);
    await closePage(tester);
  });

  testWidgets('已经保存过的视频：进播放页就显示已保存，不能再点', (tester) async {
    final item = videoItem(server.url('/hls/index.m3u8'));
    final saver = VideoSaver(repository: repository, client: client);
    await saver.save(item);

    await tester.pumpWidget(playerPage(item));
    await waitUntil(
      tester,
      () => find.byTooltip(MediaActionCopy.collected).evaluate().isNotEmpty,
      what: '按钮显示「已收藏」',
    );

    final button = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.check_rounded),
    );
    expect(button.onPressed, isNull);
    expect(await repository.database.watchActive().first, hasLength(1));
    await closePage(tester);
  });

  testWidgets('保存失败：提示原因，库里没有记录，按钮恢复成可以再点', (tester) async {
    // 播放与下载是独立资源。保证播放已成功，再验证下载地址的真实 404。
    final item = videoItem(server.url('/hls/missing.m3u8'));

    await tester
        .pumpWidget(playerPage(item, playbackUrl: server.url('/sample.mp4')));
    await expectPlaying(tester);
    await tester.tap(find.byTooltip(MediaActionCopy.collectVideo));
    await tester.pump();
    await waitUntil(
      tester,
      () => find.textContaining('收藏失败').evaluate().isNotEmpty,
      what: '出现「收藏失败」提示',
    );

    expect(find.textContaining('HTTP 404'), findsOneWidget);
    expect(find.byTooltip(MediaActionCopy.collectVideo), findsOneWidget);
    expect(await repository.database.watchActive().first, isEmpty);
    final tempDir = repository.tempDirectory;
    expect(tempDir.existsSync() ? tempDir.listSync() : <FileSystemEntity>[],
        isEmpty);
    await closePage(tester);
  });
}
