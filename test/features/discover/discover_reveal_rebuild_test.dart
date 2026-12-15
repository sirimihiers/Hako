import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/media/media_masonry_grid.dart';
import 'package:hako/shared/media/sensitive_reveal.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('揭开单卡只重建目标卡片，不重新分列', (tester) async {
    final reveal = MediaRevealController<String>();
    addTearDown(reveal.dispose);
    final builds = <String, int>{'a': 0, 'b': 0, 'c': 0, 'd': 0};
    var estimates = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              MediaMasonryGrid<String>(
                items: const ['a', 'b', 'c', 'd'],
                estimatedHeight: (item) {
                  estimates++;
                  return 100;
                },
                itemBuilder: (context, item) => SensitiveRevealBuilder<String>(
                  key: ValueKey(item),
                  reveal: reveal,
                  itemId: item,
                  builder: (context, revealed) {
                    builds[item] = builds[item]! + 1;
                    return SizedBox(
                      height: 100,
                      child: Text('$item:$revealed'),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(estimates, 4);
    expect(builds.values.every((count) => count == 1), isTrue);

    reveal.reveal('a');
    await tester.pump();

    expect(builds['a'], 2);
    expect(builds['b'], 1);
    expect(builds['c'], 1);
    expect(builds['d'], 1);
    expect(estimates, 4);
    expect(find.text('a:true'), findsOneWidget);
  });
}
