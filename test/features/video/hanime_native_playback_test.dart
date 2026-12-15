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
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/video/online_video.dart';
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
  _Controller(_NativeBackend backend)
      : player = Player(platformPlayer: backend);

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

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
}
