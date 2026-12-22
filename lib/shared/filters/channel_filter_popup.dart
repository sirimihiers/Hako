import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../design_system/tokens/hako_colors.dart'
    show channelCardBorder, channelCardColor;
import '../../design_system/tokens/hako_motion.dart';

/// 在锚点附近显示频道筛选内容，并返回面板通过 Navigator.pop 传出的值。
Future<T?> showChannelFilterPopup<T>({
  required BuildContext context,
  required BuildContext anchorContext,
  required WidgetBuilder builder,
  double maxWidth = 320,
}) {
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final anchor = anchorContext.findRenderObject()! as RenderBox;
  final anchorRect = MatrixUtils.transformRect(
    anchor.getTransformTo(overlay),
    Offset.zero & anchor.size,
  );
  return navigator.push<T>(
    _ChannelFilterRoute<T>(
      anchorRect: anchorRect,
      anchorContext: anchorContext,
      builder: builder,
      maxWidth: maxWidth,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    ),
  );
}

class _ChannelFilterRoute<T> extends PopupRoute<T> {
  _ChannelFilterRoute(
      {required this.anchorRect,
      required this.anchorContext,
      required this.builder,
      required this.maxWidth,
      required this.reduceMotion});

  final Rect anchorRect;
  final BuildContext anchorContext;
  final WidgetBuilder builder;
  final double maxWidth;
  final bool reduceMotion;

  @override
  bool get barrierDismissible => true;
  @override
  Color get barrierColor => Colors.black.withValues(alpha: 0.12);
  @override
  String? get barrierLabel => '关闭筛选';
  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 230);
  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 200);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    return _AnchorPosition(
      anchorContext: anchorContext,
      initialRect: anchorRect,
      builder: (context, currentAnchor) =>
          LayoutBuilder(builder: (context, constraints) {
        final media = MediaQuery.of(context);
        const margin = 12.0;
        const gap = 6.0;
        final left = media.padding.left + margin;
        final right = constraints.maxWidth - media.padding.right - margin;
        final top = media.padding.top + margin;
        final bottom = constraints.maxHeight -
            math.max(media.padding.bottom, media.viewInsets.bottom) -
            margin;
        final safeBottom = math.max(top, bottom);
        final anchorBottom = currentAnchor.bottom.clamp(top, safeBottom);
        final anchorTop = currentAnchor.top.clamp(top, safeBottom);
        final below = math.max(0.0, safeBottom - anchorBottom - gap);
        final above = math.max(0.0, anchorTop - gap - top);
        final openDown = below >= above;
        final availableHeight = openDown ? below : above;
        final useSafeArea = availableHeight < 160;
        final panelHeight = useSafeArea ? safeBottom - top : availableHeight;
        final width = math.max(0.0, math.min(maxWidth, right - left));
        final x = currentAnchor.left
            .clamp(left, math.max(left, right - width))
            .toDouble();
        final horizontalAnchor = width == 0
            ? 0.0
            : ((currentAnchor.center.dx - x) / width * 2 - 1).clamp(-1.0, 1.0);
        final reducedMotion = media.disableAnimations || reduceMotion;
        final curved = CurvedAnimation(
            parent: animation,
            curve: HakoMotion.enterCurve,
            reverseCurve: HakoMotion.exitCurve);
        final brightness = Theme.of(context).brightness;
        return CustomSingleChildLayout(
          delegate: _PopupLayout(
            x: x,
            edge: useSafeArea
                ? top
                : (openDown ? anchorBottom + gap : anchorTop - gap),
            width: width,
            height: panelHeight,
            openDown: useSafeArea || openDown,
          ),
          child: FadeTransition(
            opacity: reducedMotion ? const AlwaysStoppedAnimation(1) : curved,
            child: ScaleTransition(
              scale: reducedMotion
                  ? const AlwaysStoppedAnimation(1)
                  : Tween<double>(begin: 0.92, end: 1).animate(curved),
              alignment: Alignment(horizontalAnchor, openDown ? -1 : 1),
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.escape): DismissIntent()
                },
                child: Actions(
                  actions: {
                    DismissIntent: CallbackAction<DismissIntent>(onInvoke: (_) {
                      Navigator.of(context).maybePop();
                      return null;
                    })
                  },
                  child: Focus(
                    autofocus: true,
                    child: Semantics(
                      scopesRoute: true,
                      explicitChildNodes: true,
                      label: '筛选',
                      child: Material(
                        color: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side:
                              BorderSide(color: channelCardBorder(brightness)),
                        ),
                        elevation: 12,
                        shadowColor: Colors.black.withValues(alpha: 0.22),
                        clipBehavior: Clip.antiAlias,
                        child: reducedMotion
                            ? Material(
                                color: channelCardColor(brightness),
                                child: builder(context),
                              )
                            : BackdropFilter(
                                filter:
                                    ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                                child: Material(
                                  color: channelCardColor(brightness)
                                      .withValues(alpha: 0.91),
                                  child: builder(context),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class ChannelFilterPanel extends StatelessWidget {
  const ChannelFilterPanel({
    super.key,
    required this.title,
    required this.body,
    required this.footer,
    this.header,
  });

  final String title;
  final Widget body;
  final Widget footer;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 6, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        if (header case final header?) header,
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
            child: body,
          ),
        ),
        Divider(
            height: 1,
            thickness: 0.75,
            color: channelCardBorder(theme.brightness)),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: footer,
        ),
      ],
    );
  }
}

class _AnchorPosition extends StatefulWidget {
  const _AnchorPosition(
      {required this.anchorContext,
      required this.initialRect,
      required this.builder});

  final BuildContext anchorContext;
  final Rect initialRect;
  final Widget Function(BuildContext, Rect) builder;

  @override
  State<_AnchorPosition> createState() => _AnchorPositionState();
}

class _AnchorPositionState extends State<_AnchorPosition>
    with WidgetsBindingObserver {
  late Rect rect = widget.initialRect;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _measureAfterLayout();
  }

  @override
  void didChangeMetrics() => _measureAfterLayout();

  void _measureAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.anchorContext.mounted) return;
      final anchor = widget.anchorContext.findRenderObject();
      final overlay = Navigator.of(context).overlay?.context.findRenderObject();
      if (anchor is! RenderBox || overlay is! RenderBox || !anchor.attached) {
        return;
      }
      final next = MatrixUtils.transformRect(
          anchor.getTransformTo(overlay), Offset.zero & anchor.size);
      if (next != rect) setState(() => rect = next);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _measureAfterLayout();
    return widget.builder(context, rect);
  }
}

class _PopupLayout extends SingleChildLayoutDelegate {
  _PopupLayout(
      {required this.x,
      required this.edge,
      required this.width,
      required this.height,
      required this.openDown});

  final double x;
  final double edge;
  final double width;
  final double height;
  final bool openDown;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: height);

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(x, openDown ? edge : edge - childSize.height);

  @override
  bool shouldRelayout(_PopupLayout oldDelegate) =>
      x != oldDelegate.x ||
      edge != oldDelegate.edge ||
      width != oldDelegate.width ||
      height != oldDelegate.height ||
      openDown != oldDelegate.openDown;
}
