import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/settings/settings_page.dart';
import 'package:hako/features/translation/translation_service.dart';
import 'package:hako/shared/app_lock_preference.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/incognito_preference.dart';
import 'package:hako/shared/network_proxy.dart';
import 'package:hako/shared/title_display_preference.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  for (final compact in [true, false]) {
    testWidgets('作品设置可调整 Hanime1 模板，配置与启用翻译相互独立 compact=$compact',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(compact ? 320 : 390, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final titles = TitleDisplayPreference();
      final settings = TranslationSettings();
      final repo = SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: Directory.systemTemp,
      );
      await tester.pumpWidget(MaterialApp(
        theme: HakoTheme.build(compact ? Brightness.dark : Brightness.light,
            platform: compact ? TargetPlatform.android : TargetPlatform.iOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(compact ? 1.6 : 1)),
          child: child!,
        ),
        home: SettingsPage(
          repository: repo,
          titleDisplayPreference: titles,
          translationSettings: settings,
          appLockPreference: AppLockPreference(),
          incognitoPreference: IncognitoPreference(),
          customBlockedTagsStore: CustomBlockedTagsStore.memory(),
          sensitiveBlurStore: SensitiveBlurStore.memory(),
          networkProxyStore: NetworkProxyStore.memory(),
        ),
      ));
      await tester.pumpAndSettle();
      await _tap(tester, '作品显示与翻译');
      expect(find.text('Hanime1'), findsOneWidget);
      expect(find.text('未配置'), findsOneWidget);
      await _tap(tester, '作品标题显示模板');
      await _tap(tester, '站方原标题');
      expect(titles.template, TitleDisplayTemplate.rawOriginal);
      await _tap(tester, '翻译服务地址');
      await tester.enterText(
          find.byType(TextFormField), 'http://fixture.invalid/');
      await _tap(tester, '保存');
      expect(find.textContaining('请输入不含账号'), findsOneWidget);
      await tester.enterText(
          find.byType(TextFormField), 'https://fixture.invalid/translate');
      await _tap(tester, '保存');
      expect(settings.enabled, isFalse);
      expect(settings.endpoint?.host, 'fixture.invalid');
      await _tap(tester, '按需翻译');
      expect(settings.enabled, isTrue);
      await _tap(tester, '翻译服务地址');
      await tester.enterText(find.byType(TextFormField), '');
      await _tap(tester, '取消');
      expect(settings.enabled, isTrue);
      expect(settings.endpoint?.host, 'fixture.invalid');
      await _tap(tester, '按需翻译');
      expect(settings.enabled, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() => repo.database.close());
    });
  }
}
