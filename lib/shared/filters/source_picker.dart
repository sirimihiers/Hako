import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart'
    show HakoColors, channelAccent;
import '../../design_system/tokens/hako_typography.dart' show channelMono;

/// A selectable leaf, reset option or navigation row. No source rules are
/// assumed: the caller supplies labels, selections and actions.
class SourcePickerEntry<T extends Object> {
  const SourcePickerEntry.option({
    required this.label,
    required bool this.selected,
    required VoidCallback this.onTap,
  })  : next = null,
        count = 0,
        partiallySelected = false,
        onToggleAll = null;

  const SourcePickerEntry.branch({
    required this.label,
    required T this.next,
    this.count = 0,
    this.selected,
    this.partiallySelected = false,
    this.onToggleAll,
  }) : onTap = null;

  final String label;
  final bool? selected;
  final bool partiallySelected;
  final VoidCallback? onToggleAll;
  final VoidCallback? onTap;
  final T? next;
  final int count;

  bool get isBranch => next != null;
}

class SourcePickerLevel<T extends Object> {
  const SourcePickerLevel({
    required this.entries,
    this.title,
    this.parent,
    this.footnote,
    this.actionLabel,
    this.onAction,
  }) : assert((title == null) == (parent == null));

  final String? title;
  final T? parent;
  final List<SourcePickerEntry<T>> entries;
  final String? footnote;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// Renders an inline source tree. Navigation is local UI state; the caller
/// owns draft selection, the apply/cancel lifecycle, and source capabilities.
class SourcePicker<T extends Object> extends StatefulWidget {
  const SourcePicker({
    super.key,
    required this.root,
    required this.levelBuilder,
  });

  final T root;
  final SourcePickerLevel<T> Function(T level) levelBuilder;

  @override
  State<SourcePicker<T>> createState() => _SourcePickerState<T>();
}

class _SourcePickerState<T extends Object> extends State<SourcePicker<T>> {
  T? _current;

  void _open(T level) {
    Scrollable.maybeOf(context)?.position.jumpTo(0);
    setState(() => _current = level);
  }

  Widget _levelTransition(BuildContext context, Widget child) {
    // AnimatedSize 的零时长控制器在换层布局时仍会通知渲染树；减弱动效时直接布局。
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _current ?? widget.root;
    final level = widget.levelBuilder(current);
    final title = level.title;
    final parent = level.parent;
    final footnote = level.footnote;
    final actionLabel = level.actionLabel;
    final onAction = level.onAction;

    return _levelTransition(
      context,
      Column(
        key: ValueKey(current),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null && parent != null)
            if (actionLabel != null && onAction != null)
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Tooltip(
                        message: '返回上一级',
                        child: TextButton.icon(
                          onPressed: () => _open(parent),
                          icon:
                              const Icon(Icons.chevron_left_rounded, size: 20),
                          label: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onAction,
                    style: TextButton.styleFrom(
                      foregroundColor:
                          HakoColors.accentText(Theme.of(context).brightness),
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(actionLabel),
                  ),
                ],
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: Tooltip(
                  message: '返回上一级',
                  child: TextButton.icon(
                    onPressed: () => _open(parent),
                    icon: const Icon(Icons.chevron_left_rounded, size: 20),
                    label: Text(title),
                  ),
                ),
              ),
          for (final entry in level.entries)
            _SourcePickerRow(
              label: entry.label,
              selected: entry.selected,
              partiallySelected: entry.partiallySelected,
              onToggleAll: entry.onToggleAll,
              isBranch: entry.isBranch,
              count: entry.count,
              onTap: entry.onTap ?? () => _open(entry.next!),
            ),
          if (footnote != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 8, 8, 4),
              child: Text(
                footnote,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

class _SourcePickerRow extends StatelessWidget {
  const _SourcePickerRow({
    required this.label,
    required this.onTap,
    required this.selected,
    required this.partiallySelected,
    required this.onToggleAll,
    required this.isBranch,
    required this.count,
  });

  final String label;
  final VoidCallback onTap;
  final bool? selected;
  final bool partiallySelected;
  final VoidCallback? onToggleAll;
  final bool isBranch;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSelected = selected ?? false;
    final isPartial = !isSelected && partiallySelected;
    const radius = BorderRadius.all(Radius.circular(11));

    if (onToggleAll case final toggleAll?) {
      final toggleActionLabel = isSelected ? '取消全选 $label' : '全选 $label';
      final toggleIcon = isSelected
          ? const Icon(Icons.check_box_rounded, size: 20, color: channelAccent)
          : isPartial
              ? const Icon(Icons.indeterminate_check_box_rounded,
                  size: 20, color: channelAccent)
              : Icon(Icons.check_box_outline_blank_rounded,
                  size: 20, color: theme.colorScheme.onSurfaceVariant);
      return Material(
        color: isSelected
            ? channelAccent.withValues(alpha: 0.12)
            : isPartial
                ? channelAccent.withValues(alpha: 0.06)
                : Colors.transparent,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: Row(
            children: [
              Semantics(
                button: true,
                enabled: true,
                checked: isSelected,
                label: toggleActionLabel,
                onTap: toggleAll,
                excludeSemantics: true,
                child: Tooltip(
                  message: toggleActionLabel,
                  child: InkWell(
                    onTap: toggleAll,
                    borderRadius: radius,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(child: toggleIcon),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Semantics(
                  button: true,
                  enabled: true,
                  label: count == 0 ? label : '$label，已选 $count 项',
                  onTap: onTap,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: radius,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 46),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(2, 6, 10, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                label,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (count > 0)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                child:
                                    Text('$count', style: channelMono(context)),
                              ),
                            if (isBranch)
                              const Icon(Icons.chevron_right_rounded, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      enabled: true,
      checked: isBranch ? null : selected,
      label: isBranch
          ? count == 0
              ? label
              : '$label，已选 $count 项'
          : '来源：$label',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: isSelected
            ? channelAccent.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 26,
                    child: isSelected
                        ? const Icon(Icons.check_rounded,
                            size: 17, color: channelAccent)
                        : null,
                  ),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (count > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text('$count', style: channelMono(context)),
                    ),
                  if (isBranch)
                    const Icon(Icons.chevron_right_rounded, size: 18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
