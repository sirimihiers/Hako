import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/app.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/features/onboarding/onboarding_page.dart';
import 'package:hako/design_system/theme/hako_theme.dart';
import 'package:hako/shared/onboarding_preference.dart';
import 'package:hako/shell/home_shell.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('first-run preference keeps safe defaults and reloads chosen values',
      () async {
    final directory = await Directory.systemTemp.createTemp('hako_onboarding_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/prefs.json');
    OnboardingPreference fresh() => OnboardingPreference(
          resolveFile: () async => file,
        );

    final preference = fresh();
    await preference.load();
    expect(preference.completed, isFalse);
    expect(preference.hideAdult, isTrue);
    expect(preference.maskSensitive, isTrue);

    await preference.complete(hideAdult: false, maskSensitive: false);
    final reloaded = fresh();
    await reloaded.load();
    expect(reloaded.completed, isTrue);
    expect(reloaded.hideAdult, isFalse);
    expect(reloaded.maskSensitive, isFalse);
  });

  testWidgets('页面开关和开始使用回调保存首启选择', (tester) async {
    final preference = OnboardingPreference();
    await preference.load();
    bool? hideAdult;
    bool? maskSensitive;

    await tester.pumpWidget(
      MaterialApp(
        theme:
            HakoTheme.build(Brightness.light, platform: TargetPlatform.android),
        home: OnboardingPage(
          preference: preference,
          onApplyChoices: (hide, mask) async {
            hideAdult = hide;
            maskSensitive = mask;
          },
        ),
      ),
    );
    expect(find.text('欢迎使用 Hako'), findsOneWidget);
    expect(find.text('默认隐藏成人内容'), findsOneWidget);
    expect(find.text('默认遮罩敏感内容'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.tap(find.text('开始使用'));
    await tester.pumpAndSettle();

    expect(hideAdult, isFalse);
    expect(maskSensitive, isTrue);
    expect(preference.completed, isTrue);
    expect(preference.hideAdult, isFalse);
    expect(preference.maskSensitive, isTrue);
  });

  testWidgets('保存设置失败时显示固定脱敏提示，不泄露原始异常', (tester) async {
    final preference = OnboardingPreference();
    await preference.load();

    await tester.pumpWidget(
      MaterialApp(
        theme:
            HakoTheme.build(Brightness.light, platform: TargetPlatform.android),
        home: OnboardingPage(
          preference: preference,
          onApplyChoices: (hideAdult, maskSensitive) async {
            throw Exception('127.0.0.1:7890 private-contract-token');
          },
        ),
      ),
    );
    await tester.tap(find.text('开始使用'));
    await tester.pumpAndSettle();

    expect(find.text('保存设置失败，请稍后重试。'), findsOneWidget);
    expect(find.textContaining('127.0.0.1'), findsNothing);
    expect(find.textContaining('private-contract-token'), findsNothing);
    expect(preference.completed, isFalse);
  });

  testWidgets('HakoApp 首次启动显示引导，完成后进入主界面', (tester) async {
    final preference = OnboardingPreference();
    await preference.load();

    await tester.pumpWidget(HakoApp(onboardingPreference: preference));
    await tester.pump();
    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);

    await preference.complete(hideAdult: false, maskSensitive: true);
    await tester.pump();
    expect(find.byType(OnboardingPage), findsNothing);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(
      tester.widget<DiscoverPage>(find.byType(DiscoverPage)).initialNsfwFilter,
      NsfwFilter.includeNsfw,
    );
  });
}
