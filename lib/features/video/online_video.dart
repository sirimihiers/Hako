import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, setEquals;
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show
        InAppWebView,
        InAppWebViewController,
        InAppWebViewSettings,
        NavigationActionPolicy,
        PlatformWebViewFeature,
        URLRequest,
        UserScript,
        UserScriptInjectionTime,
        WebUri,
        WebViewFeature;
import 'package:material_ui/material_ui.dart';

import '../../shared/media_headers.dart';
import '../discover/data/content_rules.dart';
import '../discover/data/feed_source.dart';
import '../discover/data/hanime_parser.dart';
import '../discover/data/hanime_source.dart';
import '../discover/data/online_feed_nsfw.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../discover/sources_store.dart';
import 'hanime_video_stream.dart';
import 'video_player_page.dart';
import 'video_progress_store.dart';

void openOnlineVideo(
  BuildContext context,
  FeedItem item, {
  required NsfwFilter nsfwFilter,
  CustomBlockedTagsStore? customBlockedTagsStore,
  bool Function()? canAccess,
  Listenable? accessChanges,
  VideoProgressStore? progressStore,
  bool resumeWithoutPrompt = false,
  HanimeDetailWithQualities? initialDetail,
  Duration? initialPosition,
  VoidCallback? onPlaybackStarted,
}) {
  if (canAccess?.call() == false) return;
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => item.source.usesHanimePlayer
        ? HanimePlayerPage(
            item: item,
            nsfwFilter: nsfwFilter,
            customBlockedTagsStore: customBlockedTagsStore,
            canAccess: canAccess,
            accessChanges: accessChanges,
            progressStore: progressStore,
            resumeWithoutPrompt: resumeWithoutPrompt,
            initialDetail: initialDetail,
            initialPosition: initialPosition,
            onPlaybackStarted: onPlaybackStarted,
          )
        : VideoPlayerPage(
            url: item.mediaUrl,
            title: item.title ?? item.authorName,
            item: item,
            progressStore: progressStore,
            resumeWithoutPrompt: resumeWithoutPrompt,
            initialPosition: initialPosition,
            customBlockedTagsStore: customBlockedTagsStore,
            canAccess: canAccess,
            accessChanges: accessChanges,
            onPlaybackStarted: onPlaybackStarted,
          ),
  ));
}

String videoHint(FeedItem item) => item.source.usesHanimePlayer
    ? '仅在线播放。可在来源菜单的「Hanime1 · 在线书签」中重新打开。'
    : '在播放页点右上角的按钮保存。';

Widget? onlineBookmarkButton(
  FeedItem item,
  SourcesStore? store, {
  CustomBlockedTagsStore? customBlockedTagsStore,
  bool Function()? canAccess,
}) {
  if (!item.source.supportsOnlineBookmarkAction || store == null) return null;
  bool allowed() =>
      (canAccess?.call() ?? true) &&
      _allowedHanimeItem(item, customBlockedTagsStore);

  return ListenableBuilder(
    listenable: Listenable.merge(
      [store, customBlockedTagsStore, contentBlockPreferences],
    ),
    builder: (context, _) {
      final id = hanimeVideoId(Uri.tryParse(item.pageUrl));
      if (!store.prefs.enableHanime || id == null || !allowed()) {
        return const SizedBox.shrink();
      }
      final saved = store.prefs.hanimeBookmarks.contains(id);
      return OutlinedButton.icon(
        onPressed: () async {
          await customBlockedTagsStore?.load();
          if (context.mounted && allowed()) {
            await store.toggleHanimeBookmark(item);
          }
        },
        icon: Icon(saved ? Icons.bookmark : Icons.bookmark_outline),
        label: Text(saved ? '移除在线书签' : '添加在线书签'),
      );
    },
  );
}

bool _allowedHanimeItem(
  FeedItem item,
  CustomBlockedTagsStore? customTags, {
  List<String>? tags,
}) {
  final checkedTags = tags ?? item.tags;
  final rules = customTags?.toRules() ?? const ContentRules();
  return eligibleHanimeTags(checkedTags) &&
      !checkedTags.any(rules.isBlocked) &&
      contentBlockPreferences.value.allows(item, tags: checkedTags);
}

typedef _ResolvedHanime = ({
  FeedItem item,
  List<HanimeVideoStream> allStreams,
  List<HanimeVideoStream> fallbackStreams,
});

