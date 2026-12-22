import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/design_system/design_system.dart';
import 'package:hako/shared/media/media_source_badge.dart';

void main() {
  test('MediaSourceBadgeGeometry 锁定与 source_emblem.svg 一致的坐标与描边参数', () {
    expect(MediaSourceBadgeGeometry.viewBox, 22.0);
    expect(MediaSourceBadgeGeometry.strokeWidth, 1.6);
    expect(MediaSourceBadgeGeometry.topFillOpacity, 0.22);
    expect(MediaSourceBadgeGeometry.topDiamond, const <Offset>[
      Offset(11.0, 3.2),
      Offset(18.2, 7.2),
      Offset(11.0, 11.2),
      Offset(3.8, 7.2),
    ]);
    expect(MediaSourceBadgeGeometry.middleChevron, const <Offset>[
      Offset(3.8, 11.2),
      Offset(11.0, 15.2),
      Offset(18.2, 11.2),
    ]);
    expect(MediaSourceBadgeGeometry.bottomChevron, const <Offset>[
      Offset(3.8, 15.2),
      Offset(11.0, 19.2),
      Offset(18.2, 15.2),
    ]);
  });

  testWidgets('MediaSourceBadge 使用矢量 CustomPaint 绘制且支持尺寸与主题切换', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: HakoTheme.build(Brightness.light),
        home: const Scaffold(
          body: Center(child: MediaSourceBadge()),
        ),
      ),
    );

    final badgeFinder = find.byType(MediaSourceBadge);
    expect(badgeFinder, findsOneWidget);
    expect(
      find.descendant(of: badgeFinder, matching: find.byType(Image)),
      findsNothing,
    );
    final lightPaint = tester.widget<CustomPaint>(
      find.descendant(of: badgeFinder, matching: find.byType(CustomPaint)),
    );
    expect(
      find.descendant(of: badgeFinder, matching: find.byType(ExcludeSemantics)),
      findsOneWidget,
    );
    expect(tester.getSize(badgeFinder), const Size(22, 22));

    await tester.pumpWidget(
      MaterialApp(
        theme: HakoTheme.build(Brightness.dark),
        home: const Scaffold(
          body: Center(child: MediaSourceBadge(size: 32)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final darkPaint = tester.widget<CustomPaint>(
      find.descendant(of: badgeFinder, matching: find.byType(CustomPaint)),
    );
    expect(tester.getSize(badgeFinder), const Size(32, 32));
    expect(darkPaint.painter!.shouldRepaint(lightPaint.painter!), isTrue);
  });

  testWidgets('MediaSourceBadge 透明色按 alpha 相乘不留残影，非正/非有限尺寸安全降级为零尺寸',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RepaintBoundary(
                  key: key,
                  child: const MediaSourceBadge(
                    size: 24,
                    color: Colors.transparent,
                  ),
                ),
                const MediaSourceBadge(
                  key: ValueKey('zero'),
                  size: 0,
                ),
                const MediaSourceBadge(
                  key: ValueKey('negative'),
                  size: -12,
                ),
                const MediaSourceBadge(
                  key: ValueKey('nan'),
                  size: double.nan,
                ),
                const MediaSourceBadge(
                  key: ValueKey('inf'),
                  size: double.infinity,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const ValueKey('zero'))), Size.zero);
    expect(tester.getSize(find.byKey(const ValueKey('negative'))), Size.zero);
    expect(tester.getSize(find.byKey(const ValueKey('nan'))), Size.zero);
    expect(tester.getSize(find.byKey(const ValueKey('inf'))), Size.zero);

    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        image.dispose();
      }
    });
    expect(bytes, isNotNull);
    final raw = bytes!.buffer.asUint8List();
    var maxAlpha = 0;
    for (var i = 3; i < raw.length; i += 4) {
      if (raw[i] > maxAlpha) maxAlpha = raw[i];
    }
    expect(maxAlpha, 0, reason: 'Colors.transparent 不得绘制可见顶部菱形填充');
  });

  testWidgets('ChannelBackdrop 在 320px 窄屏、横屏与 1024px 平板尺寸下渲染无异常',
      (tester) async {
    for (final size in const [
      Size(320, 568),
      Size(844, 390),
      Size(1024, 768),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: HakoTheme.build(Brightness.light),
          home: const Scaffold(
            body: ChannelBackdrop(
              word: 'HAKO',
              subtitle: 'DISCOVER // TEST',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'size=$size');
      expect(
        find.descendant(
          of: find.byType(ChannelBackdrop),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
    }
  });
}
