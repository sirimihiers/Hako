import 'dart:ui' show ImageFilter;

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart'
    show channelBackground, channelCardBorder;
import '../../design_system/tokens/hako_interaction.dart';

/// 顶栏是否用 iOS 26 的液态玻璃样式：只有 iOS 26 及以上。
/// 其他平台和旧系统使用与频道内容页一致的冷灰顶栏。
bool get useGlassTopBar => PlatformVersion.isIOS26OrLater;

/// 保留旧入口给有自定义标题控件（如网址编辑器）的页面。
enum ChannelBarLevel { standard, primary, secondary }

/// 从 Scaffold 的 body 内读取。玻璃页的 padding 已包含顶栏，其他页已避让。
double channelTopInset(BuildContext context) =>
    MediaQuery.paddingOf(context).top;

/// 页面顶栏。iOS 26 及以上背景透明，页面内容滚到原生玻璃层下面；
/// 其他平台（含 Android / 桌面）的一、二级频道页使用全宽毛玻璃顶栏并让内容滚动到下方，
/// [ChannelBarLevel.standard] 则保留不透明频道冷灰底色与底部极细线框。
AppBar glassAwareAppBar(
  BuildContext context, {
  Widget? title,
  List<Widget>? actions,
  double? titleSpacing,
  VoidCallback? onDoubleTap,
  ChannelBarLevel level = ChannelBarLevel.standard,
}) {
  final glass = useGlassTopBar;
  final frosted = !glass && level != ChannelBarLevel.standard;
  final back = frosted &&
      level == ChannelBarLevel.secondary &&
      (ModalRoute.of(context)?.impliesAppBarDismissal ?? false);
  final theme = Theme.of(context);
  final brightness = theme.brightness;
  final foregroundColor = theme.colorScheme.onSurface;
  final overlayStyle = brightness == Brightness.dark
      ? SystemUiOverlayStyle.light
      : SystemUiOverlayStyle.dark;
  final toolbarHeight =
      glass ? 44.0 : AppBarTheme.of(context).toolbarHeight ?? kToolbarHeight;
  final doubleTapArea = onDoubleTap == null
      ? null
      : Align(
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onDoubleTap: onDoubleTap,
            child: SizedBox(width: double.infinity, height: toolbarHeight),
          ),
        );
  Widget? flexibleSpace = doubleTapArea;
  if (frosted) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final tint = reduce
        ? channelBackground(brightness)
        : channelBackground(brightness).withValues(
            alpha: brightness == Brightness.dark ? 0.78 : 0.74,
          );
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: tint,
        border: Border(
          bottom: BorderSide(
            color: channelCardBorder(brightness),
            width: 0.75,
          ),
        ),
      ),
      child: doubleTapArea ?? const SizedBox.expand(),
    );
    flexibleSpace = ClipRect(
      child: reduce
          ? surface
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: surface,
            ),
    );
  }
  return AppBar(
    leading: back
        ? const Center(
            child: SizedBox.square(
              dimension: HakoInteraction.minTapTarget,
              child: BackButton(),
            ),
          )
        : null,
    title: title == null || onDoubleTap == null
        ? title
        : Semantics(
            customSemanticsActions: {
              const CustomSemanticsAction(label: '回到顶部'): onDoubleTap,
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onDoubleTap: onDoubleTap,
              child: title,
            ),
          ),
    // Behind the toolbar so enabled or disabled action widgets keep their own
    // hit areas. Do not handle gestures in the system status bar.
    flexibleSpace: flexibleSpace,
    titleSpacing: titleSpacing ?? (frosted ? (back ? 4 : 16) : null),
    centerTitle: glass ? true : (frosted ? false : null),
    actionsPadding: frosted ? EdgeInsets.zero : null,
    actions: frosted && actions != null && actions.isNotEmpty
        ? [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              // 即便某一项禁用，点按也不能穿透到下层的双击回顶手势。
              child: Listener(
                behavior: HitTestBehavior.opaque,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            ),
          ]
        : actions,
    // 按 iOS 26 系统导航栏的尺寸：栏高 44pt，标题 17pt 半粗体。
    // 非玻璃平台使用利落粗体标题，并清除 MD3 紫色 tint 与阴影。
    toolbarHeight: glass ? 44 : null,
    titleTextStyle: glass
        ? theme.textTheme.titleLarge?.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: foregroundColor,
          )
        : (theme.textTheme.titleLarge ?? const TextStyle()).copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: foregroundColor,
          ),
    foregroundColor: glass ? null : foregroundColor,
    iconTheme: glass ? null : IconThemeData(color: foregroundColor),
    actionsIconTheme: glass ? null : IconThemeData(color: foregroundColor),
    backgroundColor:
        glass || frosted ? Colors.transparent : channelBackground(brightness),
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    shape: glass || frosted
        ? null
        : Border(
            bottom: BorderSide(
              color: channelCardBorder(brightness),
              width: 0.75,
            ),
          ),
    // 背景透明或冷灰时按主题明暗指定状态栏文字颜色，保证浅色/深色模式下均清晰可读。
    systemOverlayStyle: overlayStyle,
  );
}

