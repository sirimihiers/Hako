import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_radius.dart';
import '../../design_system/tokens/hako_typography.dart';
import '../../shared/media_headers.dart';
import '../../shared/image_viewer_page.dart' show LoadArtworkGallery;
import '../../shared/media/image_view_load_issue.dart';
import '../../shared/media/channel_detail_motion.dart';
import 'data/pixiv_original_resolver.dart' show pixivOriginalUrl;
import 'data/plugins/plugin_image_provider.dart';
import 'feed_original_image.dart';
import 'model/feed_item.dart';
import 'original_request_queue.dart';

/// Buckets the actual card width in physical pixels so normal layout jitter
/// does not create another decoded cache entry. Never upscale during decode.
int feedImageDecodeWidth(double logicalWidth, double devicePixelRatio) {
  final physical = logicalWidth * devicePixelRatio;
  if (!physical.isFinite || physical <= 0) return 384;
  return ((physical / 128).ceil() * 128).clamp(128, 2048);
}

NetworkImage feedNetworkImage(FeedItem item, String url) => NetworkImage(
      url,
      headers: networkMediaHeaders(mediaUrl: url, pageUrl: item.pageUrl),
    );

ImageProvider<Object> feedImageProvider(FeedItem item, String url) {
  if (item.pluginAccess != null && url.startsWith('hako-plugin-image:')) {
    return PluginImageProvider(item.pluginAccess!, url);
  }
  return feedNetworkImage(item, url);
}

FeedOriginalImage feedFullImage(
  FeedItem item,
  String url, {
  bool Function()? stillNeeded,
  bool foreground = false,
}) {
  if (item.pluginAccess != null && url.startsWith('hako-plugin-image:')) {
    return PluginImageProvider(
      item.pluginAccess!,
      url,
      stillNeeded: stillNeeded,
      foreground: foreground,
    );
  }
  return FeedOriginalImage(
    url,
    headers: networkMediaHeaders(mediaUrl: url, pageUrl: item.pageUrl),
    stillNeeded: stillNeeded,
    foreground: foreground,
  );
}

typedef ResolveFullFeedOriginal = Future<String?> Function(
  FeedItem item,
  bool Function() stillNeeded, {
  bool refresh,
});

typedef FeedFullscreenImagePlan = ({
  ImageProvider<Object> initial,
  ImageProvider<Object>? preview,
  bool resolveOnOpen,
  Future<ImageProvider<Object>> Function(bool, bool Function())? resolve,
});

// Only use a resized copy of the same original if its decoded frame is
// already live. A second resize request must never be started for a fade.
// The feed's NetworkImage / FeedOriginalImage and ResizeImage keys resolve
// synchronously. An unfamiliar asynchronous key is conservatively ignored.
bool _alreadyDecoded(ImageProvider<Object> image) {
  var decoded = false;
  image.obtainKey(ImageConfiguration.empty).then((key) {
    final status = PaintingBinding.instance.imageCache.statusForKey(key);
    decoded = !status.pending && (status.keepAlive || status.live);
  });
  return decoded;
}

