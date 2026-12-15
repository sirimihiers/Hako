import 'package:cupertino_native_better/cupertino_native_better.dart'
    show CNTabBar, PlatformVersion;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/saved/saved_page.dart';

/// 模拟器上的底部导航测试：走真实的原生视图。
///
/// 原生标签栏被点击这一步没法在 Flutter 测试里做（它不在控件树里），
/// 这里只验证 Flutter 一侧：用哪种底栏、页面让出的高度、程序切换标签。
/// 真实点击和玻璃的外观看截图。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('iOS 26 及以上：用原生液态玻璃标签栏，页面让出的底部留白等于标签栏的高度', (tester) async {
    expect(
      PlatformVersion.isIOS26OrLater,
      isTrue,
      reason: '这个测试要在 iOS 26 及以上的模拟器上跑',
    );

    await tester.pumpWidget(const HakoApp());
    await _waitUntil(
      tester,
      () =>
          find.byType(CNTabBar).evaluate().isNotEmpty &&
          tester.getSize(find.byType(CNTabBar)).height > 60,
      what: '原生标签栏量出自己的高度',
    );

    expect(find.byType(NavigationBar), findsNothing);
    final barHeight = tester.getSize(find.byType(CNTabBar)).height;
    // 已保存页在 IndexedStack 里是藏着的，要把藏着的也找出来。
    final pageInset = MediaQuery.paddingOf(
      tester.element(find.byType(SavedPage, skipOffstage: false)),
    ).bottom;
    expect(pageInset, barHeight);
  });

  testWidgets('系统低于 iOS 26：仍用 Flutter 的底部导航', (tester) async {
    PlatformVersion.debugOverrideVersions(iosVersion: 25);
    addTearDown(PlatformVersion.reset);

    await tester.pumpWidget(const HakoApp());
    await tester.pump();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(CNTabBar), findsNothing);
  });

  testWidgets('发现页点「打开网页」以二级页面推入内置网页抓图页', (tester) async {
    await tester.pumpWidget(const HakoApp());
    await _waitUntil(
      tester,
      () => find.byType(CNTabBar).evaluate().isNotEmpty,
      what: '原生标签栏出现',
    );
    expect(tester.widget<CNTabBar>(find.byType(CNTabBar)).currentIndex, 0);

    await _waitUntil(
      tester,
      () => find.text('打开网页').evaluate().isNotEmpty,
      what: '发现页的空状态出现',
    );
    await tester.tap(find.text('打开网页'));
    await tester.pumpAndSettle();

    expect(find.byType(BrowserPage), findsOneWidget);
  });
}

/// 每 200 毫秒检查一次条件，超时就失败并说明在等什么。
Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String what,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('等不到：$what');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await tester.pump();
  }
}
