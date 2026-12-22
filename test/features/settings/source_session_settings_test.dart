import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/settings/sources_settings_page.dart';
import 'package:hako/features/settings/widgets/settings_components.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  testWidgets('清除 Pixiv 的本地和网页会话，保留 X 的本地会话', (tester) async {
    final store = SourcesStore.memory(initial: _sessions);
    addTearDown(store.dispose);
    final cleared = <SourceSessionSite>[];
    await tester.pumpWidget(MaterialApp(
      home: SourcesSettingsPage(
        store: store,
        clearWebSession: (site) async {
          cleared.add(site);
          return true;
        },
      ),
    ));
    final clear = find.byTooltip('清除 Pixiv 会话');
    await _scrollTo(tester, find.text('一键开启'));
    await tester.tap(find.text('一键开启'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, clear, delta: -200);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.prefs.hasPixivSession, isTrue);
    expect(store.prefs.hasXSession, isTrue);
    expect(cleared, isEmpty);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(store.prefs.hasPixivSession, isFalse);
    expect(store.prefs.hasXSession, isTrue);
    expect(cleared, [SourceSessionSite.pixiv]);
    expect(store.prefs.enablePixivTop, isFalse);
    expect(find.text('已清除 Pixiv 会话。'), findsOneWidget);
    expect(find.text('未登录'), findsOneWidget);
    expect(find.text('登录 Pixiv'), findsOneWidget);
    expect(clear, findsOneWidget);
  });

  testWidgets('网页清理失败时报告失败，并可在本地会话消失后重试', (tester) async {
    final store = SourcesStore.memory(initial: _sessions);
    addTearDown(store.dispose);
    final cleared = <SourceSessionSite>[];
    await tester.pumpWidget(MaterialApp(
      home: SourcesSettingsPage(
        store: store,
        clearWebSession: (site) async {
          cleared.add(site);
          if (cleared.length == 1) throw StateError('private test fixture');
          return true;
        },
      ),
    ));
    final clear = find.text('清除 X 会话');
    await _scrollTo(tester, clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(store.prefs.hasXSession, isFalse);
    expect(store.prefs.hasPixivSession, isTrue);
    expect(find.text('无法清除 X 的内置浏览器会话。请重试。'), findsOneWidget);
    expect(find.textContaining('private test fixture'), findsNothing);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清除'));
    await tester.pumpAndSettle();
    expect(cleared, [SourceSessionSite.x, SourceSessionSite.x]);
  });

  testWidgets('订阅设置写入失败时显示固定提示', (tester) async {
    final store = SourcesStore(
      resolveFile: () async => throw StateError('private test fixture'),
    );
    addTearDown(store.dispose);
    await tester
        .pumpWidget(MaterialApp(home: SourcesSettingsPage(store: store)));
    await tester.tap(find.byTooltip('保存配置'));
    await tester.pumpAndSettle();
    expect(find.text('订阅设置未能写入本机。请重试保存。'), findsOneWidget);
    expect(find.text('已保存，发现页将自动刷新。'), findsNothing);
    expect(find.textContaining('private test fixture'), findsNothing);
  });

  testWidgets('无改动直接返回不弹窗', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('保存订阅源改动？'), findsNothing);
    expect(find.byType(SourcesSettingsPage), findsNothing);
    expect(find.text('parent-route'), findsOneWidget);

    // 再次进入并通过系统返回键返回，同样直接放行不弹窗。
    await tester.tap(find.text('open-sources'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('保存订阅源改动？'), findsNothing);
    expect(find.byType(SourcesSettingsPage), findsNothing);
    expect(find.text('parent-route'), findsOneWidget);
  });

  testWidgets('修改开关或标签后返回弹出仅有两按钮的确认框且取消关闭后继续留页', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);

    final hanimeRow = find.text('Hanime1 · 18+');
    await _scrollTo(tester, hanimeRow);
    await tester.tap(hanimeRow);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('保存订阅源改动？'), findsOneWidget);
    expect(find.text('返回前是否保存当前订阅源更改？'), findsOneWidget);
    expect(_findDialogButtons(), findsNWidgets(2));
    expect(find.text('放弃更改'), findsOneWidget);
    expect(find.text('保存并返回'), findsOneWidget);
    expect(find.text('取消'), findsNothing);

    // 通过返回键/遮罩关闭弹窗，应留在当前页继续编辑。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('保存订阅源改动？'), findsNothing);
    expect(find.byType(SourcesSettingsPage), findsOneWidget);
    expect(store.prefs.enableHanime, isFalse);

    // 清空开关改回与初始一致后，改为启用 Sakugabooru 并编辑输入框标签，系统返回也应弹出同一确认框。
    await _scrollTo(tester, hanimeRow, delta: -200);
    await tester.tap(hanimeRow);
    await tester.pumpAndSettle();
    final sakugaRow = find.text('Sakugabooru');
    await _scrollTo(tester, sakugaRow);
    await tester.tap(sakugaRow);
    await tester.pumpAndSettle();
    final sakugaField = find.widgetWithText(TextField, '标签筛选（留空为最新）');
    await _scrollTo(tester, sakugaField);
    await tester.enterText(sakugaField, 'effects');
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('保存订阅源改动？'), findsOneWidget);
    expect(_findDialogButtons(), findsNWidgets(2));
  });

  testWidgets('点击放弃更改不写入 store 且成功返回', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);

    final hanimeRow = find.text('Hanime1 · 18+');
    await _scrollTo(tester, hanimeRow);
    await tester.tap(hanimeRow);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('放弃更改'));
    await tester.pumpAndSettle();

    expect(store.prefs.enableHanime, isFalse);
    expect(find.byType(SourcesSettingsPage), findsNothing);
    expect(find.text('parent-route'), findsOneWidget);
  });

  testWidgets('点击保存并返回成功写入 store 并返回', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);

    final hanimeRow = find.text('Hanime1 · 18+');
    await _scrollTo(tester, hanimeRow);
    await tester.tap(hanimeRow);
    final sakugaRow = find.text('Sakugabooru');
    await _scrollTo(tester, sakugaRow);
    await tester.tap(sakugaRow);
    await tester.pumpAndSettle();
    final sakugaField = find.widgetWithText(TextField, '标签筛选（留空为最新）');
    await _scrollTo(tester, sakugaField);
    await tester.enterText(sakugaField, 'fighting');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存并返回'));
    await tester.pumpAndSettle();

    expect(store.prefs.enableHanime, isTrue);
    expect(store.prefs.sakugabooruTags, 'fighting');
    expect(find.byType(SourcesSettingsPage), findsNothing);
    expect(find.text('parent-route'), findsOneWidget);
  });

  testWidgets('点击保存并返回但写入失败时留在当前页并提示错误且保留用户改动', (tester) async {
    final store = SourcesStore(
      resolveFile: () async => throw StateError('private test fixture'),
    );
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);

    final hanimeRow = find.text('Hanime1 · 18+');
    await _scrollTo(tester, hanimeRow);
    await tester.tap(hanimeRow);
    final sakugaRow = find.text('Sakugabooru');
    await _scrollTo(tester, sakugaRow);
    await tester.tap(sakugaRow);
    await tester.pumpAndSettle();
    final sakugaField = find.widgetWithText(TextField, '标签筛选（留空为最新）');
    await _scrollTo(tester, sakugaField);
    await tester.enterText(sakugaField, 'effects');
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存并返回'));
    await tester.pumpAndSettle();

    expect(find.byType(SourcesSettingsPage), findsOneWidget);
    expect(find.text('订阅设置未能写入本机。请重试保存。'), findsOneWidget);
    expect(find.textContaining('private test fixture'), findsNothing);
    expect(find.text('effects'), findsOneWidget);
    await _scrollTo(tester, hanimeRow, delta: -200);
    final hanimeSwitchRow = tester.widget<SettingsSwitchRow>(
      find.ancestor(
        of: hanimeRow,
        matching: find.byType(SettingsSwitchRow),
      ),
    );
    expect(hanimeSwitchRow.value, isTrue);
  });

  testWidgets('未登录 Pixiv 时默认收起频道开关且不显示一键开启行，点击可展开预览', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);

    await tester.pumpWidget(
      MaterialApp(home: SourcesSettingsPage(store: store)),
    );
    await tester.pumpAndSettle();

    final note = find.text('登录后同步关注、推荐与榜单');
    await _scrollTo(tester, note);
    expect(note, findsOneWidget);
    expect(find.text('登录 Pixiv'), findsOneWidget);
    expect(find.text('常规频道'), findsNothing);
    expect(find.text('一键开启'), findsNothing);
    expect(find.text('关注动态'), findsNothing);
    expect(find.text('首页推荐'), findsNothing);
    expect(find.text('排行榜'), findsNothing);
    expect(find.text('频道列表'), findsOneWidget);

    await tester.tap(find.text('频道列表'));
    await tester.pumpAndSettle();
    expect(find.text('关注动态'), findsOneWidget);
    expect(find.text('首页推荐'), findsOneWidget);
    expect(find.text('排行榜'), findsOneWidget);
  });

  testWidgets('一键开启只改普通频道草稿，3/3 只读，勾号确认后才保存', (tester) async {
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=pixiv_fixture',
      ),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      MaterialApp(home: SourcesSettingsPage(store: store)),
    );
    await tester.pumpAndSettle();

    final rowTitle = find.text('常规频道');
    await _scrollTo(tester, rowTitle);
    expect(find.text('重新登录'), findsOneWidget);
    expect(rowTitle, findsOneWidget);
    expect(find.text('关注、推荐与榜单'), findsOneWidget);

    final rowFinder = find.ancestor(
      of: rowTitle,
      matching: find.byType(SettingsRow),
    );
    expect(rowFinder, findsOneWidget);
    final actionFinder = find.descendant(
      of: rowFinder,
      matching: find.byType(SettingsAction),
    );
    expect(actionFinder, findsOneWidget);
    expect(tester.widget<SettingsAction>(actionFinder).label, '一键开启');
    final pixivCard = find.ancestor(
      of: find.text('官方频道'),
      matching: find.byType(SettingsCard),
    );
    expect(
      find.descendant(of: pixivCard, matching: find.byType(SettingsRowDivider)),
      findsNWidgets(4),
    );

    await tester.tap(find.text('一键开启'));
    await tester.pumpAndSettle();

    expect(store.prefs.enablePixivFollowLatest, isFalse);
    expect(store.prefs.enablePixivTop, isFalse);
    expect(store.prefs.enablePixivRanking, isFalse);
    expect(find.text('一键开启'), findsNothing);
    expect(find.widgetWithText(SettingsReadout, '3/3'), findsOneWidget);
    for (final title in ['关注动态', '首页推荐', '排行榜']) {
      expect(
        tester
            .widget<SettingsSwitchRow>(
              find.widgetWithText(SettingsSwitchRow, title),
            )
            .value,
        isTrue,
      );
    }
    expect(find.text('仅全年龄榜'), findsOneWidget);

    final wrap = tester.widget<Wrap>(
      find.ancestor(
        of: find.text('仅全年龄榜'),
        matching: find.byType(Wrap),
      ),
    );
    expect(wrap.runSpacing, 6);

    await tester.tap(find.byTooltip('保存配置'));
    await tester.pumpAndSettle();
    expect(store.prefs.enablePixivFollowLatest, isTrue);
    expect(store.prefs.enablePixivTop, isTrue);
    expect(store.prefs.enablePixivRanking, isTrue);
    expect(store.prefs.enablePixivRankingR18, isFalse);
    expect(store.prefs.pixivRankingMode, PixivRankingMode.daily);

    await tester.tap(find.text('首页推荐'));
    await tester.pumpAndSettle();
    expect(find.text('一键开启'), findsOneWidget);
    expect(find.text('3/3'), findsNothing);
  });

  testWidgets('一键开启与其他来源草稿可一起放弃，保留原有榜单设置', (tester) async {
    final store = SourcesStore.memory(
      initial: _sessions.copyWith(
        enablePixivRankingR18: true,
        pixivRankingMode: PixivRankingMode.weekly,
      ),
    );
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);
    final sakugaRow = find.text('Sakugabooru');
    await _scrollTo(tester, sakugaRow);
    await tester.tap(sakugaRow);
    await tester.pumpAndSettle();
    final tags = find.widgetWithText(TextField, '标签筛选（留空为最新）');
    await _scrollTo(tester, tags);
    await tester.enterText(tags, 'effects');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('一键开启'), delta: -200);
    await tester.tap(find.text('一键开启'));
    await tester.pumpAndSettle();
    expect(find.text('含 R-18 榜'), findsOneWidget);
    expect(store.prefs.sakugabooruTags, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃更改'));
    await tester.pumpAndSettle();
    expect(store.prefs.sakugabooruTags, isEmpty);
    expect(store.prefs.enablePixivRanking, isFalse);
    expect(store.prefs.enablePixivRankingR18, isTrue);
    expect(store.prefs.pixivRankingMode, PixivRankingMode.weekly);
  });

  testWidgets('即时关注作者与切换自定义源不会顺带保存普通频道', (tester) async {
    final store = SourcesStore.memory(
      initial: _sessions.copyWith(customSources: const [
        CustomSourceConfig(
          id: 'test',
          name: '测试来源',
          type: CustomSourceType.moebooru,
          host: 'example.test',
        ),
      ]),
    );
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);
    await _scrollTo(tester, find.text('一键开启'));
    await tester.tap(find.text('一键开启'));
    await tester.pumpAndSettle();
    final artist = find.widgetWithText(TextField, '主页链接或 @handle');
    await _scrollTo(tester, artist, delta: -200);
    await tester.enterText(artist, 'https://www.pixiv.net/users/12345');
    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(store.prefs.followedArtists, hasLength(1));
    expect(store.prefs.enablePixivTop, isFalse);
    await _scrollTo(tester, find.text('测试来源'));
    await tester.tap(find.descendant(
      of: find.widgetWithText(Row, '测试来源'),
      matching: find.byType(Switch),
    ));
    await tester.pumpAndSettle();
    expect(store.prefs.customSources.single.enabled, isFalse);
    expect(store.prefs.followedArtists, hasLength(1));
    expect(store.prefs.enablePixivTop, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃更改'));
    await tester.pumpAndSettle();
    expect(store.prefs.customSources.single.enabled, isFalse);
    expect(store.prefs.followedArtists, hasLength(1));
    expect(store.prefs.enablePixivTop, isFalse);
  });

  testWidgets('登录页直接返回保留尚未保存的普通频道、榜单周期及分级草稿', (tester) async {
    final store = SourcesStore.memory(initial: _sessions);
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);
    await _scrollTo(tester, find.text('一键开启'));
    await tester.tap(find.text('一键开启'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('本周榜'));
    await tester.tap(find.text('本周榜'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅全年龄榜'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byTooltip('登录 Pixiv'), delta: -200);
    await tester.tap(find.byTooltip('登录 Pixiv'));
    await tester.pumpAndSettle();
    expect(find.byType(InAppWebView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SettingsReadout, '3/3'), findsOneWidget);
    expect(find.text('含 R-18 榜'), findsOneWidget);
    expect(store.prefs.enablePixivRanking, isFalse);
    expect(store.prefs.enablePixivRankingR18, isFalse);
    await tester.tap(find.byTooltip('保存配置'));
    await tester.pumpAndSettle();
    expect(store.prefs.enablePixivRanking, isTrue);
    expect(store.prefs.enablePixivRankingR18, isTrue);
    expect(store.prefs.pixivRankingMode, PixivRankingMode.weekly);
  });

  testWidgets('首次正常同步后读取普通频道新状态，同时保留其他来源草稿', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);
    await _pumpPushedSourcesPage(tester, store: store);
    await _scrollTo(tester, find.text('Hanime1 · 18+'));
    await tester.tap(find.text('Hanime1 · 18+'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byTooltip('登录 Pixiv'), delta: -200);
    await tester.tap(find.byTooltip('登录 Pixiv'));
    await tester.pumpAndSettle();
    expect(await applyPixivCookie(store, 'PHPSESSID=pixiv_fixture'), isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('重新登录'), findsOneWidget);
    expect(find.widgetWithText(SettingsReadout, '3/3'), findsOneWidget);
    expect(store.prefs.enableHanime, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃更改'));
    await tester.pumpAndSettle();
    expect(store.prefs.enableHanime, isFalse);
    expect(store.prefs.hasPixivSession, isTrue);
    expect(store.prefs.enablePixivTop, isTrue);
  });

  testWidgets('底部保存按钮为全宽 FilledButton 主 CTA 并可保存配置', (tester) async {
    final store = SourcesStore.memory();
    addTearDown(store.dispose);

    await tester.pumpWidget(
      MaterialApp(home: SourcesSettingsPage(store: store)),
    );
    await tester.pumpAndSettle();

    final saveLabel = find.text('保存并刷新');
    await _scrollTo(tester, saveLabel);
    expect(
      find.ancestor(of: saveLabel, matching: find.byType(FilledButton)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: saveLabel, matching: find.byType(SettingsAction)),
      findsNothing,
    );

    await tester.tap(saveLabel);
    await tester.pumpAndSettle();
    expect(find.text('已保存，发现页将自动刷新。'), findsOneWidget);
  });

  testWidgets('320dp 窄屏与 1.6x 大字号在亮暗主题下均无布局溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final brightness in [Brightness.light, Brightness.dark]) {
      final store = SourcesStore.memory(
        initial: const SourcesPreferences(
          pixivCookie: 'PHPSESSID=pixiv_fixture',
          enablePixivRanking: true,
        ),
      );
      addTearDown(store.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: HakoTheme.build(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.6),
            ),
            child: child!,
          ),
          home: SourcesSettingsPage(
            key: ValueKey(brightness),
            store: store,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await _scrollTo(tester, find.text('常规频道'));
      await _scrollTo(tester, find.text('+ 添加'));
      await _scrollTo(tester, find.text('保存并刷新'));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('发现页订阅源整合为总览状态栏与四大分组卡片并实时反馈未保存改动', (tester) async {
    final store = SourcesStore.memory(
      initial: const SourcesPreferences(
        pixivCookie: 'PHPSESSID=pixiv_fixture',
        enablePixivTop: true,
        enableDanbooru: true,
      ),
    );
    addTearDown(store.dispose);

    await tester.pumpWidget(
      MaterialApp(home: SourcesSettingsPage(store: store)),
    );
    await tester.pumpAndSettle();

    expect(find.text('STATUS'), findsOneWidget);
    expect(find.text('已启用 2'), findsOneWidget);
    expect(find.text('Pixiv 已登录'), findsOneWidget);
    expect(find.text('X 未登录'), findsOneWidget);
    expect(find.text('未保存'), findsNothing);

    await _scrollTo(tester, find.text('Built-in.'));
    expect(find.text('免登录来源'), findsOneWidget);
    await _scrollTo(tester, find.text('Extensions.'));
    expect(find.text('自定义与插件'), findsOneWidget);

    await _scrollTo(tester, find.text('Hanime1 · 18+'), delta: -200);
    await tester.tap(find.text('Hanime1 · 18+'));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('STATUS'), delta: -200);
    expect(find.text('已启用 3'), findsOneWidget);
    expect(find.text('未保存'), findsOneWidget);
  });
}

Future<void> _pumpPushedSourcesPage(
  WidgetTester tester, {
  required SourcesStore store,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(
            children: [
              const Text('parent-route'),
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SourcesSettingsPage(store: store),
                    ),
                  );
                },
                child: const Text('open-sources'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open-sources'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder target, {
  double delta = 200,
}) async {
  await tester.scrollUntilVisible(
    target,
    delta,
    scrollable: find
        .descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
}

Finder _findDialogButtons() {
  final dialog = find.byWidgetPredicate(
    (w) =>
        w is AlertDialog ||
        w.runtimeType.toString() == 'CupertinoAlertDialog',
  );
  return find.descendant(
    of: dialog,
    matching: find.byWidgetPredicate(
      (w) => w is TextButton || w is FilledButton,
    ),
  );
}

const _sessions = SourcesPreferences(
  pixivCookie: 'PHPSESSID=pixiv_fixture',
  xCookie: 'auth_token=x_fixture; ct0=csrf_fixture',
);