/// Pixiv's thumbnail and master are previews, not authoritative originals.
/// Reuse the rendered thumbnail if available, but do not export what the
/// viewer happens to be displaying or synthesize a CDN URL.
FeedFullscreenImagePlan feedFullscreenImagePlan(
  FeedItem item, {
  required String? visibleOriginalUrl,
  required ImageProvider<Object>? visiblePreview,
  ResolveFullFeedOriginal? resolveOriginal,
  bool Function()? canAccess,
}) {
  final pixiv = RegExp(r'^pixiv:\d+$').hasMatch(item.id);
  final original = pixiv
      ? pixivOriginalUrl(visibleOriginalUrl) ?? pixivOriginalUrl(item.mediaUrl)
      : visibleOriginalUrl ?? item.mediaUrl;
  final initial = feedFullImage(item, original ?? item.mediaUrl,
      foreground: true, stillNeeded: canAccess);
  final rendered = visiblePreview is ResizeImage
      ? visiblePreview.imageProvider
      : visiblePreview;
  final renderedUrl = switch (rendered) {
    FeedOriginalImage() => rendered.url,
    NetworkImage() => rendered.url,
    _ => null,
  };
  final sameItem = renderedUrl != null &&
      (renderedUrl == item.thumbnailUrl ||
          renderedUrl == item.mediaUrl ||
          renderedUrl == original) &&
      (canAccess?.call() ?? true) &&
      mapEquals(
        rendered is FeedOriginalImage
            ? rendered.headers
            : (rendered as NetworkImage).headers,
        networkMediaHeaders(mediaUrl: renderedUrl, pageUrl: item.pageUrl),
      );
  final cachedOriginal = sameItem &&
      renderedUrl == original &&
      visiblePreview != null &&
      visiblePreview != initial &&
      _alreadyDecoded(visiblePreview);
  if (!pixiv) {
    return (
      initial: initial,
      preview: cachedOriginal || (sameItem && renderedUrl != original)
          ? visiblePreview
          : null,
      resolveOnOpen: false,
      resolve: (retry, stillNeeded) async {
        if (!stillNeeded() || !(canAccess?.call() ?? true)) {
          throw ImageViewLoadIssue.originalUnavailable;
        }
        if (retry) initial.evictEncoded();
        return initial;
      },
    );
  }

  bool isPixivPreview(String? value) {
    final uri = Uri.tryParse(value ?? '');
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'i.pximg.net' &&
        uri.userInfo.isEmpty &&
        pixivOriginalUrl(value) == null;
  }

  final preview = cachedOriginal || (sameItem && isPixivPreview(renderedUrl))
      ? visiblePreview
      : isPixivPreview(item.thumbnailUrl)
          ? feedImageProvider(item, item.thumbnailUrl!)
          : isPixivPreview(item.mediaUrl)
              ? feedImageProvider(item, item.mediaUrl)
              : null;

  return (
    initial: initial,
    preview: (canAccess?.call() ?? true) ? preview : null,
    resolveOnOpen: original == null,
    resolve: (retry, stillNeeded) async {
      bool allowed() => stillNeeded() && (canAccess?.call() ?? true);
      if (!allowed()) throw ImageViewLoadIssue.originalUnavailable;
      final freshUrl = await resolveOriginal?.call(
        item,
        allowed,
        refresh: retry,
      );
      final url = pixivOriginalUrl(freshUrl) ?? original;
      if (url == null || !allowed()) {
        throw ImageViewLoadIssue.originalUnavailable;
      }
      final provider =
          feedFullImage(item, url, foreground: true, stillNeeded: allowed);
      if (retry) provider.evictEncoded();
      return provider;
    },
  );
}

typedef ResolvePixivArtworkPages = Future<List<String?>?> Function(
  FeedItem item,
  bool Function() stillNeeded, {
  bool refresh,
});

bool supportsFeedGallery(FeedItem item) =>
    item.pluginAccess?.hasGallery == true ||
    (RegExp(r'^pixiv:[0-9]+$').hasMatch(item.id) && item.pixivPageCount != 1);

String? _pageOriginal(FeedItem item, String? page) =>
    item.isPluginWork ? page : pixivOriginalUrl(page);

LoadArtworkGallery? feedFullscreenGallery(
  FeedItem item, {
  required bool Function() canAccess,
  required ResolvePixivArtworkPages? resolvePages,
}) {
  if (resolvePages == null || !supportsFeedGallery(item)) {
    return null;
  }
  return (retry, isOpen, isPageVisible, {int? retryPage}) async {
    bool allowed() => isOpen() && canAccess();
    if (!allowed()) return null;
    final pages = await resolvePages(item, allowed, refresh: retry);
    if (!allowed() || pages == null) return null;
    return List.generate(pages.length, (index) {
      final url = _pageOriginal(item, pages[index]);
      if (url == null) return null;
      final provider = feedFullImage(
        item,
        url,
        foreground: true,
        stillNeeded: () => allowed() && isPageVisible(index),
      );
      final shouldEvict = retry &&
          (retryPage == null ? isPageVisible(index) : retryPage == index);
      if (shouldEvict) provider.evictEncoded();
      return provider;
    }, growable: false);
  };
}