/// 顶栏右侧的图标按钮。iOS 26 及以上是原生玻璃圆按钮，其余是普通的 [IconButton]。
///
/// [onPressed] 为空时按钮是禁用状态。
class TopBarAction extends StatelessWidget {
  const TopBarAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.symbol,
    required this.onPressed,
  });

  final String tooltip;

  /// 旧样式用的图标。
  final IconData icon;

  /// 玻璃样式用的 SF Symbol 名称。
  final String symbol;

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (!useGlassTopBar) {
      return IconButton(
        constraints: const BoxConstraints(
          minHeight: HakoInteraction.minTapTarget,
          minWidth: HakoInteraction.minTapTarget,
        ),
        visualDensity: VisualDensity.standard,
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
      );
    }
    // 玻璃圆按钮 44pt，离屏幕边缘 16pt，图标 17pt：都是在 iOS 27 模拟器里
    // 量系统导航栏得到的。包默认的图标是 24pt，比系统的大一圈。
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: SizedBox.square(
        dimension: 44,
        child: CNButton.icon(
          icon: CNSymbol(symbol, size: 17),
          enabled: onPressed != null,
          onPressed: onPressed,
          semanticLabel: tooltip,
        ),
      ),
    );
  }
}

/// 顶栏右侧并排的几个图标按钮。iOS 26 及以上，原生导航栏里相邻的按钮合成
/// 一个平滑的液态玻璃胶囊；其余是并排的普通 [IconButton]。
///
/// 玻璃按钮是原生视图，没有各自的无障碍标签；[TopBarAction.tooltip] 只在旧样式里有用。
class TopBarActionGroup extends StatelessWidget {
  const TopBarActionGroup({super.key, required this.actions});

  /// 玻璃样式只取每个按钮的符号、回调和启用状态；旧样式直接并排放这些按钮。
  final List<TopBarAction> actions;

