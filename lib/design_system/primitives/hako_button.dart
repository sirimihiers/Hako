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
      ? HakoColors.dangerText(theme.brightness)
      : accent
          ? HakoColors.accentText(theme.brightness)
          : theme.colorScheme.onSurface;
  final cardBg = channelCardColor(theme.brightness);
  final background = destructive
      ? Color.alphaBlend(
          channelDanger.withValues(alpha: isDark ? 0.14 : 0.08),
          cardBg,
        )
      : accent
          ? Color.alphaBlend(
              channelAccent.withValues(alpha: isDark ? 0.16 : 0.10),
              cardBg,
            )
          : (isDark
              ? Color.alphaBlend(Colors.white.withValues(alpha: 0.06), cardBg)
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

/// 频道风 tonal 次级填充按钮样式：显式绑定冷青灰 `secondaryContainer` /
/// `onSecondaryContainer`，避免被全局 `FilledButtonTheme` 覆盖成主强调实底。
ButtonStyle channelTonalButtonStyle(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final isCupertino = isCupertinoPlatform(context);
  return FilledButton.styleFrom(
    backgroundColor: scheme.secondaryContainer,
    foregroundColor: scheme.onSecondaryContainer,
    elevation: 0,
    shadowColor: Colors.transparent,
    splashFactory: isCupertino ? NoSplash.splashFactory : null,
    padding: HakoSpacing.primaryButton,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(HakoRadius.control),
    ),
    textStyle: const TextStyle(fontWeight: FontWeight.w600),
  );
}
