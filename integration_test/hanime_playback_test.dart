import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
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
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: HanimePlayerPage(
        item: detail.item,
        nsfwFilter: NsfwFilter.includeNsfw,
        progressStore: VideoProgressStore(),
        resolve: (item) async {
          calls++;
          expect(item.mediaUrl, isEmpty);
          return (
            item: item,
            streams: [
              Uri.parse(server.url('/missing.mp4')),
              Uri.parse(server.url('/sample.mp4')),
            ],
          );
        },
      ),
    ));
    await tester.pump();
    await waitUntil(tester, () => server.requested.contains('/sample.mp4'),
        what: '首条流失败后请求下一条');
    await expectPlaying(tester);
    expect(calls, 1);
    expect(find.byTooltip('保存'), findsNothing);
    expect(find.byTooltip('转到原站播放'), findsOneWidget);
    await closePage(tester);
  });
}