/// Feed adapters already choose their best full-size image for mediaUrl.
String? bestFeedImageUrl(FeedItem item) {
  if (item.kind != MediaKind.image) return null;
  final raw = item.mediaUrl.trim();
  if (item.pluginAccess != null && raw.startsWith('hako-plugin-image:')) {
    return raw;
  }
  final uri = Uri.tryParse(raw);
  return uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? raw
      : null;
}

ImageProvider<Object> feedGridImage(
  FeedItem item,
  String url,
  int decodeWidth, {
  bool original = false,
  bool Function()? stillNeeded,
}) {
  // Keep video thumbnail handling unchanged, including original cache keys.
  final ImageProvider<Object> network = original
      ? feedFullImage(item, url, stillNeeded: stillNeeded)
      : feedImageProvider(item, url);
  if (item.kind == MediaKind.video) return network;
  return ResizeImage(
    network,
    width: decodeWidth,
    height: 2560,
    policy: ResizeImagePolicy.fit,
  );
}

/// Detail shows the very same cached grid provider while requesting the
/// highest already-available feed variant, and keeps it on an HD failure.
Widget? feedDetailPreview(
  FeedItem item,
  ImageProvider<Object>? gridImage,
  String? originalUrl, {
  bool Function()? stillNeeded,
  ResolveFullFeedOriginal? resolveOriginal,
  void Function(FeedOriginalImage image)? onFullFrame,
  ValueChanged<ImageProvider<Object>>? onRenderedFrame,
  bool deferOriginalUntilMotionEnds = false,
}) {
  if (item.kind == MediaKind.video) {
    final url = item.thumbnailUrl;
    return url == null
        ? null
        : Image(
            image: feedImageProvider(item, url),
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          );
  }
  // Align the cached first frame with known image geometry so upgrading the
  // preview after landing doesn't also move the sheet. Keep the old cap for
  // unknown/extreme sizes to avoid making an oversized flying texture.
  final hasKnownDimensions = (item.width ?? 0) > 0 && (item.height ?? 0) > 0;
  final stablePreview = hasKnownDimensions &&
      item.aspectRatio >= (deferOriginalUntilMotionEnds ? 0.55 : 0.45);
  Widget image(String? url, {bool waiting = false}) => ProgressiveFeedImage(
        image: waiting
            ? null
            : feedFullImage(
                item,
                url ?? originalUrl ?? item.mediaUrl,
                foreground: true,
                stillNeeded: stillNeeded,
              ),
        placeholder: gridImage,
        aspectRatio: item.aspectRatio,
        hasKnownDimensions: hasKnownDimensions,
        uncappedPlaceholder: stablePreview,
        onFullFrame: onFullFrame,
        onRenderedFrame: onRenderedFrame,
      );

  Widget loadOriginal() {
    final pixiv = RegExp(r'^pixiv:[0-9]+$').hasMatch(item.id);
    if (!pixiv ||
        resolveOriginal == null ||
        pixivOriginalUrl(originalUrl) != null ||
        pixivOriginalUrl(item.mediaUrl) != null) {
      return image(null);
    }
    // A failed lookup is not consent to fetch the master as an original.
    // Keep the rendered preview in place while refreshing only on a tap.
    final allowed = stillNeeded ?? () => true;
    var request = resolveOriginal(item, allowed);
    return StatefulBuilder(
      builder: (context, update) => FutureBuilder<String?>(
        future: request,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return image(null, waiting: true);
          }
          final url = pixivOriginalUrl(snapshot.data);
          if (url != null && allowed()) return image(url);
          return Stack(
            alignment: Alignment.topCenter,
            children: [
              image(null, waiting: true),
              _RetryOriginal(onRetry: () {
                if (!allowed()) return;
                final next = resolveOriginal(item, allowed, refresh: true);
                update(() {
                  request = next;
                });
              }),
            ],
          );
        },
      ),
    );
  }

  return deferOriginalUntilMotionEnds
      ? AfterChannelImageMotion(
          cachedPreview: image(null, waiting: true),
          loadOriginal: loadOriginal,
        )
      : loadOriginal();
}

