import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:hako/features/video/video_progress_store.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'support/video_server.dart';
import 'support/video_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('Hanime1 延迟解析，首条流失败后播放本地样片', (tester) async {
    final server = await startVideoServer();
    addTearDown(() => server.close(force: true));
    final detail = parseHanimeDetail('''
      <div class="video-description-panel"><a href="/search?genre=MMD">MMD</a></div>
      <div class="video-tags-wrapper"><span class="single-video-tag">
        <a href="/search?tag=music">music</a></span></div>
    ''', '123')!;
    final resolvedWithoutMedia = <bool>[];
    final candidates = [
      Uri.parse(server.url('/missing.mp4')),
      Uri.parse(server.url('/sample.mp4')),
    ];
    var starts = 0;
    final diagnostics = FeedDiagnosticLog.shared..clear();
    addTearDown(diagnostics.clear);
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: detail.item,
        nsfwFilter: NsfwFilter.includeNsfw,
        progressStore: VideoProgressStore(),
        onPlaybackStarted: () => starts++,
        resolve: (item) async {
          // 在测试主体断言，避免应用的解析错误处理捕获测试框架异常。
          resolvedWithoutMedia.add(item.mediaUrl.isEmpty);
          return (item: item, streams: candidates);
        },
      ),
    ));
    await tester.pump();
    await waitUntil(
        tester,
        () =>
            server.requested.contains('/sample.mp4') ||
            find.text('重新获取并重试').evaluate().isNotEmpty ||
            find.text('重新检查').evaluate().isNotEmpty,
        what: '首条流失败后请求下一条');
    expect(server.requested, contains('/sample.mp4'),
        reason:
            '详情读取 ${resolvedWithoutMedia.length} 次，起播 $starts 次，诊断 ${diagnostics.entries.map((e) => e.statusLabel).join("、")}');
    await expectPlaying(tester);
    expect(resolvedWithoutMedia, [true]);
    expect(starts, 1);
    expect(find.byTooltip('下载视频'), findsNothing);
    expect(find.byTooltip('保存'), findsNothing);
    expect(find.byTooltip('转到原站播放'), findsOneWidget);
    await closePage(tester);
  });
}
