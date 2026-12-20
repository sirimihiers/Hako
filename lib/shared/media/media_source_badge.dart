import 'package:material_ui/material_ui.dart';

/// 卡片底栏左侧的来源徽标。
class MediaSourceBadge extends StatelessWidget {
  const MediaSourceBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/source_emblem.png',
      width: 22,
      height: 22,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      excludeFromSemantics: true,
    );
  }
}
