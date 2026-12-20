import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/hanime_verification_page.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/video/hanime_video_stream.dart';
import 'package:hako/features/video/inline_video_preview.dart';
import 'package:hako/features/video/playback_diagnostics.dart';
import 'package:hako/features/video/video_progress_store.dart';

class _InlineFakeBackend extends PlatformPlayer {
  _InlineFakeBackend({this.onOpen})
      : super(configuration: const PlayerConfiguration());

  final Future<void> Function(Playable playable, _InlineFakeBackend backend)?
      onOpen;
  final openedUrls = <String>[];
  final openedStarts = <Duration?>[];
  int failOpenCount = 0;
  int pauseCount = 0;
  int disposeCount = 0;
  bool emitReadyState = true;

  void reportError(String message) => errorController.add(message);
  void reportLog(PlayerLog log) => logController.add(log);
  void emitPosition(Duration position) {
    if (positionController.isClosed) return;
    state = state.copyWith(
      duration: const Duration(minutes: 5),
      position: position,
    );
    durationController.add(state.duration);
    positionController.add(position);
  }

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
    if (onOpen != null) {
      await onOpen!(playable, this);
    }
    if (!emitReadyState) {
      state = state.copyWith(
        duration: Duration.zero,
        position: Duration.zero,
        playing: play,
        buffering: true,
        videoParams: const VideoParams(w: 0, h: 0, dw: 0, dh: 0),
      );
      durationController.add(state.duration);
      positionController.add(state.position);
      playingController.add(play);
      bufferingController.add(true);
      videoParamsController.add(state.videoParams);
      return;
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
  _InlineFakeController(this.backend, {this.onWaitFirstFrame})
      : player = Player(platformPlayer: backend);

  final _InlineFakeBackend backend;
  final Future<void> Function()? onWaitFirstFrame;

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  @override
  Future<void> get waitUntilFirstFrameRendered =>
      onWaitFirstFrame?.call() ?? Future.value();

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
    await tester.tap(find.text('重新获取并重试'));
    await tester.pump();
    expect(calls, 2);
    expect(find.byType(Video), findsNothing);
    expect(find.text('重新获取并重试'), findsOneWidget);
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
    expect(find.text('重新获取并重试'), findsOneWidget);
    await tester.tap(find.text('重新获取并重试'));
    // Finish the abandoned first result while the second attempt owns state.
    pending.complete(const []);
    await tester.pump();
    expect(calls, 2);
    expect(find.text('重新获取并重试'), findsOneWidget);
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
    expect(find.text('重新获取并重试'), findsOneWidget);

    await tester.tap(find.text('重新获取并重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(backends, hasLength(2));
    expect(find.text('重新获取并重试'), findsNothing);
    expect(backends.last.openedUrls, ['https://vdownload.hembed.com/480.mp4']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
    expect(backends.first.disposeCount, 1);
    expect(backends.last.disposeCount, 1);
  });

  testWidgets('内联预览记录 403 媒体流日志与提示，非 HTTP 403 警告不误标 403',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    // 1. URL 中的 403 与普通解码错误不能误判为 HTTP 403。
    final nonHttpBackend = _InlineFakeBackend(
      onOpen: (_, backend) async {
        backend.reportLog(
          const PlayerLog(
            prefix: 'ffmpeg',
            level: 'warn',
            text: 'Decoder warning 403 near frame',
          ),
        );
        throw StateError('decoder error 403');
      },
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          key: const ValueKey('non-http-403'),
          source: SourceId.danbooru,
          pageUrl: 'https://danbooru.donmai.us/posts/403',
          url: 'https://cdn.example.test/403/clip.mp4',
          createController: () => _InlineFakeController(nonHttpBackend),
        ),
      ),
    ));
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();

