/// 交互热区、状态图标与禁用态的统一直觉常量。
abstract final class HakoInteraction {
  /// 最小可点击热区，对齐 iOS HIG 的 44pt。
  static const double minTapTarget = 44;

  /// 浮动按钮、扫描等主要操作的舒适热区。
  static const double comfortableTapTarget = 48;

  /// 行内状态/说明图标。
  static const double statusIcon = 16;

  /// 工具栏与按钮图标。
  static const double actionIcon = 18;

  /// 媒体角标与播放图标。
  static const double mediaIcon = 22;

  /// 禁用控件统一的降低透明度。
  static const double disabledOpacity = 0.56;
}
