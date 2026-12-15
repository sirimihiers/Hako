import 'package:material_ui/material_ui.dart';

import '../platform/platform_interaction.dart';
import '../tokens/hako_colors.dart';
import '../tokens/hako_radius.dart';
import '../tokens/hako_spacing.dart';

/// 频道风次要/轻量操作按钮样式：冷灰浅底 + 极细描边 + 克制圆角，iOS 下无水波纹。
ButtonStyle channelSecondaryButtonStyle(
  BuildContext context, {
  bool accent = false,
  bool destructive = false,
}) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final isCupertino = isCupertinoPlatform(context);
  final foreground = destructive
      ? channelDanger
      : accent
          ? (isDark ? HakoColors.accentLight : HakoColors.accentDark)
          : theme.colorScheme.onSurface;
  final background = destructive
      ? channelDanger.withValues(alpha: isDark ? 0.14 : 0.08)
      : accent
          ? channelAccent.withValues(alpha: isDark ? 0.16 : 0.10)
          : (isDark
              ? Colors.white.withValues(alpha: 0.06)
              : const Color(0xFFF3F5F6));
  final border = destructive
      ? channelDanger.withValues(alpha: isDark ? 0.35 : 0.28)
      : accent
          ? channelAccent.withValues(alpha: isDark ? 0.40 : 0.32)
          : channelCardBorder(theme.brightness);

  return OutlinedButton.styleFrom(
    foregroundColor: foreground,
    backgroundColor: background,
    elevation: 0,
    shadowColor: Colors.transparent,
    splashFactory: isCupertino ? NoSplash.splashFactory : null,
    side: BorderSide(color: border, width: HakoSpacing.secondaryOutline),
    padding: HakoSpacing.secondaryButton,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(HakoRadius.control),
    ),
    textStyle: const TextStyle(fontWeight: FontWeight.w600),
  );
}
