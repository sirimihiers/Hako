import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_motion.dart';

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
      barrierColor: Colors.transparent,
      transitionDuration: HakoMotion.resolve(context, HakoMotion.standard),
      reverseTransitionDuration: HakoMotion.resolve(
        context,
        const Duration(milliseconds: 190),
      ),
      pageBuilder: (context, _, __) => themes.wrap(
        _DragDetailPanel(
          color: color,
          shape: shape,
          barrier: barrier,
          constraints: MediaQuery.sizeOf(context).width >= 720
              ? const BoxConstraints(maxWidth: 860)
              : Theme.of(context).bottomSheetTheme.constraints ??
                  const BoxConstraints(maxWidth: 640),
          builder: builder,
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
    required this.barrier,
    required this.constraints,
    required this.builder,
  });

  final Color color;
  final ShapeBorder shape;
  final Color barrier;
  final BoxConstraints constraints;
  final Widget Function(BuildContext, Widget Function(Widget)) builder;

  @override
  State<_DragDetailPanel> createState() => _DragDetailPanelState();
}

class _DragDetailPanelState extends State<_DragDetailPanel>
    with SingleTickerProviderStateMixin {
  static const double _dismissOffset = 90.0;
  static const double _progressRange = 220.0;
  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 360,
    damping: 28,
  );

  final _offset = ValueNotifier<double>(0);
  late final AnimationController _settle;
  bool _hapticFired = false;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController.unbounded(vsync: this)
      ..addListener(_onSpringTick)
      ..addStatusListener(_onSpringStatus);
  }

  void _onSpringTick() {
    final next = _settle.value.clamp(0.0, double.infinity);
    if (next == _offset.value) return;
    _offset.value = next;
  }

  void _onSpringStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _offset.value != 0) {
      _offset.value = 0;
    }
  }

  void _springBack(double velocity) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _settle.stop();
      _offset.value = 0;
      return;
    }
    if (_offset.value <= 0 && velocity <= 0) {
      if (_offset.value != 0) _offset.value = 0;
      return;
    }
    _settle.stop();
    _settle.animateWith(
      SpringSimulation(_spring, _offset.value, 0, velocity),
    );
  }

  Widget _dragHandle(Widget handle) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (_) {
          _settle.stop();
          _hapticFired = false;
        },
        onVerticalDragUpdate: (details) {
          final next =
              (_offset.value + details.delta.dy).clamp(0.0, double.infinity);
          if (next > _dismissOffset && !_hapticFired) {
            _hapticFired = true;
            HakoMotion.lightImpact();
          } else if (next <= _dismissOffset) {
            _hapticFired = false;
          }
          _offset.value = next;
        },
        onVerticalDragCancel: () => _springBack(0),
        onVerticalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (_offset.value > _dismissOffset ||
              (_offset.value > 8 && velocity > 650)) {
            Navigator.of(context).pop();
          } else {
            _springBack(velocity);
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
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<double>(
      valueListenable: _offset,
      builder: (context, offset, child) {
        final progress = (offset / _progressRange).clamp(0.0, 1.0);
        final barrierAlpha = widget.barrier.a * (1 - 0.65 * progress);
        final scale = reduce ? 1.0 : 1.0 - 0.03 * progress;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: ColoredBox(
                  key: const ValueKey('channel-motion-barrier'),
                  color: widget.barrier.withValues(alpha: barrierAlpha),
                ),
              ),
            ),
            SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: widget.constraints,
                  child: Transform.translate(
                    offset: Offset(0, offset),
                    child: Transform.scale(
                      scale: scale,
                      alignment: Alignment.bottomCenter,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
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