    expect(find.text('视频暂未起播，请重试。'), findsOneWidget);
    final nonHttpEntry = FeedDiagnosticLog.shared.entries.first;
    expect(nonHttpEntry.operation, '播放 · 媒体流');
    expect(nonHttpEntry.statusLabel, '暂未起播');
    expect(nonHttpEntry.httpStatus, isNull);

    // 2. 明确 HTTP 403 才记为媒体流访问被拒并标 HTTP 403。
    final forbiddenBackend = _InlineFakeBackend(
      onOpen: (_, backend) async {
        backend.reportError('HTTP error 403 Forbidden');
        throw StateError('http 403');
      },
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          key: const ValueKey('http-403'),
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=403',
          resolveStreams: () async => [
            HanimeVideoStream(
              uri: Uri.parse('https://vdownload.hembed.com/secret-403.mp4'),
              height: 720,
            ),
          ],
          createController: () => _InlineFakeController(forbiddenBackend),
        ),
      ),
    ));
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();

    expect(
      find.text('媒体流访问被拒（HTTP 403）。请重新获取播放地址，仍被拒时请稍后再试。'),
      findsOneWidget,
    );
    final forbiddenEntry = FeedDiagnosticLog.shared.entries.first;
    expect(forbiddenEntry.operation, '播放 · 媒体流');
    expect(forbiddenEntry.statusLabel, '媒体流访问被拒');
    expect(forbiddenEntry.httpStatus, 403);
    expect(forbiddenEntry.sourceLabel, SourceId.hanime.label);
  });

  testWidgets('内联预览首帧超时记录日志且失败前不触发起播回调或写假进度', (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final key = VideoProgressKey.forFile('d' * 64)!;
    final firstFrame = Completer<void>();
    var started = 0;
    final backend = _InlineFakeBackend();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=99',
          progressKey: key,
          progressStore: store,
          onPlaybackStarted: () => started++,
          resolveStreams: () async => [
            HanimeVideoStream(
              uri: Uri.parse('https://vdownload.hembed.com/99-720p.mp4'),
              height: 720,
            ),
          ],
          createController: () => _InlineFakeController(
            backend,
            onWaitFirstFrame: () => firstFrame.future,
          ),
        ),
      ),
    ));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    backend.emitPosition(const Duration(seconds: 12));
    await tester.pump();
    expect(started, 0);
    expect(store.positionFor(key), isNull);

    await tester.pump(const Duration(seconds: 10));
    expect(find.text('等待首帧超时，视频暂未起播。'), findsOneWidget);
    expect(started, 0);
    expect(store.positionFor(key), isNull);
    final entry = FeedDiagnosticLog.shared.entries.first;
    expect(entry.operation, '播放 · 首帧');
    expect(entry.statusLabel, '等待首帧超时');
    expect(entry.httpStatus, isNull);
  });

  testWidgets('内联预览重复点击防并发且超时后迟到结果不会覆盖新起播状态', (tester) async {
    final firstResolve = Completer<List<HanimeVideoStream>>();
    final secondResolve = Completer<List<HanimeVideoStream>>();
    var resolveCalls = 0;
    final backend = _InlineFakeBackend();

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=101',
          resolveStreams: () {
            resolveCalls++;
            return resolveCalls == 1
                ? firstResolve.future
                : secondResolve.future;
          },
          createController: () => _InlineFakeController(backend),
        ),
      ),
    ));

    final playInk = tester.widget<InkWell>(find.byType(InkWell));
    playInk.onTap!();
    playInk.onTap!();
    await tester.pump();
    expect(resolveCalls, 1);

    await tester.pump(const Duration(seconds: 10));
    expect(find.text('重新获取并重试'), findsOneWidget);

    final retryButton = tester.widget<TextButton>(find.byType(TextButton));
    retryButton.onPressed!();
    retryButton.onPressed!();
    await tester.pump();
    expect(resolveCalls, 2);

    // 旧请求迟到返回其他地址或抛错，都不能覆盖正在等待的新请求。
    firstResolve.complete([
      HanimeVideoStream(
        uri: Uri.parse('https://vdownload.hembed.com/stale-480p.mp4'),
        height: 480,
      ),
    ]);
    await tester.pump();
    expect(backend.openedUrls, isEmpty);

    secondResolve.complete([
      HanimeVideoStream(
        uri: Uri.parse('https://vdownload.hembed.com/fresh-720p.mp4'),
        height: 720,
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(backend.openedUrls, ['https://vdownload.hembed.com/fresh-720p.mp4']);
    await tester.tap(find.byType(Video));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('720p'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('内联预览验证流程：需验证→取消不重弹→完成单次重试→验证后仍被拒',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    var resolveCalls = 0;
    var verifyCalls = 0;
    var verifyGate = Completer<bool>();
    var nextVerifyResult = false;
    var throwAfterVerify = true;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=202',
          onVerify: () {
            verifyCalls++;
            if (verifyCalls == 1) return Future.value(nextVerifyResult);
            return verifyGate.future;
          },
          resolveStreams: () async {
            resolveCalls++;
            if (resolveCalls == 1) {
              throw const HanimeFeedFailure(
                HanimeFeedFailureKind.verificationRequired,
              );
            }
            if (throwAfterVerify) {
              throw const HanimeFeedFailure(
                HanimeFeedFailureKind.accessDenied,
                httpStatus: 403,
              );
            }
            return [
              HanimeVideoStream(
                uri: Uri.parse('https://vdownload.hembed.com/202-480p.mp4'),
                height: 480,
              ),
            ];
          },
          createController: () => _InlineFakeController(_InlineFakeBackend()),
        ),
      ),
    ));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();

    expect(find.text('站点需要你手动完成验证'), findsOneWidget);
    expect(find.text('前往验证'), findsOneWidget);
    final entry = FeedDiagnosticLog.shared.entries.first;
    expect(entry.operation, '播放 · 作品详情');
    expect(entry.statusLabel, '站点要求手动验证');
    expect(entry.httpStatus, isNull);

    // 1. 取消验证留在原地，不自动重试也不循环弹窗。
    nextVerifyResult = false;
    await tester.tap(find.text('前往验证'));
    await tester.pumpAndSettle();
    expect(verifyCalls, 1);
    expect(resolveCalls, 1);
    expect(find.text('前往验证'), findsOneWidget);

    // 2. 连点「前往验证」不重入，验证完成后仅发起一次重试并展示验证后拒绝文案。
    final verifyButton =
        tester.widget<TextButton>(find.widgetWithText(TextButton, '前往验证'));
    verifyButton.onPressed!();
    verifyButton.onPressed!();
    await tester.pump();
    expect(verifyCalls, 2);

    verifyGate.complete(true);
    await tester.pumpAndSettle();
    expect(resolveCalls, 2);
    expect(find.text(postVerificationRefusalMessage), findsOneWidget);
    expect(find.text('前往验证'), findsNothing);
    expect(find.text('重新获取并重试'), findsOneWidget);

    // 3. 之后用户主动点重新获取并重试可恢复起播。
    throwAfterVerify = false;
    await tester.tap(find.text('重新获取并重试'));
    await tester.pumpAndSettle();
    expect(resolveCalls, 3);
    expect(find.byType(Video), findsOneWidget);
  });

  testWidgets('内联预览在播放与全屏期间被撤销访问资格后立即停播清全屏且不写历史进度',
      (tester) async {
    const channel = MethodChannel('com.alexmercerind/media_kit_video');
    final nativeCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        nativeCalls.add(call.method);
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final backend = _InlineFakeBackend();
    final accessChanges = ChangeNotifier();
    addTearDown(accessChanges.dispose);
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final key = VideoProgressKey.forFile('e' * 64)!;
    await store.update(key, const Duration(seconds: 20), generation: 0);
    var allowed = true;

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=303',
          canAccess: () => allowed,
          accessChanges: accessChanges,
          progressKey: key,
          progressStore: store,
          resolveStreams: () async => [
            HanimeVideoStream(
              uri: Uri.parse('https://vdownload.hembed.com/303-480p.mp4'),
              height: 480,
            ),
          ],
          createController: () => _InlineFakeController(backend),
        ),
      ),
    ));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final videoState = tester.state<VideoState>(find.byType(Video));
    await videoState.enterFullscreen();
    await tester.pumpAndSettle();
    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsOneWidget,
    );

    // 撤销访问资格前即使播放器推进到新位置，撤销瞬间与之后都不允许覆盖进度。
    backend.state = backend.state.copyWith(
      duration: const Duration(minutes: 5),
      position: const Duration(seconds: 75),
    );
    allowed = false;
    accessChanges.notifyListeners();
    backend.emitPosition(const Duration(seconds: 88));
    await tester.pumpAndSettle();

    expect(backend.disposeCount, 1);
    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsNothing,
    );
    expect(nativeCalls,
        ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
    expect(find.text('此视频当前不可播放。'), findsOneWidget);
    expect(find.text('重新获取并重试'), findsNothing);
    expect(find.byType(Video), findsNothing);
    expect(store.positionFor(key), const Duration(seconds: 20));
  });

  testWidgets('内联预览媒体流阶段超时记录连接超时日志与提示', (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final openGate = Completer<void>();
    final backend = _InlineFakeBackend(onOpen: (_, __) => openGate.future);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=404',
          url: 'https://vdownload.hembed.com/404.mp4',
          createController: () => _InlineFakeController(backend),
        ),
      ),
    ));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));

    expect(find.text('媒体流连接超时，请重试。'), findsOneWidget);
    expect(find.text('重试播放'), findsOneWidget);
    final entry = FeedDiagnosticLog.shared.entries.first;
    expect(entry.operation, '播放 · 媒体流');
    expect(entry.statusLabel, '连接超时');
    expect(entry.httpStatus, isNull);
  });

  testWidgets('内联预览在 didUpdateWidget 替换 accessChanges 时解绑旧监听并响应新监听',
      (tester) async {
    final oldAccess = ChangeNotifier();
    final newAccess = ChangeNotifier();
    addTearDown(oldAccess.dispose);
    addTearDown(newAccess.dispose);
    final backend = _InlineFakeBackend();
    var allowed = true;

    Widget buildPreview(Listenable accessChanges) => MaterialApp(
          home: Scaffold(
            body: InlineVideoPreview(
              source: SourceId.danbooru,
              pageUrl: 'https://danbooru.donmai.us/posts/505',
              url: 'https://cdn.example.test/505.mp4',
              canAccess: () => allowed,
              accessChanges: accessChanges,
              createController: () => _InlineFakeController(backend),
            ),
          ),
        );

    await tester.pumpWidget(buildPreview(oldAccess));
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(Video), findsOneWidget);

    await tester.pumpWidget(buildPreview(newAccess));
    await tester.pump();

    // 旧监听通知不应再触发；切换到新监听且 allowed 变为 false 时立即停播。
    oldAccess.notifyListeners();
    await tester.pump();
    expect(backend.disposeCount, 0);
    expect(find.byType(Video), findsOneWidget);

    allowed = false;
    newAccess.notifyListeners();
    await tester.pumpAndSettle();
    expect(backend.disposeCount, 1);
    expect(find.text('此视频当前不可播放。'), findsOneWidget);
    expect(find.byType(Video), findsNothing);
  });

  testWidgets(
      '内联预览 resolveStreams 抛出 PlaybackAccessRevokedException 时进入不可播放态、隐藏重试且不记失败日志',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    var resolveCalls = 0;
    var controllerCreations = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=606',
          resolveStreams: () async {
            resolveCalls++;
            throw const PlaybackAccessRevokedException();
          },
          createController: () {
            controllerCreations++;
            return _InlineFakeController(_InlineFakeBackend());
          },
        ),
      ),
    ));

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pumpAndSettle();

    expect(resolveCalls, 1);
    expect(controllerCreations, 0);
    expect(find.byType(Video), findsNothing);
    expect(find.text('此视频当前不可播放。'), findsOneWidget);
    expect(find.text('无法解析视频地址。'), findsNothing);
    expect(find.text('重新获取并重试'), findsNothing);
    expect(find.text('重试播放'), findsNothing);
    expect(find.text('前往验证'), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(FeedDiagnosticLog.shared.entries, isEmpty);
  });

  testWidgets(
      '内联预览全屏切档首帧未就绪不写进度且与回滚均失败时退出全屏、提示重试并记录诊断日志',
      (tester) async {
    const channel = MethodChannel('com.alexmercerind/media_kit_video');
    final nativeCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        nativeCalls.add(call.method);
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final key = VideoProgressKey.forFile('f' * 64)!;
    await store.update(key, const Duration(seconds: 30), generation: 0);

    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/607-480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/607-720.mp4'),
      height: 720,
    );

    final backends = <_InlineFakeBackend>[];
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: InlineVideoPreview(
          source: SourceId.hanime,
          pageUrl: 'https://hanime1.me/watch?v=607',
          progressKey: key,
          progressStore: store,
          qualityPreference: HanimeQualityPreference(),
          resolveStreams: () async => [low, high],
          createController: () {
            final index = backends.length;
            late final _InlineFakeBackend backend;
            backend = _InlineFakeBackend(
              onOpen: (playable, b) async {
                final uri = (playable as Media).uri;
                if (index == 0 && b.openedUrls.length == 2) {
                  // 第二次 open 为切换到 720p：保持首帧未就绪直到超时。
                  b.emitReadyState = false;
                } else if (index == 0 &&
                    b.openedUrls.length == 3 &&
                    uri == low.uri.toString()) {
                  // 第三次 open 为回滚原画质：报 403 并失败。
                  b.emitReadyState = true;
                  b.reportError('HTTP error 403 Forbidden');
                  throw StateError('rollback 403');
                }
              },
            );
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

    // 在原画质播放期间推进到 45s，随后进入全屏。
    backends.first.emitPosition(const Duration(seconds: 45));
    await tester.pump();
    final videoState = tester.state<VideoState>(find.byType(Video));
    await videoState.enterFullscreen();
    await tester.pumpAndSettle();
    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsOneWidget,
    );
    expect(nativeCalls, ['Utils.EnterNativeFullscreen']);

    // 在全屏控件中打开清晰度菜单切换到 720p。
    await tester.tap(find.byType(Video));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('480p'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('720p').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 切档未达到首帧就绪期间（_openCompleted == false）收到位置推进与切后台，不能覆盖已存进度 45s。
    expect(store.positionFor(key), const Duration(seconds: 45));
    backends.first.emitPosition(const Duration(seconds: 120));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(store.positionFor(key), const Duration(seconds: 45));

    // 切回前台并等待切档 10s 超时后触发回滚；回滚同样失败，退出全屏并记录诊断。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    expect(find.text('切换失败，无法恢复原画质，请重试。'), findsOneWidget);
    expect(find.text('重新获取并重试'), findsOneWidget);
    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsNothing,
    );
    expect(
      nativeCalls,
      ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen'],
    );
    expect(backends.first.disposeCount, 1);
    expect(store.positionFor(key), const Duration(seconds: 45));

    final entry = FeedDiagnosticLog.shared.entries.single;
    expect(entry.operation, '播放 · 媒体流');
    expect(entry.statusLabel, '媒体流访问被拒');
    expect(entry.httpStatus, 403);
    expect(entry.sourceLabel, SourceId.hanime.label);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });
}
