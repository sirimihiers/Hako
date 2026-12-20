import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/shared/channel_style.dart';

import '../support/hosted_mac_golden.dart';

void _onTap() {}
void _onFilterChanged(MediaKind? value) {}

void main() {
  useHostedMacGoldenComparator();
  for (final brightness in Brightness.values) {
    testWidgets('频道视觉基线 - ${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(450, 550);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const surface = Key('foundation-golden-surface');
      await tester.pumpWidget(
        MaterialApp(
          theme:
              HakoApp.buildTheme(brightness, platform: TargetPlatform.android),
          home: Scaffold(
            body: RepaintBoundary(
              key: surface,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ChannelBackdrop(
                    word: 'HAKO',
                    subtitle: 'HAKO // WIDGET FIXTURE',
                  ),
                  Positioned(
                    top: 45,
                    left: 23,
                    right: 23,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: ChannelMediaCard(
                            isVideo: false,
                            aspectRatio: 1.30,
                            media: const ColoredBox(color: Color(0xFF778B99)),
                            authorName: 'Fixture A',
                            sourceLabel: 'Local',
                            title: 'Sample image',
                            onTap: _onTap,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ChannelMediaCard(
                            isVideo: true,
                            aspectRatio: 0.88,
                            media: const ColoredBox(color: Color(0xFF566471)),
                            authorName: 'Fixture B',
                            sourceLabel: 'Local',
                            title: 'Sample video',
                            metaRight: '00:10',
                            onTap: _onTap,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Positioned(
                    bottom: 28,
                    left: 25,
                    child: ChannelFilterBubble(
                      selected: MediaKind.image,
                      onChanged: _onFilterChanged,
                    ),
                  ),
                  const Positioned(
                    bottom: 45,
                    right: 25,
                    child: ChannelPillBadge(label: 'Fixture'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/images/source_emblem.png'),
          tester.element(find.byKey(surface)),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(surface),
        matchesGoldenFile('goldens/hako_foundation_${brightness.name}.png'),
      );
    });
  }
}
