import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/video/hanime_video_stream.dart';
import 'package:hako/features/video/inline_video_preview.dart';
import 'package:hako/features/video/video_progress_store.dart';

class _InlineFakeBackend extends PlatformPlayer {
  _InlineFakeBackend() : super(configuration: const PlayerConfiguration());

  final openedUrls = <String>[];
  final openedStarts = <Duration?>[];
  int failOpenCount = 0;
  int pauseCount = 0;
  int disposeCount = 0;

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    final media = playable as Media;
    openedUrls.add(media.uri);
    openedStarts.add(media.start);
    if (failOpenCount > 0) {
      failOpenCount--;
      throw StateError('Simulated open failure');
    }
    state = state.copyWith(
      duration: const Duration(minutes: 5),
      position: media.start ?? const Duration(seconds: 2),
      playing: play,
      buffering: false,
      videoParams: const VideoParams(w: 1280, h: 720, dw: 1280, dh: 720),
    );
    durationController.add(state.duration);
    positionController.add(state.position);
    playingController.add(play);
    bufferingController.add(false);
    videoParamsController.add(state.videoParams);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    pauseCount++;
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    await super.dispose();
  }
}

class _InlineFakeController implements VideoController {
  _InlineFakeController(this.backend)
      : player = Player(platformPlayer: backend);

  final _InlineFakeBackend backend;

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  @override
  Future<void> get waitUntilFirstFrameRendered => Future.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('reads declared qualities, not the URL or source order', () {
    final detail = parseHanimeDetailWithQualities('''
      <html><head><title>Synthetic QA</title></head><body>
      <div class="video-tags-wrapper"><div class="single-video-tag">
        <a href="/search?tags[]=animation">animation</a>
      </div></div>
      <div class="video-description-panel">
        <a href="/search?genre=2D動畫">2D動畫</a>
      </div>
      <video id="player" src="https://vdownload.hembed.com/fake-2160p.mp4">
        <source src="https://vdownload.hembed.com/fake-2160p.mp4" size="720">
        <source src="https://vdownload.hembed.com/opaque.mp4" size="480">
        <source src="https://vdownload.hembed.com/fake-1080p.mp4">
        <source src="https://not-hanime.invalid/video.mp4" size="1080">
      </video>
      </body></html>
    ''', '12345', playback: true);
    expect(detail?.streams.map((stream) => stream.height), [480, 720, null]);
    final streams = detail!.streams;
    expect(HanimeVideoStream.initial(streams, null)?.height, 480);
    expect(HanimeVideoStream.initial(streams.reversed.toList(), 2160)?.height,
        480);
    expect(HanimeVideoStream.initial(streams, 720)?.height, 720);
    expect(HanimeVideoStream.initial([streams.last], 720)?.height, isNull);
  });

  test('preference writes just the selected height and survives reopen',
      () async {
    final dir = await Directory.systemTemp.createTemp('hako-quality-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/quality');
    final store = HanimeQualityPreference(resolveFile: () async => file);
    expect(await store.load(), isNull);
    await store.save(720);
    await store.save(2160);
    await store.save(-1);
    expect(await file.readAsString(), '2160');
    final reopened = HanimeQualityPreference(resolveFile: () async => file);
    expect(await reopened.load(), 2160);
  });

