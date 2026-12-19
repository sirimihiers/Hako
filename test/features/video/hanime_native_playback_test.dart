import 'dart:async';
import 'dart:ffi';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/video/hanime_video_stream.dart';
import 'package:hako/features/video/online_video.dart';
import 'package:hako/features/video/playback_diagnostics.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:hako/features/video/video_progress_store.dart';

class _BackendEvents extends PlatformPlayer {
  _BackendEvents() : super(configuration: const PlayerConfiguration());

  void emitPosition(Duration position) => positionController.add(position);
}

class _NativeBackend implements NativePlayer {
  _NativeBackend({this.openFails = false, this.onOpen});

  final _events = _BackendEvents();
  bool openFails;
  final Future<void> Function(Playable playable, _NativeBackend backend)? onOpen;
  late Future<void> Function(Pointer<mpv_event>) _endFile;
  bool released = false;
  int stops = 0;
  int pauses = 0;
  int disposals = 0;
  int openCalls = 0;
  final openedUrls = <String>[];

  @override
  PlayerConfiguration get configuration => _events.configuration;

  @override
  PlayerState get state => _events.state;

  @override
  PlayerStream get stream => _events.stream;

  void reportError(String message) => _events.errorController.add(message);

  @override
  Future<void> observeEvent(
    int event,
    Future<void> Function(Pointer<mpv_event>) listener, {
    bool waitForInitialization = true,
  }) async {
    expect(event, mpv_event_id.MPV_EVENT_END_FILE);
    _endFile = listener;
  }

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    openCalls++;
    openedUrls.add((playable as Media).uri);
    if (openFails) throw StateError('Cannot open media');
    await onOpen?.call(playable, this);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    pauses++;
  }

  Future<void> endFile(int reason) async {
    final event = calloc<mpv_event>();
    final data = calloc<mpv_event_end_file>();
    try {
      data.ref.reason = reason;
      event.ref.data = data.cast();
      await _endFile(event);
    } finally {
      calloc.free(data);
      calloc.free(event);
    }
  }

  @override
  Future<void> stop({
    bool open = false,
    bool notify = true,
    bool synchronized = true,
  }) async {
    stops++;
  }

  @override
  Future<void> dispose({bool synchronized = true}) async {
    disposals++;
    released = true;
    await _events.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Controller implements VideoController {
  _Controller(_NativeBackend backend, {this.onWaitFirstFrame})
      : player = Player(platformPlayer: backend);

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

const _mediaUrl = 'https://example.test/video.mp4';

class _FullscreenObserver extends NavigatorObserver {
  int pushes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRouteBuilder<dynamic>) pushes++;
  }
}

