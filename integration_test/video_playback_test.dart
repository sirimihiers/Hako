import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:hako/features/video/video_progress_store.dart';

import 'support/video_fixtures.dart';
import 'support/video_server.dart';
import 'support/video_test_helpers.dart';

/// 模拟器上的视频播放测试：不替换播放器，走真实的 media_kit（libmpv）。
///
/// 本地 HTTP 服务提供一个 4 秒的小视频，分别以直链 mp4 和 HLS 两种形式。
/// 检查画面尺寸、时长，以及播放进度真的在走（说明在线边看边加载，解码也正常）。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('在线播放直链 mp4：尺寸和时长正确，进度在走', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(url: server.url('/sample.mp4'), title: '测试'),
      ),
    );

    await expectPlaying(tester);
    await closePage(tester);
    expect(server.requested, contains('/sample.mp4'));
  });

  testWidgets('在线播放 HLS：尺寸和时长正确，进度在走，分片是边看边取的', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(url: server.url('/hls/index.m3u8')),
      ),
    );

    await expectPlaying(tester);
    await closePage(tester);
    expect(
      server.requested,
      containsAll(['/hls/index.m3u8', '/hls/seg0.ts', '/hls/seg1.ts']),
    );
  });

  testWidgets('在线播放重开并更换直链后可续播、调速，播完后清除进度', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));
    final store = VideoProgressStore();
    final key = VideoProgressKey.forWork(FeedItem(
      id: 'bluesky:resume-test',
      source: SourceId.bluesky,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: server.url('/sample.mp4?stream=first'),
      pageUrl: 'https://example.test/post/resume',
      authorName: 'artist-video',
      tags: const ['anime'],
      publishedAt: DateTime.utc(2026),
    ));

    Future<void> open(String stream) => tester.pumpWidget(MaterialApp(
          home: VideoPlayerPage(
            url: server.url('/sample.mp4?stream=$stream'),
            progressKey: key,
            progressStore: store,
          ),
        ));

    await open('first');
    final first = await waitForVideoPlayer(tester);
    await waitUntil(tester, () => first.state.position.inMilliseconds >= 2000,
        what: '首次播放到两秒');
    await first.pause();
    await closePage(tester);
    final saved = store.positionFor(key)!;
    expect(saved, greaterThanOrEqualTo(const Duration(seconds: 2)));

    await open('refreshed');
    await waitUntil(tester, () => find.text('继续播放').evaluate().isNotEmpty,
        what: '显示续播选择');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('继续播放'));
    final resumed = await waitForVideoPlayer(tester);
    await waitUntil(
        tester,
        () =>
            resumed.state.width == sampleVideoWidth &&
            resumed.state.position > Duration.zero,
        what: '续播解码画面');
    expect(resumed.state.position,
        greaterThanOrEqualTo(saved - const Duration(milliseconds: 500)));

    await tester.tap(find.byTooltip('播放速度'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('2×'));
    await waitUntil(tester, () => resumed.state.rate == 2, what: '应用 2 倍速');
    await waitUntil(tester, () => resumed.state.completed, what: '播放结束');
    await waitUntil(tester, () => store.positionFor(key) == null,
        what: '清除播放进度');
    await closePage(tester);
  });

  testWidgets('本地视频可以从头播放并舍弃此前的进度', (tester) async {
    final directory = await Directory.systemTemp.createTemp('hako_progress_');
    addTearDown(() => directory.delete(recursive: true));
    final hash = sha256.convert(sampleMp4).toString();
    final file = await File('${directory.path}/$hash').writeAsBytes(sampleMp4);
    final key = VideoProgressKey.forFile(hash)!;
    final store = VideoProgressStore();
    await store.update(key, const Duration(seconds: 2),
        generation: store.generation);

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: file.uri.toString(),
        progressKey: key,
        progressStore: store,
      ),
    ));
    await waitUntil(tester, () => find.text('从头播放').evaluate().isNotEmpty,
        what: '显示从头播放选项');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('从头播放'));
    final player = await waitForVideoPlayer(tester);
    await waitUntil(tester, () => player.state.width == sampleVideoWidth,
        what: '本地文件解码画面');
    expect(player.state.position, lessThan(const Duration(seconds: 2)));
    expect(store.positionFor(key), isNull);
    await expectPlaying(tester);
    await closePage(tester);
  });

  testWidgets('地址打不开时，页面显示播放失败', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));

    await tester.pumpWidget(
      MaterialApp(home: VideoPlayerPage(url: server.url('/missing.mp4'))),
    );

    await waitUntil(
      tester,
      () => find.textContaining('播放失败').evaluate().isNotEmpty,
      what: '页面上出现「播放失败」',
    );
    await closePage(tester);
  });

  testWidgets('播放中作品更新为屏蔽后停止解码并移除播放器', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));
    final allowed = ValueNotifier(true);
    addTearDown(allowed.dispose);
    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: server.url('/sample.mp4'),
        canAccess: () => allowed.value,
        accessChanges: allowed,
      ),
    ));

    await expectPlaying(tester);
    final player = await waitForVideoPlayer(tester);
    allowed.value = false;
    await waitUntil(tester, () => !player.state.playing, what: '屏蔽后停止播放');
    await tester.pump();
    expect(find.text('这条内容已被屏蔽。'), findsOneWidget);
    expect(find.byTooltip('播放速度'), findsNothing);
    await closePage(tester);
  });

  testWidgets('发现页：点视频条目，打开详情，点播放，真实播放起来', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));
    final item = FeedItem(
      id: 'test:video:${server.url('/').hashCode}',
      source: SourceId.bluesky,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: server.url('/hls/index.m3u8'),
      pageUrl: 'https://example.test/post/1',
      authorName: 'artist-video',
      tags: const ['anime'],
      publishedAt: DateTime.utc(2026, 12, 9),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DiscoverPage(
          controller: FeedController(sources: [_OneItemSource(item)]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('artist-video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放'));
    // 播放页里的视频画面会一直刷新，不能用 pumpAndSettle，推进几帧让页面切换完成。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(VideoPlayerPage), findsOneWidget);
    await expectPlaying(tester);
    await closePage(tester);
  });
}

class _OneItemSource extends FeedSource {
  _OneItemSource(this.item);

  final FeedItem item;

  @override
  SourceId get id => SourceId.bluesky;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => FeedPage(items: [item]);
}
