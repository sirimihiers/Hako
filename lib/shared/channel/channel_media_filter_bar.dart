import 'package:material_ui/material_ui.dart';

import '../../design_system/design_system.dart';
import '../../features/discover/model/feed_item.dart' show MediaKind;

import 'channel_filter_bubble.dart';
import 'glass_top_bar.dart';

/// 在 TopScrollEdge 内，仅避让左右刘海。列表仍可从原生顶栏后穿过。
class ChannelMediaViewport extends StatelessWidget {
  const ChannelMediaViewport({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(top: false, bottom: false, child: child);
  }
}

/// 普通随列表滚动的媒体筛选条容器，不再随反向轻滑重新浮出。
class ChannelMediaFilterSliver extends StatelessWidget {
  const ChannelMediaFilterSliver({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(child: child);
}

/// 当顶部筛选条滚出可视区域后，在左下角平滑浮现 [ChannelFilterBubble]。
class ChannelFilterBubbleOverlay extends StatefulWidget {
  const ChannelFilterBubbleOverlay({
    super.key,
    required this.controller,
    required this.selected,
    required this.onChanged,
    required this.child,
    this.filterBarKey,
    this.showAfter = 56,
    this.enabled = true,
    this.bottomPadding,
  });

  final ScrollController controller;
  final MediaKind? selected;
  final ValueChanged<MediaKind?> onChanged;
  final Widget child;
  final GlobalKey? filterBarKey;
  final double showAfter;
  final bool enabled;
  final double? bottomPadding;

  @override
  State<ChannelFilterBubbleOverlay> createState() =>
      _ChannelFilterBubbleOverlayState();
}

class _ChannelFilterBubbleOverlayState extends State<ChannelFilterBubbleOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: HakoMotion.hud,
    reverseDuration: HakoMotion.exit,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _anim,
    curve: HakoMotion.enterCurve,
    reverseCurve: HakoMotion.exitCurve,
  );

  bool _visible = false;
  bool _postFrameScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
    _scheduleEvaluate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _anim.duration = HakoMotion.resolve(context, HakoMotion.hud);
    _anim.reverseDuration = HakoMotion.resolve(context, HakoMotion.exit);
    _scheduleEvaluate();
  }

