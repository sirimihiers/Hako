import 'package:material_ui/material_ui.dart';

import '../tokens/hako_spacing.dart';

/// 底部弹窗顶部克制的细短拖动手柄（替代 Material 3 默认粗手柄）。
class ChannelSheetHandle extends StatelessWidget {
  const ChannelSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: HakoSpacing.sheetHandle,
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.24)
                : Colors.black.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
    );
  }
}
