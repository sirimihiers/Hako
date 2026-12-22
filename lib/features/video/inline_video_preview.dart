import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../shared/media_headers.dart';
import '../../design_system/tokens/hako_interaction.dart';
import '../discover/hanime_verification_page.dart';
import '../discover/model/feed_item.dart';
import 'fullscreen_device_controls.dart';
import 'hanime_video_stream.dart';
import 'playback_diagnostics.dart';
import 'video_progress_store.dart';

/// Starts inline on a user tap. Keeps media_kit controls and its fullscreen route.
class InlineVideoPreview extends StatefulWidget {
  const InlineVideoPreview({
    super.key,
    required this.pageUrl,
    this.source,
    this.url,
    this.resolveUrl,
    this.resolveStreams,
    this.canAccess,
    this.accessChanges,
    this.onVerify,
    this.poster,
    this.progressKey,
    this.progressStore,
    this.qualityPreference,
    this.onPlaybackStarted,
    this.createController,
  }) : assert(url != null || resolveUrl != null || resolveStreams != null);

  final String pageUrl;
  final SourceId? source;
  final String? url;
  final Future<Uri?> Function()? resolveUrl;
  final Future<List<HanimeVideoStream>> Function()? resolveStreams;
  final bool Function()? canAccess;
  final Listenable? accessChanges;
  final Future<bool> Function()? onVerify;
  final Widget? poster;
  final VideoProgressKey? progressKey;
  final VideoProgressStore? progressStore;
  final HanimeQualityPreference? qualityPreference;

  /// 视频真正起播后回调一次，用于写入统一浏览历史。
  final VoidCallback? onPlaybackStarted;
  final VideoController Function()? createController;

  @override
  State<InlineVideoPreview> createState() => _InlineVideoPreviewState();
}

typedef _QualityUi = ({
  List<HanimeVideoStream> streams,
  HanimeVideoStream? current,
  bool switching,
  String? message,
  bool failed,
});