  @override
  void didUpdateWidget(ChannelFilterBubbleOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
    if (!widget.enabled && _visible) {
      _setVisible(false);
    }
    _scheduleEvaluate();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    _curved.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!widget.enabled ||
        !widget.controller.hasClients ||
        widget.controller.offset <= 0) {
      _setVisible(false);
      return;
    }
    final barKey = widget.filterBarKey;
    if (barKey == null) {
      _setVisible(widget.controller.offset >= widget.showAfter);
      return;
    }
    if (_visible && barKey.currentContext == null) {
      // 顶部筛选条已滚出视口与缓存区，气泡保持显示即可，无需每帧重算坐标。
      return;
    }
    _scheduleEvaluate();
  }

  void _scheduleEvaluate() {
    if (_postFrameScheduled) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      if (!mounted) return;
      _setVisible(_shouldShow());
    });
  }

  bool _shouldShow() {
    if (!widget.enabled || !widget.controller.hasClients) return false;
    final offset = widget.controller.offset;
    if (offset <= 0) return false;
    final barKey = widget.filterBarKey;
    if (barKey == null) {
      return offset >= widget.showAfter;
    }
    final barContext = barKey.currentContext;
    if (barContext == null) {
      // CustomScrollView 已将顶部筛选条回收出视口与缓存区。
      return true;
    }
    final renderObject = barContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return false;
    }
    final overlayObject = context.findRenderObject();
    final overlayTop = overlayObject is RenderBox && overlayObject.hasSize
        ? overlayObject.localToGlobal(Offset.zero).dy
        : 0.0;
    final threshold = overlayTop + channelTopInset(context) + 1;
    // 以筛选条垂直中线（可见按钮区域）越过顶栏底边为准，避免底部几像素透明留白
    // 尚未越线时出现“筛选文字已消失在毛玻璃后、左下角气泡仍未浮现”的空档。
    final centerDy =
        renderObject.localToGlobal(Offset(0, renderObject.size.height * 0.5)).dy;
    return centerDy <= threshold;
  }

  void _setVisible(bool next) {
    if (next == _visible) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    setState(() => _visible = next);
    if (reduce) {
      _anim.value = next ? 1.0 : 0.0;
    } else if (next) {
      _anim.forward();
    } else {
      _anim.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = 14 + (widget.bottomPadding ?? MediaQuery.paddingOf(context).bottom);
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 14,
          bottom: bottom,
          child: AnimatedBuilder(
            animation: _curved,
            builder: (context, child) {
              final t = _curved.value;
              if (t == 0 && !_visible) {
                return const SizedBox.shrink();
              }
              return IgnorePointer(
                ignoring: !_visible,
                child: ExcludeSemantics(
                  excluding: !_visible,
                  child: Opacity(
                    opacity: t,
                    child: Transform.translate(
                      offset: Offset(0, 12 * (1 - t)),
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: ChannelFilterBubble(
              selected: widget.selected,
              onChanged: widget.onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

/// 发现、搜索用 [leading] 放来源或结果摘要；收藏用 [trailing] 放排序。
/// 选中值完全由页面提供，不在这里另存一份筛选状态。
class ChannelMediaFilterBar extends StatelessWidget {
  const ChannelMediaFilterBar({
    super.key,
    required this.selected,
    required this.onChanged,
    this.leading,
    this.trailing,
  }) : assert(leading == null || trailing == null);

  final MediaKind? selected;
  final ValueChanged<MediaKind?> onChanged;
  final Widget? leading;
  final Widget? trailing;

  static const _kinds = <MediaKind?, String>{
    null: '全部',
    MediaKind.image: '图片',
    MediaKind.video: '视频',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            if (leading != null) ...[
              Expanded(child: leading!),
              const SizedBox(width: 8),
            ],
            for (final entry in _kinds.entries)
              Semantics(
                button: true,
                selected: selected == entry.key,
                child: InkWell(
                  key: ValueKey('channel-kind-${entry.key?.name ?? "all"}'),
                  customBorder: const StadiumBorder(),
                  onTap: () => onChanged(entry.key),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: HakoInteraction.minTapTarget,
                      minHeight: HakoInteraction.minTapTarget,
                    ),
                    child: Center(
                      widthFactor: 1,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: selected == entry.key
                              ? channelCardColor(theme.brightness)
                              : Colors.transparent,
                          shape: const StadiumBorder(),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Text(
                            entry.value,
                            maxLines: 1,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontSize: 13,
                              letterSpacing: 0,
                              fontWeight: selected == entry.key
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: selected == entry.key
                                  ? theme.colorScheme.onSurface
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: trailing,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 微缩球簇不带浮动气泡或独立的类型切换手势；整行是同一个菜单锚点。
class ChannelSourceSummary extends StatelessWidget {
  const ChannelSourceSummary({
    super.key,
    required this.label,
    required this.onPressed,
    this.tooltip,
  });

  final String label;
  final ValueChanged<BuildContext> onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = Semantics(
      button: true,
      label: '选择来源',
      child: InkWell(
        borderRadius: BorderRadius.circular(HakoRadius.pill),
        onTap: () => onPressed(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: HakoInteraction.minTapTarget,
          ),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 20,
                child: Wrap(
                  spacing: 2,
                  runSpacing: 2,
                  children: [
                    for (var i = 0; i < 4; i++)
                      SizedBox.square(
                        dimension: 9,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: theme.colorScheme.onSurface,
                            gradient: i == 3
                                ? null
                                : const RadialGradient(
                                    center: Alignment(-.35, -.35),
                                    radius: .9,
                                    colors: [
                                      HakoColors.accentLight,
                                      channelAccent,
                                      HakoColors.accentDark,
                                    ],
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
    return tooltip == null
        ? summary
        : Tooltip(
            message: tooltip!, excludeFromSemantics: true, child: summary);
  }
}

/// 搜索/标签输入与面板入口共享外观，具体筛选及提交语义由调用页持有。
class ChannelFilterField extends StatelessWidget {
  const ChannelFilterField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.filterIcon,
    required this.filterTooltip,
    required this.filterActive,
    required this.onFilter,
    required this.onSubmitted,
    this.filterButtonKey,
    this.clearTooltip = '清空输入',
    this.searchTooltip = '搜索',
    this.onTapSearch,
    this.onChanged,
    this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final IconData filterIcon;
  final String filterTooltip;
  final Key? filterButtonKey;
  final String clearTooltip;
  final String searchTooltip;
  final VoidCallback? onTapSearch;
  final bool filterActive;
  final ValueChanged<BuildContext> onFilter;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: channelCardColor(theme.brightness),
      shape: StadiumBorder(
        side: BorderSide(
          color: channelCardBorder(theme.brightness),
          width: HakoSpacing.hairline,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              textInputAction: TextInputAction.search,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: hintText,
                hintMaxLines: 1,
                prefixIcon: onTapSearch == null
                    ? const Icon(Icons.search, size: 20)
                    : IconButton(
                        tooltip: searchTooltip,
                        onPressed: onTapSearch,
                        icon: const Icon(Icons.search, size: 20),
                      ),
                prefixIconConstraints: const BoxConstraints.tightFor(
                  width: HakoInteraction.minTapTarget,
                  height: HakoInteraction.comfortableTapTarget,
                ),
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                filled: false,
                constraints: const BoxConstraints(
                  minHeight: HakoInteraction.minTapTarget,
                ),
              ),
              textAlignVertical: TextAlignVertical.center,
            ),
          ),
          if (onClear != null)
            ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, value, _) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      constraints: const BoxConstraints.tightFor(
                        width: HakoInteraction.minTapTarget,
                        height: HakoInteraction.comfortableTapTarget,
                      ),
                      tooltip: clearTooltip,
                      onPressed: onClear,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
            ),
          SizedBox(
            height: 20,
            child: VerticalDivider(
              width: 1,
              thickness: HakoSpacing.hairline,
              color: theme.colorScheme.outlineVariant,
            ),
          ),
          Builder(
            builder: (anchor) => IconButton(
              key: filterButtonKey,
              constraints: const BoxConstraints.tightFor(
                width: HakoInteraction.comfortableTapTarget,
                height: HakoInteraction.comfortableTapTarget,
              ),
              tooltip: filterTooltip,
              onPressed: () => onFilter(anchor),
              color: filterActive ? channelAccent : theme.colorScheme.onSurface,
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(filterIcon, size: 22),
                  if (filterActive)
                    const PositionedDirectional(
                      end: -2,
                      top: -2,
                      child: SizedBox.square(
                        dimension: 7,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: channelAccent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