  testWidgets('quality menu opens with Hako MaterialApp localizations',
      (tester) async {
    final low = HanimeVideoStream(
      uri: Uri.parse('https://fixture.invalid/first.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://fixture.invalid/second.mp4'),
      height: 720,
    );
    HanimeVideoStream? selected;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Center(
        child: HanimeQualityMenu(
          streams: [high, low],
          current: low,
          switching: false,
          onSelected: (value) => selected = value,
        ),
      ),
    ));
    await tester.tap(find.text('480p'));
    await tester.pumpAndSettle();
    expect(find.text('720p'), findsOneWidget);
    await tester.tap(find.text('720p'));
    await tester.pumpAndSettle();
    expect(selected, same(high));
  });

  testWidgets('an unsuccessful resolve can be explicitly retried',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          pageUrl: 'https://fixture.invalid/watch',
          resolveStreams: () async {
            calls++;
            return const [];
          },
        ),
      ),
    ));
    expect(calls, 0);
    expect(find.byType(Video), findsNothing);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(find.text('无法解析视频地址。'), findsOneWidget);
    await tester.tap(find.text('重试播放'));
    await tester.pump();
    expect(calls, 2);
    expect(find.byType(Video), findsNothing);
    expect(find.text('重试播放'), findsOneWidget);
  });

  testWidgets('slow resolve times out in place; retry resolves again',
      (tester) async {
    final pending = Completer<List<HanimeVideoStream>>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          pageUrl: 'https://fixture.invalid/watch',
          resolveStreams: () {
            calls++;
            return calls == 1 ? pending.future : Future.value(const []);
          },
        ),
      ),
    ));
    expect(calls, 0);
    expect(find.byType(Video), findsNothing);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('重试播放'), findsOneWidget);
    await tester.tap(find.text('重试播放'));
    // Finish the abandoned first result while the second attempt owns state.
    pending.complete(const []);
    await tester.pump();
    expect(calls, 2);
    expect(find.text('重试播放'), findsOneWidget);
  });

  testWidgets(
      'quality switch succeeds without 0x0 reset and non-Android exposes quality menu + lifecycle pause',
      (tester) async {
    final backend = _InlineFakeBackend();
    var controllerCreations = 0;
    final qualityPref = HanimeQualityPreference();
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final key = VideoProgressKey.forFile('a' * 64)!;
    await store.update(key, const Duration(seconds: 45), generation: 0);

    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/720.mp4'),
      height: 720,
    );

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.macOS),
      home: Scaffold(
        body: InlineVideoPreview(
          pageUrl: 'https://hanime1.me/watch?v=123',
          progressKey: key,
          progressStore: store,
          qualityPreference: qualityPref,
          resolveStreams: () async => [low, high],
          createController: () {
            controllerCreations++;
            return _InlineFakeController(backend);
          },
        ),
      ),
    ));
    // 点击播放前不会提前创建 Player/VideoController。
    expect(controllerCreations, 0);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controllerCreations, 1);
    expect(backend.openedUrls, ['https://vdownload.hembed.com/480.mp4']);
    expect(backend.openedStarts, [const Duration(seconds: 45)]);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // 非 Android 平台也能看到清晰度菜单并立即切档（不等待 10s 超时）。
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(Video)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('480p'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('720p').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(backend.openedUrls.last, 'https://vdownload.hembed.com/720.mp4');
    expect(find.text('720p'), findsOneWidget);

    // 切后台自动暂停并保存进度。
    backend.state = backend.state.copyWith(position: const Duration(seconds: 72));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(backend.pauseCount, 1);
    expect(store.positionFor(key), const Duration(seconds: 72));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(backend.disposeCount, 1);
  });

  testWidgets('switch failure + rollback failure shows retry button instead of black screen',
      (tester) async {
    final backends = <_InlineFakeBackend>[];
    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/720.mp4'),
      height: 720,
    );
    final qualityPref = HanimeQualityPreference();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: InlineVideoPreview(
          pageUrl: 'https://hanime1.me/watch?v=123',
          qualityPreference: qualityPref,
          resolveStreams: () async => [low, high],
          createController: () {
            final backend = _InlineFakeBackend();
            backends.add(backend);
            return _InlineFakeController(backend);
          },
        ),
      ),
    ));
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(backends, hasLength(1));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.byType(Video));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('480p'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    // 让切档与回滚两次 open 都失败。
    backends.first.failOpenCount = 2;
    await tester.tap(find.text('720p').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('切换失败，无法恢复原画质，请重试。'), findsOneWidget);
    expect(find.text('重试播放'), findsOneWidget);

    await tester.tap(find.text('重试播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(backends, hasLength(2));
    expect(find.text('重试播放'), findsNothing);
    expect(backends.last.openedUrls, ['https://vdownload.hembed.com/480.mp4']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(backends.first.disposeCount, 1);
    expect(backends.last.disposeCount, 1);
  });
}
