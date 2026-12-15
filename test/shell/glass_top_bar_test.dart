import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/tokens/hako_interaction.dart';
import 'package:hako/shared/glass_top_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('顶栏大标题与居中标题过渡进度随滚动单调平滑变化', () {
    expect(largeTitleFadeOutProgress(0.0), 0.0);
    expect(largeTitleFadeOutProgress(0.20), 0.0);
    expect(largeTitleFadeOutProgress(0.50), greaterThan(0.0));
    expect(largeTitleFadeOutProgress(0.50), lessThan(1.0));
    expect(largeTitleFadeOutProgress(0.72), 1.0);
    expect(largeTitleFadeOutProgress(1.0), 1.0);

    expect(inlineTitleEnterProgress(0.0), 0.0);
    expect(inlineTitleEnterProgress(0.35), 0.0);
    expect(inlineTitleEnterProgress(0.70), greaterThan(0.0));
    expect(inlineTitleEnterProgress(0.70), lessThan(1.0));
    expect(inlineTitleEnterProgress(1.0), 1.0);
  });

  testWidgets('LargeTitleSliver 与 TopBarActionGroup 随滚动正常渲染', (tester) async {
    final controller = NotifyingScrollController();
    addTearDown(controller.dispose);
    expect(titleCollapseProgress(controller), 1.0);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            appBar: glassAwareAppBar(
              context,
              title: topBarTitle('发现', controller),
              actions: [
                TopBarActionGroup(
                  actions: [
                    TopBarAction(
                      tooltip: '刷新',
                      icon: Icons.refresh,
                      symbol: 'arrow.clockwise',
                      onPressed: () {},
                    ),
                    TopBarAction(
                      tooltip: '筛选',
                      icon: Icons.visibility_off_outlined,
                      symbol: 'eye.slash',
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
            body: CustomScrollView(
              controller: controller,
              slivers: [
                LargeTitleSliver(title: '发现', controller: controller),
                const SliverToBoxAdapter(child: SizedBox(height: 800)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(titleCollapseProgress(controller), 0.0);
    controller.jumpTo(largeTitleHeight / 2);
    await tester.pump();
    expect(titleCollapseProgress(controller), closeTo(0.5, 0.01));

    controller.jumpTo(largeTitleHeight);
    await tester.pump();
    expect(titleCollapseProgress(controller), 1.0);
  });

  testWidgets('非玻璃顶栏双击标题与空白工具栏回顶，状态栏与禁用按钮不误触发，且无障碍操作完整',
      (tester) async {
    var doubleTapCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: 24),
          ),
          child: Builder(
            builder: (context) => Scaffold(
              extendBodyBehindAppBar: true,
              appBar: glassAwareAppBar(
                context,
                level: ChannelBarLevel.primary,
                title: const Text('发现'),
                onDoubleTap: () => doubleTapCount++,
                actions: [
                  const TopBarAction(
                    tooltip: '禁用按钮',
                    icon: Icons.refresh,
                    symbol: 'arrow.clockwise',
                    onPressed: null,
                  ),
                  TopBarAction(
                    tooltip: '可用按钮',
                    icon: Icons.tune,
                    symbol: 'slider.horizontal.3',
                    onPressed: () {},
                  ),
                ],
              ),
              body: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );

    final semanticsHandle = tester.ensureSemantics();
    try {
      // 1. 标题保留「回到顶部」自定义语义操作。
      final semanticsNode = tester.getSemantics(find.text('发现'));
      final data = semanticsNode.getSemanticsData();
      expect(
        data.customSemanticsActionIds,
        contains(CustomSemanticsAction.getIdentifier(
          const CustomSemanticsAction(label: '回到顶部'),
        )),
      );
    } finally {
      semanticsHandle.dispose();
    }

    // 2. 按钮保持 >= 44pt 最小触控热区。
    final disabledAction = find.byTooltip('禁用按钮');
    final enabledAction = find.byTooltip('可用按钮');
    expect(
      tester.getSize(disabledAction).width,
      greaterThanOrEqualTo(HakoInteraction.minTapTarget),
    );
    expect(
      tester.getSize(disabledAction).height,
      greaterThanOrEqualTo(HakoInteraction.minTapTarget),
    );
    expect(
      tester.getSize(enabledAction).width,
      greaterThanOrEqualTo(HakoInteraction.minTapTarget),
    );

    // 3. 双击标题触发回顶。
    await tester.tap(find.text('发现'));
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(doubleTapCount, 1);

    // 4. 双击工具栏空白处触发回顶。
    final barRect = tester.getRect(find.byType(AppBar));
    final emptyToolbarPoint = Offset(barRect.center.dx, barRect.bottom - 16);
    await tester.tapAt(emptyToolbarPoint);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(emptyToolbarPoint);
    await tester.pumpAndSettle();
    expect(doubleTapCount, 2);

    // 5. 双击状态栏区域不触发回顶。
    final statusBarPoint = Offset(barRect.center.dx, 12);
    await tester.tapAt(statusBarPoint);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(statusBarPoint);
    await tester.pumpAndSettle();
    expect(doubleTapCount, 2);

    // 6. 双击禁用按钮不穿透触发回顶。
    final disabledCenter = tester.getCenter(disabledAction);
    await tester.tapAt(disabledCenter);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(disabledCenter);
    await tester.pumpAndSettle();
    expect(doubleTapCount, 2);
  });
}
