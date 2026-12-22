import 'package:material_ui/material_ui.dart';

import '../../../shared/channel_style.dart';
import '../../../shared/channel/channel_media_filter_bar.dart';
import '../../discover/model/feed_item.dart' show MediaKind;

/// 顶部「在线搜索 / 收藏库」分段切换里的一枚标签页。
class SearchModeTab extends StatelessWidget {
  const SearchModeTab({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: ShapeDecoration(
            color: selected
                ? channelCardColor(theme.brightness)
                : Colors.transparent,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: selected ? channelAccent : color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: color,
                    )),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 收藏夹 / 来源横条上的胶囊选项。
class SearchPillChip extends StatelessWidget {
  const SearchPillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: selected
                    ? channelAccent
                    : channelCardColor(theme.brightness).withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: selected
                      ? channelAccent
                      : channelCardBorder(theme.brightness),
                  width: 0.75,
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color:
                      selected ? HakoColors.background(Brightness.dark) : null,
                ),
              ),
            )),
      ),
    );
  }
}

/// 两个结果页用同一条媒体筛选栏。窄屏保留数量和重置，完整摘要可长按查看。
class SearchResultCountBar extends StatelessWidget {
  const SearchResultCountBar({
    super.key,
    this.filterBarKey,
    required this.mode,
    required this.count,
    required this.selected,
    required this.onChanged,
    this.extraLabels = const [],
    this.onReset,
  });

  final Key? filterBarKey;
  final String mode;
  final int count;
  final List<String> extraLabels;
  final MediaKind? selected;
  final ValueChanged<MediaKind?> onChanged;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final label = ['$mode // $count ITEMS', ...extraLabels].join(' · ');
    return ChannelMediaFilterSliver(
      child: ChannelMediaFilterBar(
        key: filterBarKey,
        selected: selected,
        onChanged: onChanged,
        leading: LayoutBuilder(builder: (context, box) {
          final narrow =
              box.maxWidth < MediaQuery.textScalerOf(context).scale(240);
          return Row(children: [
            Expanded(
              child: Tooltip(
                message: label,
                child: Text(
                  narrow ? '$count 项' : label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: channelMono(context, size: narrow ? 12 : 10),
                ),
              ),
            ),
            if (onReset != null)
              if (narrow)
                IconButton(
                  tooltip: '重置筛选',
                  onPressed: onReset,
                  constraints:
                      const BoxConstraints.tightFor(width: 44, height: 44),
                  icon: const Icon(Icons.restart_alt_rounded, size: 19),
                )
              else
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                  ),
                  onPressed: onReset,
                  child: Text(
                    '重置筛选',
                    style: channelMono(
                      context,
                      size: 11,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
          ]);
        }),
      ),
    );
  }
}
