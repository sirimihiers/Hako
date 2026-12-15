import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'video_fixtures.dart';

/// 等到视频解出画面、尺寸和时长正确、并且播放进度走过 1 秒。
Future<void> expectPlaying(WidgetTester tester) async {
  final player = await waitForVideoPlayer(tester);
  await waitUntil(
    tester,
    () => player.state.position >= const Duration(seconds: 1),
    what: '播放进度走过 1 秒',
  );
  expect(player.state.width, sampleVideoWidth);
  expect(player.state.height, sampleVideoHeight);
  expect(
    player.state.duration.inMilliseconds,
    closeTo(sampleVideoSeconds * 1000, 500),
  );
  expect(find.textContaining('播放失败'), findsNothing);
}

Future<Player> waitForVideoPlayer(WidgetTester tester) async {
  final video = find.byType(Video);
  await waitUntil(tester, () => video.evaluate().length == 1, what: '播放器打开');
  return tester.widget<Video>(video).controller.player;
}

/// 关掉当前页面，释放播放器。
Future<void> closePage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

/// 每 200 毫秒检查一次条件，超时就失败并说明在等什么。
Future<void> waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String what,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('等不到：$what');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await tester.pump();
  }
}
