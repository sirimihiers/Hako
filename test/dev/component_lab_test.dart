import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/dev/component_lab/component_lab.dart';
import 'package:hako/features/discover/widgets/discover_tag_bar.dart';
import 'package:hako/features/settings/widgets/settings_components.dart';
import 'package:hako/shared/channel/channel_media_filter_bar.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
      'settings fixture separates navigation, switches and action targets',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(850, 1180));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();

    final action = find.byType(SettingsAction);
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    final button =
        find.descendant(of: action, matching: find.byType(OutlinedButton));
    final capsule =
        find.descendant(of: button, matching: find.byType(Material));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(capsule).height, 32);
    await tester.tap(find.text('只读读数'));
    await tester.tap(find.text('样例缓存'));
    await tester.pumpAndSettle();
    expect(find.text('2.5 MB'), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(button) + const Offset(30, 2));
    await tester.pumpAndSettle();
    expect(find.text('0 B'), findsOneWidget);
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(find.text('2.5 MB'), findsOneWidget);
    await tester.tap(find.text('开关行'));
    await tester.pumpAndSettle();
    expect(find.text('已关闭'), findsOneWidget);
    await tester.tap(find.text('可交互行'));
    await tester.pumpAndSettle();
    expect(find.text('设置二级页样例'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('已关闭'), findsOneWidget);
  });

  testWidgets('keyboard focus excludes measurements and disabled rows',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SettingsCard(
      code: 'Lab.',
      title: '样例',
      children: [
        const SettingsReadout(
            icon: Icons.storage, title: '只读值', reading: '5 MB'),
        SettingsRow(
            icon: Icons.delete,
            title: '锁定操作',
            enabled: false,
            trailing: SettingsAction(
                label: '清理', tooltip: '不可用', onPressed: () => calls += 100)),
        SettingsRow(
            icon: Icons.cached,
            title: '示例操作',
            trailing: SettingsAction(
                label: '重置', tooltip: '重置', onPressed: () => calls++)),
      ],
    ))));
    await tester.tap(find.text('只读值'));
    await tester.tap(find.text('清理'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('lab switches theme, media kind, and error recovery offline',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(850, 1180));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();

    final cards = find.byType(ChannelMediaCard);
    expect(cards, findsNWidgets(2));
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.light);

    await tester.tap(find.byTooltip('切换主题'));
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark);
    await tester.tap(find.byType(ChannelFilterBubble));
    await tester.pumpAndSettle();
    expect(cards, findsOneWidget);
    expect(tester.widget<ChannelMediaCard>(cards).isVideo, isFalse);

    await tester.tap(find.text('就绪'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载失败').last);
    await tester.pumpAndSettle();
    expect(find.text('示例媒体加载失败'), findsOneWidget);
    expect(cards, findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(cards, findsOneWidget);
  });

  testWidgets('source draft is only applied by the apply button',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(850, 1180));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();

    final source = find.text('来源选择 (0)');
    await tester.tap(source);
    await tester.pumpAndSettle();
    await tester.tap(find.text('示例图源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(source, findsOneWidget);

    await tester.tap(source);
    await tester.pumpAndSettle();
    await tester.tap(find.text('示例订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('示例关注'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('来源选择 (1)'), findsOneWidget);
  });

  testWidgets('lab is usable at compact width and enlarged text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();

    await tester.tap(find.text('100%'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('160%').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('lab includes settings, tag bar and detail action fixtures',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(850, 1180));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();

    expect(find.byType(SettingsCard), findsOneWidget);
    expect(find.byType(SettingsRow), findsAtLeastNWidgets(1));
    expect(find.byType(SettingsReadout), findsOneWidget);
    expect(find.byType(SettingsSwitchRow), findsOneWidget);
    expect(find.byType(DiscoverTagBar), findsOneWidget);

    await tester.tap(find.byTooltip('切换主题'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('打开详情动作样例'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开详情动作样例'));
    await tester.pumpAndSettle();
    final primary = find.byKey(const ValueKey('media-detail-action-primary'));
    final secondary =
        find.byKey(const ValueKey('media-detail-action-secondary'));
    final destructive =
        find.byKey(const ValueKey('media-detail-action-destructive'));
    final disabled = find.byKey(const ValueKey('media-detail-action-disabled'));
    expect(primary, findsOneWidget);
    expect(secondary, findsOneWidget);
    expect(destructive, findsOneWidget);
    expect(disabled, findsOneWidget);
    expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(secondary).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(destructive).onPressed, isNotNull);
    expect(tester.widget<OutlinedButton>(disabled).onPressed, isNull);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(primary, findsNothing);
  });

  testWidgets('lab source failure fixture exposes login recovery and retry',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(850, 1180));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();

    await tester.tap(find.text('就绪'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('来源失败').last);
    await tester.pumpAndSettle();

    expect(find.text('去登录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('去登录'), findsOneWidget);
  });

  testWidgets('发现页组合样稿在 320dp 与 160% 叠加时仍可选择、输入和清空', (tester) async {
    await tester.binding.setSurfaceSize(const Size(480, 940));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const HakoComponentLab());
    await tester.pumpAndSettle();
    for (final (current, target) in [('390 dp', '320 dp'), ('100%', '160%')]) {
      await tester.tap(find.text(current));
      await tester.pumpAndSettle();
      await tester.tap(find.text(target).last);
      await tester.pumpAndSettle();
    }
    final field = find.descendant(
      of: find.byType(ChannelMediaViewport),
      matching: find.byType(ChannelFilterField),
    );
    final input = find.descendant(of: field, matching: find.byType(TextField));
    final media = find.byType(ChannelMediaFilterBar);
    await tester.ensureVisible(find.byType(ChannelMediaViewport));
    await tester.pumpAndSettle();
    expect(tester.getSize(media).width, 320);
    expect(tester.getBottomLeft(media).dy,
        lessThanOrEqualTo(tester.getTopLeft(field).dy));
    expect(tester.getSize(input).height, greaterThanOrEqualTo(44));
    await tester.tap(find.byKey(const ValueKey('channel-kind-video')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('仅看横屏示例'));
    await tester.pumpAndSettle();
    expect(find.text('视频 · 横屏 6'), findsOneWidget);
    expect(find.text('图片 · 横屏 3'), findsNothing);
    expect(find.byTooltip('取消横屏筛选'), findsOneWidget);
    await tester.enterText(input, '不存在的样例');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的示例'), findsOneWidget);
    await tester.tap(find.byTooltip('清空输入'));
    await tester.pumpAndSettle();
    expect(find.text('视频 · 横屏 6'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
