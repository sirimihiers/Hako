import 'package:material_ui/material_ui.dart';

abstract final class HakoTypography {
  static const monoFamily = 'Menlo';
  static const monoFallback = ['Courier New', 'monospace'];
  static const monoLetterSpacing = 0.4;

  static TextStyle mono(
    BuildContext context, {
    double size = 11,
    Color? color,
    FontWeight fontWeight = FontWeight.w400,
  }) =>
      TextStyle(
        fontFamily: monoFamily,
        fontFamilyFallback: monoFallback,
        fontSize: size,
        fontWeight: fontWeight,
        letterSpacing: monoLetterSpacing,
        color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
      );
}

const String channelMonoFamily = HakoTypography.monoFamily;
const List<String> channelMonoFallback = HakoTypography.monoFallback;

TextStyle channelMono(
  BuildContext context, {
  double size = 11,
  Color? color,
  FontWeight fontWeight = FontWeight.w400,
}) =>
    HakoTypography.mono(context,
        size: size, color: color, fontWeight: fontWeight);