/// 重新读取作品信息，避免播放过期地址或标签已变化的作品。
class HanimePlayerPage extends StatefulWidget {
  const HanimePlayerPage({
    super.key,
    required this.item,
    required this.nsfwFilter,
    this.resolve,
    this.resolveQualities,
    this.initialDetail,
    this.initialPosition,
    this.customBlockedTagsStore,
    this.canAccess,
    this.accessChanges,
    this.progressStore,
    this.resumeWithoutPrompt = false,
    this.onPlaybackStarted,
    this.buildStreamPlayer,
  });
  final FeedItem item;
  final NsfwFilter nsfwFilter;
  final Future<HanimeDetail?> Function(FeedItem)? resolve;
  final Future<HanimeDetailWithQualities?> Function(FeedItem)? resolveQualities;
  final HanimeDetailWithQualities? initialDetail;
  final Duration? initialPosition;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final bool Function()? canAccess;
  final Listenable? accessChanges;
  final VideoProgressStore? progressStore;
  final bool resumeWithoutPrompt;
  final VoidCallback? onPlaybackStarted;

  /// 替换原生播放器以便离线测试重试逻辑。
  final Widget Function(VideoPlayerPage)? buildStreamPlayer;

  @override
  State<HanimePlayerPage> createState() => _HanimePlayerPageState();
}

class _HanimePlayerPageState extends State<HanimePlayerPage> {
  Future<_ResolvedHanime?>? _detail;
  int _streamIndex = 0;
  bool _useWeb = false;
  bool _retriedResolve = false;
  bool _reresolving = false;
  bool _resumeAfterRetry = false;
  bool _useInitialDetail = true;
  Key? _streamKey;
  HanimeVideoStream? _selectedQuality;
  late final _accessChanges = Listenable.merge(
    [
      widget.customBlockedTagsStore,
      widget.accessChanges,
      contentBlockPreferences
    ],
  );

  bool _canPlay(FeedItem item) =>
      widget.canAccess?.call() != false &&
      _allowedHanimeItem(item, widget.customBlockedTagsStore) &&
      matchesOnlineFeedNsfw(widget.nsfwFilter, item);

  bool _canPlayWebTags(FeedItem item, List<String> tags) =>
      _canPlay(item) &&
      _allowedHanimeItem(item, widget.customBlockedTagsStore, tags: tags) &&
      matchesOnlineFeedNsfw(
        widget.nsfwFilter,
        item,
        tags: tags,
        freshlyConfirmedAdult: tags.any(ContentRules.isR18Tag),
      );

  Future<_ResolvedHanime?> _resolve({bool useInitial = true}) async {
    await widget.customBlockedTagsStore?.load();
    if (!mounted || !_canPlay(widget.item)) {
      return null;
    }
    final HanimeDetailWithQualities? detail;
    if (useInitial && widget.initialDetail != null) {
      detail = widget.initialDetail;
    } else if (widget.resolveQualities != null) {
      detail = await widget.resolveQualities!(widget.item);
    } else if (widget.resolve != null) {
      final legacy = await widget.resolve!(widget.item);
      detail = legacy == null
          ? null
          : (
              item: legacy.item,
              genres: const <String>{},
              streams: [
                for (final uri in legacy.streams)
                  HanimeVideoStream(uri: uri, height: null),
              ],
            );
    } else {
      detail = await resolveHanimeVideoWithQualities(widget.item);
    }
    if (detail == null) return null;
    final needsPreference = detail.streams.length > 1 &&
        detail.streams.any((stream) => stream.height != null);
    final preferred = needsPreference
        ? await HanimeQualityPreference.instance
            .load()
            .timeout(const Duration(milliseconds: 300), onTimeout: () => null)
        : null;
    final initial = HanimeVideoStream.initial(detail.streams, preferred);
    final fallbackStreams = [
      if (initial != null) initial,
      for (final stream in detail.streams)
        if (stream.uri != initial?.uri) stream,
    ];
    return (
      item: detail.item,
      allStreams: detail.streams,
      fallbackStreams: fallbackStreams,
    );
  }