  @override
  Widget build(BuildContext context) {
    if (!useGlassTopBar) {
      return Row(mainAxisSize: MainAxisSize.min, children: actions);
    }
    if (actions.length == 1) {
      return actions.first;
    }
    // 使用与单个按钮一致的 17pt SF Symbol，并配置统一 glassEffectUnionId 让 iOS 26
    // 原生将多个按钮融合成平滑无收腰的一体玻璃胶囊；每个按钮按 46pt 预留宽度避免裁切。
    const spacing = 2.0;
    const perButtonWidth = 46.0;
    final width =
        actions.length * perButtonWidth + (actions.length - 1) * spacing;
    return Padding(
      padding: const EdgeInsets.only(right: 16),
      child: SizedBox(
        width: width,
        height: 44,
        // 包的按钮组比按钮高 3pt（给角标留的），按钮在下面 44pt 里，向上多出的 3pt 不裁掉。
        child: OverflowBox(
          alignment: Alignment.bottomCenter,
          minHeight: 47,
          maxHeight: 47,
          child: CNGlassButtonGroup(
            spacing: spacing,
            buttons: [
              for (var i = 0; i < actions.length; i++)
                CNButtonData.icon(
                  icon: CNSymbol(actions[i].symbol, size: 17),
                  enabled: actions[i].onPressed != null,
                  onPressed: actions[i].onPressed,
                  config: CNButtonDataConfig(
                    minHeight: 44,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 8,
                    ),
                    glassEffectUnionId: 'top_bar_action_group',
                    glassEffectId: 'top_bar_action_$i',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 大标题区的高度。系统导航栏在大标题展开时比收起时多出的就是这一段。
const double largeTitleHeight = 52;

/// 在滚动视图挂上、摘下时也通知监听者的滚动控制器。
///
/// 普通的 [ScrollController] 只在滚动时通知。顶栏标题要知道页面里现在有没有
/// 滚动视图（加载中、空状态时没有，也就没有大标题），所以挂上和摘下也要通知。
/// 挂上、摘下发生在构建过程中，不能马上通知，所以推迟到这一帧之后。
class NotifyingScrollController extends ScrollController {
  bool _disposed = false;

  void _notifyAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    _notifyAfterFrame();
  }

  @override
  void detach(ScrollPosition position) {
    super.detach(position);
    _notifyAfterFrame();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 计算大标题收起进度（0 = 完全展开在左侧，1 = 完全收起到顶栏正中）。
/// 页面还没有滚动视图（加载中、空状态）时算作已收起（1）。
double titleCollapseProgress(ScrollController controller) {
  if (!controller.hasClients) return 1;
  return (controller.offset / largeTitleHeight).clamp(0.0, 1.0);
}

/// 大标题淡出并向中上方微缩过渡的进度（在滚动前 20%~72% 区间内平滑完成）。
double largeTitleFadeOutProgress(double collapse) {
  final raw = ((collapse - 0.20) / 0.52).clamp(0.0, 1.0);
  return Curves.easeOutCubic.transform(raw);
}

/// 顶栏居中标题从左下方平滑滑入并缩放落位的进度（在滚动 35%~100% 区间内平滑完成）。
double inlineTitleEnterProgress(double collapse) {
  final raw = ((collapse - 0.35) / 0.65).clamp(0.0, 1.0);
  return Curves.easeOutCubic.transform(raw);
}

/// 减弱动效时大标题隐藏与小标题显示的统一临界点，避免滚动途中出现双标题同时消失的空窗。
const double _reducedMotionTitleSwapThreshold = 0.25;

/// 系统给滚动内容留的顶部空间，比导航栏本身再多出的一段（模拟器里量的）。
const double _barExtra = 10;

/// 一级页面的大标题：左对齐 34pt 粗体，放在滚动视图的最前面，随内容向上滚走，
/// 并随滚动进度微缩向右过渡到顶栏中间的小标题。
///
/// 它自带顶栏下面的留白，只在 [useGlassTopBar] 时放，其他平台页面用普通顶栏标题。
class LargeTitleSliver extends StatelessWidget {
  const LargeTitleSliver({
    super.key,
    required this.title,
    required this.controller,
  });

  final String title;

  /// 页面里滚动视图的控制器，大标题随滚动平滑缩放淡出。
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.only(top: channelTopInset(context) + _barExtra),
        child: ConstrainedBox(
          // 默认保持系统高度；放大文字时给实际字形让位，不截断标题底部。
          constraints: const BoxConstraints(minHeight: largeTitleHeight),
          child: Align(
            heightFactor: 1,
            alignment: AlignmentDirectional.topStart,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4.5, 16, 0),
              child: Semantics(
                header: true,
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, child) {
                    final collapse = titleCollapseProgress(controller);
                    final t = reduce
                        ? (collapse >= _reducedMotionTitleSwapThreshold
                            ? 1.0
                            : 0.0)
                        : largeTitleFadeOutProgress(collapse);
                    return Opacity(
                      opacity: (1 - t).clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(22 * t, -4 * t),
                        child: Transform.scale(
                          scale: 1.0 - 0.14 * t,
                          alignment: AlignmentDirectional.centerStart,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      // 系统大标题是 34pt，但量出来中文字形比 Flutter 里同样标称 34pt 的小
                      // 约 7%，取 32pt 才和系统的一样大。
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      height: 41 / 32,
                      color: theme.colorScheme.onSurface,
                    ),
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

/// 顶栏标题。有大标题的页面里，滚动时标题会从左侧略偏下位置平滑位移、缩放到顶栏正中；
/// 页面里没有滚动视图（加载中、空状态）时没有大标题，小标题直接居中显示。
/// [controller] 要用 [NotifyingScrollController]。不是玻璃样式时就是普通的 [Text]。
Widget topBarTitle(String text, ScrollController controller) {
  if (!useGlassTopBar) return Text(text);
  return ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final collapse = titleCollapseProgress(controller);
      final p = MediaQuery.disableAnimationsOf(context)
          ? (collapse >= _reducedMotionTitleSwapThreshold ? 1.0 : 0.0)
          : inlineTitleEnterProgress(collapse);
      final inverse = 1.0 - p;
      return Opacity(
        opacity: p,
        child: Transform.translate(
          offset: Offset(-28 * inverse, 6 * inverse),
          child: Transform.scale(
            scale: 1.0 + 0.16 * inverse,
            alignment: Alignment.center,
            child: Text(text),
          ),
        ),
      );
    },
  );
}

/// 把可滚动内容和 iOS 26 的原生顶部滚动边缘效果叠在一起：内容滚到顶栏下面时，
/// 顶部出现柔和模糊。其他平台原样返回 [child]。
///
/// [controller] 是 [child] 里滚动视图的控制器。要用在 `extendBodyBehindAppBar`
/// 的页面里：效果的高度取页面顶部留白，也就是状态栏加顶栏。
///
/// [showAfter] 是滚动多少之后才出现效果。有大标题的页面里，大标题还没滚走时
/// 系统不画这层效果，所以传 [largeTitleHeight]。
class TopScrollEdge extends StatefulWidget {
  const TopScrollEdge({
    super.key,
    required this.controller,
    required this.child,
    this.showAfter = 0,
  });

  final ScrollController controller;
  final Widget child;
  final double showAfter;

  @override
  State<TopScrollEdge> createState() => _TopScrollEdgeState();
}

class _TopScrollEdgeState extends State<TopScrollEdge> {
  final ValueNotifier<ScrollMetrics?> _metrics = ValueNotifier<ScrollMetrics?>(
    FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 0,
      pixels: 0,
      viewportDimension: 0,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    ),
  );

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
  }

  @override
  void didUpdateWidget(TopScrollEdge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_update);
      widget.controller.addListener(_update);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    _metrics.dispose();
    super.dispose();
  }

  /// 把滚动位置减去 [TopScrollEdge.showAfter] 再交给原生效果：
  /// 减完还没越过起点，它就当内容没滚到边缘下面，不画。
  void _update() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    _metrics.value = FixedScrollMetrics(
      minScrollExtent: position.minScrollExtent,
      maxScrollExtent: position.maxScrollExtent,
      pixels: position.pixels - widget.showAfter,
      viewportDimension: position.viewportDimension,
      axisDirection: position.axisDirection,
      devicePixelRatio: 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!useGlassTopBar || MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        CNScrollEdgeEffect(
          edge: CNScrollEdge.top,
          scrollMetrics: _metrics,
          // 系统的模糊带比导航栏再往下多出 10pt 左右（模拟器里量的）。
          height: channelTopInset(context) + _barExtra,
          // 淡入页面自己的底色，不是系统默认的白或黑。
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        ),
      ],
    );
  }
}
