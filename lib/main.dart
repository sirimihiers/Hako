import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'features/translation/translation_service.dart';
import 'features/discover/data/content_rules.dart';
import 'shared/app_lock_preference.dart';
import 'shared/app_privacy_preference.dart';
import 'shared/incognito_preference.dart';
import 'shared/media/translation_scope.dart';
import 'shared/network_proxy.dart';
import 'shared/onboarding_preference.dart';
import 'shared/theme_mode_preference.dart';
import 'shared/title_display_preference.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSize = 200;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 72 << 20;
  // 视频播放用的 media_kit 必须先初始化。
  MediaKit.ensureInitialized();
  // 在创建任何 HttpClient 之前装上全局代理：手动代理优先，其次 Android/iOS 系统代理。
  // 内置 WebView 走系统原生网络栈，Dart 侧只有靠这一步才能同样穿过代理访问 Pixiv。
  await NetworkProxyRuntime.initialize();
  // 无痕浏览开关决定浏览历史 / 视频进度 / 近期标签是否写入，必须在首帧前读取。
  // 在首帧前读取主题，避免重启时短暂显示系统明暗色。
  final sensitiveBlurStore = createDefaultSensitiveBlurStore();
  await Future.wait([
    IncognitoPreference.shared.load(),
    ThemeModePreference.shared.load(),
    TitleDisplayPreference.shared.load(),
    OnboardingPreference.shared.load(),
    sensitiveBlurStore.load(),
    TranslationSettings.shared.load(),
  ]);
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    // 先读出应用锁状态，首帧就能直接显示锁定遮罩，避免闪现内容。
    await AppLockPreference.shared.load();
    await AppPrivacyPreference.shared.load();
  }
  runApp(DetailTranslationHost(
    controller: TranslationSettings.shared,
    child: HakoApp(
      onboardingPreference: OnboardingPreference.shared,
      sensitiveBlurStore: sensitiveBlurStore,
      onApplyOnboardingChoices: (hideAdult, maskSensitive) =>
          sensitiveBlurStore.setEnabled(maskSensitive),
    ),
  ));
}
