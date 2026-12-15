import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/design_system/design_system.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/shared/channel/channel_filter_bubble.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/channel/channel_scaffold.dart';
import 'package:hako/shared/glass_top_bar.dart';
import 'package:material_ui/material_ui.dart';

const _longSource = '一个很长的来源示例名 · 关注与推荐';
const _sort = ValueKey('sort');
const _tags = ValueKey('tags');

Widget _app(
  ScrollController controller, {
  Brightness brightness = Brightness.light,
  bool reduce = false,
  bool sorting = false,
  VoidCallback? onTap,
}) {
  MediaKind? selected;
  final filterBarKey = GlobalKey();
  return MaterialApp(
    theme: HakoTheme.build(brightness),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(1.6),
          disableAnimations: reduce,
        ),
        child: ChannelScaffold(
          title: const Text('收藏库'),
          actions: [
            TopBarActionGroup(actions: [
              for (final label in ['刷新', '选择', '管理'])
                TopBarAction(
                  tooltip: label,
                  icon: Icons.star,
                  symbol: 'star',
                  onPressed: onTap ?? () {},
                ),
            ]),
          ],
          body: StatefulBuilder(
            builder: (context, update) => ChannelMediaViewport(
              child: ChannelFilterBubbleOverlay(
                controller: controller,
                filterBarKey: filterBarKey,
                selected: selected,
                onChanged: (value) => update(() => selected = value),
                child: CustomScrollView(
                  controller: controller,
                  slivers: [
                    if (!useGlassTopBar)
                      SliverToBoxAdapter(
                        child: SizedBox(height: channelTopInset(context)),
                      ),
                    if (sorting)
                      const SliverToBoxAdapter(child: SizedBox(height: 110)),
                    ChannelMediaFilterSliver(
                      child: ChannelMediaFilterBar(
                        key: filterBarKey,
                        selected: selected,
                        onChanged: (value) => update(() => selected = value),
                        leading: sorting
                            ? null
                            : ChannelSourceSummary(
                                label: _longSource,
                                onPressed: (_) => onTap?.call(),
                              ),
                        trailing: sorting
                            ? TextButton(
                                key: _sort,
                                onPressed: onTap,
                                child: const Text('最新'),
                              )
                            : null,
                      ),
                    ),
                    const SliverToBoxAdapter(
                      child: SizedBox(key: _tags, height: 48),
                    ),
                    SliverFixedExtentList.builder(
                      itemCount: 100,
                      itemExtent: 80,
                      itemBuilder: (_, i) => Text('row $i'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final size in [const Size(320, 640), const Size(768, 360)]) {
    for (final brightness in Brightness.values) {
      testWidgets('160% $size · $brightness 长来源、标题、类型和右侧操作不碰撞', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        var taps = 0;
        await tester.pumpWidget(
          _app(scroll, brightness: brightness, onTap: () => taps++),
        );
        await tester.pumpAndSettle();
        final title = tester.getRect(find.text('收藏库'));
        final group = tester.getRect(find.byType(TopBarActionGroup));
        final source = tester.getRect(find.byType(ChannelSourceSummary));
        final bar = tester.getRect(find.byType(ChannelMediaFilterBar));
        final all = tester.getRect(find.text('全部'));
        expect(
            tester
                .renderObject<RenderParagraph>(find.text('收藏库'))
                .didExceedMaxLines,
            isFalse);
        expect(title.right, lessThanOrEqualTo(group.left));
        expect(group.right, lessThanOrEqualTo(size.width));
        expect(bar.top, greaterThanOrEqualTo(group.bottom));
        expect(source.right, lessThanOrEqualTo(all.left));
        expect(bar.bottom,
            lessThanOrEqualTo(tester.getTopLeft(find.byKey(_tags)).dy));
        final sourceLabel = tester.widget<Text>(find.text(_longSource));
        expect(sourceLabel.overflow, TextOverflow.ellipsis);
        for (final label in ['刷新', '选择', '管理']) {
          await tester.tap(find.byTooltip(label));
        }
        await tester.tap(find.byType(ChannelSourceSummary));
        expect(taps, 4);
        for (final kind in [MediaKind.image, MediaKind.video, null]) {
          final button =
              find.byKey(ValueKey('channel-kind-${kind?.name ?? "all"}'));
          final target = tester.getSize(button);
          expect(target.shortestSide, greaterThanOrEqualTo(44));
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(
              tester
                  .widget<ChannelMediaFilterBar>(
                      find.byType(ChannelMediaFilterBar))
                  .selected,
              kind);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final reduce in [true, false]) {
    testWidgets('深滚后筛选条随列表滚走且轻微反向不浮出，左下角气泡接管筛选并可回顶隐藏；减弱动效=$reduce',
        (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      var taps = 0;
      await tester.pumpWidget(
          _app(scroll, sorting: true, reduce: reduce, onTap: () => taps++));
      await tester.pumpAndSettle();
      final list = find.byType(CustomScrollView);
      final sort = find.byKey(_sort);
      expect(find.byType(ChannelFilterBubble), findsNothing);
      expect(tester.getTopLeft(sort).dx,
          greaterThan(tester.getTopRight(find.text('视频')).dx));
      await tester.timedDrag(
          list, const Offset(0, -380), const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(300));
      expect(sort.hitTestable(), findsNothing);
      expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);
      final depth = scroll.offset;
      await tester.timedDrag(
          list, const Offset(0, 32), const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(scroll.offset, inInclusiveRange(depth - 40, depth - 1));
      expect(scroll.offset, greaterThan(200));
      expect(sort.hitTestable(), findsNothing);
      expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);

      await tester.tap(find.byType(ChannelFilterBubble));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<ChannelFilterBubble>(find.byType(ChannelFilterBubble))
              .selected,
          MediaKind.image);
      await tester.tap(find.byType(ChannelFilterBubble));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<ChannelFilterBubble>(find.byType(ChannelFilterBubble))
              .selected,
          MediaKind.video);

      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.byType(ChannelFilterBubble), findsNothing);
      expect(sort.hitTestable(), findsOneWidget);
      expect(
          tester
              .widget<ChannelMediaFilterBar>(find.byType(ChannelMediaFilterBar))
              .selected,
          MediaKind.video);
      await tester.tap(sort);
      expect(taps, 1);

      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('row 99').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('键盘展开时输入、清空、面板和空状态仍可见，拖动收键盘', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var opened = false;
    await tester.pumpWidget(MaterialApp(
      theme: HakoTheme.build(Brightness.dark),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.6)),
          child: ChannelScaffold(
            title: const Text('搜索'),
            body: Builder(
              builder: (bodyContext) => ChannelMediaViewport(
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (!useGlassTopBar)
                      SliverToBoxAdapter(
                        child: SizedBox(height: channelTopInset(bodyContext)),
                      ),
                    SliverToBoxAdapter(
                      child: ChannelFilterField(
                        controller: controller,
                        hintText: '搜索标签或关键词',
                        filterIcon: Icons.tune,
                        filterTooltip: '打开筛选',
                        filterActive: false,
                        onFilter: (_) => opened = true,
                        onClear: controller.clear,
                        onSubmitted: (_) {},
                      ),
                    ),
                    const SliverToBoxAdapter(
                        child: Center(child: Text('没有匹配结果'))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    final input = find.byType(TextField);
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tapAt(tester.getTopLeft(input) + const Offset(62, 2));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(input, 'a photo of mountains at sunset');
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('没有匹配结果')).dy, lessThan(320));
    expect(tester.getTopLeft(input).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy));
    expect(find.byTooltip('打开筛选').hitTestable(), findsOneWidget);
    expect(find.byTooltip('清空输入').hitTestable(), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 75));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(find.byTooltip('清空输入'));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    await tester.tap(find.byTooltip('打开筛选'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有顶栏占位时仅避让一次，大字号大标题不裁切，轻微回滑不浮出筛选条并触发气泡', (tester) async {
    final scroll = NotifyingScrollController();
    addTearDown(scroll.dispose);
    final filterBarKey = GlobalKey();
    MediaKind? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            padding: const EdgeInsets.only(top: 88, bottom: 34),
            textScaler: TextScaler.linear(1.6),
          ),
          child: StatefulBuilder(
            builder: (context, update) => ChannelMediaViewport(
              child: ChannelFilterBubbleOverlay(
                controller: scroll,
                filterBarKey: filterBarKey,
                selected: selected,
                onChanged: (value) => update(() => selected = value),
                child: CustomScrollView(
                  controller: scroll,
                  slivers: [
                    LargeTitleSliver(title: '收藏库', controller: scroll),
                    ChannelMediaFilterSliver(
                      child: ChannelMediaFilterBar(
                        key: filterBarKey,
                        selected: selected,
                        onChanged: (value) => update(() => selected = value),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 2600)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final list = find.byType(CustomScrollView);
    final bar = find.byType(ChannelMediaFilterBar);
    final title = tester.getRect(find.text('收藏库'));
    expect(tester.getTopLeft(list).dy, 0);
    expect(MediaQuery.paddingOf(tester.element(list)),
        const EdgeInsets.only(top: 88, bottom: 34));
    final initialTop = tester.getTopLeft(bar).dy;
    final length = scroll.position.maxScrollExtent;
    expect(title.top, inInclusiveRange(88, 104));
    expect(title.height, greaterThanOrEqualTo(65));
    expect(title.bottom, closeTo(initialTop, 0.001));
    expect(find.byType(ChannelFilterBubble), findsNothing);
    // 轻微滚动且筛选条仍在顶栏下方时，不提前出现气泡。
    scroll.jumpTo(12);
    await tester.pumpAndSettle();
    expect(find.byType(ChannelFilterBubble), findsNothing);

    await tester.timedDrag(
        list, const Offset(0, -430), const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    await tester.timedDrag(
        list, const Offset(0, 32), const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(300));
    expect(find.text('图片').hitTestable(), findsNothing);
    expect(find.byType(ChannelFilterBubble).hitTestable(), findsOneWidget);
    final bubbleRect = tester.getRect(find.byType(ChannelFilterBubble));
    expect(bubbleRect.left, 14);
    expect(scroll.position.maxScrollExtent, length);

    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.byType(ChannelFilterBubble), findsNothing);
    expect(tester.getTopLeft(bar).dy, closeTo(initialTop, 0.001));
    expect(scroll.position.maxScrollExtent, length);
    expect(tester.takeException(), isNull);
  });

  for (final outerSafeArea in [false, true]) {
    testWidgets('横屏左右安全区只避让一次，保留底距；外层安全区=$outerSafeArea', (tester) async {
      tester.view.physicalSize = const Size(768, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final viewport = ChannelMediaViewport(
        child: ChannelMediaFilterBar(
          selected: null,
          onChanged: (_) {},
          leading: ChannelSourceSummary(label: _longSource, onPressed: (_) {}),
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(
                padding: EdgeInsets.fromLTRB(59, 0, 44, 17)),
            child: outerSafeArea
                ? SafeArea(bottom: false, child: viewport)
                : viewport,
          ),
        ),
      ));
      final bar = find.byType(ChannelMediaFilterBar);
      expect(tester.getTopLeft(bar).dx, 59);
      expect(tester.getTopRight(bar).dx, 768 - 44);
      expect(MediaQuery.paddingOf(tester.element(bar)),
          const EdgeInsets.only(bottom: 17));
      expect(find.text('视频').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('带动作的放大镜和清空按钮沿用页面语义，不误触筛选', (tester) async {
    final controller = TextEditingController(text: 'sky');
    addTearDown(controller.dispose);
    var submitted = '';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChannelFilterField(
          controller: controller,
          hintText: '在当前频道筛选标签',
          filterIcon: Icons.filter_list_rounded,
          filterTooltip: '画幅与排序',
          filterActive: true,
          onFilter: (_) => fail('误触筛选'),
          searchTooltip: '按标签筛选',
          clearTooltip: '清空标签',
          onTapSearch: () => submitted = controller.text,
          onClear: controller.clear,
          onSubmitted: (_) => fail('未提交键盘'),
        ),
      ),
    ));
    await tester.tap(find.byTooltip('按标签筛选'));
    expect(submitted, 'sky');
    await tester.tap(find.byTooltip('清空标签'));
    await tester.pump();
    expect(controller.text, isEmpty);
    expect(find.byTooltip('清空标签'), findsNothing);
  });
}
