import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/discover_page.dart';
import 'package:hako/shared/image_viewer_page.dart';
import 'package:hako/shared/media/channel_detail_sheet.dart';
import 'package:hako/shared/media/channel_media_detail.dart';
import 'package:hako/shared/media/local_author_follows.dart';
import 'package:hako/shell/home_shell.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() => InAppWebViewPlatform.instance = FakeInAppWebViewPlatform());

  testWidgets('宽屏侧栏和键盘切换四个主标签', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeShell()));
    await tester.pump();
    expect(find.byType(NavigationRail), findsOneWidget);
    for (final (index, key) in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
    ].indexed) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(
          tester
              .widget<NavigationRail>(find.byType(NavigationRail))
              .selectedIndex,
          index);
    }
  });

  testWidgets('全屏画廊支持方向键、边缘按钮和 Esc', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final image = MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6kwAAAAASUVORK5CYII=',
    ));
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => ChannelImageViewerPage(
                                imageProvider: image,
                                loadGallery: (_, __, ___, {retryPage}) async =>
                                    [image, image],
                              ))),
                  child: const Text('打开画廊'),
                ))));
    await tester.tap(find.text('打开画廊'));
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(
        tester.getSize(find.byTooltip('下一张')).width, greaterThanOrEqualTo(44));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ChannelImageViewerPage), findsNothing);
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('详情在 ${size.width} 宽度下排列媒体与标题', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                        onPressed: () => showChannelMediaDetail(
                            context,
                            ChannelMediaDetail(
                              isVideo: false,
                              authorName: '作者',
                              sourceLabel: 'fixture',
                              pageUrl: 'https://example.test/',
                              title: '测试标题',
                              preview: const SizedBox(
                                  key: Key('preview'), height: 100),
                              localFollows: LocalAuthorFollows.memory(),
                            )),
                        child: const Text('打开'),
                      )))));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final media = tester.getRect(find.byKey(const Key('preview')));
      final title = tester.getRect(find.text('测试标题'));
      if (size.width >= 720) {
        expect(media.right, lessThan(title.left));
      } else {
        expect(media.bottom, lessThan(title.top));
      }
    });
  }

  testWidgets('HomeShell 横竖屏跨 768px 切换时不销毁标签页状态', (tester) async {
    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: HomeShell()));
    await tester.pump();
    final beforeElement = tester.element(find.byType(DiscoverPage));
    expect(beforeElement.mounted, isTrue);

    tester.view.physicalSize = const Size(914, 411);
    await tester.pump();
    expect(find.byType(NavigationRail), findsOneWidget);
    final landscapeElement = tester.element(find.byType(DiscoverPage));
    expect(identical(beforeElement, landscapeElement), isTrue);
    expect(beforeElement.mounted, isTrue);

    tester.view.physicalSize = const Size(411, 914);
    await tester.pump();
    expect(find.byType(NavigationRail), findsNothing);
    expect(
      identical(beforeElement, tester.element(find.byType(DiscoverPage))),
      isTrue,
    );
  });

  testWidgets('详情弹窗横竖屏跨 720px 切换时不卸载预览播放器状态', (tester) async {
    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var disposed = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChannelMediaDetail(
              context,
              ChannelMediaDetail(
                isVideo: true,
                previewIsPlayer: true,
                authorName: '作者',
                sourceLabel: 'fixture',
                pageUrl: 'https://example.test/v/1',
                title: '测试视频',
                preview: _LifecycleProbe(onDispose: () => disposed++),
                localFollows: LocalAuthorFollows.memory(),
              ),
            ),
            child: const Text('打开视频详情'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开视频详情'));
    await tester.pumpAndSettle();
    expect(disposed, 0);

    tester.view.physicalSize = const Size(914, 411);
    await tester.pump();
    expect(disposed, 0);

    tester.view.physicalSize = const Size(411, 914);
    await tester.pump();
    expect(disposed, 0);
  });
}

class _LifecycleProbe extends StatefulWidget {
  const _LifecycleProbe({required this.onDispose});
  final VoidCallback onDispose;

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(height: 120);
}
