import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/theme/hako_theme.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/settings/about_page.dart';
import 'package:hako/features/settings/widgets/settings_components.dart';
import 'package:hako/shared/app_build_info.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _Database extends Fake implements SavedDatabase {
  @override
  int get schemaVersion => 37;
}

class _Repository extends Fake implements SavedRepository {
  @override
  final database = _Database();
}

void main() {
  testWidgets(
      'about reads real metadata from its providers once; licenses round trip',
      (tester) async {
    var loads = 0;
    await tester.binding.setSurfaceSize(const Size(1000, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: HakoTheme.build(Brightness.light),
      home: HakoAboutPage(
        repository: Future.value(_Repository()),
        readPackageInfo: () async {
          loads++;
          return PackageInfo(
              appName: 'Hako',
              packageName: 'test.hako',
              version: '9.8.7',
              buildNumber: '65');
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(
        find.text('9.8.7 (65) · ${AppBuildInfo.channelLabel}'), findsOneWidget);
    expect(find.text('37'), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);
    expect(find.text(AppBuildInfo.channelLabel), findsOneWidget);
    expect(find.byType(SettingsReadout), findsNWidgets(3));
    expect(
        find.descendant(
            of: find.byType(SettingsReadout), matching: find.byType(InkWell)),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(SettingsReadout),
            matching: find.byIcon(Icons.chevron_right)),
        findsNothing);
    await tester.tap(find.text('数据库 Schema'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsNothing);
    await tester.tap(find.text('第三方许可'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    final page = tester.widget<LicensePage>(find.byType(LicensePage));
    expect(page.applicationVersion, '9.8.7 (65)');
    expect(page.applicationLegalese, '以下为第三方依赖的许可信息。');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(HakoAboutPage), findsOneWidget);
    expect(loads, 1);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'metadata lookup failure does not claim a false version or leak errors on compact dark screen',
      (tester) async {
    final repository = Completer<SavedRepository>();
    await tester.binding.setSurfaceSize(const Size(320, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: HakoTheme.build(Brightness.dark),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: HakoAboutPage(
        repository: repository.future,
        readPackageInfo: () => throw StateError('secret app path'),
      ),
    ));
    repository.completeError(StateError('secret database path'));
    await tester.pumpAndSettle();
    expect(find.textContaining('版本未提供'), findsOneWidget);
    expect(find.text('无法读取'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('iOS'), findsOneWidget);
    await tester.ensureVisible(find.text('第三方许可'));
    await tester.pumpAndSettle();
    expect(find.text('第三方许可').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