/// 详情内嵌多图预览：首帧零等待沿用网格缓存帧，动效落定后解析多页并支持横向滑动切换。
class FeedDetailGalleryPreview extends StatefulWidget {
  const FeedDetailGalleryPreview({
    super.key,
    required this.item,
    required this.gridImage,
    this.originalUrl,
    this.stillNeeded,
    this.resolveOriginal,
    this.resolvePages,
    this.deferOriginalUntilMotionEnds = false,
    this.onFullFrame,
    this.onRenderedFrame,
    this.onPageChanged,
    this.onPagesResolved,
  });

  final FeedItem item;
  final ImageProvider<Object>? gridImage;
  final String? originalUrl;
  final bool Function()? stillNeeded;
  final ResolveFullFeedOriginal? resolveOriginal;
  final ResolvePixivArtworkPages? resolvePages;
  final bool deferOriginalUntilMotionEnds;
  final void Function(FeedOriginalImage image)? onFullFrame;
  final ValueChanged<ImageProvider<Object>>? onRenderedFrame;
  final void Function(int index, String? url, ImageProvider<Object>? provider)?
      onPageChanged;
  final void Function(
    List<String?> urls,
    List<ImageProvider<Object>?> providers,
  )? onPagesResolved;

  @override
  State<FeedDetailGalleryPreview> createState() =>
      _FeedDetailGalleryPreviewState();
}

class _FeedDetailGalleryPreviewState extends State<FeedDetailGalleryPreview> {
  late final PageController _pageController = PageController(keepPage: false);
  ModalRoute<dynamic>? _route;
  Animation<double>? _routeAnimation;
  bool _motionSettled = false;
  bool _startedResolve = false;
  bool _retryingPage = false;
  List<String?>? _pages;
  List<ImageProvider<Object>?>? _providers;
  int _currentPage = 0;
  FeedOriginalImage? _drawnPage0;
  ImageProvider<Object>? _renderedPage0;
  late Widget _page0Preview;

  bool get _supportsGallery =>
      widget.resolvePages != null && supportsFeedGallery(widget.item);

  @override
  void initState() {
    super.initState();
    _page0Preview = _buildPage0Preview();
  }

