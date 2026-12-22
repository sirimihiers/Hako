import 'dart:async';
import 'dart:ffi' show StructPointer;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/generated/libmpv/bindings.dart'
    show mpv_end_file_reason, mpv_event_end_file, mpv_event_id;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../shared/media/media_action_copy.dart';
import '../../shared/media_headers.dart';
import '../../design_system/tokens/hako_interaction.dart';

import '../../design_system/platform/adaptive_dialog.dart';
import '../discover/data/content_rules.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../saved/data/saved_repository.dart';
import 'fullscreen_device_controls.dart';
import 'hanime_video_stream.dart';
import 'inline_video_preview.dart';
import 'playback_diagnostics.dart';
import 'video_download_exception.dart';
import 'video_download_action.dart';
import 'video_progress_store.dart';
import 'video_saver.dart';

const pluginVideoDirectPlayBlockedMessage =
    '插件视频暂不支持直接在线播放；允许下载的影片可先保存到本地后离线播放。';

bool _isLocalFilePlaybackUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null && uri.scheme == 'file';
}

bool _isBlockedPluginRemotePlayback(FeedItem? item, String url) =>
    item?.isPluginWork == true && !_isLocalFilePlaybackUrl(url);

/// 视频播放页：直接按地址在线播放（HLS 或 mp4），边看边加载，不先下载。
///
/// 播放器自带播放、暂停、进度和全屏控件。播放失败时把原因显示在画面上。
/// 在线作品仅展示经站方授权的下载档位。本地文件没有下载入口。
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.url,
    this.title,
    this.item,
    this.saver,
    this.headers,
    this.onOpenWebsite,
    this.onPlaybackFailure,
    this.onStartupIssue,
    this.progressKey,
    this.progressStore,
    this.resumeWithoutPrompt = false,
    this.initialPosition,
    this.qualities,
    this.currentQuality,
    this.onQualitySelected,
    this.qualityPreference,
    this.customBlockedTagsStore,
    this.canAccess,
    this.canDownload,
    this.accessChanges,
    this.onAccessRevoked,
    this.onPlaybackStarted,
    this.createController,
  });

  final String url;
  final Map<String, String>? headers;
  final VoidCallback? onOpenWebsite;
  final VoidCallback? onPlaybackFailure;
  final ValueChanged<PlaybackIssue>? onStartupIssue;
  final String? title;

  /// 正在播放的视频条目，用来保存。不传就没有保存按钮。
  final FeedItem? item;

  /// 仅用于本地样片集成测试。线上作品统一进入下载管理。
  final VideoSaver? saver;
  final VideoProgressKey? progressKey;
  final VideoProgressStore? progressStore;
  final bool resumeWithoutPrompt;
  final Duration? initialPosition;
  final List<HanimeVideoStream>? qualities;
  final HanimeVideoStream? currentQuality;
  final ValueChanged<HanimeVideoStream>? onQualitySelected;
  final HanimeQualityPreference? qualityPreference;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final bool Function()? canAccess;
  final bool Function()? canDownload;
  final Listenable? accessChanges;
  final VoidCallback? onAccessRevoked;

  /// 播放真正起播后回调一次，用于写入统一浏览历史。
  final VoidCallback? onPlaybackStarted;

  /// 替换原生控制器以便离线测试播放和全屏路由。
  final VideoController Function()? createController;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

enum _SaveState { idle, saving, saved }

enum _HistoryAction { toggle, clear }

