import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/filters/source_picker.dart';
import 'package:material_ui/material_ui.dart';

enum _Level { all, pixiv }

void main() {
  for (final reduced in [false, true]) {
    testWidgets('来源层级只改变高度，减少动态效果=$reduced', (tester) async {
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: Scaffold(
          body: SourcePicker<_Level>(
            root: _Level.all,
            levelBuilder: (level) => level == _Level.all
                ? SourcePickerLevel(entries: [
                    SourcePickerEntry.branch(label: '选择频道', next: _Level.pixiv),
                  ])
                : SourcePickerLevel(
                    title: '选择频道',
                    parent: _Level.all,
                    entries: [
                      SourcePickerEntry.option(
                        label: '热门推荐',
                        selected: false,
                        onTap: () {},
                      ),
                    ],
                  ),
          ),
        ),
      ));
      final size = find.byType(SourcePicker<_Level>);
      final animation = find.descendant(
        of: size,
        matching: find.byType(AnimatedSize),
      );
      final start = tester.getRect(size);
      if (reduced) {
        expect(animation, findsNothing);
      } else {
        expect(tester.widget<AnimatedSize>(animation.first).duration,
            const Duration(milliseconds: 280));
      }
      await tester.tap(find.text('选择频道'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      final during = tester.getRect(size);
      await tester.pumpAndSettle();
      final end = tester.getRect(size);
      expect(start.left, end.left);
      expect(end.height, greaterThan(start.height));
      expect(
          during.height, reduced ? equals(end.height) : lessThan(end.height));
      await tester.tap(find.byTooltip('返回上一级'));
      await tester.pumpAndSettle();
      expect(tester.getRect(size), start);
    });
  }

  testWidgets('source tree navigates independently of its draft selection',
      (tester) async {
    var selected = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => SourcePicker<_Level>(
            root: _Level.all,
            levelBuilder: (level) => switch (level) {
              _Level.all => SourcePickerLevel(
                  entries: [
                    SourcePickerEntry.branch(
                      label: 'Pixiv',
                      next: _Level.pixiv,
                      count: selected ? 1 : 0,
                    ),
                  ],
                ),
              _Level.pixiv => SourcePickerLevel(
                  title: 'Pixiv',
                  parent: _Level.all,
                  footnote: '测试环境提示',
                  entries: [
                    SourcePickerEntry.option(
                      label: '排行榜',
                      selected: selected,
                      onTap: () => setState(() => selected = !selected),
                    ),
                  ],
                ),
            },
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    expect(find.text('排行榜'), findsOneWidget);
    expect(find.text('测试环境提示'), findsOneWidget);
    await tester.tap(find.text('排行榜'));
    await tester.pumpAndSettle();
    expect(selected, isTrue);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.text('排行榜'), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets(
      'branch supports left toggle-all, partial state, row drill-in, and header action',
      (tester) async {
    final selected = <String>{};
    const items = ['关注', '热门'];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) {
            final allSelected = selected.length == items.length;
            final partiallySelected = selected.isNotEmpty && !allSelected;
            void toggleAll() => setState(() {
                  if (allSelected) {
                    selected.clear();
                  } else {
                    selected.addAll(items);
                  }
                });

            return SourcePicker<_Level>(
              root: _Level.all,
              levelBuilder: (level) => switch (level) {
                _Level.all => SourcePickerLevel(
                    entries: [
                      SourcePickerEntry.branch(
                        label: 'Pixiv',
                        next: _Level.pixiv,
                        count: selected.length,
                        selected: allSelected,
                        partiallySelected: partiallySelected,
                        onToggleAll: toggleAll,
                      ),
                    ],
                  ),
                _Level.pixiv => SourcePickerLevel(
                    title: 'Pixiv',
                    parent: _Level.all,
                    actionLabel: allSelected ? '取消全选' : '全选',
                    onAction: toggleAll,
                    entries: [
                      for (final item in items)
                        SourcePickerEntry.option(
                          label: item,
                          selected: selected.contains(item),
                          onTap: () => setState(() {
                            if (!selected.remove(item)) selected.add(item);
                          }),
                        ),
                    ],
                  ),
              },
            );
          },
        ),
      ),
    ));

    final toggleAllFinder = find.byTooltip('全选 Pixiv');
    expect(toggleAllFinder, findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank_rounded), findsOneWidget);
    final toggleSize = tester.getSize(toggleAllFinder);
    expect(toggleSize.width, greaterThanOrEqualTo(44));
    expect(toggleSize.height, greaterThanOrEqualTo(44));

    // Left toggle selects all items without leaving root.
    await tester.tap(toggleAllFinder);
    await tester.pumpAndSettle();
    expect(selected, {'关注', '热门'});
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);
    expect(find.byTooltip('取消全选 Pixiv'), findsOneWidget);
    expect(find.text('关注'), findsNothing);

    // Tapping again deselects all items.
    await tester.tap(find.byTooltip('取消全选 Pixiv'));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
    expect(find.byIcon(Icons.check_box_outline_blank_rounded), findsOneWidget);

    // Tapping row body enters sub-level.
    await tester.tap(find.text('Pixiv'));
    await tester.pumpAndSettle();
    expect(find.text('关注'), findsOneWidget);
    final headerAction = find.widgetWithText(TextButton, '全选');
    expect(headerAction, findsOneWidget);
    expect(tester.getSize(headerAction).height, greaterThanOrEqualTo(44));

    // Select one item, go back to check partial state.
    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(find.text('全选'), findsOneWidget);
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.indeterminate_check_box_rounded), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    // Left toggle from partial state selects remaining items.
    await tester.tap(find.byTooltip('全选 Pixiv'));
    await tester.pumpAndSettle();
    expect(selected, {'关注', '热门'});
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);

    // Drill in via chevron and toggle via header action.
    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '取消全选'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消全选'));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
    expect(find.widgetWithText(TextButton, '全选'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '全选'));
    await tester.pumpAndSettle();
    expect(selected, {'关注', '热门'});
    expect(find.widgetWithText(TextButton, '取消全选'), findsOneWidget);
  });
}
