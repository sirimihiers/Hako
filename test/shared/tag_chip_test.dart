import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/channel_style.dart'
    show HakoColors, channelAccent, channelCardColor, channelDanger;
import 'package:hako/shared/filters/tag_chip.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('tag taps and long presses are passed back without owning state',
      (tester) async {
    var taps = 0;
    var longPresses = 0;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: TagChip(
          tag: 'original',
          included: true,
          excluded: false,
          onTap: () => taps++,
          onLongPress: () => longPresses++,
        ),
      ),
    ));

    final tag = find.text('#original');
    await tester.tap(tag);
    await tester.longPress(tag);
    expect(taps, 1);
    expect(longPresses, 1);
    final style = tester.widget<Text>(tag).style!;
    expect(style.color, HakoColors.onAccent);
    expect(style.fontWeight, FontWeight.w700);
    final body = tester.widget<Container>(find
        .ancestor(
          of: tag,
          matching: find.byType(Container),
        )
        .first);
    expect((body.decoration! as BoxDecoration).color, channelAccent);
  });

  for (final variant in TagChipVariant.values) {
    testWidgets('$variant preserves its exclusion surface in dark mode',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Center(
          child: TagChip(
            tag: 'sketch',
            included: false,
            excluded: true,
            onTap: () {},
            onLongPress: () {},
            variant: variant,
          ),
        ),
      ));

      final tag = find.text('-#sketch');
      final style = tester.widget<Text>(tag).style!;
      expect(style.color, HakoColors.dangerText(Brightness.dark));
      final body = tester.widget<Container>(find
          .ancestor(
            of: tag,
            matching: find.byType(Container),
          )
          .first);
      expect(
        (body.decoration! as BoxDecoration).color,
        Color.alphaBlend(
          channelDanger.withValues(
            alpha: variant == TagChipVariant.discover ? 0.22 : 0.14,
          ),
          channelCardColor(Brightness.dark),
        ),
      );
    });
  }
}
