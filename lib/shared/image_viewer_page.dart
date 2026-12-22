import 'dart:async';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'media/image_view_load_issue.dart';
import 'media/media_action_copy.dart';

import 'channel_style.dart';

typedef LoadArtworkGallery = Future<List<ImageProvider<Object>?>?> Function(
  bool retry,
  bool Function() isOpen,
  bool Function(int index) isPageVisible, {
  int? retryPage,
});

/// The feature owns the archive receipt. A full-screen viewer only renders
/// its state, and never infers success from a null reply or a message string.
abstract interface class ImageArchive implements Listenable {
  bool get busy;
  bool get archived;
  Future<String?> submit(BuildContext context);
}

/// 全屏大图预览页：
/// - 黑色沉浸式画布 + `InteractiveViewer`（双指缩放 1.0x~4.5x，双击 2.5x 放大/还原）；
/// - 单击画面切换顶部/底部浮层显隐；
/// - 顶部左上角显眼圆形半透明返回按钮，右上角提供「导出」（以及可选收藏按钮）。
class ChannelImageViewerPage extends StatefulWidget {
  const ChannelImageViewerPage({
    super.key,
    required this.imageProvider,
    this.previewImageProvider,
    this.resolveOriginalOnOpen = false,
    this.resolveOriginal,
    this.loadGallery,
    this.galleryCountHint,
    this.initialIndex = 0,
    this.initialGalleryPages,
    this.title,
    this.authorName,
    this.authorAvatarUrl,
    this.sourceLabel,
    this.onSaveToGallery,
    this.onSavePageToGallery,
    this.onPageChanged,
    this.archive,
  });

  final ImageProvider imageProvider;
  final ImageProvider<Object>? previewImageProvider;
  final bool resolveOriginalOnOpen;
  final Future<ImageProvider<Object>> Function(
    bool retry,
    bool Function() isOpen,
  )? resolveOriginal;

  /// Ordered artwork pages; missing originals occupy their real slot.
  final LoadArtworkGallery? loadGallery;
  final int? galleryCountHint;
  final int initialIndex;
  final List<ImageProvider<Object>?>? initialGalleryPages;
  final String? title;
  final String? authorName;
  final String? authorAvatarUrl;
  final String? sourceLabel;

  /// 点击右上角「导出」时调用；可返回自定义提示文案，返回 null 时显示默认成功提示。
  final Future<String?> Function()? onSaveToGallery;

  /// 多图时按当前页索引触发「导出」；优先于 [onSaveToGallery]。
  final Future<String?> Function(int pageIndex)? onSavePageToGallery;
  final ValueChanged<int>? onPageChanged;

  /// 可选：在全屏页内直接存入 Hako 本地收藏库的回调。
  final ImageArchive? archive;

  @override
  State<ChannelImageViewerPage> createState() => _ChannelImageViewerPageState();
}

class _ViewerKeyIntent extends Intent {
  const _ViewerKeyIntent(this.offset);
  final int offset;
}

