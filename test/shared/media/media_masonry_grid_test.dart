import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/media/media_masonry_grid.dart';
import 'package:material_ui/material_ui.dart';

Widget _viewport({
  required double width,
  required int itemCount,
  required double Function(int) height,
  void Function()? onEstimate,
  void Function()? onBuild,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          height: 400,
          child: CustomScrollView(
            slivers: [
              MediaMasonryGrid<int>(
                items: List.generate(itemCount, (index) => index),
                estimatedHeight: (item) {
                  onEstimate?.call();
                  return height(item);
                },
                itemBuilder: (context, item) {
                  onBuild?.call();
                  return SizedBox(key: ValueKey(item), height: height(item));
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Finder _card(int index) => find.byKey(ValueKey(index));

void main() {
  test('两列平衡在估算高度相等时保持先左后右', () {
    final (left, right) = splitMediaMasonryColumns(
      const ['a', 'b', 'c', 'd', 'e'],
      (_) => 100,
    );
    expect(left, ['a', 'c', 'e']);
    expect(right, ['b', 'd']);
  });

  testWidgets('相同数据随滚动视口宽度扩列，手机保留原有留白', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    for (final (width, columns) in [
      (390.0, 2),
      (768.0, 3),
      (800.0, 4),
      (1080.0, 5),
      (1440.0, 6),
    ]) {
      await tester.pumpWidget(_viewport(
        width: width,
        itemCount: 12,
        height: (_) => 60,
      ));

      final columnWidth = (width - 12) / columns;
      for (var index = 0; index < columns; index++) {
        final topLeft = tester.getTopLeft(_card(index));
        expect(topLeft.dx, closeTo(12 + index * columnWidth, 0.001));
        expect(topLeft.dy, 6);
        expect(tester.getSize(_card(index)).width,
            closeTo(columnWidth - 12, 0.001));
      }
      expect(tester.getTopLeft(_card(columns)), const Offset(12, 78));
    }
  });

  testWidgets('宽屏最短列优先，追加时保留已布局作品的位置', (tester) async {
    const heights = [80.0, 40.0, 60.0, 20.0, 10.0, 100.0, 100.0];
    await tester.pumpWidget(_viewport(
      width: 800,
      itemCount: 6,
      height: (index) => heights[index],
    ));
    final original = [
      for (var index = 0; index < 6; index++) tester.getTopLeft(_card(index)),
    ];
    expect(original[4].dx, original[3].dx);
    expect(original[5].dx, original[3].dx);

    await tester.pumpWidget(_viewport(
      width: 800,
      itemCount: 7,
      height: (index) => heights[index],
    ));
    for (var index = 0; index < original.length; index++) {
      expect(tester.getTopLeft(_card(index)), original[index]);
    }
    expect(tester.getTopLeft(_card(6)).dx, original[1].dx);
  });

  testWidgets('滚动仅构建附近卡片并复用已有列分配', (tester) async {
    var estimates = 0;
    var builds = 0;
    await tester.pumpWidget(_viewport(
      width: 800,
      itemCount: 300,
      height: (_) => 100,
      onEstimate: () => estimates++,
      onBuild: () => builds++,
    ));
    expect(estimates, 300);
    final initialBuilds = builds;
    expect(initialBuilds, lessThan(300));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -650));
    await tester.pumpAndSettle();

    expect(estimates, 300);
    expect(builds, greaterThan(initialBuilds));
    expect(builds, lessThan(300));
  });

  testWidgets('相同条目重建时复用分列结果', (tester) async {
    final items = List.generate(300, (index) => index);
    var estimates = 0;

    Widget build() => MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 800,
                height: 400,
                child: CustomScrollView(
                  slivers: [
                    MediaMasonryGrid<int>(
                      items: items,
                      estimatedHeight: (_) {
                        estimates++;
                        return 100;
                      },
                      itemBuilder: (context, item) => SizedBox(
                        key: ValueKey(item),
                        height: 100,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(build());
    expect(estimates, 300);

    await tester.pumpWidget(build());
    expect(estimates, 300);
  });
}