  Widget _buildPage0Preview() =>
      feedDetailPreview(
        widget.item,
        widget.gridImage,
        widget.originalUrl,
        stillNeeded: widget.stillNeeded,
        deferOriginalUntilMotionEnds: widget.deferOriginalUntilMotionEnds,
        onFullFrame: (image) {
          _drawnPage0 = image;
          widget.onFullFrame?.call(image);
        },
        onRenderedFrame: (frame) {
          _renderedPage0 = frame;
          widget.onRenderedFrame?.call(frame);
        },
        resolveOriginal: widget.resolveOriginal,
      ) ??
      const SizedBox.shrink();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_supportsGallery || _startedResolve) return;
    if (!widget.deferOriginalUntilMotionEnds) {
      _motionSettled = true;
      unawaited(_startResolvePages());
      return;
    }
    _route = ModalRoute.of(context);
    final next = _route?.animation;
    if (identical(_routeAnimation, next) && next != null) return;
    _routeAnimation?.removeStatusListener(_onRouteStatusChanged);
    _routeAnimation = next;
    if (next == null || (next.isCompleted && _route?.offstage != true)) {
      _motionSettled = true;
      unawaited(_startResolvePages());
    } else {
      next.addStatusListener(_onRouteStatusChanged);
    }
  }

  void _onRouteStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || _motionSettled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _route?.offstage == true ||
          _routeAnimation?.isCompleted != true ||
          _motionSettled) {
        return;
      }
      _motionSettled = true;
      unawaited(_startResolvePages());
    });
  }

  @override
  void didUpdateWidget(covariant FeedDetailGalleryPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.mediaUrl != widget.item.mediaUrl ||
        !identical(oldWidget.item.pluginAccess, widget.item.pluginAccess)) {
      _pages = null;
      _providers = null;
      _currentPage = 0;
      _startedResolve = false;
      _drawnPage0 = null;
      _renderedPage0 = null;
      _page0Preview = _buildPage0Preview();
      if (_motionSettled || !widget.deferOriginalUntilMotionEnds) {
        unawaited(_startResolvePages());
      }
    }
  }

  Future<void> _startResolvePages() async {
    if (_startedResolve || !_supportsGallery) return;
    final item = widget.item;
    bool allowed() =>
        mounted &&
        widget.item.id == item.id &&
        widget.item.mediaUrl == item.mediaUrl &&
        identical(widget.item.pluginAccess, item.pluginAccess) &&
        (widget.stillNeeded?.call() ?? true);
    if (!allowed()) return;
    _startedResolve = true;
    List<String?>? rawPages;
    try {
      rawPages = await widget.resolvePages!(widget.item, allowed);
    } catch (_) {
      return;
    }
    if (!allowed() || rawPages == null || rawPages.length <= 1) return;
    final normalized = [
      for (final page in rawPages) _pageOriginal(item, page),
    ];
    final providers = List<ImageProvider<Object>?>.generate(
      normalized.length,
      (index) {
        final url = normalized[index];
        if (url == null) return null;
        if (index == 0 && _drawnPage0 != null && _drawnPage0!.url == url) {
          return _drawnPage0;
        }
        return feedFullImage(
          widget.item,
          url,
          foreground: true,
          stillNeeded: widget.stillNeeded,
        );
      },
      growable: false,
    );
    if (!mounted) return;
    setState(() {
      _pages = List.unmodifiable(normalized);
      _providers = List.unmodifiable(providers);
    });
    widget.onPagesResolved?.call(_pages!, _providers!);
    widget.onPageChanged?.call(
      _currentPage,
      _pages![_currentPage],
      _providers![_currentPage] ?? _renderedPage0 ?? widget.gridImage,
    );
  }

  Future<void> _retryMissingPage(int index) async {
    final previous = _providers;
    if (_retryingPage || previous == null || !_supportsGallery) return;
    bool active() =>
        mounted &&
        previous == _providers &&
        index == _currentPage &&
        (widget.stillNeeded?.call() ?? true);
    if (!active()) return;
    _retryingPage = true;
    try {
      final results =
          await widget.resolvePages!(widget.item, active, refresh: true);
      if (!active() || results == null || index >= results.length) return;
      final url = _pageOriginal(widget.item, results[index]);
      if (url == null) return;
      final provider = feedFullImage(widget.item, url,
          foreground: true, stillNeeded: widget.stillNeeded);
      // Do not reorder, replace or drop any of the other slots on a retry.
      setState(() {
        _pages = List.unmodifiable([..._pages!]..[index] = url);
        _providers = List.unmodifiable([...previous]..[index] = provider);
      });
      widget.onPagesResolved?.call(_pages!, _providers!);
      widget.onPageChanged?.call(index, url, provider);
    } catch (_) {
      // Keep the missing slot and retry control in place.
    } finally {
      _retryingPage = false;
    }
  }

  Widget _buildGalleryPage(BuildContext context, int index) {
    final provider = _providers![index];
    final fallback = index == 0 ? (_renderedPage0 ?? widget.gridImage) : null;
    if (provider == null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (fallback != null)
            Image(
                image: fallback,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const SizedBox.shrink()),
          Align(
            alignment: Alignment.bottomCenter,
            child: _RetryOriginal(onRetry: () => _retryMissingPage(index)),
          ),
        ],
      );
    }
    return ProgressiveFeedImage(
      key: ValueKey((widget.item.id, widget.item.pluginAccess, index)),
      image: provider,
      placeholder: fallback == provider ? null : fallback,
      aspectRatio: widget.item.aspectRatio,
      fitStage: true,
      onRenderedFrame: (frame) {
        if (index == _currentPage) widget.onRenderedFrame?.call(frame);
      },
      onFullFrame: index == 0 ? widget.onFullFrame : null,
    );
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatusChanged);
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = _pages;
    if (pages == null || pages.length <= 1) {
      return _page0Preview;
    }
    final hasKnownDimensions =
        (widget.item.width ?? 0) > 0 && (widget.item.height ?? 0) > 0;
    final stageAspectRatio = hasKnownDimensions &&
            widget.item.aspectRatio.isFinite &&
            widget.item.aspectRatio > 0
        ? widget.item.aspectRatio.clamp(0.62, 1.6)
        : 1.0;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final stageBackdrop =
        isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF3F5F6);

    return _smoothPreviewSize(
      context,
      ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: DecoratedBox(
          decoration: BoxDecoration(color: stageBackdrop),
          child: AspectRatio(
            aspectRatio: stageAspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  key: ValueKey((
                    widget.item.id,
                    widget.item.mediaUrl,
                    widget.item.pluginAccess,
                  )),
                  controller: _pageController,
                  itemCount: pages.length,
                  onPageChanged: (index) {
                    setState(() => _currentPage = index);
                    widget.onPageChanged?.call(
                      index,
                      pages[index],
                      _providers![index] ??
                          (index == 0
                              ? (_renderedPage0 ?? widget.gridImage)
                              : null),
                    );
                  },
                  itemBuilder: _buildGalleryPage,
                ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: IgnorePointer(
                    child: Semantics(
                      container: true,
                      liveRegion: true,
                      label: '第 ${_currentPage + 1} 页，共 ${pages.length} 页',
                      excludeSemantics: true,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x9E000000),
                          borderRadius: BorderRadius.circular(HakoRadius.pill),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                            width: 0.75,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          child: Text(
                            '${_currentPage + 1}/${pages.length}',
                            style: channelMono(
                              context,
                              size: 11,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _smoothPreviewSize(BuildContext context, Widget child) {
  if (MediaQuery.disableAnimationsOf(context)) return child;
  return AnimatedSize(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    alignment: Alignment.topCenter,
    child: child,
  );
}

class ProgressiveFeedImage extends StatefulWidget {
  const ProgressiveFeedImage({
    super.key,
    required this.image,
    required this.aspectRatio,
    this.hasKnownDimensions = true,
    this.placeholder,
    this.onFullFrame,
    this.onRenderedFrame,
    this.uncappedPlaceholder = false,
    this.fitStage = false,
  });

  final ImageProvider<Object>? image;
  final ImageProvider<Object>? placeholder;
  final void Function(FeedOriginalImage image)? onFullFrame;
  final ValueChanged<ImageProvider<Object>>? onRenderedFrame;
  final double aspectRatio;
  final bool hasKnownDimensions;
  final bool uncappedPlaceholder;

  /// A gallery page already has stable bounds; never resize or crop it.
  final bool fitStage;

  @override
  State<ProgressiveFeedImage> createState() => _ProgressiveFeedImageState();
}

class _ProgressiveFeedImageState extends State<ProgressiveFeedImage> {
  static const _fadeDuration = Duration(milliseconds: 200);
  bool _keepPlaceholder = true;
  int _attempt = 0;
  bool _retrying = false;

  Future<void> _retry(ImageProvider<Object> image) async {
    if (_retrying || image != widget.image) return;
    _retrying = true;
    try {
      if (image is FeedOriginalImage) image.evictEncoded();
      await image.evict();
      if (!mounted || image != widget.image) return;
      setState(() {
        _attempt++;
        _keepPlaceholder = true;
        _reportedProvider = null;
      });
    } finally {
      _retrying = false;
    }
  }

  ImageProvider<Object>? _provider;
  ImageProvider<Object>? _reportedProvider;

  Widget _placeholderSurface(BuildContext context, {bool broken = false}) {
    final surface = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          broken ? Icons.broken_image_outlined : Icons.image_outlined,
          size: 32,
        ),
      ),
    );
    if (widget.fitStage) return SizedBox.expand(child: surface);
    if (widget.hasKnownDimensions &&
        widget.aspectRatio.isFinite &&
        widget.aspectRatio > 0) {
      return AspectRatio(
        aspectRatio: widget.aspectRatio.clamp(0.45, 2.2),
        child: surface,
      );
    }
    return SizedBox(height: 140, child: surface);
  }

  Widget _placeholder(BuildContext context, {bool broken = false}) {
    if (widget.placeholder == null) {
      return _placeholderSurface(context, broken: broken);
    }
    final knownRatio = widget.hasKnownDimensions &&
        widget.aspectRatio.isFinite &&
        widget.aspectRatio > 0;
    return Image(
      image: widget.placeholder!,
      width: double.infinity,
      height: widget.fitStage ? double.infinity : null,
      fit: widget.fitStage
          ? BoxFit.contain
          : knownRatio
              ? BoxFit.cover
              : BoxFit.fitWidth,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, synchronouslyLoaded) {
        if (frame == null && !synchronouslyLoaded) {
          return _placeholderSurface(context, broken: broken);
        }
        if (knownRatio && !widget.fitStage) {
          return AspectRatio(
            aspectRatio: widget.aspectRatio.clamp(0.45, 2.2),
            child: child,
          );
        }
        return child;
      },
      errorBuilder: (context, error, stackTrace) =>
          _placeholderSurface(context, broken: true),
    );
  }

  @override
  void didUpdateWidget(covariant ProgressiveFeedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _provider = widget.image;
      _reportedProvider = null;
      _keepPlaceholder = true;
    }
  }

  void _onOriginalReady(ImageProvider<Object> provider) {
    if (_reportedProvider == provider) return;
    _reportedProvider = provider;
    widget.onRenderedFrame?.call(provider);
    if (provider is FeedOriginalImage) widget.onFullFrame?.call(provider);
  }

  void _removePlaceholder(ImageProvider<Object> provider) {
    if (mounted && _provider == provider && _keepPlaceholder) {
      setState(() => _keepPlaceholder = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.image;
    _provider = raw;
    if (raw == null) return _placeholder(context);
    return _smoothPreviewSize(
      context,
      Stack(
        alignment: Alignment.topCenter,
        children: [
          if (_keepPlaceholder) _placeholder(context),
          Image(
            key: ValueKey((raw, _attempt)),
            image: raw,
            width: double.infinity,
            height: widget.fitStage ? double.infinity : null,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            frameBuilder: (context, child, frame, synchronouslyLoaded) {
              if (frame == null && !synchronouslyLoaded) {
                return TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 0),
                  duration: _fadeDuration,
                  curve: Curves.easeOut,
                  builder: (context, opacity, child) => Opacity(
                    opacity: opacity,
                    child: child,
                  ),
                  child: child,
                );
              }
              _onOriginalReady(raw);
              if (synchronouslyLoaded ||
                  MediaQuery.disableAnimationsOf(context)) {
                if (_keepPlaceholder) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _provider == raw && _keepPlaceholder) {
                      setState(() => _keepPlaceholder = false);
                    }
                  });
                }
                return child;
              }
              return TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: _fadeDuration,
                curve: Curves.easeOut,
                onEnd: () => _removePlaceholder(raw),
                builder: (context, opacity, child) => Opacity(
                  opacity: opacity,
                  child: child,
                ),
                child: child,
              );
            },
            errorBuilder: (context, error, stackTrace) {
              final retry = _RetryOriginal(onRetry: () => _retry(raw));
              return widget.fitStage
                  ? Align(alignment: Alignment.bottomCenter, child: retry)
                  : retry;
            },
          ),
        ],
      ),
    );
  }
}

// Keep the detail preview in place and let its parent handle taps outside
// the retry button. Never replace an original URL with the preview URL.
class _RetryOriginal extends StatelessWidget {
  const _RetryOriginal({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(8),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(44, 44),
            backgroundColor: Colors.black.withValues(alpha: 0.76),
            foregroundColor: Colors.white,
          ),
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重试原图'),
        ),
      );
}

/// The widget owns the focus as well as the route future: replacing or
/// tearing down a navigator need not complete a pending push in every host.
class OriginalImageFocusOwner extends StatefulWidget {
  const OriginalImageFocusOwner({
    super.key,
    required this.focus,
    required this.child,
  });

  final OriginalImageFocus focus;
  final Widget child;

  @override
  State<OriginalImageFocusOwner> createState() =>
      _OriginalImageFocusOwnerState();
}

class _OriginalImageFocusOwnerState extends State<OriginalImageFocusOwner> {
  @override
  void dispose() {
    widget.focus.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
