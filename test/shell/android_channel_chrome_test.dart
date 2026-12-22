import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/channel/channel_scaffold.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/glass_top_bar.dart';
import 'package:hako/shell/home_shell.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_inappwebview_platform.dart';

const _purpleSeed = Color(0xFF6750A4);

ThemeData _testTheme(Brightness brightness) => ThemeData(
      colorSchemeSeed: _purpleSeed,
      brightness: brightness,
      useMaterial3: true,
    );

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  group('非玻璃平台顶栏（Android / 桌面）与频道内容页视觉统一', () {
    for (final brightness in Brightness.values) {
      testWidgets('glassAwareAppBar 在 ${brightness.name} 主题下使用频道冷灰风格且无紫色 tint',
          (tester) async {
        expect(useGlassTopBar, isFalse);
        final theme = _testTheme(brightness);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (context) => Scaffold(
                appBar: glassAwareAppBar(
                  context,
                  title: const Text('发现'),
                  actions: [
                    TopBarAction(
                      tooltip: '刷新',
                      icon: Icons.refresh,
                      symbol: 'arrow.clockwise',
                      onPressed: () {},
                    ),
                  ],
                ),
                body: const SizedBox.shrink(),
              ),
            ),
          ),
        );

        final appBar = tester.widget<AppBar>(find.byType(AppBar));
        expect(appBar.backgroundColor, channelBackground(brightness));
        expect(appBar.surfaceTintColor, Colors.transparent);
        expect(appBar.elevation, 0);
        expect(appBar.scrolledUnderElevation, 0);

        final border = appBar.shape as Border?;
        expect(border, isNotNull);
        expect(border!.bottom.color, channelCardBorder(brightness));
        expect(border.bottom.width, greaterThan(0));

        expect(appBar.titleTextStyle?.fontWeight, FontWeight.w700);
        expect(appBar.titleTextStyle?.color, theme.colorScheme.onSurface);
        expect(appBar.actionsIconTheme?.color, theme.colorScheme.onSurface);
      });

      for (final level in [
        ChannelBarLevel.primary,
        ChannelBarLevel.secondary,
      ]) {
        testWidgets(
            'glassAwareAppBar(${level.name}) 在 ${brightness.name} 主题下使用全宽毛玻璃底且无紫色 tint 与胶囊',
            (tester) async {
          expect(useGlassTopBar, isFalse);
          final theme = _testTheme(brightness);

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Builder(
                builder: (context) => Scaffold(
                  extendBodyBehindAppBar: true,
                  appBar: glassAwareAppBar(
                    context,
                    level: level,
                    title: const Text('发现'),
                    actions: [
                      TopBarAction(
                        tooltip: '刷新',
                        icon: Icons.refresh,
                        symbol: 'arrow.clockwise',
                        onPressed: () {},
                      ),
                    ],
                  ),
                  body: const SizedBox.shrink(),
                ),
              ),
            ),
          );

          final bar = find.byType(AppBar);
          final appBar = tester.widget<AppBar>(bar);
          expect(appBar.backgroundColor, Colors.transparent);
          expect(appBar.surfaceTintColor, Colors.transparent);
          expect(appBar.elevation, 0);
          expect(appBar.scrolledUnderElevation, 0);
          expect(appBar.centerTitle, isFalse);
          expect(appBar.titleTextStyle?.fontWeight, FontWeight.w700);
          expect(appBar.titleTextStyle?.color, theme.colorScheme.onSurface);
          expect(appBar.actionsIconTheme?.color, theme.colorScheme.onSurface);

          expect(
            find.descendant(
              of: bar,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Material &&
                    w.type == MaterialType.canvas &&
                    w.shape is StadiumBorder,
              ),
            ),
            findsNothing,
          );

          final blur = find.descendant(
            of: bar,
            matching: find.byType(BackdropFilter),
          );
          expect(blur, findsOneWidget);
          expect(tester.getRect(blur), tester.getRect(bar));
          expect(
            find.ancestor(of: blur, matching: find.byType(ClipRect)),
            findsOneWidget,
          );

          final surface = tester.widget<DecoratedBox>(
            find
                .descendant(of: blur, matching: find.byType(DecoratedBox))
                .first,
          );
          final decoration = surface.decoration as BoxDecoration;
          final expectedAlpha = brightness == Brightness.dark ? 0.78 : 0.74;
          expect(
            decoration.color,
            channelBackground(brightness).withValues(alpha: expectedAlpha),
          );
          final bottomBorder = (decoration.border as Border?)?.bottom;
          expect(bottomBorder, isNotNull);
          expect(bottomBorder!.color, channelCardBorder(brightness));
          expect(bottomBorder.width, 0.75);
        });
      }
    }
  });

  testWidgets('减少动态效果时底栏即时选中，跨页和重复点击保留原页面状态', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: const HomeShell(),
    ));
    await tester.pump();
    final nav = find.byType(NavigationBar);
    final stack = find.byType(IndexedStack).first;
    final first = tester.widget<IndexedStack>(stack).children.first;
    final state = tester.state(find.byWidget(first));
    for (final index in [1, 2, 3, 0, 0]) {
      final bar = tester.widget<NavigationBar>(nav);
      expect(bar.animationDuration, Duration.zero);
      bar.onDestinationSelected!(index);
      await tester.pump();
      expect(tester.widget<NavigationBar>(nav).selectedIndex, index);
      expect(tester.widget<IndexedStack>(stack).index, index);
    }
    final current = tester.widget<IndexedStack>(stack).children.first;
    expect(tester.state(find.byWidget(current)), same(state));
    expect(tester.takeException(), isNull);
  });

  group('非玻璃平台 HomeShell 底栏（Android / 桌面）与频道内容页视觉统一', () {
    for (final brightness in Brightness.values) {
      testWidgets('HomeShell 底栏在 ${brightness.name} 主题下使用频道卡片底色与青绿强调色',
          (tester) async {
        final theme = _testTheme(brightness);
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const HomeShell(),
          ),
        );
        await tester.pump();

        final navBarFinder = find.byType(NavigationBar);
        expect(navBarFinder, findsOneWidget);

        final navBar = tester.widget<NavigationBar>(navBarFinder);
        expect(navBar.animationDuration, const Duration(milliseconds: 300));
        expect(navBar.backgroundColor, channelCardColor(brightness));
        expect(navBar.surfaceTintColor, Colors.transparent);
        expect(navBar.elevation, 0);

        final indicatorColor = navBar.indicatorColor;
        expect(indicatorColor, isNotNull);
        expect(indicatorColor!.r, closeTo(channelAccent.r, 0.001));
        expect(indicatorColor.g, closeTo(channelAccent.g, 0.001));
        expect(indicatorColor.b, closeTo(channelAccent.b, 0.001));
        expect(indicatorColor.a, greaterThan(0));
        expect(indicatorColor.a, lessThan(1));

        final navTheme = tester.widget<NavigationBarTheme>(
          find.ancestor(
            of: navBarFinder,
            matching: find.byType(NavigationBarTheme),
          ),
        );
        expect(navTheme.data.backgroundColor, channelCardColor(brightness));
        expect(navTheme.data.surfaceTintColor, Colors.transparent);
        expect(
          navTheme.data.iconTheme?.resolve({WidgetState.selected})?.color,
          HakoColors.accentText(brightness),
        );
        expect(
          navTheme.data.labelTextStyle?.resolve({WidgetState.selected})?.color,
          HakoColors.accentText(brightness),
        );
        expect(
          navTheme.data.iconTheme?.resolve({})?.color,
          isNot(theme.colorScheme.primary),
        );

        final borderDecoratedBox = tester.widget<DecoratedBox>(
          find
              .ancestor(
                of: navBarFinder,
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final decoration = borderDecoratedBox.decoration as BoxDecoration;
        final topBorder = (decoration.border as Border?)?.top;
        expect(topBorder, isNotNull);
        expect(topBorder!.color, channelCardBorder(brightness));
        expect(topBorder.width, greaterThan(0));
      });
    }
  });

  for (final reduced in [false, true]) {
    testWidgets('一级页全宽毛玻璃顶栏无胶囊且支持动态效果降级，减少动态效果=$reduced', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: ChannelScaffold(
              title: const Text('搜索'),
              actions: [
                TopBarAction(
                  tooltip: '筛选',
                  icon: Icons.tune,
                  symbol: 'line.3.horizontal.decrease',
                  onPressed: () {},
                ),
              ],
              body: Builder(
                builder: (bodyContext) => Padding(
                  padding: EdgeInsets.only(top: channelTopInset(bodyContext)),
                  child: const Align(
                    alignment: Alignment.topCenter,
                    child: Text('空状态'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      final bar = find.byType(AppBar);
      final appBar = tester.widget<AppBar>(bar);
      expect(appBar.backgroundColor, Colors.transparent);
      final caps = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Material &&
              w.type == MaterialType.canvas &&
              w.shape is StadiumBorder,
        ),
      );
      final blurs =
          find.descendant(of: bar, matching: find.byType(BackdropFilter));
      expect(caps, findsNothing);
      expect(blurs, findsNWidgets(reduced ? 0 : 1));
      if (!reduced) {
        expect(find.ancestor(of: blurs, matching: find.byType(ClipRect)),
            findsOneWidget);
        expect(tester.getRect(blurs), tester.getRect(bar));
      }
      final surface = tester.widget<DecoratedBox>(
        find.descendant(of: bar, matching: find.byType(DecoratedBox)).first,
      );
      final decoration = surface.decoration as BoxDecoration;
      expect(decoration.color!.a, closeTo(reduced ? 1.0 : 0.74, 0.01));
      final bottomBorder = (decoration.border as Border?)?.bottom;
      expect(bottomBorder?.width, 0.75);
      expect(
        tester.getBottomLeft(bar).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('空状态')).dy),
      );
      expect(find.text('Hako'), findsNothing);
    });
  }

  testWidgets('二级页保留返回、全宽毛玻璃顶栏、无胶囊和可点操作，返回后仍在原路由', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            child: const Text('下一页'),
            onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
              builder: (context) => Scaffold(
                extendBodyBehindAppBar: true,
                appBar: glassAwareAppBar(
                  context,
                  level: ChannelBarLevel.secondary,
                  title: const Text('来源管理'),
                  actions: [
                    TopBarAction(
                      icon: Icons.add,
                      symbol: 'plus',
                      tooltip: '添加来源',
                      onPressed: () => tapped = true,
                    ),
                  ],
                ),
              ),
            )),
          ),
        ),
      ),
    );
    await tester.tap(find.text('下一页'));
    await tester.pumpAndSettle();
    final bar = find.byType(AppBar);
    final back = find.byType(BackButton);
    expect(tester.getSize(back), const Size.square(44));
    expect(
      find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Material &&
              w.type == MaterialType.canvas &&
              w.shape is StadiumBorder,
        ),
      ),
      findsNothing,
    );
    final blur =
        find.descendant(of: bar, matching: find.byType(BackdropFilter));
    expect(blur, findsOneWidget);
    expect(tester.getRect(blur), tester.getRect(bar));
    await tester.tap(find.byTooltip('添加来源'));
    expect(tapped, isTrue);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('下一页'), findsOneWidget);
  });
}
