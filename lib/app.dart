import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'design_system/theme/hako_theme.dart';
import 'features/discover/data/content_rules.dart';
import 'features/onboarding/onboarding_page.dart';
import 'shared/app_lock_gate.dart';
import 'shared/app_privacy_cover.dart';
import 'shared/app_privacy_preference.dart';
import 'shared/onboarding_preference.dart';
import 'shared/theme_mode_preference.dart';
import 'shell/home_shell.dart';

/// Hako 的根组件：提供主题、导航与移动端后台遮盖。
class HakoApp extends StatelessWidget {
  const HakoApp({
    super.key,
    this.privacyPreference,
    this.themeModePreference,
    this.onboardingPreference,
    this.sensitiveBlurStore,
    this.onApplyOnboardingChoices,
  });

  final AppPrivacyPreference? privacyPreference;
  final ThemeModePreference? themeModePreference;
  final OnboardingPreference? onboardingPreference;
  final SensitiveBlurStore? sensitiveBlurStore;
  final Future<void> Function(bool hideAdult, bool maskSensitive)?
      onApplyOnboardingChoices;

  /// 构建去 MD3 紫偏的频道风主题，兼容既有测试与调用方。
  static ThemeData buildTheme(
    Brightness brightness, {
    TargetPlatform? platform,
  }) =>
      HakoTheme.build(brightness, platform: platform);

  @override
  Widget build(BuildContext context) {
    final platform = defaultTargetPlatform;
    final mobile = !kIsWeb &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
    final privacy = privacyPreference ?? AppPrivacyPreference.shared;
    final preference = themeModePreference ?? ThemeModePreference.shared;
    final onboarding = onboardingPreference;
    // 主题变动只更新 MaterialApp 的模式，不重建底栏观察器或更换导航树。
    final observers = <NavigatorObserver>[CNTabBarRouteObserver()];
    final light = buildTheme(Brightness.light, platform: platform);
    final dark = buildTheme(Brightness.dark, platform: platform);
    return ListenableBuilder(
      listenable: onboarding == null
          ? preference
          : Listenable.merge([preference, onboarding]),
      child: HomeShell(
        onboardingPreference: onboarding,
        sensitiveBlurStore: sensitiveBlurStore,
      ),
      builder: (context, home) => MaterialApp(
        title: 'Hako',
        debugShowCheckedModeBanner: false,
        // 原生液态玻璃标签栏要靠它避开页面和弹窗（包的必需设置）。
        navigatorObservers: observers,
        theme: light,
        darkTheme: dark,
        themeMode: preference.mode,
        builder: mobile
            ? (context, child) => ListenableBuilder(
                  listenable: privacy,
                  child: child,
                  builder: (context, child) => AppPrivacyCover(
                    enabled: privacy.enabled,
                    // 先遮住多任务预览，再叠应用锁；未开启应用锁时直接透传。
                    child: AppLockGate(child: child!),
                  ),
                )
            : null,
        home: onboarding != null && !onboarding.completed
            ? OnboardingPage(
                preference: onboarding,
                onApplyChoices: onApplyOnboardingChoices,
              )
            : home,
      ),
    );
  }
}
