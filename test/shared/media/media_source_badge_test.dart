import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/shared/media/media_source_badge.dart';

void main() {
  test('可编辑 SVG 源文件与原生绘制使用相同几何参数', () {
    final svg = File('assets/images/source_emblem.svg').readAsStringSync();

    expect(svg, contains('width="22"'));
    expect(svg, contains('height="22"'));
    expect(svg, contains('viewBox="0 0 22 22"'));
    expect(svg, contains('fill="none"'));
    expect(svg, contains('stroke="currentColor"'));
    expect(svg, contains('fill="currentColor"'));
    expect(svg, contains('fill-opacity="0.22"'));
    expect(svg, contains('stroke-width="1.6"'));
    expect(svg, contains('stroke-linecap="round"'));
    expect(svg, contains('stroke-linejoin="round"'));

    expect(
      MediaSourceBadgeGeometry.topPathData,
      'M11 3.2 L18.2 7.2 L11 11.2 L3.8 7.2 Z',
    );
    expect(
      MediaSourceBadgeGeometry.middlePathData,
      'M3.8 11.2 L11 15.2 L18.2 11.2',
    );
    expect(
      MediaSourceBadgeGeometry.bottomPathData,
      'M3.8 15.2 L11 19.2 L18.2 15.2',
    );
    expect(svg, contains('d="${MediaSourceBadgeGeometry.topPathData}"'));
    expect(svg, contains('d="${MediaSourceBadgeGeometry.middlePathData}"'));
    expect(svg, contains('d="${MediaSourceBadgeGeometry.bottomPathData}"'));
  });

  testWidgets('MediaSourceBadge 按共享尺寸原生绘制且不加载图片资源',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: MediaSourceBadge())),
      ),
    );

    expect(tester.getSize(find.byType(MediaSourceBadge)), const Size(22, 22));
    expect(
      find.descendant(
        of: find.byType(MediaSourceBadge),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(MediaSourceBadge),
        matching: find.byType(Image),
      ),
      findsNothing,
    );
  });
}
