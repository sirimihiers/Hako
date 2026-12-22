import 'package:material_ui/material_ui.dart';

import '../tokens/hako_colors.dart';
import '../tokens/hako_interaction.dart';
import '../tokens/hako_radius.dart';
import 'platform_interaction.dart';

/// iOS / macOS 自适应弹窗底部的原生风格操作按钮：零水波纹、无 MD3 药丸填充，
/// 自动贴合 [AlertDialog.adaptive] 在 Apple 平台下渲染出的 Cupertino 弹窗槽位。
Widget buildAdaptiveDialogAction(
  BuildContext context, {
  required String label,
  required VoidCallback onPressed,
  bool isDefault = false,
  bool destructive = false,
}) {
  final isCupertino = isCupertinoPlatform(context);
  if (isCupertino) {
    final brightness = Theme.of(context).brightness;
    final color = destructive
        ? HakoColors.dangerText(brightness)
        : isDefault
            ? HakoColors.accentText(brightness)
            : Theme.of(context).colorScheme.onSurface;
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: color,
        splashFactory: NoSplash.splashFactory,
        overlayColor: Colors.transparent,
        minimumSize: const Size.fromHeight(HakoInteraction.minTapTarget),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: const RoundedRectangleBorder(),
        textStyle: TextStyle(
          fontSize: 16,
          fontWeight:
              (isDefault || destructive) ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
  if (isDefault || destructive) {
    return FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: destructive ? HakoColors.dangerFill : channelAccent,
        foregroundColor: destructive ? Colors.white : HakoColors.onAccent,
        elevation: 0,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HakoRadius.control),
        ),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }
  return TextButton(
    onPressed: onPressed,
    child: Text(label),
  );
}

/// 跨平台自适应确认弹窗：iOS / macOS 下通过 [AlertDialog.adaptive] 渲染原生
/// Cupertino 风格弹窗，其他平台渲染无 MD3 紫偏的扁平 [AlertDialog]。
Future<bool> showChannelConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final isCupertino = isCupertinoPlatform(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog.adaptive(
      surfaceTintColor: Colors.transparent,
      title: Text(title),
      content: Padding(
        padding: EdgeInsets.only(top: isCupertino ? 6 : 0),
        child: Text(message),
      ),
      actions: [
        buildAdaptiveDialogAction(
          dialogContext,
          label: cancelLabel,
          onPressed: () => Navigator.of(dialogContext).pop(false),
        ),
        buildAdaptiveDialogAction(
          dialogContext,
          label: confirmLabel,
          isDefault: !destructive,
          destructive: destructive,
          onPressed: () => Navigator.of(dialogContext).pop(true),
        ),
      ],
    ),
  );
  return result == true;
}
