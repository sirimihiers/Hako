import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/channel/channel_scaffold.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/glass_top_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
        'keeps fixed backdrop, full-width frosted top bar, and extendBodyBehindAppBar in $brightness',
        (tester) async {
      const backdropKey = ValueKey('test-backdrop');
      const contentKey = ValueKey('test-content');
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      var actionPressed = false;
      var doubleTapCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: ChannelScaffold(
            title: const Text('频道'),
            backdrop: const SizedBox(key: backdropKey),
            onTopBarDoubleTap: () => doubleTapCount++,
            actions: [
              IconButton(
                tooltip: '频道操作',
                icon: const Icon(Icons.refresh),
                onPressed: () => actionPressed = true,
              ),
            ],
            body: ListView.builder(
              key: contentKey,
              controller: scroll,
              itemExtent: 84,
              itemCount: 30,
              itemBuilder: (_, index) => Text('item $index'),
            ),
          ),
        ),
      );

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      final stack = scaffold.body! as Stack;
      expect((stack.children.first as Positioned).child.key, backdropKey);
      expect(stack.children.last.key, contentKey);
      expect(scaffold.extendBodyBehindAppBar, isTrue);
      expect(
        Theme.of(tester.element(find.byKey(contentKey)))
            .scaffoldBackgroundColor,
        channelBackground(brightness),
      );

      final bar = find.byType(AppBar);
      final appBar = tester.widget<AppBar>(bar);
      expect(appBar.backgroundColor, Colors.transparent);
      expect(appBar.surfaceTintColor, Colors.transparent);
      expect(appBar.elevation, 0);
      expect(appBar.scrolledUnderElevation, 0);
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
      if (!useGlassTopBar) {
        final blur = find.descendant(
          of: bar,
          matching: find.byType(BackdropFilter),
        );
        expect(blur, findsOneWidget);
        expect(tester.getRect(blur).width, tester.getRect(bar).width);
      }

      final backdrop = find.byKey(backdropKey);
      final before = tester.getRect(backdrop);
      await tester.drag(find.byKey(contentKey), const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(tester.getRect(backdrop), before);

      await tester.tap(find.byTooltip('频道操作'));
      expect(actionPressed, isTrue);

      await tester.tap(find.text('频道'));
      await tester.pump(const Duration(milliseconds: 70));
      await tester.tap(find.text('频道'));
      await tester.pumpAndSettle();
      expect(doubleTapCount, 1);
    });
  }
}