class _InlineVideoPreviewState extends State<InlineVideoPreview>
    with WidgetsBindingObserver {
  static const _startupLimit = Duration(seconds: 10);
  static const _switchLimit = Duration(seconds: 10);

  Player? _player;
  PlaybackDiagnostics? _diagnostics;
  VideoController? _controller;
  int _attempt = 0;
  bool _loading = false;
  bool _ready = false;
  bool _verificationRequired = false;
  bool _postVerificationFailed = false;
  bool _verifying = false;
  bool _revoked = false;
  String? _error;

  late final _history = widget.progressStore ?? VideoProgressStore.instance;
  late final _qualityPreference =
      widget.qualityPreference ?? HanimeQualityPreference.instance;
  final _progressSubscriptions = <StreamSubscription<dynamic>>[];
  final _checkpointClock = Stopwatch();
  int? _recordingGeneration;
  Duration? _lastCheckpoint;
  Duration? _pendingResumeStart;
  bool _openCompleted = false;
  bool _observedPosition = false;
  bool _playbackStartedNotified = false;

  final _quality = ValueNotifier<_QualityUi>((
    streams: const [],
    current: null,
    switching: false,
    message: null,
    failed: false,
  ));
  Timer? _noticeTimer;
  TransitionRoute<dynamic>? _fullscreenRoute;
  Future<void>? _fullscreenCleanup;
  Future<void>? _enteringFullscreen;
  Future<void>? _exitingFullscreen;
  final _deviceControls = FullscreenDeviceControlsSession();

  bool get _hasQualities => widget.resolveStreams != null;
  bool get _allowed => widget.canAccess?.call() ?? true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.accessChanges?.addListener(_onAccessChanged);
    if (!_allowed) {
      _revoked = true;
      _error = '此视频当前不可播放。';
    }
  }

  @override
  void didUpdateWidget(covariant InlineVideoPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessChanges != widget.accessChanges) {
      oldWidget.accessChanges?.removeListener(_onAccessChanged);
      widget.accessChanges?.addListener(_onAccessChanged);
    }
    _onAccessChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final player = _player;
      if (_ready && _allowed && player != null) {
        unawaited(player.pause().catchError((Object _) {}));
        _recordProgress(force: true);
      }
    }
  }

  void _onAccessChanged() {
    if (!_allowed) _revokeAccess();
  }

  void _revokeAccess() {
    if (_revoked) return;
    _revoked = true;
    ++_attempt;
    _noticeTimer?.cancel();
    _releasePlayer();
    unawaited(_clearFullscreen());
    if (!mounted) return;
    setState(() {
      _ready = false;
      _loading = false;
      _verificationRequired = false;
      _postVerificationFailed = false;
      _error = '此视频当前不可播放。';
    });
  }

  Media _media(Uri uri, {Duration? start}) => Media(
        uri.toString(),
        start: start,
        httpHeaders: networkMediaHeaders(
          mediaUrl: uri.toString(),
          pageUrl: widget.pageUrl,
        ),
      );

  Future<void> _verify() async {
    if (_verifying || _loading || _ready || _revoked) return;
    if (!_allowed) {
      _revokeAccess();
      return;
    }
    _verifying = true;
    var verified = false;
    try {
      verified =
          await (widget.onVerify?.call() ?? openHanimeVerification(context));
    } finally {
      _verifying = false;
    }
    if (!mounted || !verified) return;
    if (!_allowed) {
      _revokeAccess();
      return;
    }
    await _start(afterVerification: true);
  }

  Future<void> _start({bool afterVerification = false}) async {
    if (_loading || _ready || _revoked) return;
    if (!_allowed) {
      _revokeAccess();
      return;
    }
    final attempt = ++_attempt;
    setState(() {
      _loading = true;
      _error = null;
      if (!afterVerification) _verificationRequired = false;
      _postVerificationFailed = false;
    });

    bool active() => mounted && attempt == _attempt;
    PlaybackDiagnostics? diagnostics;
    try {
      final cleanup = _fullscreenCleanup;
      if (cleanup != null) {
        try {
          await cleanup;
        } finally {
          if (identical(_fullscreenCleanup, cleanup)) {
            _fullscreenCleanup = null;
          }
        }
        if (!active() || _revoked) return;
        if (!_allowed) {
          _revokeAccess();
          return;
        }
      }
      diagnostics = PlaybackDiagnostics(
        widget.source ?? (_hasQualities ? SourceId.hanime : SourceId.browser),
        widget.url == null ? PlaybackStage.details : PlaybackStage.media,
      );
      _diagnostics = diagnostics;
      final activeDiagnostics = diagnostics;
      Future<void> work() async {
        final HanimeVideoStream? stream;
        final List<HanimeVideoStream> streams;
        if (_hasQualities) {
          streams = await widget.resolveStreams!.call();
          if (!active()) return;
          if (!_allowed) {
            _revokeAccess();
            return;
          }
          final needsPreference =
              streams.length > 1 && streams.any((s) => s.height != null);
          final preferred = needsPreference
              ? await _qualityPreference.load().timeout(
                    const Duration(milliseconds: 300),
                    onTimeout: () => null,
                  )
              : null;
          if (!active()) return;
          stream = HanimeVideoStream.initial(streams, preferred);
        } else {
          streams = const [];
          final uri = widget.url != null
              ? Uri.tryParse(widget.url!)
              : await widget.resolveUrl!.call();
          stream =
              uri == null ? null : HanimeVideoStream(uri: uri, height: null);
        }
        if (!active()) return;
        if (!_allowed) {
          _revokeAccess();
          return;
        }
        if (stream == null) {
          throw const _PreviewFailure('无法解析视频地址。');
        }

        Duration? start;
        final key = widget.progressKey;
        if (key != null) {
          await _history.load();
          if (!active()) return;
          if (!_allowed) {
            _revokeAccess();
            return;
          }
          start = _history.positionFor(key);
          _lastCheckpoint = start;
          _pendingResumeStart = start;
          _recordingGeneration = _history.generation;
        }
        _openCompleted = false;
        _observedPosition = false;

        if (!_allowed) {
          _revokeAccess();
          return;
        }
        activeDiagnostics.stage = PlaybackStage.media;
        final media = _media(stream.uri, start: start);
        final controller =
            widget.createController?.call() ?? VideoController(Player());
        final player = controller.player;
        _player = player;
        _controller = controller;
        unawaited(_deviceControls.sync(player));
        _attachProgressListeners(player);
        // Mount the video behind the poster so the first decoded frame may render.
        setState(() {});
        activeDiagnostics.observe(player);
        final errors = _PlaybackErrors(player);
        try {
          await errors.race(() async {
            await player.open(media);
            if (!active()) return;
            activeDiagnostics.stage = PlaybackStage.frame;
            await controller.waitUntilFirstFrameRendered;
          });
        } finally {
          unawaited(errors.close());
        }
        if (!active()) return;
        if (!_allowed) {
          _revokeAccess();
          return;
        }
        _openCompleted = true;
        _quality.value = (
          streams: streams,
          current: stream,
          switching: false,
          message: null,
          failed: false,
        );
        setState(() {
          _loading = false;
          _ready = true;
          _verificationRequired = false;
          _postVerificationFailed = false;
        });
        if (!_playbackStartedNotified) {
          _playbackStartedNotified = true;
          widget.onPlaybackStarted?.call();
        }
      }

      final pendingWork = work();
      unawaited(pendingWork.catchError((Object _) {}));
      await pendingWork.timeout(_startupLimit);
    } on PlaybackAccessRevokedException {
      if (!active()) return;
      _revokeAccess();
      return;
    } catch (error) {
      if (!active()) return;
      if (!_allowed) {
        _revokeAccess();
        return;
      }
      ++_attempt;
      _releasePlayer();
      final issue = diagnostics?.failure(error,
              missingStream: error is _PreviewFailure &&
                  diagnostics.stage == PlaybackStage.details) ??
          const PlaybackIssue('视频暂未起播，请重试。',
              denied: false, timedOut: false);
      final postVerificationRefusal =
          afterVerification && (issue.denied || issue.verificationRequired);
      setState(() {
        _loading = false;
        if (postVerificationRefusal) {
          _verificationRequired = false;
          _postVerificationFailed = true;
          _error = postVerificationRefusalMessage;
        } else if (issue.verificationRequired) {
          _verificationRequired = true;
          _postVerificationFailed = false;
          _error = issue.message;
        } else {
          _verificationRequired = false;
          _postVerificationFailed = false;
          _error = issue.message;
        }
      });
    } finally {
      diagnostics?.close();
      if (diagnostics != null && identical(_diagnostics, diagnostics)) {
        _diagnostics = null;
      }
    }
  }

  void _attachProgressListeners(Player player) {
    for (final subscription in _progressSubscriptions) {
      unawaited(subscription.cancel());
    }
    _progressSubscriptions.clear();
    if (widget.progressKey == null) return;
    _progressSubscriptions.addAll([
      player.stream.position.listen((_) => _recordProgress()),
      player.stream.playing.listen((playing) {
        if (!playing) _recordProgress(force: true);
      }),
      player.stream.completed.listen((completed) {
        if (completed) _recordProgress(force: true);
      }),
    ]);
  }

  void _recordProgress({bool force = false}) {
    final key = widget.progressKey;
    final generation = _recordingGeneration;
    final player = _player;
    if (player == null ||
        !_allowed ||
        !_openCompleted ||
        key == null ||
        generation == null ||
        !_history.enabled ||
        generation != _history.generation) {
      return;
    }
    final state = player.state;
    final pendingStart = _pendingResumeStart;
    if (pendingStart != null) {
      if (state.completed) {
        _pendingResumeStart = null;
      } else if (state.duration > Duration.zero) {
        final expected =
            pendingStart > state.duration ? state.duration : pendingStart;
        if (state.position >= expected - const Duration(milliseconds: 500)) {
          _pendingResumeStart = null;
        } else {
          return;
        }
      } else {
        return;
      }
    }
    _observedPosition |= state.position > Duration.zero;
    if (!state.completed &&
        (!_observedPosition || state.duration <= Duration.zero)) {
      return;
    }
    final checkpoint = state.completed
        ? null
        : VideoProgressStore.resumablePosition(state.position, state.duration);
    if (checkpoint == _lastCheckpoint) return;
    if (checkpoint != null &&
        !force &&
        _checkpointClock.isRunning &&
        _checkpointClock.elapsed < const Duration(seconds: 5)) {
      return;
    }
    _lastCheckpoint = checkpoint;
    _checkpointClock
      ..reset()
      ..start();
    unawaited(_history.update(key, checkpoint, generation: generation));
  }

  Future<void> _switchQuality(HanimeVideoStream next) async {
    final player = _player;
    final previous = _quality.value;
    final current = previous.current;
    if (!_ready ||
        !_allowed ||
        player == null ||
        current == null ||
        previous.switching) {
      return;
    }
    if (current.uri == next.uri) {
      final height = next.height;
      if (height != null) {
        unawaited(_qualityPreference.save(height));
      }
      return;
    }
    final attempt = _attempt;
    bool active() =>
        mounted && attempt == _attempt && identical(player, _player);
    final position = player.state.position;
    final playing = player.state.playing;
    _recordProgress(force: true);
    _noticeTimer?.cancel();
    _setQuality(previous, switching: true);
    try {
      await _openReplacement(player, next, position, playing, active);
      if (!active()) return;
      if (!_allowed) {
        _revokeAccess();
        return;
      }
      _quality.value = (
        streams: previous.streams,
        current: next,
        switching: false,
        message: null,
        failed: false,
      );
      final height = next.height;
      if (height != null) {
        unawaited(_qualityPreference.save(height));
      }
    } catch (_) {
      if (!active()) return;
      if (!_allowed) {
        _revokeAccess();
        return;
      }
      final rollbackDiagnostics = PlaybackDiagnostics(
        widget.source ?? (_hasQualities ? SourceId.hanime : SourceId.browser),
        PlaybackStage.media,
      )..observe(player);
      var recordedFailure = false;
      try {
        await _openReplacement(
          player,
          current,
          position,
          playing,
          active,
          diagnostics: rollbackDiagnostics,
        );
        if (!active()) return;
        if (!_allowed) {
          _revokeAccess();
          return;
        }
        _setQuality(previous, message: '切换失败，已恢复原画质。');
        _noticeTimer = Timer(const Duration(seconds: 3), () {
          if (active() && !_quality.value.switching) _setQuality(previous);
        });
      } catch (rollbackError) {
        if (!active()) return;
        if (!_allowed) {
          _revokeAccess();
          return;
        }
        rollbackDiagnostics.failure(rollbackError);
        recordedFailure = true;
        ++_attempt;
        _releasePlayer();
        unawaited(_clearFullscreen());
        _quality.value = (
          streams: previous.streams,
          current: null,
          switching: false,
          message: null,
          failed: true,
        );
        setState(() {
          _ready = false;
          _loading = false;
          _error = '切换失败，无法恢复原画质，请重试。';
        });
      } finally {
        if (!recordedFailure) rollbackDiagnostics.close();
      }
    }
  }

  void _setQuality(
    _QualityUi previous, {
    bool switching = false,
    String? message,
    bool failed = false,
  }) {
    _quality.value = (
      streams: previous.streams,
      current: previous.current,
      switching: switching,
      message: message,
      failed: failed,
    );
  }

  Future<void> _openReplacement(
    Player player,
    HanimeVideoStream stream,
    Duration position,
    bool playing,
    bool Function() active, {
    PlaybackDiagnostics? diagnostics,
  }) async {
    final errors = _PlaybackErrors(player);
    final ready = Completer<void>();
    final initialVideo = player.state.videoParams;
    final initialDuration = player.state.duration;
    bool opened = false;
    bool closed = false;
    bool sawMediaChange = false;
    bool sawPositionAfterOpen = false;
    _openCompleted = false;
    _pendingResumeStart = position > Duration.zero ? position : null;

    void check() {
      if (!opened || !active() || ready.isCompleted) return;
      final state = player.state;
      final video = state.videoParams;
      if ((video.w ?? 0) <= 0 ||
          (video.h ?? 0) <= 0 ||
          state.duration <= Duration.zero ||
          state.buffering) {
        return;
      }
      final target = position > state.duration ? state.duration : position;
      const tolerance = Duration(milliseconds: 750);
      if (state.completed) {
        ready.complete();
        return;
      }
      if (target > tolerance) {
        final delay = state.position - target;
        if (delay < -tolerance) return;
        if (!playing && delay > tolerance) return;
        ready.complete();
        return;
      }
      if (!playing ||
          sawPositionAfterOpen ||
          sawMediaChange ||
          state.position > Duration.zero ||
          state.playing) {
        ready.complete();
      }
    }

    final subscriptions = <StreamSubscription<dynamic>>[
      player.stream.videoParams.listen((video) {
        if (video.w != initialVideo.w || video.h != initialVideo.h) {
          sawMediaChange = true;
        }
        check();
      }),
      player.stream.duration.listen((duration) {
        if (duration != initialDuration && duration > Duration.zero) {
          sawMediaChange = true;
        }
        check();
      }),
      player.stream.position.listen((pos) {
        if (opened && pos > Duration.zero) sawPositionAfterOpen = true;
        check();
      }),
      player.stream.buffering.listen((_) => check()),
      player.stream.playing.listen((_) => check()),
      player.stream.completed.listen((_) => check()),
    ];
    try {
      final raceFuture = errors.race(() async {
        await player.open(_media(stream.uri, start: position), play: playing);
        if (closed || !active()) return;
        opened = true;
        diagnostics?.stage = PlaybackStage.frame;
        check();
        await ready.future;
        if (closed || !active()) return;
        _openCompleted = true;
      });
      unawaited(raceFuture.catchError((Object _) {}));
      await raceFuture.timeout(_switchLimit);
    } finally {
      closed = true;
      opened = false;
      if (!ready.isCompleted) ready.complete();
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
      unawaited(errors.close());
    }
  }

  Future<void> _onEnterFullscreen() async {
    _recordProgress(force: true);
    final navigator = Navigator.of(context, rootNavigator: true);
    late final TransitionRoute<dynamic> route;
    navigator.popUntil((candidate) {
      route = candidate as PageRouteBuilder<dynamic>;
      return true;
    });
    if (_fullscreenRoute == route) return;
    final previous = _fullscreenRoute;
    if (_fullscreenCleanup != null ||
        !mounted ||
        (previous != null && previous.isActive)) {
      navigator.removeRoute(route);
      await route.completed;
      return;
    }
    _fullscreenRoute = route;
    unawaited(route.completed.then((_) {
      if (identical(_fullscreenRoute, route)) _fullscreenRoute = null;
    }));
    await _exitingFullscreen;
    if (_fullscreenCleanup != null || !mounted || !route.isActive) return;
    _exitingFullscreen = null;
    _deviceControls.prepareForFullscreen();
    final player = _player;
    if (player != null) {
      unawaited(_deviceControls.sync(player));
    }
    await (_enteringFullscreen = defaultEnterNativeFullscreen());
  }

  Future<void> _onExitFullscreen() {
    _recordProgress(force: true);
    unawaited(_deviceControls.resetBrightness());
    final entering = _enteringFullscreen;
    if (entering == null) return Future.value();
    return _exitingFullscreen ??= entering.then(
      (_) => defaultExitNativeFullscreen(),
    );
  }

  Future<void> _clearFullscreen() =>
      _fullscreenCleanup ??= Future.microtask(() async {
        try {
          final route = _fullscreenRoute;
          if (route != null && route.isActive) {
            route.navigator?.removeRoute(route);
          }
          await _onExitFullscreen();
          if (route != null) {
            await route.completed;
          }
        } finally {
          _enteringFullscreen = null;
          _exitingFullscreen = null;
        }
      });

  void _releasePlayer() {
    _diagnostics?.close();
    _openCompleted = false;
    for (final subscription in _progressSubscriptions) {
      unawaited(subscription.cancel());
    }
    _progressSubscriptions.clear();
    final player = _player;
    _player = null;
    _controller = null;
    if (player != null) unawaited(player.dispose().catchError((Object _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.accessChanges?.removeListener(_onAccessChanged);
    _recordProgress(force: true);
    ++_attempt;
    _noticeTimer?.cancel();
    _releasePlayer();
    unawaited(_clearFullscreen());
    _deviceControls.dispose();
    _quality.dispose();
    super.dispose();
  }

  Widget _hanimeControls(VideoState state) {
    return ValueListenableBuilder<_QualityUi>(
      valueListenable: _quality,
      builder: (context, quality, _) {
        final button = ValueListenableBuilder<_QualityUi>(
          valueListenable: _quality,
          builder: (_, value, __) => _qualityButton(value),
        );
        final platform = Theme.of(context).platform;
        final useDesktop = platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux;

        Widget controls;
        if (useDesktop) {
          MaterialDesktopVideoControlsThemeData withDesktopQuality(
            MaterialDesktopVideoControlsThemeData theme,
          ) =>
              theme.copyWith(bottomButtonBar: [
                for (final part in theme.bottomButtonBar) ...[
                  if (part is MaterialDesktopFullscreenButton) button,
                  part,
                ],
              ]);
          controls = MaterialDesktopVideoControlsTheme(
            normal: withDesktopQuality(
              buildHakoDesktopVideoControlsTheme(fullscreen: false),
            ),
            fullscreen: withDesktopQuality(
              buildHakoDesktopVideoControlsTheme(fullscreen: true),
            ),
            child: Builder(
                builder: (context) => MaterialDesktopVideoControls(state)),
          );
        } else {
          final normalBase = buildHakoNormalVideoControlsTheme();
          MaterialVideoControlsThemeData withQuality(
            MaterialVideoControlsThemeData theme,
          ) =>
              theme.copyWith(bottomButtonBar: [
                for (final part in theme.bottomButtonBar) ...[
                  if (part is MaterialFullscreenButton) button,
                  part,
                ],
              ]);
          controls = ListenableBuilder(
            listenable: _deviceControls.themeRevision,
            builder: (context, _) => MaterialVideoControlsTheme(
              normal: withQuality(normalBase),
              fullscreen: withQuality(
                buildHakoFullscreenVideoControlsTheme(
                  player: state.widget.controller.player,
                  session: _deviceControls,
                ),
              ),
              child: Builder(builder: (context) => MaterialVideoControls(state)),
            ),
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            controls,
            if (quality.switching)
              AbsorbPointer(
                child: ColoredBox(
                  color: Colors.black38,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _spinner(),
                        const SizedBox(height: 8),
                        const Text('正在切换清晰度',
                            style: TextStyle(color: Colors.white)),
                      ],
                    ),
                  ),
                ),
              ),
            if (quality.message != null)
              IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: ColoredBox(
                      color: Colors.black54,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Text(quality.message!,
                            style: const TextStyle(color: Colors.white)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _qualityButton(_QualityUi quality) {
    final current = quality.current;
    if (current == null || quality.failed) return const SizedBox.shrink();
    return HanimeQualityMenu(
      streams: quality.streams,
      current: current,
      switching: quality.switching,
      onSelected: _switchQuality,
    );
  }

  static Widget _spinner() => const SizedBox.square(
        dimension: 26,
        child: CircularProgressIndicator.adaptive(strokeWidth: 2),
      );

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (controller != null)
              IgnorePointer(
                ignoring: !_ready,
                child: ListenableBuilder(
                  listenable: _deviceControls.themeRevision,
                  builder: (context, _) => MaterialVideoControlsTheme(
                    normal: buildHakoNormalVideoControlsTheme(),
                    fullscreen: buildHakoFullscreenVideoControlsTheme(
                      player: controller.player,
                      session: _deviceControls,
                    ),
                    child: MaterialDesktopVideoControlsTheme(
                      normal:
                          buildHakoDesktopVideoControlsTheme(fullscreen: false),
                      fullscreen:
                          buildHakoDesktopVideoControlsTheme(fullscreen: true),
                      child: Video(
                        controller: controller,
                        controls: _hasQualities
                            ? _hanimeControls
                            : AdaptiveVideoControls,
                        onEnterFullscreen: _onEnterFullscreen,
                        onExitFullscreen: _onExitFullscreen,
                      ),
                    ),
                  ),
                ),
              ),
            if (!_ready && widget.poster != null) widget.poster!,
            if (!_ready && !_loading && _error == null)
              Center(
                child: Semantics(
                  button: true,
                  label: '播放视频',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _start,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: const BoxDecoration(
                        color: Color(0x8A000000),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                    ),
                  ),
                ),
              ),
            if (_loading) Center(child: _spinner()),
            if (_error != null)
              Center(
                child: ColoredBox(
                  color: Colors.black54,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                        ),
                        if (_allowed && !_revoked)
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              minimumSize: const Size(
                                HakoInteraction.minTapTarget,
                                HakoInteraction.minTapTarget,
                              ),
                            ),
                            onPressed:
                                (_verificationRequired && !_postVerificationFailed)
                                    ? _verify
                                    : _start,
                            child: Text(
                              (_verificationRequired &&
                                      !_postVerificationFailed)
                                  ? '前往验证'
                                  : (widget.url == null
                                      ? '重新获取并重试'
                                      : '重试播放'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Uses Hako's material_ui localizations, including inside native fullscreen.
class HanimeQualityMenu extends StatelessWidget {
  const HanimeQualityMenu({
    super.key,
    required this.streams,
    required this.current,
    required this.switching,
    required this.onSelected,
  });

  final List<HanimeVideoStream> streams;
  final HanimeVideoStream current;
  final bool switching;
  final ValueChanged<HanimeVideoStream> onSelected;

  @override
  Widget build(BuildContext context) {
    final known = <int, HanimeVideoStream>{};
    for (final stream in streams) {
      final height = stream.height;
      if (height != null) known.putIfAbsent(height, () => stream);
    }
    if (known.isEmpty) return const SizedBox.shrink();
    final ordered = known.keys.toList()..sort();
    final enabled = !switching && (known.length > 1 || current.height == null);
    // Fullscreen itself is supplied by media_kit; its Material is from the
    // older Flutter library, so wrap our control in Hako's own Material.
    return Material(
      type: MaterialType.transparency,
      child: Tooltip(
        message: '清晰度',
        child: Builder(
          builder: (menuContext) => InkWell(
            onTap: enabled
                ? () async {
                    final box = menuContext.findRenderObject() as RenderBox?;
                    final overlay = Overlay.of(menuContext)
                        .context
                        .findRenderObject() as RenderBox?;
                    if (box == null || overlay == null) return;
                    final position = RelativeRect.fromRect(
                      Rect.fromPoints(
                        box.localToGlobal(Offset.zero, ancestor: overlay),
                        box.localToGlobal(
                          box.size.bottomRight(Offset.zero),
                          ancestor: overlay,
                        ),
                      ),
                      Offset.zero & overlay.size,
                    );
                    // Invoke [onSelected] even if desktop hover controls auto-hide
                    // while the modal menu route is open.
                    final selected = await showMenu<HanimeVideoStream>(
                      context: menuContext,
                      position: position,
                      initialValue: current,
                      items: [
                        for (final height in ordered)
                          PopupMenuItem<HanimeVideoStream>(
                            value: known[height]!,
                            child: Text(known[height]!.label),
                          ),
                      ],
                    );
                    if (selected != null) onSelected(selected);
                  }
                : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: HakoInteraction.minTapTarget,
                minHeight: HakoInteraction.minTapTarget,
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Center(
                  child: Text(
                    current.label,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewFailure implements Exception {
  const _PreviewFailure(this.message);
  final String message;
}

class _PlaybackErrors {
  _PlaybackErrors(Player player) {
    _subscription = player.stream.error.listen((_) {
      if (!_failed.isCompleted) _failed.complete();
    });
  }

  final _failed = Completer<void>();
  late final StreamSubscription<String> _subscription;

  Future<void> race(Future<void> Function() work) {
    final task = work();
    unawaited(task.catchError((Object _) {}));
    return Future.any([
      _failed.future.then((_) {
        throw const _PreviewFailure('播放失败，请重试。');
      }),
      task,
    ]);
  }

  Future<void> close() => _subscription.cancel();
}
