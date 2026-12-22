import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/design_system.dart';
import 'package:hako/shared/media/channel_detail_motion.dart';
import 'package:material_ui/material_ui.dart';

const Color _barrier = Color(0x99000000);

Future<void> _pumpHost(
  WidgetTester tester, {
  bool disableAnimations = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
      ),
      child: child!,
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showChannelImageMotionSheet(
              context,
              color: const Color(0xFF101418),
              barrier: _barrier,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              builder: (context, wrapHandle) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: SizedBox(
                  width: double.infinity,
                  height: 180,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      wrapHandle(const ChannelSheetHandle()),
                      const SizedBox(height: 12),
                      const Text('详情面板'),
                    ],
                  ),
                ),
              ),
            ),
            child: const Text('打开详情'),
          ),
        ),
      ),
    ),
  ));
}

Future<void> _openSheet(
  WidgetTester tester, {
  bool disableAnimations = false,
}) async {
  await _pumpHost(tester, disableAnimations: disableAnimations);
  await tester.tap(find.text('打开详情'));
  await tester.pumpAndSettle();
}

ColoredBox _barrierBox(WidgetTester tester) => tester.widget<ColoredBox>(
      find.byKey(const ValueKey('channel-motion-barrier')),
    );

void main() {
  testWidgets('点击面板外遮罩关闭详情面板，面板内点击不关闭', (tester) async {
    await _openSheet(tester);
    expect(find.text('详情面板'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('channel-motion-barrier')), findsOneWidget);

    await tester.tapAt(const Offset(400, 560));
    await tester.pumpAndSettle();
    expect(find.text('详情面板'), findsOneWidget);

    await tester.tapAt(const Offset(40, 40));
    await tester.pumpAndSettle();
    expect(find.text('详情面板'), findsNothing);
  });

  testWidgets('下拉未达阈值松手后弹簧回弹归零，遮罩透明度恢复', (tester) async {
    await _openSheet(tester);
    final handle = find.byType(ChannelSheetHandle);
    final start = tester.getCenter(handle);
    final initialAlpha = _barrierBox(tester).color.a;

    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(0, 20));
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    final dragged = tester.getCenter(handle).dy - start.dy;
    expect(dragged, greaterThan(30));
    expect(dragged, lessThan(50));
    expect(_barrierBox(tester).color.a, lessThan(initialAlpha));

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('详情面板'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('详情面板'), findsOneWidget);
    expect(tester.getCenter(handle).dy, closeTo(start.dy, 0.5));
    expect(_barrierBox(tester).color.a, closeTo(initialAlpha, 0.001));
  });

  testWidgets('下拉超过 90dp 或快速下滑松手关闭详情面板', (tester) async {
    await _openSheet(tester);
    final handle = find.byType(ChannelSheetHandle);
    final start = tester.getCenter(handle);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(0, 55));
    await gesture.moveBy(const Offset(0, 55));
    await tester.pump();
    expect(tester.getCenter(handle).dy, greaterThan(start.dy + 90));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('详情面板'), findsNothing);

    // 位移不足 90dp，但快速下滑的速度超过阈值也会关闭。
    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(ChannelSheetHandle),
      const Offset(0, 60),
      1200,
    );
    await tester.pumpAndSettle();
    expect(find.text('详情面板'), findsNothing);
  });

  testWidgets('减弱动效时零时长入退场、仅平移不缩放，松手立即归零', (tester) async {
    await _pumpHost(tester, disableAnimations: true);
    await tester.tap(find.text('打开详情'));
    await tester.pump();
    expect(find.text('详情面板'), findsOneWidget);

    final handle = find.byType(ChannelSheetHandle);
    final start = tester.getCenter(handle);
    final initialAlpha = _barrierBox(tester).color.a;
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(0, 20));
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    // 关闭微缩：手柄下移严格等于拖拽位移。
    expect(tester.getCenter(handle).dy - start.dy, closeTo(40, 0.05));
    expect(_barrierBox(tester).color.a, lessThan(initialAlpha));

    await gesture.up();
    await tester.pump();
    // 减弱动效下直接归零，不启动弹簧动画。
    expect(tester.getCenter(handle).dy, closeTo(start.dy, 0.05));

    final second = await tester.startGesture(start);
    await second.moveBy(const Offset(0, 55));
    await second.moveBy(const Offset(0, 55));
    await second.up();
    await tester.pump();
    expect(find.text('详情面板'), findsNothing);
  });
}