  Future<void> _reresolveAfterExpiry(
    List<HanimeVideoStream> previousStreams,
  ) async {
    setState(() {
      _streamKey = null;
      _reresolving = true;
    });
    try {
      final fresh = await _resolve(useInitial: false);
      if (!mounted || _useWeb) return;
      if (fresh == null || !_canPlay(fresh.item)) {
        setState(() {
          _reresolving = false;
          _detail = Future.value(fresh);
        });
        return;
      }
      final prevUris = previousStreams.map((s) => s.uri).toSet();
      final freshUris = fresh.allStreams.map((s) => s.uri).toSet();
      if (fresh.fallbackStreams.isNotEmpty && !setEquals(freshUris, prevUris)) {
        setState(() {
          _reresolving = false;
          _detail = Future.value(fresh);
          _streamIndex = 0;
          _selectedQuality = null;
          _resumeAfterRetry = true;
        });
      } else {
        setState(() {
          _reresolving = false;
          _useWeb = true;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _reresolving = false;
        _useWeb = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _accessChanges,
        builder: (context, _) => _buildPlayer(),
      );

  Widget _buildPlayer() => FutureBuilder<_ResolvedHanime?>(
        future: _detail ??= _resolve(useInitial: _useInitialDetail),
        builder: (context, snapshot) {
          final detail = snapshot.data;
          final waiting =
              _reresolving || snapshot.connectionState != ConnectionState.done;
          final error = snapshot.error;
          // A mounted stream handles revocation before this page replaces it.
          if (waiting ||
              detail == null ||
              (_streamKey == null && !_canPlay(detail.item))) {
            return Scaffold(
              appBar: AppBar(title: const Text('Hanime1')),
              body: Center(
                  child: waiting
                      ? const CircularProgressIndicator.adaptive()
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(error is FeedSourceException
                              ? error.message
                              : error != null
                                  ? '无法读取视频，请稍后重试。'
                                  : '作品已不可用或未通过内容检查。'),
                          TextButton(
                              onPressed: () {
                                setState(() {
                                  _detail = null;
                                  _useInitialDetail = false;
                                  _streamIndex = 0;
                                  _selectedQuality = null;
                                  _retriedResolve = false;
                                  _reresolving = false;
                                  _resumeAfterRetry = false;
                                  _useWeb = false;
                                });
                              },
                              child: const Text('重新检查')),
                        ])),
            );
          }
          final item = detail.item;
          final page = item.pageUrl;
          final index = _streamIndex;
          if (!_useWeb && index < detail.fallbackStreams.length) {
            final stream = detail.fallbackStreams[index];
            final url = stream.uri.toString();
            final player = VideoPlayerPage(
              key: _streamKey ??= UniqueKey(),
              url: url,
              title: item.title ?? 'Hanime1',
              item: item,
              headers: networkMediaHeaders(mediaUrl: url, pageUrl: page),
              progressKey: VideoProgressKey.forWork(item),
              progressStore: widget.progressStore,
              resumeWithoutPrompt:
                  widget.resumeWithoutPrompt || index > 0 || _resumeAfterRetry,
              initialPosition: widget.initialPosition,
              qualities: detail.allStreams,
              currentQuality: _selectedQuality ?? stream,
              onQualitySelected: (next) => _selectedQuality = next,
              canAccess: () => _canPlay(item),
              accessChanges: _accessChanges,
              onAccessRevoked: () => setState(() => _streamKey = null),
              onPlaybackStarted: widget.onPlaybackStarted,
              onOpenWebsite: () => setState(() {
                _streamKey = null;
                _useWeb = true;
              }),
              onPlaybackFailure: () {
                if (!mounted ||
                    _useWeb ||
                    _reresolving ||
                    _streamIndex != index ||
                    !_canPlay(item)) {
                  return;
                }
                if (index + 1 < detail.fallbackStreams.length) {
                  setState(() {
                    _streamKey = null;
                    _streamIndex++;
                    _selectedQuality = null;
                  });
                } else if (!_retriedResolve) {
                  _retriedResolve = true;
                  unawaited(_reresolveAfterExpiry(detail.allStreams));
                } else {
                  setState(() {
                    _streamKey = null;
                    _useWeb = true;
                  });
                }
              },
            );
            return widget.buildStreamPlayer?.call(player) ?? player;
          }
          return Scaffold(
            appBar: AppBar(title: const Text('Hanime1 · 原站播放')),
            body: SafeArea(
              child: _HanimeWebsite(
                key: ValueKey(page),
                page: page,
                allows: (tags) => _canPlayWebTags(item, tags),
              ),
            ),
          );
        },
      );
}

class _HanimeWebsite extends StatefulWidget {
  const _HanimeWebsite({super.key, required this.page, required this.allows});

  final String page;
  final bool Function(List<String>) allows;

  @override
  State<_HanimeWebsite> createState() => _HanimeWebsiteState();
}

class _HanimeWebsiteState extends State<_HanimeWebsite> {
  late final _documentStartSupported = Future.sync(
    () => PlatformWebViewFeature.static()
        .isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT),
  );
  List<String>? _tags;
  bool _blocked = false;
  int _loadGeneration = 0;
  int? _scanRevision;

  @override
  void didUpdateWidget(covariant _HanimeWebsite oldWidget) {
    super.didUpdateWidget(oldWidget);
    final tags = _tags;
    if (tags != null && !widget.allows(tags)) _blocked = true;
  }

  void _cover({bool blocked = false}) {
    if (!mounted || _blocked) return;
    _loadGeneration++;
    _scanRevision = null;
    setState(() {
      _tags = null;
      _blocked = blocked;
    });
  }

  Future<void> _watch(InAppWebViewController controller, WebUri? url) async {
    if (!mounted || _blocked) return;
    _cover(blocked: url?.toString() != widget.page);
    if (_blocked) return;
    final generation = _loadGeneration;
    _scanRevision = 0;
    try {
      final installed = await controller.evaluateJavascript(
        source: hanimeWebGuardScript(generation),
      );
      if (installed == true) return;
    } on Exception {
      // 安装失败时继续遮盖网页。
    } on UnimplementedError {
      // 当前 WebView 平台不提供脚本时继续遮盖网页。
    }
    if (mounted && generation == _loadGeneration) _cover(blocked: true);
  }

  void _registerReview(InAppWebViewController controller) {
    controller.addJavaScriptHandler(
      handlerName: hanimeWebReviewHandler,
      callback: (arguments) async {
        if (arguments case [final int generation, final int revision]) {
          return _review(controller, generation, revision);
        }
        return false;
      },
    );
  }

  Future<bool> _review(
    InAppWebViewController controller,
    int generation,
    int revision,
  ) async {
    final previousRevision = _scanRevision;
    if (!mounted ||
        _blocked ||
        generation != _loadGeneration ||
        previousRevision == null ||
        revision <= previousRevision) {
      return false;
    }
    _scanRevision = revision;
    setState(() => _tags = null);
    List<String>? tags;
    try {
      final raw =
          await controller.evaluateJavascript(source: hanimeWebTagsScript);
      if (raw is String) {
        tags = parseHanimeWebTags(jsonDecode(raw), widget.page);
      }
    } on Exception {
      // 无法读取标签时继续遮盖网页。
    } on UnimplementedError {
      // 当前 WebView 平台不提供扫描时继续遮盖网页。
    }
    if (!mounted ||
        generation != _loadGeneration ||
        revision != _scanRevision) {
      return false;
    }
    if (tags == null || !widget.allows(tags)) {
      _cover(blocked: true);
      return false;
    }
    setState(() => _tags = tags);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // The Android plugin falls back to onPageStarted without this feature.
      // Check before initialUrlRequest can start loading the document.
      return FutureBuilder<bool>(
        future: _documentStartSupported,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: Text('正在检查网页内容…'));
          }
          if (snapshot.data != true) {
            return const Center(child: Text('当前 Android WebView 不支持安全的原站播放。'));
          }
          return _buildWebsite();
        },
      );
    }
    return _buildWebsite();
  }

  Widget _buildWebsite() => Stack(
        fit: StackFit.expand,
        children: [
          if (!_blocked)
            Offstage(
              offstage: _tags == null,
              child: InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri(widget.page)),
                initialSettings: InAppWebViewSettings(
                  allowsInlineMediaPlayback: true,
                  allowsPictureInPictureMediaPlayback: false,
                  mediaPlaybackRequiresUserGesture: true,
                  useShouldOverrideUrlLoading: true,
                  regexToCancelSubFramesLoading: r'[\s\S]*',
                  javaScriptCanOpenWindowsAutomatically: false,
                ),
                initialUserScripts: UnmodifiableListView([
                  UserScript(
                    source: hanimeWebPolicyScript,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                    forMainFrameOnly: true,
                  ),
                ]),
                shouldOverrideUrlLoading: (controller, action) async =>
                    action.isForMainFrame &&
                            action.request.url?.toString() == widget.page
                        ? NavigationActionPolicy.ALLOW
                        : NavigationActionPolicy.CANCEL,
                onWebViewCreated: _registerReview,
                onLoadStart: (_, url) => _cover(
                    blocked: url != null && url.toString() != widget.page),
                onLoadStop: _watch,
                onUpdateVisitedHistory: (_, url, __) {
                  if (url != null && url.toString() != widget.page) {
                    _cover(blocked: true);
                  }
                },
                onReceivedError: (_, request, __) {
                  if (request.isForMainFrame == true) _cover(blocked: true);
                },
                onReceivedHttpError: (_, request, __) {
                  if (request.isForMainFrame == true) _cover(blocked: true);
                },
              ),
            ),
          if (_blocked)
            const Center(child: Text('作品已不可用或未通过内容检查。'))
          else if (_tags == null)
            const Center(child: Text('正在检查网页内容…')),
        ],
      );
}
