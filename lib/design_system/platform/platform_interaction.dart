import 'package:material_ui/material_ui.dart';

/// 当前上下文是否应使用 iOS / macOS 原生 Cupertino 交互与弹窗风格。
bool isCupertinoPlatform(BuildContext context) {
  final platform = Theme.of(context).platform;
  return platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
}
