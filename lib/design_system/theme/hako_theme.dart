import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../tokens/hako_colors.dart';
import '../tokens/hako_radius.dart';
import '../tokens/hako_spacing.dart';

abstract final class HakoTheme {
  /// 构建去 MD3 紫偏的频道风主题；在 Apple 平台移除水波纹并启用原生 Cupertino 转场。
  static ThemeData build(
    Brightness brightness, {
    TargetPlatform? platform,
  }) {
    final targetPlatform = platform ?? defaultTargetPlatform;
    final isApple = targetPlatform == TargetPlatform.iOS ||
        targetPlatform == TargetPlatform.macOS;
    final isDark = brightness == Brightness.dark;
    final cardColor = channelCardColor(brightness);
    final borderColor = channelCardBorder(brightness);
    final scaffoldBg = channelBackground(brightness);
    final splashFactory = isApple ? NoSplash.splashFactory : null;

    final colorScheme = HakoColors.materialScheme(brightness);
    final accentTextColor =
        isDark ? HakoColors.accentLight : HakoColors.accentTextOnLight;
    final cupertinoOverride = MaterialBasedCupertinoThemeData(
      materialTheme: ThemeData(
        brightness: brightness,
        colorScheme: colorScheme,
      ),
    )
        .copyWith(
          brightness: brightness,
          primaryColor: channelAccent,
          scaffoldBackgroundColor: scaffoldBg,
          barBackgroundColor: cardColor,
        )
        .noDefault();

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      platform: targetPlatform,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBg,
      splashFactory: splashFactory,
      splashColor: isApple ? Colors.transparent : null,
      highlightColor: isApple ? Colors.transparent : null,
      hoverColor: isApple ? Colors.transparent : null,
      // material_ui 的默认 PageTransitionsTheme 已为 iOS/macOS 固定配置 CupertinoPageTransitionsBuilder。
      pageTransitionsTheme: const PageTransitionsTheme(),
      cupertinoOverrideTheme: cupertinoOverride,
      appBarTheme: AppBarThemeData(
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        backgroundColor:
            isDark ? const Color(0xFF181B20) : const Color(0xFFF3F5F6),
        foregroundColor: colorScheme.onSurface,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.card),
          side: BorderSide(color: borderColor, width: HakoSpacing.hairline),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.dialog),
          side: BorderSide(color: borderColor, width: HakoSpacing.hairline),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardColor,
        modalBackgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        shadowColor: Colors.transparent,
        dragHandleColor: isDark
            ? Colors.white.withValues(alpha: 0.24)
            : Colors.black.withValues(alpha: 0.18),
        shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(HakoRadius.sheet)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor:
            isDark ? const Color(0xFF282D35) : const Color(0xFF1F2329),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
        actionTextColor: channelAccent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: cardColor,
        selectedColor: HakoColors.selectedSurface,
        disabledColor: colorScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        selectedShadowColor: Colors.transparent,
        checkmarkColor: Colors.white,
        side: BorderSide(color: borderColor, width: HakoSpacing.hairline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.pill),
        ),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: colorScheme.onSurface,
        ),
        secondaryLabelStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: channelAccent,
          foregroundColor: HakoColors.onAccent,
          elevation: 0,
          shadowColor: Colors.transparent,
          splashFactory: splashFactory,
          padding: HakoSpacing.primaryButton,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(HakoRadius.control),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          backgroundColor: isDark
              ? Colors.white.withValues(alpha: 0.05)
              : const Color(0xFFF4F6F7),
          elevation: 0,
          shadowColor: Colors.transparent,
          splashFactory: splashFactory,
          side: BorderSide(
              color: borderColor, width: HakoSpacing.secondaryOutline),
          padding: HakoSpacing.secondaryButton,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(HakoRadius.control),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentTextColor,
          splashFactory: splashFactory,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          splashFactory: splashFactory,
          overlayColor:
              isApple ? const WidgetStatePropertyAll(Colors.transparent) : null,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
          side: BorderSide(color: borderColor, width: HakoSpacing.hairline),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: cardColor,
          foregroundColor: colorScheme.onSurface,
          selectedBackgroundColor: HakoColors.selectedSurface,
          selectedForegroundColor: HakoColors.onAccent,
          surfaceTintColor: Colors.transparent,
          splashFactory: splashFactory,
          side: BorderSide(color: borderColor, width: HakoSpacing.hairline),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: channelAccent.withValues(alpha: isDark ? 0.22 : 0.16),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return channelAccent;
          return null;
        }),
        checkColor: const WidgetStatePropertyAll(Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return channelAccent;
          return null;
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF3F5F6),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
          borderSide: const BorderSide(color: channelAccent, width: 1.4),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: borderColor,
        thickness: HakoSpacing.hairline,
        space: 1,
      ),
    );
  }
}
