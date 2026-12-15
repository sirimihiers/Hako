import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/app.dart';
import 'package:hako/shared/theme_mode_preference.dart';
import 'package:hako/shell/home_shell.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() => InAppWebViewPlatform.instance = FakeInAppWebViewPlatform());

  group('设备主题', () {
    late Directory directory;
    late File file;
    ThemeModePreference fresh() =>
        ThemeModePreference(resolveFile: () async => file);

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('hako_theme_');
      file = File('${directory.path}/settings/${ThemeModePreference.fileName}');
    });
    tearDown(() => directory.delete(recursive: true));

    test('首次启动和格式异常均跟随系统，不改写原文件', () async {
      final preference = fresh();
      await preference.load();
      expect(preference.mode, ThemeMode.system);
      expect(await file.exists(), isFalse);
      await preference.setMode(ThemeMode.dark);
      for (final value in ['not json', '[]', '{"mode":"unknown"}']) {
        await file.writeAsString(value);
        await preference.load();
        expect(preference.mode, ThemeMode.system);
        expect(await file.readAsString(), value);
      }
    });

    test('三种模式重启后恢复；连续写入最后一次生效', () async {
      final preference = fresh();
      for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system]) {
        await preference.setMode(mode);
        expect(jsonDecode(await file.readAsString()), {'mode': mode.name});
        final reloaded = fresh();
        await reloaded.load();
        expect(reloaded.mode, mode);
      }
      await Future.wait([
        preference.setMode(ThemeMode.dark),
        preference.setMode(ThemeMode.light),
        preference.setMode(ThemeMode.system),
      ]);
      final reloaded = fresh();
      await reloaded.load();
      expect(preference.mode, ThemeMode.system);
      expect(reloaded.mode, ThemeMode.system);
    });

    test('写失败不切换、不阻塞下次切换', () async {
      var failed = true;
      final preference = ThemeModePreference(resolveFile: () async {
        if (failed) throw const FileSystemException();
        return file;
      });
      await expectLater(preference.setMode(ThemeMode.dark),
          throwsA(isA<FileSystemException>()));
      expect(preference.mode, ThemeMode.system);
      failed = false;
      await preference.setMode(ThemeMode.light);
      expect(preference.mode, ThemeMode.light);
    });
  });

  testWidgets('主题立即响应选择和系统切换，保留当前路由和导航观察器', (tester) async {
    final preference = ThemeModePreference();
    addTearDown(preference.dispose);
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(HakoApp(themeModePreference: preference));
    final nav = Navigator.of(tester.element(find.byType(HomeShell)));
    final observer = tester
        .widget<MaterialApp>(find.byType(MaterialApp))
        .navigatorObservers!
        .single;
    nav.push<void>(MaterialPageRoute(
        builder: (_) => const Scaffold(
              body: Text('测试路由'),
            )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    Brightness brightness() =>
        Theme.of(tester.element(find.text('测试路由'))).brightness;
    expect(brightness(), Brightness.light);
    for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system]) {
      await preference.setMode(mode);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.navigatorObservers!.single, same(observer));
      expect(app.themeMode, mode);
      expect(brightness(),
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light);
      expect(nav.canPop(), isTrue);
    }
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(brightness(), Brightness.dark);
  });
}