void main() {
  testWidgets('播放器诊断和正常结束不会触发切流，终止错误只触发一次', (tester) async {
    final backend = _NativeBackend();
    var failures = 0;
    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        createController: () => _Controller(backend),
        onPlaybackFailure: () => failures++,
      ),
    ));
    await tester.pumpAndSettle();

    backend.reportError('Recoverable decoder error');
    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_EOF);
    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_STOP);
    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_REDIRECT);
    await tester.pumpAndSettle();
    expect(failures, 0);

    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
    await tester.pumpAndSettle();
    expect(failures, 1);
  });

  testWidgets('open 抛出的失败也触发切流', (tester) async {
    var failures = 0;
    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        createController: () => _Controller(_NativeBackend(openFails: true)),
        onPlaybackFailure: () => failures++,
      ),
    ));
    await tester.pumpAndSettle();
    expect(failures, 1);
  });

  testWidgets('切流等待原生全屏退出时，旧控件重入也会在交接前清理', (tester) async {
    const channel = MethodChannel('com.alexmercerind/media_kit_video');
    final backend = _NativeBackend();
    final nativeCalls = <String>[];
    final nativeExit = Completer<void>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      nativeCalls.add(call.method);
      if (call.method == 'Utils.ExitNativeFullscreen') await nativeExit.future;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final controller = _Controller(backend);
    final observer = _FullscreenObserver();
    var failures = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [observer],
      home: StatefulBuilder(builder: (context, setState) {
        if (failures > 0) return const Text('下一条播放入口');
        return VideoPlayerPage(
          url: _mediaUrl,
          createController: () => controller,
          onPlaybackFailure: () {
            expectSync(
                find.byType(FullscreenInheritedWidget, skipOffstage: false),
                findsNothing);
            expectSync(backend.released, isFalse);
            setState(() => failures++);
          },
        );
      }),
    ));
    await tester.pumpAndSettle();

    final oldVideo = tester.state<VideoState>(find.byType(Video));
    await oldVideo.enterFullscreen();
    await tester.pumpAndSettle();
    expect(observer.pushes, 1);
    expect(find.byType(FullscreenInheritedWidget), findsOneWidget);
    expect(backend.released, isFalse);

    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
    await tester.pumpAndSettle();
    expect(failures, 0);
    expect(nativeCalls,
        ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);

    final reentry = oldVideo.enterFullscreen();
    await tester.pumpAndSettle();
    await reentry;
    expect(observer.pushes, 2);
    expect(find.byType(FullscreenInheritedWidget, skipOffstage: false),
        findsNothing);
    expect(failures, 0);
    expect(backend.released, isFalse);

    nativeExit.complete();
    await tester.pumpAndSettle();
    expect(find.text('下一条播放入口'), findsOneWidget);
    expect(failures, 1);
    expect(find.byType(Video, skipOffstage: false), findsNothing);
    expect(backend.released, isTrue);
    expect(nativeCalls,
        ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
  });

  for (final revoke in [true, false]) {
    testWidgets(revoke ? '撤销访问资格后只退出一次全屏，再显示拦截页' : '父页面卸载后清理根导航器的全屏路由，再销毁播放器',
        (tester) async {
      const channel = MethodChannel('com.alexmercerind/media_kit_video');
      final nativeExit = Completer<void>();
      final nativeCalls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          nativeCalls.add(call.method);
          if (call.method == 'Utils.ExitNativeFullscreen') {
            await nativeExit.future;
          }
          return null;
        },
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final backend = _NativeBackend();
      final access = ChangeNotifier();
      addTearDown(access.dispose);
      var allowed = true;
      late VoidCallback unmountPlayer;
      var revocations = 0;
      var failures = 0;
      final item = parseHanimeDetail('''
        <div class="video-description-panel"><a href="/search?genre=MMD">MMD</a></div>
        <div class="video-tags-wrapper"><span class="single-video-tag">
          <a href="/search?tag=music">music</a></span></div>
      ''', '123')!.item;

      await tester.pumpWidget(MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => StatefulBuilder(builder: (context, setState) {
              if (!revoke && !allowed) return const Text('返回上级');
              unmountPlayer = () => setState(() => allowed = false);
              return HanimePlayerPage(
                item: item,
                nsfwFilter: NsfwFilter.includeNsfw,
                resolve: (_) async =>
                    (item: item, streams: [Uri.parse(_mediaUrl)]),
                canAccess: () => allowed,
                accessChanges: access,
                buildStreamPlayer: (attempt) => VideoPlayerPage(
                  key: attempt.key,
                  url: attempt.url,
                  canAccess: attempt.canAccess,
                  accessChanges: attempt.accessChanges,
                  onAccessRevoked: () {
                    revocations++;
                    attempt.onAccessRevoked!();
                  },
                  onPlaybackFailure: () => failures++,
                  createController: () => _Controller(backend),
                ),
              );
            }),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final oldVideo = tester.state<VideoState>(find.byType(Video));
      final exitFullscreen = oldVideo.widget.onExitFullscreen;
      await oldVideo.enterFullscreen();
      await tester.pumpAndSettle();
      final fullscreen =
          find.byType(FullscreenInheritedWidget, skipOffstage: false);
      expect(fullscreen, findsOneWidget);

      if (revoke) {
        allowed = false;
        access.notifyListeners();
        access.notifyListeners();
        await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
      } else {
        unmountPlayer();
      }
      await tester.pumpAndSettle();
      unawaited(exitFullscreen());
      unawaited(exitFullscreen());
      expect(fullscreen, findsNothing);
      expect(nativeCalls,
          ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
      expect(backend.stops, revoke ? 1 : 0);
      expect(backend.released, isFalse);
      expect(revocations, 0);
      expect(failures, 0);
      final blocked = find.text('作品已不可用或未通过内容检查。');
      expect(blocked, findsNothing);

      nativeExit.complete();
      await tester.pumpAndSettle();
      expect(blocked, revoke ? findsOneWidget : findsNothing);
      expect(find.text('返回上级'), revoke ? findsNothing : findsOneWidget);
      expect(fullscreen, findsNothing);
      expect(revocations, revoke ? 1 : 0);
      expect(backend.disposals, 1);
      expect(failures, 0);
      expect(nativeCalls,
          ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen']);
    });
  }

  testWidgets('续播起播前初始 0:01 不会覆盖已存进度，切后台暂停并强制保存，失败提供重试按钮',
      (tester) async {
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final key = VideoProgressKey.forFile('b' * 64)!;
    await store.update(key, const Duration(seconds: 90), generation: 0);

    final openGate = Completer<void>();
    late _NativeBackend backend;
    backend = _NativeBackend(
      onOpen: (playable, b) async {
        // 在 open 完成前先发一个 0:01 位置事件，模拟播放器首帧归零。
        b._events.state = b._events.state.copyWith(
          duration: const Duration(minutes: 5),
          position: const Duration(seconds: 1),
        );
        b._events.emitPosition(const Duration(seconds: 1));
        await openGate.future;
      },
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        progressKey: key,
        progressStore: store,
        resumeWithoutPrompt: true,
        createController: () => _Controller(backend),
      ),
    ));
    await tester.pump();
    expect(store.positionFor(key), const Duration(seconds: 90));

    openGate.complete();
    await tester.pumpAndSettle();
    // open 刚完成但位置仍在 0:01 未到续播点 90s，同样不能覆盖磁盘进度。
    backend._events.emitPosition(const Duration(seconds: 1));
    await tester.pump();
    expect(store.positionFor(key), const Duration(seconds: 90));

    // 定位到达续播点附近并继续前进到 105s，切后台时强制存盘。
    backend._events.state = backend._events.state.copyWith(
      duration: const Duration(minutes: 5),
      position: const Duration(seconds: 105),
    );
    backend._events.emitPosition(const Duration(seconds: 105));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(backend.pauses, 1);
    expect(store.positionFor(key), const Duration(seconds: 105));

    // 切回前台后非 Hanime 失败展示「重试」按钮并可再次起播。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(backend.openCalls, 2);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('在 _open 完成初始化前销毁页面不会提前创建或泄漏 Player', (tester) async {
    var created = 0;
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final key = VideoProgressKey.forFile('c' * 64)!;
    await store.update(key, const Duration(seconds: 30), generation: 0);

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        progressKey: key,
        progressStore: store,
        createController: () {
          created++;
          return _Controller(_NativeBackend());
        },
      ),
    ));
    await tester.pumpAndSettle();
    // 正在弹出「继续播放？」确认框时直接销毁 VideoPlayerPage。
    expect(find.text('继续播放？'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(created, 0);
  });

  testWidgets('独立播放器首帧渲染前不触发 onPlaybackStarted，且仅在线条目不展示收藏按钮',
      (tester) async {
    final firstFrame = Completer<void>();
    final backend = _NativeBackend();
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    var started = 0;
    final item = FeedItem(
      id: 'hanime:777',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: _mediaUrl,
      pageUrl: 'https://hanime1.me/watch?v=777',
      authorName: '测试作者',
      tags: const ['Animation'],
      publishedAt: DateTime.utc(2026),
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        item: item,
        progressStore: store,
        onPlaybackStarted: () => started++,
        createController: () => _Controller(
          backend,
          onWaitFirstFrame: () => firstFrame.future,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();

    expect(started, 0);
    expect(find.byTooltip('收藏视频'), findsNothing);

    firstFrame.complete();
    await tester.pumpAndSettle();
    expect(started, 1);
    expect(find.byTooltip('收藏视频'), findsNothing);
  });

  testWidgets('首帧超时后快速连点重试只发一次并发请求，迟到旧完成不覆盖当前状态',
      (tester) async {
    final firstFrame = Completer<void>();
    final secondFrame = Completer<void>();
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    var waitCalls = 0;
    var started = 0;
    final backend = _NativeBackend();
    final item = FeedItem(
      id: 'bluesky:888',
      source: SourceId.bluesky,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: _mediaUrl,
      pageUrl: 'https://bsky.app/profile/test/post/888',
      authorName: '画师',
      tags: const ['anime'],
      publishedAt: DateTime.utc(2026),
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        item: item,
        progressStore: store,
        onPlaybackStarted: () => started++,
        createController: () => _Controller(
          backend,
          onWaitFirstFrame: () =>
              waitCalls++ == 0 ? firstFrame.future : secondFrame.future,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(backend.openCalls, 1);
    expect(started, 0);

    await tester.pump(const Duration(seconds: 10));
    expect(find.text('等待首帧超时，视频暂未起播。'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(started, 0);

    final retryButton =
        tester.widget<TextButton>(find.widgetWithText(TextButton, '重试'));
    retryButton.onPressed!();
    retryButton.onPressed!();
    await tester.pump();
    await tester.pump();
    expect(backend.openCalls, 2);

    // 迟到的第一次首帧完成绝不能覆盖当前尝试状态。
    firstFrame.complete();
    await tester.pump();
    expect(started, 0);

    secondFrame.complete();
    await tester.pumpAndSettle();
    expect(backend.openCalls, 2);
    expect(started, 1);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('清晰度切档失败时先回滚恢复原画质并提示，不写偏好且不记失败日志',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/720.mp4'),
      height: 720,
    );
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final qualityPref = HanimeQualityPreference();
    final selected = <HanimeVideoStream>[];
    var failures = 0;
    final item = FeedItem(
      id: 'hanime:901',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: low.uri.toString(),
      pageUrl: 'https://hanime1.me/watch?v=901',
      authorName: '测试作者',
      tags: const ['Animation'],
      publishedAt: DateTime.utc(2026),
    );
    final backend = _NativeBackend(
      onOpen: (playable, _) async {
        final media = playable as Media;
        if (media.uri == high.uri.toString()) {
          throw StateError('720p failed');
        }
      },
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: low.uri.toString(),
        item: item,
        progressStore: store,
        qualities: [low, high],
        currentQuality: low,
        qualityPreference: qualityPref,
        onQualitySelected: selected.add,
        onPlaybackFailure: () => failures++,
        createController: () => _Controller(backend),
      ),
    ));
    await tester.pumpAndSettle();
    expect(backend.openedUrls, [low.uri.toString()]);

    await tester.tap(find.text('480p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p').last);
    await tester.pumpAndSettle();

    expect(backend.openedUrls, [
      low.uri.toString(),
      high.uri.toString(),
      low.uri.toString(),
    ]);
    expect(find.text('切换失败，已恢复原画质。'), findsOneWidget);
    expect(selected, isEmpty);
    expect(await qualityPref.load(), isNull);
    expect(FeedDiagnosticLog.shared.entries, isEmpty);
    expect(failures, 0);
    expect(find.text('480p'), findsOneWidget);
  });

  testWidgets('清晰度切档与回滚均失败时记录诊断并进入失败处理路径', (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/720.mp4'),
      height: 720,
    );
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final qualityPref = HanimeQualityPreference();
    final selected = <HanimeVideoStream>[];
    PlaybackIssue? reportedIssue;
    var openCount = 0;
    final item = FeedItem(
      id: 'hanime:902',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: low.uri.toString(),
      pageUrl: 'https://hanime1.me/watch?v=902',
      authorName: '测试作者',
      tags: const ['Animation'],
      publishedAt: DateTime.utc(2026),
    );
    final backend = _NativeBackend(
      onOpen: (playable, b) async {
        openCount++;
        if (openCount == 2) {
          throw StateError('720p failed');
        }
        if (openCount == 3) {
          b.reportError('HTTP 403 Forbidden');
          throw StateError('rollback 403');
        }
      },
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: low.uri.toString(),
        item: item,
        progressStore: store,
        qualities: [low, high],
        currentQuality: low,
        qualityPreference: qualityPref,
        onQualitySelected: selected.add,
        onStartupIssue: (issue) => reportedIssue = issue,
        createController: () => _Controller(backend),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('480p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p').last);
    await tester.pumpAndSettle();

    expect(backend.openedUrls, [
      low.uri.toString(),
      high.uri.toString(),
      low.uri.toString(),
    ]);
    expect(selected, isEmpty);
    expect(await qualityPref.load(), isNull);
    expect(reportedIssue, isNotNull);
    expect(reportedIssue!.denied, isTrue);
    final entry = FeedDiagnosticLog.shared.entries.single;
    expect(entry.operation, '播放 · 媒体流');
    expect(entry.statusLabel, '媒体流访问被拒');
    expect(entry.httpStatus, 403);
  });

  testWidgets('首帧前收到 MPV_EVENT_END_FILE_REASON_ERROR 立即失败，不等待 10s 启动超时',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final firstFrame = Completer<void>();
    final backend = _NativeBackend();
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    var started = 0;
    final item = FeedItem(
      id: 'hanime:903',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: _mediaUrl,
      pageUrl: 'https://hanime1.me/watch?v=903',
      authorName: '测试作者',
      tags: const ['Animation'],
      publishedAt: DateTime.utc(2026),
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: _mediaUrl,
        item: item,
        progressStore: store,
        onPlaybackStarted: () => started++,
        createController: () => _Controller(
          backend,
          onWaitFirstFrame: () => firstFrame.future,
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(backend.openCalls, 1);
    expect(started, 0);
    expect(find.text('重试'), findsNothing);
    expect(FeedDiagnosticLog.shared.entries, isEmpty);

    // 首帧尚未渲染时终止错误到来，应立即失败而不等待 10s 超时。
    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('视频暂未起播，请重试。'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(started, 0);
    expect(backend.stops, 1);
    final entry = FeedDiagnosticLog.shared.entries.single;
    expect(entry.operation, '播放 · 首帧');
    expect(entry.statusLabel, '暂未起播');
    expect(entry.httpStatus, isNull);

    // 迟到的首帧完成或超过 10s 都不能再触发起播回调或追加超时日志。
    firstFrame.complete();
    await tester.pump(const Duration(seconds: 11));
    expect(started, 0);
    expect(FeedDiagnosticLog.shared.entries, hasLength(1));
  });

  testWidgets('独立播放器失败时清理全屏并隐藏 AppBar 播放菜单，点重试可清除错误并重开',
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
    final key = VideoProgressKey.forFile('e' * 64)!;
    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/904-480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/904-720.mp4'),
      height: 720,
    );
    final item = FeedItem(
      id: 'bluesky:904',
      source: SourceId.bluesky,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: low.uri.toString(),
      pageUrl: 'https://bsky.app/profile/test/post/904',
      authorName: '画师',
      tags: const ['anime'],
      publishedAt: DateTime.utc(2026),
    );
    final backend = _NativeBackend();

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: low.uri.toString(),
        item: item,
        progressKey: key,
        progressStore: store,
        resumeWithoutPrompt: true,
        qualities: [low, high],
        currentQuality: low,
        createController: () => _Controller(backend),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('480p'), findsOneWidget);
    expect(find.byTooltip('播放速度'), findsOneWidget);
    expect(find.byTooltip('播放记录'), findsOneWidget);
    // Bluesky 仅提供播放地址，重试前后均无已核验下载入口。
    expect(find.byTooltip('收藏视频'), findsNothing);
    expect(find.byTooltip('下载视频'), findsNothing);

    await tester.state<VideoState>(find.byType(Video)).enterFullscreen();
    await tester.pumpAndSettle();
    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsOneWidget,
    );
    expect(nativeCalls, ['Utils.EnterNativeFullscreen']);

    await backend.endFile(mpv_end_file_reason.MPV_END_FILE_REASON_ERROR);
    await tester.pumpAndSettle();

    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsNothing,
    );
    expect(
      nativeCalls,
      ['Utils.EnterNativeFullscreen', 'Utils.ExitNativeFullscreen'],
    );
    expect(find.text('480p'), findsNothing);
    expect(find.byTooltip('播放速度'), findsNothing);
    expect(find.byTooltip('播放记录'), findsNothing);
    expect(find.byTooltip('收藏视频'), findsNothing);
    expect(find.byType(Video), findsNothing);
    expect(find.text('播放失败，请稍后重试。'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(backend.openCalls, 2);
    expect(find.text('重试'), findsNothing);
    expect(find.text('播放失败，请稍后重试。'), findsNothing);
    expect(find.byType(Video), findsOneWidget);
    expect(find.text('480p'), findsOneWidget);
    expect(find.byTooltip('播放速度'), findsOneWidget);
    expect(find.byTooltip('播放记录'), findsOneWidget);
    // Bluesky 仅提供播放地址，重试前后均无已核验下载入口。
    expect(find.byTooltip('收藏视频'), findsNothing);
    expect(find.byTooltip('下载视频'), findsNothing);

    // 清理标志位后仍可再次正常进入全屏。
    await tester.state<VideoState>(find.byType(Video)).enterFullscreen();
    await tester.pumpAndSettle();
    expect(
      find.byType(FullscreenInheritedWidget, skipOffstage: false),
      findsOneWidget,
    );
    expect(nativeCalls, [
      'Utils.EnterNativeFullscreen',
      'Utils.ExitNativeFullscreen',
      'Utils.EnterNativeFullscreen',
    ]);
  });

  testWidgets('独立播放器切档与回滚失败仍保留诊断日志、正常关闭诊断监听并支持重试',
      (tester) async {
    FeedDiagnosticLog.shared.clear();
    addTearDown(FeedDiagnosticLog.shared.clear);

    final low = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/905-480.mp4'),
      height: 480,
    );
    final high = HanimeVideoStream(
      uri: Uri.parse('https://vdownload.hembed.com/905-720.mp4'),
      height: 720,
    );
    final store = VideoProgressStore();
    addTearDown(store.dispose);
    final qualityPref = HanimeQualityPreference();
    final item = FeedItem(
      id: 'hanime:905',
      source: SourceId.hanime,
      kind: MediaKind.video,
      rating: ContentRating.general,
      mediaUrl: low.uri.toString(),
      pageUrl: 'https://hanime1.me/watch?v=905',
      authorName: '测试作者',
      tags: const ['Animation'],
      publishedAt: DateTime.utc(2026),
    );
    var failSwitch = true;
    final backend = _NativeBackend(
      onOpen: (playable, b) async {
        final uri = (playable as Media).uri;
        if (failSwitch && (b.openCalls == 2 || b.openCalls == 3)) {
          if (uri == low.uri.toString()) {
            b.reportError('HTTP 403 Forbidden');
          }
          throw StateError('open failed');
        }
      },
    );

    await tester.pumpWidget(MaterialApp(
      home: VideoPlayerPage(
        url: low.uri.toString(),
        item: item,
        progressStore: store,
        qualities: [low, high],
        currentQuality: low,
        qualityPreference: qualityPref,
        createController: () => _Controller(backend),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('480p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p').last);
    await tester.pumpAndSettle();

    expect(find.text('媒体流访问被拒（HTTP 403）。请重新获取播放地址，仍被拒时请稍后再试。'),
        findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    final entry = FeedDiagnosticLog.shared.entries.single;
    expect(entry.operation, '播放 · 媒体流');
    expect(entry.statusLabel, '媒体流访问被拒');
    expect(entry.httpStatus, 403);

    // 重试后旧诊断已安全关闭，可重新起播并正常切换清晰度。
    failSwitch = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.byType(Video), findsOneWidget);
    await tester.tap(find.text('480p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p').last);
    await tester.pumpAndSettle();
    expect(find.text('720p'), findsOneWidget);
    expect(FeedDiagnosticLog.shared.entries, hasLength(1));
  });
}
