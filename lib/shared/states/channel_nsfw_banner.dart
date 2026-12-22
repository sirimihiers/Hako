import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_typography.dart';
import '../../design_system/platform/platform_interaction.dart';
import '../../features/discover/data/content_rules.dart';
import '../../features/discover/model/feed_item.dart';
import '../glass_top_bar.dart';

/// 顶栏右侧的 NSFW 快捷切换按钮：在「隐藏 NSFW / 含 NSFW / 仅 NSFW」间循环切换。
TopBarAction nsfwTopBarAction({
  required NsfwFilter filter,
  required ValueChanged<NsfwFilter> onChanged,
}) {
  final (icon, symbol) = switch (filter) {
    NsfwFilter.sfwOnly => (Icons.visibility_off_outlined, 'eye.slash'),
    NsfwFilter.includeNsfw => (Icons.visibility_outlined, 'eye'),
    NsfwFilter.nsfwOnly => (Icons.local_fire_department, 'flame.fill'),
  };
  return TopBarAction(
    tooltip: filter.tooltip,
    icon: icon,
    symbol: symbol,
    onPressed: () => onChanged(filter.next),
  );
}

/// 当用户打开「含 NSFW」或「仅 NSFW」时，在页面顶部轻巧提示当前分级状态，支持一键切回隐藏。
class ChannelNsfwBanner extends StatelessWidget {
  const ChannelNsfwBanner({
    super.key,
    required this.filter,
    required this.onReset,
  });

  final NsfwFilter filter;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    if (filter == NsfwFilter.sfwOnly) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final only = filter == NsfwFilter.nsfwOnly;
    final borderAccent = only ? HakoColors.danger : channelAccent;
    final foreground = only
        ? HakoColors.dangerText(theme.brightness)
        : HakoColors.accentText(theme.brightness);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        decoration: BoxDecoration(
          color: channelCardColor(theme.brightness).withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: borderAccent.withValues(alpha: isDark ? 0.45 : 0.35),
          ),
        ),
        child: Row(
          children: [
            Icon(
              only ? Icons.local_fire_department : Icons.visibility_outlined,
              size: 16,
              color: foreground,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'RATING // ${filter.label}',
                style: channelMono(
                  context,
                  size: 11,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: foreground,
                splashFactory: isCupertinoPlatform(context)
                    ? NoSplash.splashFactory
                    : null,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: onReset,
              child: const Text('恢复隐藏'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 根据分级与全局模糊开关返回是否需要模糊，以及对应的角标文字。
/// 开关开启时，敏感与成人内容需要模糊保护；关闭时直接清晰显示。
bool ratingRequiresBlur(ContentRating rating) =>
    sensitiveBlurEnabled.value &&
    (rating == ContentRating.sensitive || rating == ContentRating.adult);

String? ratingBadgeLabel(ContentRating rating) => switch (rating) {
      ContentRating.general => null,
      ContentRating.sensitive => '敏感',
      ContentRating.adult => 'NSFW',
    };