class _VideoPlayerPageState extends State<VideoPlayerPage>
    with WidgetsBindingObserver {
  VideoController? _controller;
  bool _controllerInitialized = false;
  Player get _player => _controller!.player;
  late final _history = widget.progressStore ?? VideoProgressStore.instance;
  late final _qualityPreference =
      widget.qualityPreference ?? HanimeQualityPreference.instance;
  late final _historyKey = widget.progressKey ??
      (widget.item == null ? null : VideoProgressKey.forWork(widget.item!));
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _checkpointClock = Stopwatch();
  int? _recordingGeneration;
  Duration? _lastCheckpoint;
  Duration? _pendingResumeStart;
  bool _openCompleted = false;
  bool _observedPosition = false;
  bool _playbackStartedNotified = false;
  bool _listenersAttached = false;
  bool _nativeEventObserved = false;
  bool _ready = false;
  bool _blocked = false;
  bool _showBlocked = false;
  bool _playbackFailed = false;
  bool _disposed = false;
  bool _retrying = false;
  int _openAttempt = 0;
  int _mediaGeneration = 0;
  int? _openGeneration;
  bool _opening = false;
  Completer<void>? _openFailure;
  Completer<void>? _switchFailure;
  PlaybackDiagnostics? _startup;
  PlaybackIssue? _issue;
  bool _switchingQuality = false;
  late String _activeUrl = widget.url;
  late Map<String, String>? _activeHeaders = widget.headers;
  late HanimeVideoStream? _currentQuality = widget.currentQuality;
  Future<void>? _fullscreenCleanup;
  Future<void>? _enteringFullscreen;
  Future<void>? _exitingFullscreen;
  final _fullscreenRoutes = <TransitionRoute<dynamic>>{};
  final _deviceControls = FullscreenDeviceControlsSession();

  _SaveState _saveState = _SaveState.idle;
  double? _progress;
  VideoDownloadCancelToken? _cancelToken;

  void _setAccessListeners({
    required Listenable? accessChanges,
    required Listenable? customBlockedTagsStore,
    required bool listen,
  }) {
    void apply(Listenable listenable) {
      if (listen) {
        listenable.addListener(_onAccessChanged);
      } else {
        listenable.removeListener(_onAccessChanged);
      }
    }

    if (accessChanges != null) apply(accessChanges);
    if (customBlockedTagsStore != null &&
        !identical(customBlockedTagsStore, accessChanges)) {
      apply(customBlockedTagsStore);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setAccessListeners(
      accessChanges: widget.accessChanges,
      customBlockedTagsStore: widget.customBlockedTagsStore,
      listen: true,
    );
    unawaited(_open());
  }

  @override
  void didUpdateWidget(covariant VideoPlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.accessChanges, widget.accessChanges) ||
        !identical(
            oldWidget.customBlockedTagsStore, widget.customBlockedTagsStore)) {
      _setAccessListeners(
        accessChanges: oldWidget.accessChanges,
        customBlockedTagsStore: oldWidget.customBlockedTagsStore,
        listen: false,
      );
      _setAccessListeners(
        accessChanges: widget.accessChanges,
        customBlockedTagsStore: widget.customBlockedTagsStore,
        listen: true,
      );
    }
    _onAccessChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (_controllerInitialized && !_blocked) {
        unawaited(_player.pause().catchError((Object _) {}));
      }
      _recordProgress(force: true);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_openAttempt;
    ++_mediaGeneration;
    _openGeneration = null;
    final openFailure = _openFailure;
    _openFailure = null;
    if (openFailure != null && !openFailure.isCompleted) {
      openFailure.complete();
    }
    final switchFailure = _switchFailure;
    _switchFailure = null;
    if (switchFailure != null && !switchFailure.isCompleted) {
      switchFailure.complete();
    }
    WidgetsBinding.instance.removeObserver(this);
    // 离开页面就停掉还没下完的保存。
    _setAccessListeners(
      accessChanges: widget.accessChanges,
      customBlockedTagsStore: widget.customBlockedTagsStore,
      listen: false,
    );
    _startup?.close();
    _cancelToken?.cancel();
    _recordProgress(force: true);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    if (_controllerInitialized) {
      final player = _player;
      unawaited(_clearFullscreen().whenComplete(player.dispose));
    } else {
      unawaited(_clearFullscreen());
    }
    _deviceControls.dispose();
    super.dispose();
  }

  bool _canAccess(FeedItem? item) =>
      (widget.canAccess?.call() ?? true) &&
      (item == null ||
          (item.pluginAccess?.active ?? true) &&
              (widget.customBlockedTagsStore?.toRules() ?? const ContentRules())
                  .isAllowedByBlacklist(item));

  void _onAccessChanged() {
    if (!_blocked && !_canAccess(widget.item)) {
      unawaited(_revokeAccess());
      return;
    }
    final checkDownload = widget.canDownload;
    if (mounted && !_blocked && checkDownload != null) {
      if (!checkDownload()) {
        _cancelToken?.cancel();
      }
      setState(() {});
    }
  }

  Future<void> _revokeAccess() async {
    ++_openAttempt;
    ++_mediaGeneration;
    _opening = false;
    _startup?.close();
    _startup = null;
    _openGeneration = null;
    final openFailure = _openFailure;
    _openFailure = null;
    if (openFailure != null && !openFailure.isCompleted) {
      openFailure.complete();
    }
    final switchFailure = _switchFailure;
    _switchFailure = null;
    if (switchFailure != null && !switchFailure.isCompleted) {
      switchFailure.complete();
    }
    setState(() => _blocked = true);
    _cancelToken?.cancel();
    if (_controllerInitialized) {
      unawaited(_player.stop().catchError((Object _) {}));
    }
    await _clearFullscreen();
    if (!mounted) return;
    setState(() => _showBlocked = true);
    widget.onAccessRevoked?.call();
  }

  Future<void> _onPlaybackFailure([Object? error]) async {
    if (!mounted || _blocked || _playbackFailed) return;
    final issue = _startup?.failure(error);
    _startup = null;
    ++_openAttempt;
    ++_mediaGeneration;
    _opening = false;
    _openGeneration = null;
    final openFailure = _openFailure;
    _openFailure = null;
    if (openFailure != null && !openFailure.isCompleted) {
      openFailure.complete();
    }
    if (_controllerInitialized) {
      unawaited(_player.stop().catchError((Object _) {}));
    }
    final report = widget.onStartupIssue;
    final shouldReport = issue != null &&
        report != null &&
        (issue.denied || issue.timedOut || issue.rateLimited);
    final onFailure = widget.onPlaybackFailure;
    final VoidCallback? handoff =
        shouldReport ? () => report(issue) : onFailure;
    setState(() {
      _issue = issue;
      _playbackFailed = true;
      if (handoff == null) _ready = false;
    });
    if (handoff == null) {
      unawaited(_clearFullscreen());
      return;
    }
    await _handoffTo(handoff);
    if (mounted && _ready) {
      setState(() => _ready = false);
    }
  }

  Future<void> _handoffTo(VoidCallback callback) async {
    if (_fullscreenCleanup != null || _blocked) return;
    await _clearFullscreen();
    if (mounted && !_blocked) callback();
  }

  // Disposal can run while the navigator is updating its routes.
  Future<void> _clearFullscreen() =>
      _fullscreenCleanup ??= Future.microtask(() async {
        try {
          for (final route in _fullscreenRoutes.toList()) {
            if (route.isActive) {
              // A popup can be above the video. Remove the specific video route.
              route.navigator!.removeRoute(route);
            }
          }
          await _onExitFullscreen();
          // The old controls can request fullscreen while native exit is pending.
          // Include routes pushed and removed by _onEnterFullscreen during that wait.
          while (_fullscreenRoutes.isNotEmpty) {
            await Future.wait(
                _fullscreenRoutes.map((route) => route.completed));
          }
        } finally {
          _enteringFullscreen = null;
          _exitingFullscreen = null;
        }
      });

  Future<void> _onEnterFullscreen() async {
    _recordProgress(force: true);
    // The pinned media_kit_video pushes its PageRouteBuilder on the root
    // navigator immediately before invoking this callback. Capture it before
    // the fullscreen Video builds. The predicate leaves the stack intact.
    final navigator = Navigator.of(context, rootNavigator: true);
    late final TransitionRoute<dynamic> route;
    navigator.popUntil((candidate) {
      route = candidate as PageRouteBuilder<dynamic>;
      return true;
    });
    if (_fullscreenRoutes.contains(route)) return;
    final duplicate = _fullscreenRoutes.any((route) => route.isActive);
    _fullscreenRoutes.add(route);
    unawaited(route.completed.then((_) => _fullscreenRoutes.remove(route)));
    if (_fullscreenCleanup != null || _blocked || duplicate) {
      navigator.removeRoute(route);
      await route.completed;
      return;
    }
    await _exitingFullscreen;
    if (_fullscreenCleanup != null || _blocked || !route.isActive) return;
    _exitingFullscreen = null;
    _deviceControls.prepareForFullscreen();
    if (_controllerInitialized) {
      unawaited(_deviceControls.sync(_player));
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

  Future<void> _open({bool fromRetry = false}) async {
    if (_opening || _blocked) return;
    _opening = true;
    final attempt = ++_openAttempt;
    bool active() => mounted && !_blocked && attempt == _openAttempt;
    PlaybackDiagnostics? startup;
    Completer<void>? openFailure;
    try {
      await widget.customBlockedTagsStore?.load();
      if (!active()) return;
      final item = widget.item;
      if (!_canAccess(item)) {
        await _revokeAccess();
        return;
      }
      if (_isBlockedPluginRemotePlayback(item, _activeUrl)) {
        setState(() {
          _issue = const PlaybackIssue(
            pluginVideoDirectPlayBlockedMessage,
            denied: true,
            timedOut: false,
          );
          _playbackFailed = true;
          _ready = false;
        });
        return;
      }

      final key = _historyKey;
      Duration? start = widget.initialPosition;
      if (key != null) {
        await _history.load();
        if (!mounted || !active()) return;
        final generation = _history.generation;
        final saved = _history.positionFor(key);
        if (saved != null) {
          final resume = fromRetry ||
              widget.resumeWithoutPrompt ||
              await showChannelConfirmDialog(
                context,
                title: '继续播放？',
                message: '上次看到 ${_formatPosition(saved)}',
                cancelLabel: '从头播放',
                confirmLabel: '继续播放',
              );
          if (!active()) return;
          if (generation == _history.generation) {
            if (resume) {
              start ??= saved;
            } else {
              unawaited(_history.update(key, null, generation: generation));
            }
          }
        }
        _lastCheckpoint = start;
        _recordingGeneration = _history.generation;
      }
      _pendingResumeStart = start;
      _openCompleted = false;
      _observedPosition = false;

      if (!_canAccess(item)) {
        await _revokeAccess();
        return;
      }
      if (!_controllerInitialized) {
        _controller =
            widget.createController?.call() ?? VideoController(Player());
        _controllerInitialized = true;
      }
      final player = _player;
      unawaited(_deviceControls.sync(player));
      if (key != null && !_listenersAttached) {
        _listenersAttached = true;
        _subscriptions.addAll([
          player.stream.position.listen((_) => _recordProgress()),
          player.stream.playing.listen((playing) {
            if (!playing) _recordProgress(force: true);
          }),
          player.stream.completed.listen((completed) {
            if (completed) _recordProgress(force: true);
          }),
        ]);
      }
      if (!_ready) {
        setState(() => _ready = true);
        if (item != null && !item.source.isOnlineOnly && widget.saver != null) {
          unawaited(_checkSaved(item));
        }
      }
      final native = player.platform;
      if (native is NativePlayer && !_nativeEventObserved) {
        _nativeEventObserved = true;
        // stream.error includes diagnostic logs, including recoverable ones.
        await native.observeEvent(mpv_event_id.MPV_EVENT_END_FILE,
            (event) async {
          if (!mounted || _disposed || _blocked || _playbackFailed) return;
          final reason = event.ref.data.cast<mpv_event_end_file>().ref.reason;
          if (reason != mpv_end_file_reason.MPV_END_FILE_REASON_ERROR) return;
          final generation = _mediaGeneration;
          if (generation == 0) return;
          final switchFailure = _switchFailure;
          if (_switchingQuality) {
            if (switchFailure != null && !switchFailure.isCompleted) {
              switchFailure.completeError(const _QualitySwitchFailure());
            }
            return;
          }
          final pendingOpenFailure = _openFailure;
          if (pendingOpenFailure != null &&
              !pendingOpenFailure.isCompleted &&
              _openGeneration == generation) {
            pendingOpenFailure.completeError(const _PlaybackOpenFailure());
            return;
          }
          if (!_ready || (_opening && _openFailure == null)) return;
          if (generation != _mediaGeneration) return;
          unawaited(_onPlaybackFailure());
        });
      }
      if (!active()) return;
      if (_isBlockedPluginRemotePlayback(item, _activeUrl)) {
        setState(() {
          _issue = const PlaybackIssue(
            pluginVideoDirectPlayBlockedMessage,
            denied: true,
            timedOut: false,
          );
          _playbackFailed = true;
          _ready = false;
        });
        return;
      }
      startup = item == null
          ? null
          : (PlaybackDiagnostics(item.source, PlaybackStage.media)
            ..observe(player));
      _startup = startup;
      final generation = ++_mediaGeneration;
      openFailure = Completer<void>();
      _openFailure = openFailure;
      _openGeneration = generation;
      Future<void> startVideo() async {
        await player.open(
          Media(_activeUrl, httpHeaders: _activeHeaders, start: start),
        );
        if (!active() ||
            generation != _mediaGeneration ||
            !identical(startup, _startup)) {
          return;
        }
        if (startup != null) {
          startup.stage = PlaybackStage.frame;
          await _controller!.waitUntilFirstFrameRendered;
        }
      }

      final startTask = startVideo();
      unawaited(startTask.catchError((Object _) {}));
      final race = Future.any<void>([startTask, openFailure.future]);
      unawaited(race.catchError((Object _) {}));
      await (startup == null
          ? race
          : race.timeout(const Duration(seconds: 10)));
      if (!active() ||
          _playbackFailed ||
          generation != _mediaGeneration ||
          !identical(_startup, startup)) {
        return;
      }
      _startup = null;
      _openCompleted = true;
      if (!_playbackStartedNotified) {
        _playbackStartedNotified = true;
        widget.onPlaybackStarted?.call();
      }
    } catch (error) {
      if (active() && identical(_startup, startup)) {
        await _onPlaybackFailure(error);
      }
    } finally {
      if (openFailure != null && identical(_openFailure, openFailure)) {
        _openFailure = null;
        _openGeneration = null;
      }
      startup?.close();
      if (attempt == _openAttempt) _opening = false;
    }
  }

  Future<void> _retry() async {
    if (_blocked ||
        _opening ||
        _retrying ||
        !_canAccess(widget.item) ||
        _isBlockedPluginRemotePlayback(widget.item, _activeUrl)) {
      return;
    }
    _retrying = true;
    try {
      setState(() {
        _issue = null;
        _playbackFailed = false;
      });
      final cleanup = _fullscreenCleanup;
      if (cleanup != null) {
        try {
          await cleanup;
        } finally {
          if (mounted && !_blocked && identical(_fullscreenCleanup, cleanup)) {
            _fullscreenCleanup = null;
          }
        }
        if (!mounted || _blocked) return;
        if (!_canAccess(widget.item)) {
          await _revokeAccess();
          return;
        }
      }
      await _open(fromRetry: true);
    } finally {
      _retrying = false;
    }
  }

  Future<void> _selectQuality(HanimeVideoStream next) async {
    if (_blocked ||
        !_controllerInitialized ||
        _switchingQuality ||
        _opening ||
        _playbackFailed) {
      return;
    }
    final previous = _currentQuality;
    if (previous != null && previous.uri == next.uri) {
      if (next.height != null) {
        unawaited(_qualityPreference.save(next.height!));
      }
      return;
    }
    final attempt = _openAttempt;
    bool active() => mounted && !_blocked && attempt == _openAttempt;
    final position = _player.state.position;
    final playing = _player.state.playing;
    _recordProgress(force: true);
    final resumePos = position > Duration.zero ? position : _lastCheckpoint;
    final previousUrl = _activeUrl;
    final previousHeaders = _activeHeaders;
    final previousOpenCompleted = _openCompleted;
    final nextUrl = next.uri.toString();
    final nextHeaders = widget.item != null
        ? networkMediaHeaders(
            mediaUrl: nextUrl,
            pageUrl: widget.item!.pageUrl,
          )
        : widget.headers;
    setState(() => _switchingQuality = true);
    _pendingResumeStart = resumePos;
    _openCompleted = false;

    Future<void> openStream(
      String url,
      Map<String, String>? headers,
      PlaybackDiagnostics? diagnostics,
    ) async {
      final switchFailure = Completer<void>();
      _switchFailure = switchFailure;
      try {
        Future<void> work() async {
          final generation = ++_mediaGeneration;
          await _player.open(
            Media(url, httpHeaders: headers, start: resumePos),
            play: playing,
          );
          if (!active() || generation != _mediaGeneration) return;
          if (diagnostics != null) {
            diagnostics.stage = PlaybackStage.frame;
          }
          await _controller!.waitUntilFirstFrameRendered;
        }

        final task = work();
        unawaited(task.catchError((Object _) {}));
        final race = Future.any<void>([task, switchFailure.future]);
        unawaited(race.catchError((Object _) {}));
        await race.timeout(const Duration(seconds: 10));
      } finally {
        if (identical(_switchFailure, switchFailure)) {
          _switchFailure = null;
        }
      }
    }

    PlaybackDiagnostics? createDiagnostics() => widget.item == null
        ? null
        : (PlaybackDiagnostics(widget.item!.source, PlaybackStage.media)
          ..observe(_player));

    final switchDiagnostics = createDiagnostics();
    var switchHandedOff = false;
    try {
      await openStream(nextUrl, nextHeaders, switchDiagnostics);
      if (!active()) return;
      _openCompleted = true;
      setState(() {
        _currentQuality = next;
        _activeUrl = nextUrl;
        _activeHeaders = nextHeaders;
        _playbackFailed = false;
        _issue = null;
      });
      if (next.height != null) {
        unawaited(_qualityPreference.save(next.height!));
      }
      widget.onQualitySelected?.call(next);
    } catch (switchError) {
      if (!active()) return;
      if (previous == null) {
        _startup = switchDiagnostics;
        switchHandedOff = true;
        await _onPlaybackFailure(switchError);
        return;
      }
      switchDiagnostics?.close();
      final rollbackDiagnostics = createDiagnostics();
      var rollbackHandedOff = false;
      try {
        await openStream(previousUrl, previousHeaders, rollbackDiagnostics);
        if (!active()) return;
        _openCompleted = previousOpenCompleted;
        _showMessage('切换失败，已恢复原画质。');
      } catch (rollbackError) {
        if (!active()) return;
        _startup = rollbackDiagnostics;
        rollbackHandedOff = true;
        await _onPlaybackFailure(rollbackError);
      } finally {
        if (!rollbackHandedOff) {
          rollbackDiagnostics?.close();
        } else if (identical(_startup, rollbackDiagnostics)) {
          _startup?.close();
          _startup = null;
        }
      }
    } finally {
      if (!switchHandedOff) {
        switchDiagnostics?.close();
      } else if (identical(_startup, switchDiagnostics)) {
        _startup?.close();
        _startup = null;
      }
      if (mounted) {
        setState(() => _switchingQuality = false);
      } else {
        _switchingQuality = false;
      }
    }
  }

  String _formatPosition(Duration position) {
    String two(int value) => value.toString().padLeft(2, '0');
    final clock = '${two(position.inMinutes.remainder(60))}:'
        '${two(position.inSeconds.remainder(60))}';
    return position.inHours == 0 ? clock : '${position.inHours}:$clock';
  }

  void _recordProgress({bool force = false}) {
    final key = _historyKey;
    final generation = _recordingGeneration;
    if (_blocked ||
        !_controllerInitialized ||
        !_openCompleted ||
        key == null ||
        generation == null ||
        !_history.enabled ||
        generation != _history.generation) {
      return;
    }
    final state = _player.state;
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
          // Wait until initial seek reaches start before overwriting checkpoint.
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

  Future<void> _changeHistory(_HistoryAction action) async {
    switch (action) {
      case _HistoryAction.toggle:
        final enabled = !_history.enabled;
        final saved = await _history.setEnabled(enabled);
        if (!mounted) return;
        if (enabled && _ready) {
          _recordingGeneration = _history.generation;
          _lastCheckpoint = _history.positionFor(_historyKey!);
        }
        if (!saved) _showMessage('无法保存进度记忆设置，请重试。');
      case _HistoryAction.clear:
        final confirmed = await showChannelConfirmDialog(
          context,
          title: '清除播放记录？',
          message: '会清除本机保存的所有视频播放进度。',
          confirmLabel: '清除',
          destructive: true,
        );
        if (!confirmed || !mounted) return;
        final cleared = await _history.clear();
        if (!mounted) return;
        _showMessage(cleared ? '已清除播放记录。' : '无法清除磁盘上的播放记录，请重试。');
    }
  }

  Widget _speedMenu({Color? iconColor}) => StreamBuilder<double>(
        stream: _player.stream.rate,
        initialData: _player.state.rate,
        builder: (context, snapshot) => PopupMenuButton<double>(
          tooltip: '播放速度',
          icon: Icon(Icons.speed, color: iconColor),
          initialValue: snapshot.data,
          onSelected: (rate) {
            if (mounted) unawaited(_player.setRate(rate));
          },
          itemBuilder: (_) => [
            for (final rate in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
              CheckedPopupMenuItem(
                value: rate,
                checked: rate == snapshot.data,
                child: Text('${rate % 1 == 0 ? rate.toInt() : rate}×'),
              ),
          ],
        ),
      );

  Widget? _qualityControl() {
    final qualities = widget.qualities;
    final current = _currentQuality;
    if (qualities == null || qualities.isEmpty || current == null) {
      return null;
    }
    return HanimeQualityMenu(
      streams: qualities,
      current: current,
      switching: _switchingQuality,
      onSelected: _selectQuality,
    );
  }

  Widget _video() {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    final quality = _qualityControl();
    final fullscreenTopControls = <Widget>[
      const Spacer(),
      if (quality != null) quality,
      _speedMenu(iconColor: Colors.white),
    ];
    return ListenableBuilder(
      listenable: _deviceControls.themeRevision,
      builder: (context, _) => MaterialVideoControlsTheme(
        normal: buildHakoNormalVideoControlsTheme(),
        fullscreen: buildHakoFullscreenVideoControlsTheme(
          player: _player,
          session: _deviceControls,
          topButtonBar: fullscreenTopControls,
        ),
        child: MaterialDesktopVideoControlsTheme(
          normal: buildHakoDesktopVideoControlsTheme(fullscreen: false),
          fullscreen: buildHakoDesktopVideoControlsTheme(
            fullscreen: true,
            topButtonBar: fullscreenTopControls,
          ),
          child: Video(
            controller: controller,
            onEnterFullscreen: _onEnterFullscreen,
            onExitFullscreen: _onExitFullscreen,
          ),
        ),
      ),
    );
  }

  /// 进入页面时查一下：已经保存过的视频直接显示「已保存」。
  Future<void> _checkSaved(FeedItem item) async {
    try {
      final repository = widget.saver!.repository;
      if (await repository.isSaved(item.mediaUrl) && mounted) {
        setState(() => _saveState = _SaveState.saved);
      }
    } on Exception {
      // 播放无需打开收藏库，保存操作仍可重试。
    }
  }

  Future<void> _save(FeedItem item) async {
    if (!_canAccess(item)) {
      _showMessage('这条内容不符合收藏规则，不能收藏。');
      return;
    }
    final token = VideoDownloadCancelToken();
    setState(() {
      _saveState = _SaveState.saving;
      _progress = null;
      _cancelToken = token;
    });
    try {
      final outcome = await widget.saver!.save(
        item,
        cancelToken: token,
        canAccess: () => mounted && _canAccess(item),
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress.fraction);
        },
      );
      if (!mounted) return;
      setState(() => _saveState = _SaveState.saved);
      _showMessage(
        outcome == SaveOutcome.saved
            ? MediaActionCopy.addedToLibrary
            : '这个视频已经在收藏库里了。',
      );
    } on VideoDownloadCancelled {
      if (mounted) setState(() => _saveState = _SaveState.idle);
    } on VideoDownloadException catch (error) {
      if (!mounted) return;
      setState(() => _saveState = _SaveState.idle);
      _showMessage('收藏失败：${error.message}');
    } on Exception {
      if (!mounted) return;
      setState(() => _saveState = _SaveState.idle);
      _showMessage('收藏失败，请稍后重试。');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _saveButton(FeedItem item) {
    switch (_saveState) {
      case _SaveState.idle:
        return IconButton(
          tooltip: MediaActionCopy.collectVideo,
          onPressed: () => _save(item),
          icon: const Icon(Icons.bookmark_add_outlined),
        );
      case _SaveState.saving:
        return IconButton(
          tooltip: '取消收藏',
          onPressed: () => _cancelToken?.cancel(),
          icon: const Icon(Icons.close),
        );
      case _SaveState.saved:
        return const IconButton(
          tooltip: MediaActionCopy.collected,
          onPressed: null,
          icon: Icon(Icons.check_rounded),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final quality =
        _ready && !_blocked && !_playbackFailed ? _qualityControl() : null;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(widget.title ?? '播放'),
        actions: [
          if (quality != null) quality,
          if (_ready && !_blocked && !_playbackFailed && _controllerInitialized)
            _speedMenu(),
          if (_ready && !_blocked && !_playbackFailed && _historyKey != null)
            PopupMenuButton<_HistoryAction>(
              tooltip: '播放记录',
              onSelected: _changeHistory,
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: _HistoryAction.toggle,
                  child: Text(_history.enabled ? '关闭进度记忆' : '开启进度记忆'),
                ),
                const PopupMenuItem(
                  value: _HistoryAction.clear,
                  child: Text('清除播放记录'),
                ),
              ],
            ),
          if (_ready &&
              !_blocked &&
              !_playbackFailed &&
              item != null &&
              !item.source.isOnlineOnly &&
              item.hasVerifiedOriginal &&
              (item.pluginAccess?.canSaveLocally ?? true) &&
              (widget.canDownload?.call() ?? true))
            if (widget.saver != null)
              _saveButton(item)
            else if (item.source == SourceId.danbooru || item.isPluginWork)
              VideoDownloadAction(
                  item: item,
                  compact: true,
                  canAccess: () =>
                      mounted &&
                      _canAccess(item) &&
                      (widget.canDownload?.call() ?? true)),
          if (!_blocked && widget.onOpenWebsite != null)
            IconButton(
              tooltip: '转到原站播放',
              onPressed: () => unawaited(_handoffTo(widget.onOpenWebsite!)),
              icon: const Icon(Icons.language),
            ),
        ],
        bottom: _saveState == _SaveState.saving
            ? PreferredSize(
                preferredSize: const Size.fromHeight(4),
                child: LinearProgressIndicator(value: _progress),
              )
            : null,
      ),
      body: Stack(
        alignment: Alignment.center,
        children: [
          if (_ready && !_showBlocked) _video(),
          if (_blocked && !_showBlocked)
            const ModalBarrier(color: Colors.black),
          if (_showBlocked)
            const Text('这条内容已被屏蔽。', style: TextStyle(color: Colors.white)),
          if (_playbackFailed && !_blocked)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _issue?.message ?? '播放失败，请稍后重试。',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                  if (widget.onOpenWebsite == null &&
                      widget.onPlaybackFailure == null &&
                      !_isBlockedPluginRemotePlayback(item, _activeUrl)) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size(
                          HakoInteraction.minTapTarget,
                          HakoInteraction.minTapTarget,
                        ),
                      ),
                      onPressed: () => unawaited(_retry()),
                      child: const Text('重试'),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PlaybackOpenFailure implements Exception {
  const _PlaybackOpenFailure();
}

class _QualitySwitchFailure implements Exception {
  const _QualitySwitchFailure();
}
