import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/channel_filter_popup.dart';

void main() {
  Future<void> openPopup(
    WidgetTester tester, {
    double top = 40,
    bool disableAnimations = false,
  }) async {
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Stack(children: [
          Positioned(
            left: 30,
            top: top,
            child: Builder(builder: (anchorContext) {
              return TextButton(
                onPressed: () async {
                  final result = await showChannelFilterPopup<String>(
                    context: anchorContext,
                    anchorContext: anchorContext,
                    builder: (context) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('筛选面板'),
                        Flexible(
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: 50,
                            itemBuilder: (context, index) => ListTile(
                              title: Text('选项 $index'),
                              onTap: () => Navigator.pop(context, '已选择'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (anchorContext.mounted && result != null) {
                    ScaffoldMessenger.of(anchorContext)
                        .showSnackBar(SnackBar(content: Text(result)));
                  }
                },
                child: const Text('#'),
              );
            }),
          ),
        ]),
      ),
    ));
    await tester.tap(find.text('#'));
    await tester.pumpAndSettle();
  }

  testWidgets('锚点下方展开并约束长内容，选择后返回结果', (tester) async {
    await openPopup(tester);
    expect(tester.getTopLeft(find.text('筛选面板')).dy,
        greaterThan(tester.getBottomLeft(find.text('#')).dy));
    expect(
        tester.getBottomLeft(find.byType(ListView)).dy, lessThanOrEqualTo(588));
    await tester.tap(find.text('选项 0'));
    await tester.pumpAndSettle();
    expect(find.text('已选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('锚点靠下时向上展开，点击外部关闭', (tester) async {
    await openPopup(tester, top: 530);
    expect(tester.getBottomLeft(find.byType(ListView)).dy,
        lessThan(tester.getTopLeft(find.text('#')).dy));
    await tester.tapAt(const Offset(790, 10));
    await tester.pumpAndSettle();
    expect(find.text('筛选面板'), findsNothing);
  });

  testWidgets('视口尺寸变化后重新定位到移动的锚点', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomLeft,
          child: Builder(
              builder: (anchorContext) => TextButton(
                    onPressed: () => showChannelFilterPopup<void>(
                      context: anchorContext,
                      anchorContext: anchorContext,
                      builder: (_) =>
                          const SizedBox(height: 80, child: Text('面板')),
                    ),
                    child: const Text('#'),
                  )),
        ),
      ),
    ));
    await tester.tap(find.text('#'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(320, 360));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('面板')).dy,
        lessThan(tester.getTopLeft(find.text('#')).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Escape 关闭浮层', (tester) async {
    await openPopup(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('筛选面板'), findsNothing);
  });

  testWidgets('正常模式使用 BackdropFilter，减弱动效时跳过模糊并零时长入退场', (tester) async {
    await openPopup(tester);
    expect(find.text('筛选面板'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tapAt(const Offset(790, 10));
    await tester.pumpAndSettle();
    expect(find.text('筛选面板'), findsNothing);

    await openPopup(tester, disableAnimations: true);
    expect(find.text('筛选面板'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);

    // 退场也是零时长：Escape 后下一帧即移除。
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('筛选面板'), findsNothing);
  });
}
