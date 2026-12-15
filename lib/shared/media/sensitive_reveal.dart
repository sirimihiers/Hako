import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 管理“敏感卡片点击揭开”的 ID 集合。
///
/// 页面只更新这个控制器，不调用 `setState`；[SensitiveRevealBuilder] 按单卡
/// 订阅并在自身状态变化时重建，因此不会重跑瀑布流分列或重建相邻卡片。
class MediaRevealController<T extends Object> extends ValueNotifier<Set<T>> {
  MediaRevealController() : super(<T>{});

  bool isRevealed(T id) => value.contains(id);

  /// 揭开一张卡片；返回是否发生了变化。
  bool reveal(T id) {
    if (value.contains(id)) return false;
    value.add(id);
    notifyListeners();
    return true;
  }

  /// 构建期间撤销揭示时使用：只更新集合，不通知监听者。
  ///
  /// 此时页面正在重建，卡片会从新的集合读取状态，无需额外通知。
  void revokeSilently(T id) {
    value.remove(id);
  }
}

/// 只监听单个条目揭示状态的构建器；相邻卡片不会因为一次揭开而重建。
class SensitiveRevealBuilder<T extends Object> extends StatefulWidget {
  const SensitiveRevealBuilder({
    super.key,
    required this.reveal,
    required this.itemId,
    required this.builder,
  });

  final ValueListenable<Set<T>> reveal;
  final T itemId;
  final Widget Function(BuildContext context, bool revealed) builder;

  @override
  State<SensitiveRevealBuilder<T>> createState() =>
      _SensitiveRevealBuilderState<T>();
}

class _SensitiveRevealBuilderState<T extends Object>
    extends State<SensitiveRevealBuilder<T>> {
  late bool _revealed;

  @override
  void initState() {
    super.initState();
    _revealed = widget.reveal.value.contains(widget.itemId);
    widget.reveal.addListener(_onRevealChanged);
  }

  @override
  void didUpdateWidget(covariant SensitiveRevealBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.reveal, widget.reveal)) {
      oldWidget.reveal.removeListener(_onRevealChanged);
      widget.reveal.addListener(_onRevealChanged);
    }
    _revealed = widget.reveal.value.contains(widget.itemId);
  }

  @override
  void dispose() {
    widget.reveal.removeListener(_onRevealChanged);
    super.dispose();
  }

  void _onRevealChanged() {
    final next = widget.reveal.value.contains(widget.itemId);
    if (!mounted || next == _revealed) return;
    setState(() => _revealed = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _revealed);
}
