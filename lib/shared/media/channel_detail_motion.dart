import 'package:material_ui/material_ui.dart';

/// Keep the live decoder/listener on each side while the cached frame flies.
Widget retainChannelHeroFrame(
  BuildContext context,
  Size size,
  Widget child,
) =>
    SizedBox.fromSize(size: size, child: Offstage(child: child));

/// A transparent page route is needed for Flutter's shared-element animation.
/// Its panel has the same bounds and appearance as the regular detail sheet.
Future<void> showChannelImageMotionSheet(
  BuildContext context, {
  required Color color,
  required Color barrier,
  required ShapeBorder shape,
  required Widget Function(
    BuildContext context,
    Widget Function(Widget handle) wrapHandle,
  ) builder,
}) {
  final navigator = Navigator.of(context);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: barrier,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 190),
      pageBuilder: (context, _, __) => themes.wrap(
        SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: MediaQuery.sizeOf(context).width >= 720
                  ? const BoxConstraints(maxWidth: 860)
                  : Theme.of(context).bottomSheetTheme.constraints ??
                      const BoxConstraints(maxWidth: 640),
              child: _DragDetailPanel(
                color: color,
                shape: shape,
                builder: builder,
              ),
            ),
          ),
        ),
      ),
      transitionsBuilder: (_, animation, __, child) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final opacity = Curves.easeOut.transform(
            ((animation.value - 0.10) / 0.50).clamp(0.0, 1.0),
          );
          if (opacity >= 1) return child!;
          return Opacity(opacity: opacity, child: child);
        },
      ),
    ),
  );
}

/// Only the handle owns vertical drag. The detail body remains a scroll view,
/// including when a portrait original is taller than the screen.
class _DragDetailPanel extends StatefulWidget {
  const _DragDetailPanel({
    required this.color,
    required this.shape,
    required this.builder,
  });

  final Color color;
  final ShapeBorder shape;
  final Widget Function(BuildContext, Widget Function(Widget)) builder;

  @override
  State<_DragDetailPanel> createState() => _DragDetailPanelState();
}

class _DragDetailPanelState extends State<_DragDetailPanel>
    with SingleTickerProviderStateMixin {
  final _offset = ValueNotifier<double>(0);
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  )..addListener(() {
      _offset.value =
          _releasedOffset * (1 - Curves.easeOutCubic.transform(_settle.value));
    });
  double _releasedOffset = 0;

  void _restore() {
    if (_offset.value == 0) return;
    _releasedOffset = _offset.value;
    _settle.forward(from: 0);
  }

  Widget _dragHandle(Widget handle) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) => _settle.stop(),
        onVerticalDragUpdate: (details) {
          _offset.value =
              (_offset.value + details.delta.dy).clamp(0.0, double.infinity);
        },
        onVerticalDragCancel: _restore,
        onVerticalDragEnd: (details) {
          if (_offset.value > 90 ||
              (_offset.value > 8 && (details.primaryVelocity ?? 0) > 650)) {
            Navigator.of(context).pop();
          } else {
            _restore();
          }
        },
        child: handle,
      );

  @override
  void dispose() {
    _settle.dispose();
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: _offset,
        builder: (context, offset, child) =>
            Transform.translate(offset: Offset(0, offset), child: child),
        child: RepaintBoundary(
          child: Material(
            color: widget.color,
            shape: widget.shape,
            clipBehavior: Clip.antiAlias,
            child: Builder(
              builder: (context) => widget.builder(context, _dragHandle),
            ),
          ),
        ),
      );
}

/// Paint a cache-only frame during the shared transition. A URL lookup or an
/// original decode may start on the first frame after the route has landed,
/// but not if the sheet was dismissed while still entering.
class AfterChannelImageMotion extends StatefulWidget {
  const AfterChannelImageMotion({
    super.key,
    required this.cachedPreview,
    required this.loadOriginal,
  });

  final Widget cachedPreview;
  final Widget Function() loadOriginal;

  @override
  State<AfterChannelImageMotion> createState() =>
      _AfterChannelImageMotionState();
}

class _AfterChannelImageMotionState extends State<AfterChannelImageMotion> {
  ModalRoute<dynamic>? _route;
  Animation<double>? _animation;
  Widget? _original;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final next = _route?.animation;
    if (identical(_animation, next) && next != null) return;
    _animation?.removeStatusListener(_statusChanged);
    _animation = next;
    if (_original != null) return;
    // Hero briefly marks the destination offstage with animation value 1
    // while measuring the end rectangle. That is not the visible landing.
    if (next == null || (next.isCompleted && _route?.offstage != true)) {
      _original = widget.loadOriginal();
    } else {
      next.addStatusListener(_statusChanged);
    }
  }

  void _statusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || _original != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _route?.offstage == true ||
          _animation?.isCompleted != true ||
          _original != null) {
        return;
      }
      setState(() => _original = widget.loadOriginal());
    });
  }

  @override
  void dispose() {
    _animation?.removeStatusListener(_statusChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _original ?? widget.cachedPreview;
}
