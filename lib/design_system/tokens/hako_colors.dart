import 'package:material_ui/material_ui.dart';

/// 渠道界面的语义色板。M1 保留原样式的色值与透明度。
abstract final class HakoColors {
  static const accent = Color(0xFF26C6B9);
  static const accentLight = Color(0xFF66E6DA);
  static const accentDark = Color(0xFF149389);
  static const accentTextOnLight = Color(0xFF0B7A71);
  static const onAccent = Color(0xFF101417);
  static const danger = Color(0xFFD93B58);
  static const dangerFill = Color(0xFFC9324E);
  static const dangerTextOnLight = Color(0xFFB82642);
  static const dangerOnDark = Color(0xFFF5768C);
  static const selectedSurface = accent;

  static Color accentText(Brightness brightness) =>
      brightness == Brightness.dark ? accentLight : accentTextOnLight;

  static Color dangerText(Brightness brightness) =>
      brightness == Brightness.dark ? dangerOnDark : dangerTextOnLight;

  static Color background(Brightness brightness) =>
      brightness == Brightness.dark
          ? const Color(0xFF14161A)
          : const Color(0xFFC8CCCF);

  static List<Color> backgroundGradient(Brightness brightness) =>
      brightness == Brightness.dark
          ? const [Color(0xFF101215), Color(0xFF171A1F), Color(0xFF1F2329)]
          : const [Color(0xFFBEC3C7), Color(0xFFD5D9DC), Color(0xFFE3E5E7)];

  static Color card(Brightness brightness) =>
      brightness == Brightness.dark ? const Color(0xFF22252B) : Colors.white;

  static Color cardBorder(Brightness brightness) =>
      brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.06);

  static ColorScheme materialScheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
        .copyWith(
      secondaryContainer:
          isDark ? const Color(0xFF1E3233) : const Color(0xFFD9EEEC),
      onSecondaryContainer:
          isDark ? const Color(0xFFC5ECE8) : const Color(0xFF10312E),
      surfaceTint: Colors.transparent,
      surface: isDark ? const Color(0xFF181B20) : const Color(0xFFF6F7F8),
      surfaceContainerLowest: isDark ? const Color(0xFF121418) : Colors.white,
      surfaceContainerLow:
          isDark ? const Color(0xFF1B1E24) : const Color(0xFFF4F6F7),
      surfaceContainer:
          isDark ? const Color(0xFF21252C) : const Color(0xFFECEFF1),
      surfaceContainerHigh:
          isDark ? const Color(0xFF272C34) : const Color(0xFFE4E7EA),
      surfaceContainerHighest:
          isDark ? const Color(0xFF2E343D) : const Color(0xFFDCE0E4),
    );
  }
}

// 旧的频道样式入口保留相同符号，统一读取语义 Token。
const Color channelAccent = HakoColors.accent;
const Color channelDanger = HakoColors.danger;
Color channelBackground(Brightness brightness) =>
    HakoColors.background(brightness);
List<Color> channelBackgroundGradient(Brightness brightness) =>
    HakoColors.backgroundGradient(brightness);
Color channelCardColor(Brightness brightness) => HakoColors.card(brightness);
Color channelCardBorder(Brightness brightness) =>
    HakoColors.cardBorder(brightness);
