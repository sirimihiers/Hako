import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/tokens/hako_colors.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/video/fullscreen_device_controls.dart';
import 'package:hako/features/video/hanime_video_stream.dart';
import 'package:hako/features/video/inline_video_preview.dart';
import 'package:hako/features/video/video_player_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakeBackend extends PlatformPlayer {
  _FakeBackend({double initialVolume = 100})
      : super(configuration: const PlayerConfiguration()) {
    state = state.copyWith(volume: initialVolume);
  }

  final setVolumeCalls = <double>[];
  final setRateCalls = <double>[];

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    state = state.copyWith(
      duration: const Duration(minutes: 10),
      position: const Duration(seconds: 90),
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
  Future<void> setVolume(double volume, {bool synchronized = true}) async {
    setVolumeCalls.add(volume);
    state = state.copyWith(volume: volume);
    volumeController.add(volume);
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {
    setRateCalls.add(rate);
    state = state.copyWith(rate: rate);
    rateController.add(rate);
  }

  @override
  Future<void> stop({bool synchronized = true}) async {
    state = state.copyWith(playing: false);
    playingController.add(false);
  }
}

class _FakeController implements VideoController {
  _FakeController(this.backend) : player = Player(platformPlayer: backend);

  final _FakeBackend backend;

  @override
  final Player player;

  @override
  final notifier = ValueNotifier<PlatformVideoController?>(null);

  @override
  Future<void> get waitUntilFirstFrameRendered => Future.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _stubMediaKitFullscreenChannel() {
  const channel = MethodChannel('com.alexmercerind/media_kit_video');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (_) async => null);
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const controlsChannel = MethodChannel(kPlayerControlsChannelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(controlsChannel, null);
  });

  group('clampNormalizedControlValue', () {
    test('将越界与非有限值夹紧到 0..1', () {
      expect(clampNormalizedControlValue(0.35), 0.35);
      expect(clampNormalizedControlValue(-0.4), 0.0);
      expect(clampNormalizedControlValue(1.8), 1.0);
      expect(clampNormalizedControlValue(double.negativeInfinity), 0.0);
      expect(clampNormalizedControlValue(double.infinity), 1.0);
      expect(clampNormalizedControlValue(double.nan), 0.5);
      expect(clampNormalizedControlValue(double.nan, fallback: 0.2), 0.2);
    });
  });

  group('FullscreenDeviceControls', () {
    test('通过 MethodChannel 读写亮度与音量并重置亮度', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'getBrightness':
            return 0.25;
          case 'getVolume':
            return 0.6;
          case 'setBrightness':
          case 'setVolume':
          case 'resetBrightness':
            return null;
        }
        return null;
      });

      final backend = _FakeBackend();
      final player = Player(platformPlayer: backend);
      addTearDown(player.dispose);

      final controls = FullscreenDeviceControls(isMobilePlatform: () => true);

      expect(await controls.getBrightness(), 0.25);
      expect(await controls.getVolume(), 0.6);

      await controls.setBrightness(1.4);
      await controls.setBrightness(double.nan);
      await controls.setVolume(-0.2, player: player);
      await controls.setVolume(double.infinity, player: player);
      await controls.resetBrightness();

      expect(calls.map((c) => c.method).toList(), [
        'getBrightness',
        'getVolume',
        'setBrightness',
        'setBrightness',
        'setVolume',
        'setVolume',
        'resetBrightness',
      ]);
      expect(calls[2].arguments, {'value': 1.0});
      expect(calls[3].arguments, {'value': 0.5});
      expect(calls[4].arguments, {'value': 0.0});
      expect(calls[5].arguments, {'value': 1.0});
      expect(backend.setVolumeCalls, isEmpty);
    });

    test('MissingPluginException 时音量回退到 player.setVolume 且亮度安全忽略', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        throw MissingPluginException('not implemented');
      });

      final backend = _FakeBackend();
      final player = Player(platformPlayer: backend);
      addTearDown(player.dispose);

      final controls = FullscreenDeviceControls(isMobilePlatform: () => true);

      expect(await controls.getBrightness(), isNull);
      expect(await controls.getVolume(), isNull);
      await controls.setBrightness(0.8);
      await controls.resetBrightness();
      await controls.setVolume(0.42, player: player);
      await controls.setVolume(1.5, player: player);
      await controls.setVolume(double.nan, player: player);

      expect(backend.setVolumeCalls, [42.0, 100.0, 50.0]);
    });

    test('非移动端亮度 no-op，音量直接回退到 player.setVolume', () async {
      var channelCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        channelCalled = true;
        return 0.5;
      });

      final backend = _FakeBackend();
      final player = Player(platformPlayer: backend);
      addTearDown(player.dispose);

      final controls = FullscreenDeviceControls(isMobilePlatform: () => false);

      expect(await controls.getBrightness(), isNull);
      expect(await controls.getVolume(), isNull);
      await controls.setBrightness(0.3);
      await controls.resetBrightness();
      await controls.setVolume(0.75, player: player);

      expect(channelCalled, isFalse);
      expect(backend.setVolumeCalls, [75.0]);
    });
  });

  group('FullscreenDeviceControlsSession', () {
    test('进入全屏前同步未完成时，首滑按增量叠加到真实亮度与音量而不跳变', () async {
      final brightnessCompleter = Completer<double?>();
      final volumeCompleter = Completer<double?>();
      final sentBrightness = <double>[];
      final sentVolume = <double>[];
      var resetCount = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        switch (call.method) {
          case 'getBrightness':
            return brightnessCompleter.future;
          case 'getVolume':
            return volumeCompleter.future;
          case 'setBrightness':
            sentBrightness.add((call.arguments as Map)['value'] as double);
            return null;
          case 'setVolume':
            sentVolume.add((call.arguments as Map)['value'] as double);
            return null;
          case 'resetBrightness':
            resetCount++;
            return null;
        }
        return null;
      });

      final backend = _FakeBackend(initialVolume: 80);
      final player = Player(platformPlayer: backend);
      addTearDown(player.dispose);

      final session = FullscreenDeviceControlsSession(
        controls: FullscreenDeviceControls(isMobilePlatform: () => true),
      );
      addTearDown(session.dispose);

      // 模拟全屏已挂载（Material 拿到默认 0.5），但原生初值稍后才返回。
      session.prepareForFullscreen();
      final syncFuture = session.sync(player);
      brightnessCompleter.complete(0.2);
      volumeCompleter.complete(0.3);
      await syncFuture;

      expect(session.brightness, closeTo(0.2, 1e-6));
      expect(session.volume, closeTo(0.3, 1e-6));

      // Material 从旧锚点 0.5 上滑 +0.05，应从真实值 0.2 增至 0.25。
      await session.applyBrightnessFromGesture(0.55);
      expect(session.brightness, closeTo(0.25, 1e-6));
      expect(sentBrightness.single, closeTo(0.25, 1e-6));

      // Material 从旧锚点 0.5 下滑 -0.05，应从真实值 0.3 降至 0.25。
      await session.applyVolumeFromGesture(0.45, player);
      expect(session.volume, closeTo(0.25, 1e-6));
      expect(sentVolume.single, closeTo(0.25, 1e-6));

      // 退出全屏重置亮度（重复调用幂等）。
      await session.resetBrightness();
      await session.resetBrightness();
      expect(resetCount, 1);
    });

    test('原生音量不可用时同步 player.state.volume 归一化初值', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async => null);

      final backend = _FakeBackend(initialVolume: 35);
      final player = Player(platformPlayer: backend);
      addTearDown(player.dispose);

      final session = FullscreenDeviceControlsSession(
        controls: FullscreenDeviceControls(isMobilePlatform: () => true),
      );
      addTearDown(session.dispose);

      await session.sync(player);
      expect(session.volume, closeTo(0.35, 1e-6));
      // 未修改过亮度时退出全屏不触发多余 reset。
      await session.resetBrightness();
    });
  });

  group('全屏控件主题与手势集成', () {
    void expectFullscreenGesturesConfigured(
        MaterialVideoControlsThemeData theme) {
      expect(theme.brightnessGesture, isTrue);
      expect(theme.volumeGesture, isTrue);
      expect(theme.seekGesture, isTrue);
      expect(theme.seekOnDoubleTap, isTrue);
      expect(theme.speedUpOnLongPress, isTrue);
      expect(theme.speedUpFactor, 2.0);
      expect(theme.onBrightnessChanged, isNotNull);
      expect(theme.onVolumeChanged, isNotNull);
      expect(theme.onBrightnessReset, isNotNull);
      expect(theme.brightnessIndicatorBuilder, isNotNull);
      expect(theme.volumeIndicatorBuilder, isNotNull);
      expect(theme.seekIndicatorBuilder, isNotNull);
      expect(theme.speedUpIndicatorBuilder, isNotNull);
      expect(theme.seekBarPositionColor, channelAccent);
      expect(theme.seekBarThumbColor, channelAccent);
    }

    testWidgets('VideoPlayerPage 全屏主题配置完整手势、HUD 与顶部按钮', (tester) async {
      _stubMediaKitFullscreenChannel();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        if (call.method == 'getBrightness') return 0.25;
        if (call.method == 'getVolume') return 0.4;
        return null;
      });

      final backend = _FakeBackend();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: VideoPlayerPage(
            url: 'https://example.com/sample.mp4',
            title: '测试视频',
            qualities: [
              HanimeVideoStream(
                uri: Uri.parse('https://example.com/sample-480p.mp4'),
                height: 480,
              ),
              HanimeVideoStream(
                uri: Uri.parse('https://example.com/sample-720p.mp4'),
                height: 720,
              ),
            ],
            currentQuality: HanimeVideoStream(
              uri: Uri.parse('https://example.com/sample-480p.mp4'),
              height: 480,
            ),
            createController: () => _FakeController(backend),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final themeWidget = tester
          .widgetList<MaterialVideoControlsTheme>(
            find.byType(MaterialVideoControlsTheme),
          )
          .first;
      expectFullscreenGesturesConfigured(themeWidget.fullscreen);
      expect(themeWidget.fullscreen.topButtonBar, hasLength(4));
      expect(themeWidget.fullscreen.topButtonBar.first,
          isA<FullscreenBackButton>());
      expect(themeWidget.fullscreen.initialBrightness, closeTo(0.25, 1e-6));
      expect(themeWidget.fullscreen.initialVolume, closeTo(0.4, 1e-6));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('InlineVideoPreview 普通视频与 Hanime 清晰度视频均配置全屏手势主题',
        (tester) async {
      _stubMediaKitFullscreenChannel();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        if (call.method == 'getBrightness') return 0.3;
        if (call.method == 'getVolume') return 0.65;
        return null;
      });

      // 普通内联视频
      final normalBackend = _FakeBackend();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: InlineVideoPreview(
              source: SourceId.browser,
              pageUrl: 'https://example.com/watch',
              url: 'https://example.com/video.mp4',
              createController: () => _FakeController(normalBackend),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pumpAndSettle();

      final normalTheme = tester
          .widgetList<MaterialVideoControlsTheme>(
            find.byType(MaterialVideoControlsTheme),
          )
          .first;
      expectFullscreenGesturesConfigured(normalTheme.fullscreen);
      expect(normalTheme.fullscreen.topButtonBar.first,
          isA<FullscreenBackButton>());
      expect(normalTheme.fullscreen.initialBrightness, closeTo(0.3, 1e-6));
      expect(normalTheme.fullscreen.initialVolume, closeTo(0.65, 1e-6));

      // Hanime 多清晰度视频进入全屏后仍保留清晰度菜单与手势主题
      final hanimeBackend = _FakeBackend();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: InlineVideoPreview(
              key: const ValueKey('hanime'),
              source: SourceId.hanime,
              pageUrl: 'https://hanime1.me/watch?v=1',
              resolveStreams: () async => [
                HanimeVideoStream(
                  uri: Uri.parse('https://example.com/480p.mp4'),
                  height: 480,
                ),
                HanimeVideoStream(
                  uri: Uri.parse('https://example.com/720p.mp4'),
                  height: 720,
                ),
              ],
              createController: () => _FakeController(hanimeBackend),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pumpAndSettle();

      final videoState = tester.state<VideoState>(find.byType(Video));
      await videoState.enterFullscreen();
      await tester.pumpAndSettle();

      final innerThemes = tester.widgetList<MaterialVideoControlsTheme>(
        find.byType(MaterialVideoControlsTheme),
      );
      expect(innerThemes, isNotEmpty);
      for (final t in innerThemes) {
        expectFullscreenGesturesConfigured(t.fullscreen);
      }

      // 轻触全屏画面展开控件，清晰度入口可见。
      await tester.tap(find.byType(Video).last);
      await tester.pumpAndSettle();
      expect(find.text('480p'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('全屏左右滑动调节真实亮度/音量并渲染精致 HUD，退出全屏恢复亮度', (tester) async {
      _stubMediaKitFullscreenChannel();
      final sentBrightness = <double>[];
      final sentVolume = <double>[];
      var resetCount = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(controlsChannel, (call) async {
        switch (call.method) {
          case 'getBrightness':
            return 0.2;
          case 'getVolume':
            return 0.3;
          case 'setBrightness':
            sentBrightness.add((call.arguments as Map)['value'] as double);
            return null;
          case 'setVolume':
            sentVolume.add((call.arguments as Map)['value'] as double);
            return null;
          case 'resetBrightness':
            resetCount++;
            return null;
        }
        return null;
      });

      final backend = _FakeBackend();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: InlineVideoPreview(
              source: SourceId.browser,
              pageUrl: 'https://example.com/watch',
              url: 'https://example.com/video.mp4',
              createController: () => _FakeController(backend),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pumpAndSettle();

      final videoState = tester.state<VideoState>(find.byType(Video));
      await videoState.enterFullscreen();
      await tester.pumpAndSettle();

      final screenSize = tester.getSize(find.byType(Video).last);
      final fullscreenThemes = tester.widgetList<MaterialVideoControlsTheme>(
        find.byType(MaterialVideoControlsTheme),
      );
      for (final t in fullscreenThemes) {
        expectFullscreenGesturesConfigured(t.fullscreen);
      }

      // 左侧上滑调亮（先越过 kTouchSlop，再上滑 44px -> +0.2 -> 0.4）
      final leftGesture = await tester.startGesture(
        Offset(screenSize.width * 0.25, screenSize.height * 0.5),
      );
      await leftGesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await leftGesture.moveBy(const Offset(0, -44));
      await tester.pump();
      expect(sentBrightness, isNotEmpty);
      expect(sentBrightness.last, closeTo(0.4, 0.02));
      expect(find.text('40%'), findsOneWidget);
      await leftGesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      // 右侧下滑调低音量（先越过 kTouchSlop，再下滑 44px -> -0.2 -> 0.1）
      final rightGesture = await tester.startGesture(
        Offset(screenSize.width * 0.75, screenSize.height * 0.5),
      );
      await rightGesture.moveBy(const Offset(0, 24));
      await tester.pump();
      await rightGesture.moveBy(const Offset(0, 44));
      await tester.pump();
      expect(sentVolume, isNotEmpty);
      expect(sentVolume.last, closeTo(0.1, 0.02));
      expect(find.text('10%'), findsOneWidget);
      await rightGesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      // 退出全屏自动恢复系统亮度
      await videoState.exitFullscreen();
      await tester.pumpAndSettle();
      expect(resetCount, greaterThanOrEqualTo(1));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('进度 HUD 与倍速 HUD 展示目标时间、偏移秒数与倍速文本', (tester) async {
      final backend = _FakeBackend();
      final player = Player(platformPlayer: backend);
      addTearDown(player.dispose);
      await player.open(Media('https://example.com/demo.mp4'));

      final session = FullscreenDeviceControlsSession();
      addTearDown(session.dispose);
      final theme = buildHakoFullscreenVideoControlsTheme(
        player: player,
        session: session,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Builder(
                  builder: (context) => theme.seekIndicatorBuilder!(
                    context,
                    const Duration(seconds: 15),
                  ),
                ),
                Builder(
                  builder: (context) =>
                      theme.speedUpIndicatorBuilder!(context, 2.0),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('01:45 / 10:00'), findsOneWidget);
      expect(find.text('+15s'), findsOneWidget);
      expect(find.text('2.0x'), findsOneWidget);
    });
  });
}
