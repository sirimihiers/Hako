import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/saved/collections_page.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/shared/channel_style.dart';

import '../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  group('HakoApp 去 MD3 主题与 iOS 体验打磨', () {
    testWidgets('亮暗主题主色基于 channelAccent 而非 MD3 紫，并消除 surfaceTint',
        (tester) async {
      await tester.pumpWidget(const HakoApp());
      await tester.pump();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      final light = app.theme!;
      final dark = app.darkTheme!;

      const oldMd3PurpleSeed = Color(0xFF6750A4);
      final oldLightPrimary = ColorScheme.fromSeed(
        seedColor: oldMd3PurpleSeed,
        brightness: Brightness.light,
      ).primary;
      final oldDarkPrimary = ColorScheme.fromSeed(
        seedColor: oldMd3PurpleSeed,
        brightness: Brightness.dark,
      ).primary;

      final expectedLightPrimary = ColorScheme.fromSeed(
        seedColor: channelAccent,
        brightness: Brightness.light,
      ).primary;
      final expectedDarkPrimary = ColorScheme.fromSeed(
        seedColor: channelAccent,
        brightness: Brightness.dark,
      ).primary;

      expect(light.colorScheme.primary, isNot(oldLightPrimary));
      expect(dark.colorScheme.primary, isNot(oldDarkPrimary));
      expect(light.colorScheme.primary, expectedLightPrimary);
      expect(dark.colorScheme.primary, expectedDarkPrimary);

      for (final theme in [light, dark]) {
        expect(theme.colorScheme.surfaceTint, Colors.transparent);
        expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
        expect(theme.cardTheme.surfaceTintColor, Colors.transparent);
        expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
        expect(theme.bottomSheetTheme.surfaceTintColor, Colors.transparent);
        expect(theme.cupertinoOverrideTheme?.primaryColor, channelAccent);
        expect(
          theme.pageTransitionsTheme.builders[TargetPlatform.iOS]?.runtimeType
              .toString(),
          'CupertinoPageTransitionsBuilder',
        );
      }
    });

    testWidgets(
      'iOS 平台下使用 NoSplash.splashFactory、透明按压色与 CupertinoPageTransitionsBuilder',
      (tester) async {
        await tester.pumpWidget(const HakoApp());
        await tester.pump();

        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        for (final theme in [app.theme!, app.darkTheme!]) {
          expect(theme.splashFactory, NoSplash.splashFactory);
          expect(theme.splashColor, Colors.transparent);
          expect(theme.highlightColor, Colors.transparent);
          expect(
            theme.pageTransitionsTheme.builders[TargetPlatform.iOS]?.runtimeType
                .toString(),
            'CupertinoPageTransitionsBuilder',
          );
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('深浅色主题在 HakoApp 下均能正常渲染', (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      for (final brightness in [Brightness.light, Brightness.dark]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpWidget(const HakoApp());
        // MaterialApp 内部 AnimatedTheme 切深浅色有 200ms 过渡，推进动画帧使其落位。
        await tester.pump(const Duration(milliseconds: 300));

        final scaffoldContext = tester.element(find.byType(Scaffold).first);
        final activeTheme = Theme.of(scaffoldContext);
        expect(activeTheme.brightness, brightness);
        expect(
          activeTheme.colorScheme.primary,
          ColorScheme.fromSeed(
            seedColor: channelAccent,
            brightness: brightness,
          ).primary,
        );
      }
    });

    testWidgets(
      'iOS 平台下确认弹窗和新建收藏夹弹窗使用 CupertinoAlertDialog 且兼容 TextField 输入',
      (tester) async {
        final db = SavedDatabase(NativeDatabase.memory());
        addTearDown(() => tester.runAsync(db.close));

        bool? confirmed;
        await tester.pumpWidget(
          MaterialApp(
            theme: HakoApp.buildTheme(
              Brightness.light,
              platform: TargetPlatform.iOS,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () async {
                        confirmed = await showChannelConfirmDialog(
                          context,
                          title: '删除收藏夹',
                          message: '确定删除吗？',
                          confirmLabel: '删除',
                          destructive: true,
                        );
                      },
                      child: const Text('打开确认'),
                    ),
                    TextButton(
                      onPressed: () => showCreateCollectionDialog(
                        context,
                        database: db,
                      ),
                      child: const Text('打开新建'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开确认'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'CupertinoAlertDialog',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();
        expect(confirmed, isTrue);

        await tester.tap(find.text('打开新建'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'CupertinoAlertDialog',
          ),
          findsOneWidget,
        );
        expect(find.byType(TextField), findsOneWidget);
        await tester.enterText(find.byType(TextField), '青绿收藏');
        await tester.tap(find.text('创建'));
        await tester.pumpAndSettle();

        final collections =
            await tester.runAsync(() => db.watchCollectionsWithCount().first);
        expect(collections?.map((c) => c.collection.name), ['青绿收藏']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });
}
