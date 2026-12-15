import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hako/app.dart';

import 'support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() {
    // 网页页会创建内置浏览器。单元测试没有原生层，换成空白占位。
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  testWidgets('应用启动后默认停在发现页，并能切换到其他三个主页面', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const HakoApp());

    NavigationBar navigationBar() =>
        tester.widget<NavigationBar>(find.byType(NavigationBar));

    expect(navigationBar().selectedIndex, 0);

    const labels = ['搜索', '收藏库', '设置'];
    for (var i = 0; i < labels.length; i++) {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(labels[i]),
        ),
      );
      // 已保存页的加载指示器会一直动画，这里只推进一帧，不等待动画结束。
      await tester.pump();

      expect(navigationBar().selectedIndex, i + 1);
    }
  });
}
