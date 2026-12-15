import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/shared/app_privacy_cover.dart';
import 'package:hako/shell/home_shell.dart';

void main() {
  testWidgets(
    '移动端失活会遮盖整个导航树，恢复后保持当前路由和状态',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(const HakoApp());
      final navigator = Navigator.of(tester.element(find.byType(HomeShell)));
      navigator.push<void>(MaterialPageRoute(
        builder: (_) => const Scaffold(
          body: TextField(decoration: InputDecoration(labelText: '测试输入')),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(find.byType(TextField), '当前输入');
      await tester.pump();

      // 用实际语义树断言遮盖效果：find.bySemanticsLabel 读取的是 RenderObject
      // 上可能残留的旧语义缓存，子树被 ExcludeSemantics 排除后仍可能匹配到。
      final coverLabel = find.semantics.byLabel('Hako 隐私遮盖');
      final inputLabel = find.semantics.byLabel('测试输入');
      final cover = find.bySemanticsLabel('Hako 隐私遮盖');
      expect(find.byType(AppPrivacyCover), findsOneWidget);
      expect(coverLabel, findsNothing);
      expect(inputLabel, findsOneWidget);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(coverLabel, findsOneWidget);
      expect(
          tester.getSize(cover), tester.getSize(find.byType(AppPrivacyCover)));
      expect(inputLabel, findsNothing);
      expect(navigator.canPop(), isTrue);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(coverLabel, findsOneWidget);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(coverLabel, findsNothing);
      expect(inputLabel, findsOneWidget);
      expect(find.text('当前输入'), findsOneWidget);
      expect(navigator.canPop(), isTrue);
    },
    variant:
        TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets('桌面应用失活时保持现有视图', (tester) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await tester.pumpWidget(const HakoApp());
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byType(AppPrivacyCover), findsNothing);
    expect(find.byType(HomeShell), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