class _ChannelImageViewerPageState extends State<ChannelImageViewerPage>
    with TickerProviderStateMixin {
  static const double _minScale = 1.0;
  static const double _maxScale = 4.5;
  static const double _doubleTapScale = 2.5;
  static const double _swipeLockScale = 1.02;
  static const double _swipeCommitFraction = 0.2;
  static const double _swipeFlingVelocity = 700;
  static const double _pullRange = 220;
  static const double _pullDismissDistance = 100;
  static const double _pullDismissVelocity = 700;
  static const SpringDescription _pullSpringDescription = SpringDescription(
    mass: 1.0,
    stiffness: 380,
    damping: 30,
  );

  final TransformationController _transformationController =
      TransformationController();
  late final PageController _pageController;
  late final AnimationController _zoomController;
  late final AnimationController _pullSpring;
  Animation<Matrix4>? _zoomAnimation;

  Offset _doubleTapLocalPosition = Offset.zero;
  bool _showOverlay = true;
  bool _zoomHiddenOverlay = false;
  bool _wasAboveZoomHide = false;
  bool _scaleLocked = false;
  bool _exporting = false;
  late ImageProvider _currentImage;
  Object? _resolutionError;
  bool _resolvingOriginal = false;
  int _imageAttempt = 0;
  final _hasPreview = ValueNotifier(false);
  List<ImageProvider<Object>?>? _artworkPages;
  var _page = 0;
  int? _visibleNeighborPage;
  final Map<int, int> _pageEpoch = <int, int>{};
  final Set<int> _loadedPages = <int>{};
  bool _pageAnimating = false;
  int _pageAnimGeneration = 0;
  var _galleryAttempt = 0;
  var _galleryLoading = false;
  int? _retryingPage;
  var _galleryFailed = false;

  double _pullDy = 0;
  bool _pulling = false;
  bool _pullHapticFired = false;
  double? _swipeStartPixels;
  double _swipeDistance = 0;
  int _swipeBasePage = 0;

  int get _galleryCount => _artworkPages?.length ?? 1;

  bool _isPageVisible(int index) =>
      index == _page || index == _visibleNeighborPage;

  bool get _isTransitioningPage => _swipeStartPixels != null || _pageAnimating;

  Future<void> _loadGallery({required bool retry}) async {
    final loader = widget.loadGallery;
    if (loader == null || _galleryLoading) return;
    final requestedPage = _page;
    if (retry) _loadedPages.remove(requestedPage);
    setState(() {
      _galleryLoading = true;
      _retryingPage = retry ? requestedPage : null;
      _galleryFailed = false;
    });
    List<ImageProvider<Object>?>? result;
    try {
      result = await loader(
        retry,
        () => mounted,
        _isPageVisible,
        retryPage: retry ? requestedPage : null,
      );
      if (retry &&
          mounted &&
          requestedPage > 0 &&
          result != null &&
          requestedPage < result.length) {
        await result[requestedPage]?.evict();
      }
    } catch (_) {
      result = null;
    }
    if (!mounted) return;
    final previousPage = _page;
    setState(() {
      _galleryLoading = false;
      _retryingPage = null;
      _galleryFailed = result == null || result.isEmpty;
      if (!_galleryFailed) {
        _artworkPages = result;
        _page = _page.clamp(0, _galleryCount - 1);
        if (_page != previousPage) {
          _swipeStartPixels = null;
          _pageAnimating = false;
          _pageAnimGeneration++;
        }
        _galleryAttempt++;
      }
    });
    if (!_galleryFailed && _page != previousPage) {
      if (_pageController.hasClients) _pageController.jumpToPage(_page);
      widget.onPageChanged?.call(_page);
    }
  }

  Future<void> _retryGalleryImage() async {
    if (_galleryLoading) return;
    if (widget.loadGallery != null) {
      await _loadGallery(retry: true);
      return;
    }
    final index = _page;
    _loadedPages.remove(index);
    await _artworkPages?[index]?.evict();
    if (mounted && _page == index) setState(() => _galleryAttempt++);
  }

  void _movePage(int offset) {
    final next = _page + offset;
    if (next < 0 || next >= _galleryCount) return;
    _swipeStartPixels = null;
    _commitPage(next, fling: true);
  }

  void _handleTransformationChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    final locked = scale > _swipeLockScale;
    final aboveHide = scale > 1.15;
    var overlay = _showOverlay;
    var zoomHidden = _zoomHiddenOverlay;
    var overlayChanged = false;
    if (aboveHide && !_wasAboveZoomHide && overlay) {
      overlay = false;
      zoomHidden = true;
      overlayChanged = true;
    }
    if (scale <= 1.05 && zoomHidden) {
      overlay = true;
      zoomHidden = false;
      overlayChanged = true;
    }
    _wasAboveZoomHide = aboveHide;
    _zoomHiddenOverlay = zoomHidden;
    final lockedChanged = locked != _scaleLocked;
    if (!lockedChanged && !overlayChanged) return;
    _scaleLocked = locked;
    _showOverlay = overlay;
    if (mounted) setState(() {});
  }

  void _handleSwipeStart(DragStartDetails details) {
    if (_galleryCount <= 1 || !_pageController.hasClients) return;
    _pageAnimGeneration++;
    _pageAnimating = false;
    setState(() {
      _swipeStartPixels = _pageController.position.pixels;
      _swipeDistance = 0;
      _swipeBasePage = _page;
    });
  }

  void _handleSwipeUpdate(DragUpdateDetails details) {
    final start = _swipeStartPixels;
    if (start == null || !_pageController.hasClients) return;
    _swipeDistance += details.primaryDelta ?? 0;
    final position = _pageController.position;
    final width = position.viewportDimension;
    final minPixels = width > 0
        ? ((_swipeBasePage - 1) * width).clamp(0.0, position.maxScrollExtent)
        : 0.0;
    final maxPixels = width > 0
        ? ((_swipeBasePage + 1) * width).clamp(0.0, position.maxScrollExtent)
        : position.maxScrollExtent;
    final next = (start - _swipeDistance).clamp(minPixels, maxPixels);
    if (next != position.pixels) _pageController.jumpTo(next);
  }

  void _handleSwipeEnd(DragEndDetails details) {
    final start = _swipeStartPixels;
    if (start == null || !_pageController.hasClients) {
      _swipeStartPixels = null;
      return;
    }
    _swipeStartPixels = null;
    final velocity = details.primaryVelocity ?? 0;
    final width = _pageController.position.viewportDimension;
    final moved = -_swipeDistance;
    final fraction = width > 0 ? moved / width : 0.0;
    int offset = 0;
    if (velocity <= -_swipeFlingVelocity) {
      offset = 1;
    } else if (velocity >= _swipeFlingVelocity) {
      offset = -1;
    } else if (fraction >= _swipeCommitFraction) {
      offset = 1;
    } else if (fraction <= -_swipeCommitFraction) {
      offset = -1;
    }
    final target = (_swipeBasePage + offset).clamp(0, _galleryCount - 1);
    _commitPage(target, fling: velocity.abs() >= _swipeFlingVelocity);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (_swipeStartPixels != null) _handleSwipeCancel();
    if (_pulling) _handlePullCancel();
  }

  void _handleSwipeCancel() {
    if (_swipeStartPixels == null) return;
    final restorePage = _swipeBasePage.clamp(0, _galleryCount - 1);
    setState(() {
      _swipeStartPixels = null;
      _pageAnimating = false;
    });
    _pageAnimGeneration++;
    if (_pageController.hasClients) {
      _pageController.jumpToPage(restorePage);
    }
  }

  void _commitPage(int target, {required bool fling}) {
    final changed = target != _page;
    final animate = fling &&
        _pageController.hasClients &&
        !MediaQuery.disableAnimationsOf(context);
    final animGen = ++_pageAnimGeneration;
    if (changed) {
      _zoomController.stop();
      _zoomAnimation = null;
      _transformationController.value = Matrix4.identity();
    }
    setState(() {
      if (changed) _page = target;
      _pageAnimating = animate;
    });
    if (changed) {
      widget.onPageChanged?.call(target);
    }
    if (!_pageController.hasClients) return;
    if (animate) {
      unawaited(
        _pageController
            .animateToPage(
          target,
          duration: HakoMotion.standard,
          curve: HakoMotion.enterCurve,
        )
            .whenComplete(() {
          if (!mounted || animGen != _pageAnimGeneration) return;
          if (_pageAnimating) setState(() => _pageAnimating = false);
        }),
      );
    } else {
      _pageController.jumpToPage(target);
    }
  }

  void _handlePullStart(DragStartDetails details) {
    _pullSpring.stop();
    _pulling = true;
    _pullHapticFired = false;
  }

  void _handlePullUpdate(DragUpdateDetails details) {
    if (!_pulling) return;
    final next = (_pullDy + details.delta.dy).clamp(0.0, double.infinity);
    if (next >= _pullDismissDistance && !_pullHapticFired) {
      _pullHapticFired = true;
      HakoMotion.lightImpact();
    } else if (next < _pullDismissDistance) {
      _pullHapticFired = false;
    }
    if (next == _pullDy) return;
    setState(() => _pullDy = next);
  }

  void _handlePullEnd(DragEndDetails details) {
    if (!_pulling) return;
    _pulling = false;
    final velocity = details.primaryVelocity ?? 0;
    if (_pullDy >= _pullDismissDistance || velocity >= _pullDismissVelocity) {
      Navigator.of(context).maybePop();
      return;
    }
    _springPullBack(velocity);
  }

  void _handlePullCancel() {
    if (!_pulling) return;
    _pulling = false;
    _springPullBack(0);
  }

  void _springPullBack(double velocity) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pullSpring.stop();
      if (_pullDy != 0) setState(() => _pullDy = 0);
      return;
    }
    if (_pullDy <= 0 && velocity <= 0) {
      if (_pullDy != 0) setState(() => _pullDy = 0);
      return;
    }
    _pullSpring.stop();
    _pullSpring.animateWith(
      SpringSimulation(_pullSpringDescription, _pullDy, 0, velocity),
    );
  }

  void _onPullSpringTick() {
    final next = _pullSpring.value.clamp(0.0, double.infinity);
    if (next == _pullDy) return;
    if (mounted) setState(() => _pullDy = next);
  }

  void _onPullSpringStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _pullDy != 0) {
      if (mounted) setState(() => _pullDy = 0);
    }
  }

  @override
  void initState() {
    super.initState();
    _currentImage = widget.imageProvider;
    _page = widget.initialIndex < 0 ? 0 : widget.initialIndex;
    final initialPages = widget.initialGalleryPages;
    final hasInitialPages = initialPages != null && initialPages.isNotEmpty;
    if (hasInitialPages) {
      _artworkPages = initialPages;
      _page = _page.clamp(0, initialPages.length - 1);
    } else if (widget.loadGallery == null) {
      _page = 0;
    }
    _pageController = PageController(initialPage: _page)
      ..addListener(_syncVisibleNeighbor);
    _zoomController = AnimationController(
      vsync: this,
      duration: HakoMotion.standard,
    )..addListener(() {
        final anim = _zoomAnimation;
        if (anim != null) {
          _transformationController.value = anim.value;
        }
      });
    _pullSpring = AnimationController.unbounded(vsync: this)
      ..addListener(_onPullSpringTick)
      ..addStatusListener(_onPullSpringStatus);
    _transformationController.addListener(_handleTransformationChanged);
    if (!hasInitialPages && widget.loadGallery != null) {
      unawaited(_loadGallery(retry: false));
    }
    if (widget.resolveOriginalOnOpen && widget.resolveOriginal != null) {
      _resolvingOriginal = true;
      unawaited(_reloadOriginal(retry: false));
    }
  }

  void _syncVisibleNeighbor() {
    if (!_pageController.hasClients) return;
    final current = _pageController.page;
    final int? next;
    if (current == null || (current - _page).abs() <= 0.001) {
      next = null;
    } else {
      final candidate = current > _page ? _page + 1 : _page - 1;
      next = candidate >= 0 && candidate < _galleryCount ? candidate : null;
    }
    if (next == _visibleNeighborPage) return;
    final previous = _visibleNeighborPage;
    if (previous != null &&
        previous != _page &&
        !_loadedPages.contains(previous)) {
      _pageEpoch[previous] = (_pageEpoch[previous] ?? 0) + 1;
    }
    if (mounted) setState(() => _visibleNeighborPage = next);
  }

  @override
  void dispose() {
    _pageController.removeListener(_syncVisibleNeighbor);
    _transformationController.removeListener(_handleTransformationChanged);
    _hasPreview.dispose();
    _zoomController.dispose();
    _pullSpring.dispose();
    _pageController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  void _toggleOverlay() {
    setState(() {
      _showOverlay = !_showOverlay;
      if (_showOverlay) _zoomHiddenOverlay = false;
    });
  }

  void _handleDoubleTapDown(TapDownDetails details) {
    _doubleTapLocalPosition = details.localPosition;
  }

  void _handleDoubleTap() {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final Matrix4 target;
    if (currentScale > 1.05) {
      target = Matrix4.identity();
    } else {
      final pos = _doubleTapLocalPosition;
      final dx = -pos.dx * (_doubleTapScale - 1);
      final dy = -pos.dy * (_doubleTapScale - 1);
      target = Matrix4.identity()
        ..translateByDouble(dx, dy, 0, 1)
        ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1);
    }

    if (MediaQuery.disableAnimationsOf(context)) {
      _zoomController.stop();
      _zoomAnimation = null;
      _transformationController.value = target;
      return;
    }
    _zoomAnimation = Matrix4Tween(
      begin: _transformationController.value,
      end: target,
    ).animate(
      CurvedAnimation(parent: _zoomController, curve: Curves.easeOutCubic),
    );
    _zoomController.forward(from: 0);
  }

  void _showMessage(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _handleSaveToGallery() async {
    if (_isTransitioningPage) return;
    final pageCallback = widget.onSavePageToGallery;
    final callback = widget.onSaveToGallery;
    if ((pageCallback == null && callback == null) || _exporting) return;
    if (_page > 0 && (pageCallback == null || _artworkPages?[_page] == null)) {
      _showMessage('这张原图暂不可用，请先重试。');
      return;
    }
    setState(() => _exporting = true);
    try {
      final msg =
          pageCallback != null ? await pageCallback(_page) : await callback!();
      if (!mounted) return;
      _showMessage((msg != null && msg.trim().isNotEmpty) ? msg : '已导出。');
    } catch (error) {
      if (!mounted) return;
      _showMessage(MediaActionCopy.exportFailure(error));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _handleSaveToArchive() async {
    if (_isTransitioningPage) return;
    final archive = widget.archive;
    if (archive == null || archive.busy || archive.archived) return;
    try {
      final message = await archive.submit(context);
      if (mounted && message != null) _showMessage(message);
    } catch (_) {
      if (mounted) _showMessage('收藏失败，请重试。');
    }
  }

  Future<void> _reloadOriginal({required bool retry}) async {
    final resolver = widget.resolveOriginal;
    if (retry && _resolvingOriginal) return;
    if (retry) {
      setState(() {
        _resolvingOriginal = true;
        _resolutionError = null;
      });
    }
    try {
      final provider = resolver == null
          ? _currentImage
          : await resolver(retry, () => mounted);
      if (!mounted) return;
      if (retry) await provider.evict();
      if (!mounted) return;
      setState(() {
        _currentImage = provider;
        _imageAttempt++;
        _resolvingOriginal = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _resolutionError = error;
        _resolvingOriginal = false;
      });
    }
  }

  String _originalIssue(Object error) => switch (error) {
        ImageViewLoadIssue.originalUnavailable => '暂未获取到原图地址',
        ImageViewLoadIssue.tooLarge => '原图超过加载大小上限',
        TimeoutException() => '原图请求超时',
        NetworkImageLoadException(:final statusCode)
            when statusCode == 401 || statusCode == 403 =>
          '原图访问被拒绝（HTTP $statusCode）',
        NetworkImageLoadException(:final statusCode) =>
          '原图请求失败（HTTP $statusCode）',
        _ => '原图加载失败',
      };

  // Keep status and retry controls outside the transformed canvas. Zooming a
  // preview while waiting for the first frame must not move its retry target.
  Widget _surface(
    int pageIndex, {
    Widget? original,
    bool sync = false,
    Object? error,
  }) {
    final preview = pageIndex == 0 ? widget.previewImageProvider : null;
    final ready = original != null;
    final instant = sync || MediaQuery.disableAnimationsOf(context);
    final Widget media;
    if (preview == null || (ready && instant)) {
      media = original ?? const SizedBox.expand();
    } else {
      // Opacity applies to the single original decode, never to a second
      // Image(original). Remove the preview after the 200 ms handoff.
      media = TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: ready ? 1 : 0),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        builder: (context, opacity, child) => Stack(
          fit: StackFit.expand,
          children: [
            if (opacity < 1)
              Image(
                image: preview,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                frameBuilder: (context, child, frame, sync) {
                  _reportPreview(pageIndex, sync || frame != null);
                  return child;
                },
                errorBuilder: (_, __, ___) {
                  _reportPreview(pageIndex, false);
                  return const SizedBox.shrink();
                },
              ),
            if (child != null) Opacity(opacity: opacity, child: child),
          ],
        ),
        child: ready ? ColoredBox(color: Colors.black, child: original) : null,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleOverlay,
          onDoubleTapDown: _handleDoubleTapDown,
          onDoubleTap: _handleDoubleTap,
          child: InteractiveViewer(
            transformationController: _transformationController,
            minScale: _minScale,
            maxScale: _maxScale,
            panEnabled: _scaleLocked,
            scaleEnabled: true,
            child: media,
          ),
        ),
        if (!ready)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 64, left: 12, right: 12),
                child: error == null
                    ? _DelayedOriginalStatus(
                        key: ValueKey(
                          (pageIndex, _imageAttempt, _galleryAttempt),
                        ),
                        child: _statusPanel(pageIndex: pageIndex),
                      )
                    : _statusPanel(pageIndex: pageIndex, error: error),
              ),
            ),
          ),
      ],
    );
  }

  void _reportPreview(int pageIndex, bool available) {
    if (pageIndex != 0 || _hasPreview.value == available) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _page == 0) _hasPreview.value = available;
    });
  }

  Widget _statusPanel({required int pageIndex, Object? error}) {
    final gallery = pageIndex != 0;
    final status = error == null
        ? '正在获取原图…'
        : gallery
            ? '这张原图暂时无法加载'
            : _originalIssue(error);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xD9000000),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder(
              valueListenable: _hasPreview,
              builder: (context, visible, _) => Text(
                visible && !gallery ? '$status · 预览' : status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
            if (error != null &&
                (!gallery ||
                    widget.loadGallery != null ||
                    _artworkPages?[pageIndex] != null))
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: HakoColors.accentLight,
                ),
                onPressed: () => gallery
                    ? _retryGalleryImage()
                    : _reloadOriginal(retry: true),
                child: const Text('重试原图'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pageSurface(int index) {
    if (!_isPageVisible(index)) {
      return const SizedBox.expand();
    }
    final gallery = index != 0;
    if (gallery
        ? (_galleryLoading && (_retryingPage ?? _page) == index)
        : _resolvingOriginal) {
      return _surface(index);
    }
    if (!gallery && _resolutionError != null) {
      return _surface(index, error: _resolutionError);
    }
    final image = gallery ? (_artworkPages?[index]) : _currentImage;
    if (image == null) {
      return _surface(index, error: ImageViewLoadIssue.originalUnavailable);
    }
    // FeedOriginalImage has no chunk events. A decoded frame, not network
    // progress or a resolved URL, is the only safe handoff signal.
    return Image(
      key: ValueKey(
        (index, gallery ? _galleryAttempt : _imageAttempt, _pageEpoch[index] ?? 0),
      ),
      image: image,
      fit: BoxFit.contain,
      frameBuilder: (context, child, frame, sync) {
        final ready = frame != null || sync;
        if (ready) _loadedPages.add(index);
        return _surface(
          index,
          original: ready ? child : null,
          sync: sync,
        );
      },
      errorBuilder: (_, error, ___) => _surface(index, error: error),
    );
  }

  bool get _hasMeta =>
      (widget.authorName != null && widget.authorName!.trim().isNotEmpty) ||
      (widget.title != null && widget.title!.trim().isNotEmpty) ||
      (widget.sourceLabel != null && widget.sourceLabel!.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final hudDuration = HakoMotion.resolve(context, HakoMotion.hud);
    final pullProgress = (_pullDy / _pullRange).clamp(0.0, 1.0);
    final content = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerCancel: _handlePointerCancel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: _scaleLocked ? null : _handlePullStart,
        onVerticalDragUpdate: _scaleLocked ? null : _handlePullUpdate,
        onVerticalDragEnd: _scaleLocked ? null : _handlePullEnd,
        onVerticalDragCancel: _scaleLocked ? null : _handlePullCancel,
        onHorizontalDragStart: _scaleLocked ? null : _handleSwipeStart,
        onHorizontalDragUpdate: _scaleLocked ? null : _handleSwipeUpdate,
        onHorizontalDragEnd: _scaleLocked ? null : _handleSwipeEnd,
        onHorizontalDragCancel: _scaleLocked ? null : _handleSwipeCancel,
        child: PageView.builder(
          controller: _pageController,
          // The outer recognizer drives paging so a short drag commits at once;
          // zooming above 1.02 locks horizontal paging completely.
          physics: const NeverScrollableScrollPhysics(),
          pageSnapping: false,
          allowImplicitScrolling: false,
          itemCount: _galleryCount,
          itemBuilder: (context, index) => KeyedSubtree(
            key: ValueKey(index),
            child: _pageSurface(index),
          ),
        ),
      ),
    );
    final viewer = Opacity(
      opacity: (1.0 - pullProgress).clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, _pullDy),
        child: Transform.scale(
          scale: 1.0 - 0.14 * pullProgress,
          child: content,
        ),
      ),
    );
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.escape): _ViewerKeyIntent(0),
        SingleActivator(LogicalKeyboardKey.arrowLeft): _ViewerKeyIntent(-1),
        SingleActivator(LogicalKeyboardKey.arrowRight): _ViewerKeyIntent(1),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _ViewerKeyIntent:
              CallbackAction<_ViewerKeyIntent>(onInvoke: (intent) {
            if (intent.offset == 0) {
              Navigator.of(context).maybePop();
            } else {
              _movePage(intent.offset);
            }
            return null;
          }),
        },
        child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                fit: StackFit.expand,
                children: [
                  viewer,
                  if (MediaQuery.sizeOf(context).width >= 768 &&
                      _galleryCount > 1) ...[
                    if (_page > 0)
                      Positioned(
                          left: 8,
                          top: 0,
                          bottom: 0,
                          child: Center(
                              child: _ViewerCircleButton(
                                  tooltip: '上一张',
                                  size: 44,
                                  icon: Icons.chevron_left,
                                  onPressed: () => _movePage(-1)))),
                    if (_page + 1 < _galleryCount)
                      Positioned(
                          right: 8,
                          top: 0,
                          bottom: 0,
                          child: Center(
                              child: _ViewerCircleButton(
                                  tooltip: '下一张',
                                  size: 44,
                                  icon: Icons.chevron_right,
                                  onPressed: () => _movePage(1)))),
                  ],
                  // 顶部操作浮层
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: IgnorePointer(
                      ignoring: !_showOverlay,
                      child: AnimatedSlide(
                        offset:
                            _showOverlay ? Offset.zero : const Offset(0, -0.18),
                        duration: hudDuration,
                        curve: _showOverlay
                            ? HakoMotion.enterCurve
                            : HakoMotion.exitCurve,
                        child: AnimatedOpacity(
                          opacity: _showOverlay ? 1.0 : 0.0,
                          duration: hudDuration,
                          curve: _showOverlay
                              ? HakoMotion.enterCurve
                              : HakoMotion.exitCurve,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0xCC000000),
                                  Color(0x66000000),
                                  Color(0x00000000),
                                ],
                              ),
                            ),
                            child: SafeArea(
                              bottom: false,
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 10, 14, 16),
                                child: Row(
                                  children: [
                                    _ViewerCircleButton(
                                      tooltip: '返回',
                                      icon: Icons.arrow_back_rounded,
                                      onPressed: () =>
                                          Navigator.of(context).pop(),
                                    ),
                                    if (widget.loadGallery != null ||
                                        _galleryCount > 1)
                                      const Spacer(),
                                    if (_galleryCount > 1)
                                      Semantics(
                                        liveRegion: true,
                                        label:
                                            '第 ${_page + 1} 张，共 $_galleryCount 张',
                                        excludeSemantics: true,
                                        onIncrease: _page + 1 == _galleryCount
                                            ? null
                                            : () => _movePage(1),
                                        onDecrease: _page == 0
                                            ? null
                                            : () => _movePage(-1),
                                        child: Text(
                                          '${_page + 1}/$_galleryCount',
                                          style: const TextStyle(
                                              color: Colors.white),
                                        ),
                                      ),
                                    if (_galleryFailed &&
                                        (widget.galleryCountHint ?? 0) > 1)
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          foregroundColor:
                                              HakoColors.accentLight,
                                          backgroundColor: Colors.black
                                              .withValues(alpha: 0.78),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          shape: const StadiumBorder(),
                                        ),
                                        onPressed: () =>
                                            _loadGallery(retry: true),
                                        child: const Text('重试组图'),
                                      ),
                                    const Spacer(),
                                    if (widget.archive != null) ...[
                                      ListenableBuilder(
                                        listenable: widget.archive!,
                                        builder: (context, _) {
                                          final archive = widget.archive!;
                                          return _ViewerPillAction(
                                            label: archive.busy
                                                ? MediaActionCopy.collecting
                                                : archive.archived
                                                    ? MediaActionCopy.collected
                                                    : '收藏',
                                            icon: archive.archived
                                                ? Icons.check_rounded
                                                : Icons.bookmark_add_outlined,
                                            loading: archive.busy,
                                            accent: archive.archived,
                                            onPressed: archive.busy ||
                                                    archive.archived ||
                                                    _isTransitioningPage
                                                ? null
                                                : _handleSaveToArchive,
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    if (widget.onSavePageToGallery != null ||
                                        (_page == 0 &&
                                            widget.onSaveToGallery != null))
                                      _ViewerPillAction(
                                        label: _exporting
                                            ? '导出中…'
                                            : MediaActionCopy.exportLabel(
                                                context),
                                        icon: Icons.download_rounded,
                                        loading: _exporting,
                                        accent: true,
                                        onPressed:
                                            _exporting || _isTransitioningPage
                                                ? null
                                                : _handleSaveToGallery,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 底部信息浮层
                  if (_hasMeta)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        ignoring: !_showOverlay,
                        child: AnimatedSlide(
                          offset: _showOverlay
                              ? Offset.zero
                              : const Offset(0, 0.18),
                          duration: hudDuration,
                          curve: _showOverlay
                              ? HakoMotion.enterCurve
                              : HakoMotion.exitCurve,
                          child: AnimatedOpacity(
                            opacity: _showOverlay ? 1.0 : 0.0,
                            duration: hudDuration,
                            curve: _showOverlay
                                ? HakoMotion.enterCurve
                                : HakoMotion.exitCurve,
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Color(0xD9000000),
                                    Color(0x73000000),
                                    Color(0x00000000),
                                  ],
                                ),
                              ),
                              child: SafeArea(
                                top: false,
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(18, 22, 18, 16),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if ((widget.authorName
                                                  ?.trim()
                                                  .isNotEmpty ??
                                              false) ||
                                          (widget.sourceLabel
                                                  ?.trim()
                                                  .isNotEmpty ??
                                              false))
                                        Row(
                                          children: [
                                            if (widget.authorName
                                                    ?.trim()
                                                    .isNotEmpty ??
                                                false) ...[
                                              if (widget.authorAvatarUrl
                                                      ?.trim()
                                                      .isNotEmpty ==
                                                  true)
                                                ChannelAvatar.byline(
                                                  url: widget.authorAvatarUrl!,
                                                  size: 26,
                                                  gap: 8,
                                                  bordered: true,
                                                ),
                                              Expanded(
                                                flex: 2,
                                                child: Text(
                                                  widget.authorName!,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            if (widget.sourceLabel
                                                    ?.trim()
                                                    .isNotEmpty ==
                                                true)
                                              Flexible(
                                                child: Text(
                                                  '// ${widget.sourceLabel}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: channelMono(
                                                    context,
                                                    size: 11,
                                                    color: Colors.white
                                                        .withValues(
                                                            alpha: 0.72),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      if (widget.title != null &&
                                          widget.title!.trim().isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          widget.title!,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.90),
                                            fontSize: 13,
                                            height: 1.35,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 6),
                                      Text(
                                        '双击缩放 · 单击切换界面',
                                        style: channelMono(
                                          context,
                                          size: 10,
                                          color: Colors.white
                                              .withValues(alpha: 0.56),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            )),
      ),
    );
  }
}

/// A short cache hit must not flash a loading label. No repeating ticker.
class _DelayedOriginalStatus extends StatefulWidget {
  const _DelayedOriginalStatus({super.key, required this.child});
  final Widget child;

  @override
  State<_DelayedOriginalStatus> createState() => _DelayedOriginalStatusState();
}

class _DelayedOriginalStatusState extends State<_DelayedOriginalStatus> {
  bool _show = false;
  bool _visible = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _show = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _visible = true);
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: HakoMotion.resolve(context, const Duration(milliseconds: 150)),
      curve: HakoMotion.enterCurve,
      child: widget.child,
    );
  }
}

class _ViewerCircleButton extends StatelessWidget {
  const _ViewerCircleButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.size = 44,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.56),
        shape: CircleBorder(
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.24),
            width: 0.9,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

class _ViewerPillAction extends StatelessWidget {
  const _ViewerPillAction({
    required this.label,
    required this.icon,
    required this.loading,
    required this.onPressed,
    this.accent = false,
  });

  final String label;
  final IconData icon;
  final bool loading;
  final bool accent;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final foreground =
        accent ? channelBackground(Brightness.dark) : Colors.white;
    final background = accent
        ? channelAccent.withValues(alpha: 0.88)
        : Colors.black.withValues(alpha: 0.56);
    final borderColor = accent
        ? Colors.white.withValues(alpha: 0.34)
        : Colors.white.withValues(alpha: 0.24);

    return Material(
      color: background,
      shape: StadiumBorder(side: BorderSide(color: borderColor, width: 0.9)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator.adaptive(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(foreground),
                  ),
                )
              else
                Icon(icon, color: foreground, size: 17),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
