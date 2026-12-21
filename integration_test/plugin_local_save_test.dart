import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/image_saver.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/discover/save_image_action.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/video_download_action.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../test/support/plugin_save_fixture.dart';
import 'support/video_fixtures.dart';
import 'support/video_test_helpers.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.allTestsPassed.future
      .then((ok) => debugPrint('HAKO_PLUGIN_SAVE_RESULT=$ok'));
  MediaKit.ensureInitialized();

  testWidgets('导入插件后收藏原图、排队下载视频，停用来源后可离线播放', (tester) async {
    final root = await Directory.systemTemp.createTemp('plugin-local-');
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory('${root.path}/files')..createSync(),
    );
    final fixture = PluginFixture(videoBytes: sampleMp4);
    final executor = LibraryDownloadExecutor(
      repository: () async => repo,
      sourcesStore: fixture.store,
    );
    final manager = DownloadManager(executor: executor);
    addTearDown(() async {
      manager.dispose();
      executor.close();
      fixture.store.dispose();
      await repo.database.close();
      await root.delete(recursive: true);
    });

    final image = await fixture.install('image', withDetail: true);
    final pages = await image.pluginAccess!.gallery(() => true);
    final bookmark = ImageBookmark(
        item: image,
        repository: () async => repo,
        canAccess: () => true,
        knownOriginalUrl: () => pages.last);
    addTearDown(bookmark.dispose);
    String? message;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SafeArea(
      child: SaveImageAction(
        bookmark: bookmark,
        onMessage: (value) => message = value,
        onExportToLocal: () => exportFeedImage(image,
            canAccess: () => true, knownOriginalUrl: pages.last),
      ),
    ))));
    Future<void> tapWhenReady(String text) async {
      final button = find.text(text).hitTestable();
      await waitUntil(tester, () => button.evaluate().isNotEmpty,
          what: '等待按钮可点击 $text');
      await tester.tap(button);
    }

    await tapWhenReady('收藏图片');
    await waitUntil(tester, () => bookmark.archived || message != null,
        what: '收藏插件图片');
    expect(bookmark.archived, isTrue, reason: message);
    final row = (await repo.database.watchActive().first).single;
    expect(row.mediaUrl, 'https://image.example/second.png');
    expect(File(repo.filePathOf(row)).readAsBytesSync(), samplePluginImage);

    // Explicit opt-in when testing the native gallery. No public files by default.
    if (const bool.fromEnvironment('HAKO_TEST_PHOTOS')) {
      message = null;
      await tapWhenReady('下载原图');
      await waitUntil(tester, () => message != null, what: '系统相册保存结果');
      expect(message, contains('已保存图片到手机相册'));
    }

    debugPrint('HAKO_PLUGIN_IMAGE_OK');
    final video = await fixture.install('video', search: true);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SafeArea(
                child: VideoDownloadAction(item: video, manager: manager)))));
    await waitUntil(tester, () => find.text('下载视频').evaluate().isNotEmpty,
        what: '插件下载入口');
    await tapWhenReady('下载视频');
    await waitUntil(
        tester, () => manager.completedCount + manager.failedCount == 1,
        what: '插件直链下载');
    expect(manager.completedCount, 1,
        reason: manager.tasks.single.errorMessage);
    final videoRow = await repo.database.findByMediaUrl(video.mediaUrl);
    final file = File(repo.filePathOf(videoRow!));
    expect(file.readAsBytesSync(), sampleMp4);
    await fixture.store.enablePlugin('org.example.video', false);
    expect(video.pluginAccess!.active, isFalse);
    await tester.pumpWidget(
        MaterialApp(home: VideoPlayerPage(url: file.uri.toString())));
    await expectPlaying(tester);
    debugPrint('HAKO_PLUGIN_OFFLINE_PLAYBACK_OK');
    await closePage(tester);
  });
}
