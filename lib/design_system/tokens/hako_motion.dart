import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 统一的动效时长、曲线、减弱动效降级与移动端轻触觉反馈。
abstract final class HakoMotion {
  static const instant = Duration.zero;
  static const press = Duration(milliseconds: 80);
  static const fast = Duration(milliseconds: 120);
  static const exit = Duration(milliseconds: 150);
  static const filterLabelSwitch = Duration(milliseconds: 160);
  static const hud = Duration(milliseconds: 180);
  static const standard = Duration(milliseconds: 220);
  static const emphasized = Duration(milliseconds: 280);
  static const slow = Duration(milliseconds: 300);

  static const Curve enterCurve = Curves.easeOutCubic;
  static const Curve standardCurve = Curves.easeInOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;
  static const Curve decelerateCurve = Curves.easeOutQuart;

  /// 系统开启减弱动效时返回 [Duration.zero]，避免时长动画。
  static Duration resolve(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? instant : normal;

  static bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// 轻量选择反馈：仅在 iOS / Android 上触发。
  static void selectionClick() {
    if (!_isMobile) return;
    unawaited(HapticFeedback.selectionClick().catchError((Object _) {}));
  }

  /// 轻触反馈：仅在 iOS / Android 上触发。
  static void lightImpact() {
    if (!_isMobile) return;
    unawaited(HapticFeedback.lightImpact().catchError((Object _) {}));
  }
}
