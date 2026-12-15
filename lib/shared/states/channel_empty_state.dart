import 'package:material_ui/material_ui.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_typography.dart';
import '../../design_system/tokens/hako_spacing.dart';

/// 空状态卡片：浮在频道纹理背景上的白色圆角卡片，视觉上与瀑布流统一。
class ChannelEmptyCard extends StatelessWidget {
  const ChannelEmptyCard({
    super.key,
    required this.code,
    required this.message,
    this.action,
    this.outerPadding = const EdgeInsets.all(24),
  });

  final String code;
  final String message;
  final Widget? action;
  final EdgeInsetsGeometry outerPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: outerPadding,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 340),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          decoration: BoxDecoration(
            color: channelCardColor(theme.brightness),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: channelCardBorder(theme.brightness),
              width: HakoSpacing.hairline,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.10),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(code, style: channelMono(context, size: 11)),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
              if (action != null) ...[
                const SizedBox(height: 16),
                Center(child: action),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
