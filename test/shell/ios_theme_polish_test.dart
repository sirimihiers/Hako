import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/hanime_browse_options.dart';
import 'package:hako/features/discover/data/hanime_browse_presets.dart';
import 'package:hako/features/discover/discover_tag_query.dart';
import 'package:hako/features/discover/hanime_browse_presets_bar.dart';
import 'package:hako/features/discover/hanime_rank_category_strip.dart';
import 'package:hako/features/discover/widgets/discover_status_banners.dart';
import 'package:hako/features/discover/widgets/discover_tag_bar.dart';
import 'package:hako/features/saved/collections_page.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/search/filter/filter_sheet_widgets.dart';
import 'package:hako/features/search/filter/search_filter_sheet.dart';
import 'package:hako/features/search/widgets/search_chrome.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/filters/tag_chip.dart';

import '../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  group('HakoApp 去 MD3 主题与 iOS 体验打磨', () {
    testWidgets('亮暗主题主色基于 channelAccent 而非 MD3 紫，并消除 surfaceTint',
        (tester) async {
      await tester.pumpWidget(const HakoApp());
      await tester.pump();

      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      final light = app.theme!;
      final dark = app.darkTheme!;

      const oldMd3PurpleSeed = Color(0xFF6750A4);
      final oldLightPrimary = ColorScheme.fromSeed(
        seedColor: oldMd3PurpleSeed,
        brightness: Brightness.light,
      ).primary;
      final oldDarkPrimary = ColorScheme.fromSeed(
        seedColor: oldMd3PurpleSeed,
        brightness: Brightness.dark,
      ).primary;

      final expectedLightPrimary = ColorScheme.fromSeed(
        seedColor: channelAccent,
        brightness: Brightness.light,
      ).primary;
      final expectedDarkPrimary = ColorScheme.fromSeed(
        seedColor: channelAccent,
        brightness: Brightness.dark,
      ).primary;

      expect(light.colorScheme.primary, isNot(oldLightPrimary));
      expect(dark.colorScheme.primary, isNot(oldDarkPrimary));
      expect(light.colorScheme.primary, expectedLightPrimary);
      expect(dark.colorScheme.primary, expectedDarkPrimary);

      for (final theme in [light, dark]) {
        expect(theme.colorScheme.surfaceTint, Colors.transparent);
        expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
        expect(theme.cardTheme.surfaceTintColor, Colors.transparent);
        expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
        expect(theme.bottomSheetTheme.surfaceTintColor, Colors.transparent);
        expect(theme.popupMenuTheme.color, channelCardColor(theme.brightness));
        expect(theme.popupMenuTheme.surfaceTintColor, Colors.transparent);
        expect(theme.popupMenuTheme.elevation, 0);
        final popupShape =
            theme.popupMenuTheme.shape! as RoundedRectangleBorder;
        expect(
          popupShape.borderRadius,
          BorderRadius.circular(HakoRadius.control),
        );
        expect(
          popupShape.side,
          BorderSide(
            color: channelCardBorder(theme.brightness),
            width: HakoSpacing.hairline,
          ),
        );
        final segmented = theme.segmentedButtonTheme.style!;
        expect(segmented.surfaceTintColor?.resolve({}), Colors.transparent);
        expect(
          segmented.backgroundColor?.resolve({WidgetState.selected}),
          HakoColors.selectedSurface,
        );
        expect(
          segmented.side?.resolve({}),
          BorderSide(
            color: channelCardBorder(theme.brightness),
            width: HakoSpacing.hairline,
          ),
        );
        expect(theme.cupertinoOverrideTheme?.primaryColor, channelAccent);
        expect(
          theme.pageTransitionsTheme.builders[TargetPlatform.iOS]?.runtimeType
              .toString(),
          'CupertinoPageTransitionsBuilder',
        );
      }
    });

    testWidgets(
      'iOS 平台下使用 NoSplash.splashFactory、透明按压色与 CupertinoPageTransitionsBuilder',
      (tester) async {
        await tester.pumpWidget(const HakoApp());
        await tester.pump();

        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        for (final theme in [app.theme!, app.darkTheme!]) {
          expect(theme.splashFactory, NoSplash.splashFactory);
          expect(theme.splashColor, Colors.transparent);
          expect(theme.highlightColor, Colors.transparent);
          expect(
            theme.pageTransitionsTheme.builders[TargetPlatform.iOS]?.runtimeType
                .toString(),
            'CupertinoPageTransitionsBuilder',
          );
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'macOS 平台同样禁用墨水涟漪并使用透明按压色',
      (tester) async {
        await tester.pumpWidget(const HakoApp());
        await tester.pump();

        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        for (final theme in [app.theme!, app.darkTheme!]) {
          expect(theme.splashFactory, NoSplash.splashFactory);
          expect(theme.splashColor, Colors.transparent);
          expect(theme.highlightColor, Colors.transparent);
          expect(theme.hoverColor, Colors.transparent);
          expect(
            theme.iconButtonTheme.style?.overlayColor?.resolve({}),
            Colors.transparent,
          );
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('点按模式胶囊保持至少 44pt 热区且窄屏不溢出', (tester) async {
      var changed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: HakoTheme.build(
            Brightness.light,
            platform: TargetPlatform.android,
          ),
          home: Scaffold(
            body: Center(
              child: TapModeToggle(
                excludeMode: false,
                onChanged: (_) => changed++,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final pill = find.byType(TapModePill).first;
      final size = tester.getSize(pill);
      expect(size.width, greaterThanOrEqualTo(HakoInteraction.minTapTarget));
      expect(size.height, greaterThanOrEqualTo(HakoInteraction.minTapTarget));

      await tester.tap(find.text('排除 -'));
      await tester.pump();
      expect(changed, 1);

      await tester.binding.setSurfaceSize(const Size(160, 320));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('深浅色主题在 HakoApp 下均能正常渲染', (tester) async {
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      for (final brightness in [Brightness.light, Brightness.dark]) {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        await tester.pumpWidget(const HakoApp());
        // MaterialApp 内部 AnimatedTheme 切深浅色有 200ms 过渡，推进动画帧使其落位。
        await tester.pump(const Duration(milliseconds: 300));

        final scaffoldContext = tester.element(find.byType(Scaffold).first);
        final activeTheme = Theme.of(scaffoldContext);
        expect(activeTheme.brightness, brightness);
        expect(
          activeTheme.colorScheme.primary,
          ColorScheme.fromSeed(
            seedColor: channelAccent,
            brightness: brightness,
          ).primary,
        );
      }
    });

    testWidgets(
      'iOS 平台下确认弹窗和新建收藏夹弹窗使用 CupertinoAlertDialog 且兼容 TextField 输入',
      (tester) async {
        final db = SavedDatabase(NativeDatabase.memory());
        addTearDown(() => tester.runAsync(db.close));

        bool? confirmed;
        await tester.pumpWidget(
          MaterialApp(
            theme: HakoApp.buildTheme(
              Brightness.light,
              platform: TargetPlatform.iOS,
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () async {
                        confirmed = await showChannelConfirmDialog(
                          context,
                          title: '删除收藏夹',
                          message: '确定删除吗？',
                          confirmLabel: '删除',
                          destructive: true,
                        );
                      },
                      child: const Text('打开确认'),
                    ),
                    TextButton(
                      onPressed: () => showCreateCollectionDialog(
                        context,
                        database: db,
                      ),
                      child: const Text('打开新建'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开确认'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'CupertinoAlertDialog',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('删除'));
        await tester.pumpAndSettle();
        expect(confirmed, isTrue);

        await tester.tap(find.text('打开新建'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == 'CupertinoAlertDialog',
          ),
          findsOneWidget,
        );
        expect(find.byType(TextField), findsOneWidget);
        await tester.enterText(find.byType(TextField), '青绿收藏');
        await tester.tap(find.text('创建'));
        await tester.pumpAndSettle();

        final collections =
            await tester.runAsync(() => db.watchCollectionsWithCount().first);
        expect(collections?.map((c) => c.collection.name), ['青绿收藏']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    test('强调色前景、文本与危险色在亮暗底面上均满足 WCAG AA/AAA 对比度', () {
      double contrastRatio(Color fg, Color bg) {
        final l1 = fg.computeLuminance();
        final l2 = bg.computeLuminance();
        final lighter = l1 > l2 ? l1 : l2;
        final darker = l1 > l2 ? l2 : l1;
        return (lighter + 0.05) / (darker + 0.05);
      }

      // onAccent 叠 channelAccent 达到 WCAG AAA (>= 7.0)。
      expect(contrastRatio(HakoColors.onAccent, HakoColors.accent),
          greaterThanOrEqualTo(7.0));
      // 浅色文字与深色文字分别达到 AA (>= 4.5)。
      expect(
        contrastRatio(
          HakoColors.accentText(Brightness.light),
          HakoColors.card(Brightness.light),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(
          HakoColors.accentText(Brightness.dark),
          HakoColors.card(Brightness.dark),
        ),
        greaterThanOrEqualTo(7.0),
      );
      expect(
        contrastRatio(
          HakoColors.dangerText(Brightness.light),
          HakoColors.card(Brightness.light),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrastRatio(
          HakoColors.dangerText(Brightness.dark),
          HakoColors.card(Brightness.dark),
        ),
        greaterThanOrEqualTo(4.5),
      );

      for (final brightness in Brightness.values) {
        final theme =
            HakoTheme.build(brightness, platform: TargetPlatform.android);
        expect(theme.chipTheme.checkmarkColor, HakoColors.onAccent);
        expect(theme.chipTheme.secondaryLabelStyle?.color, HakoColors.onAccent);
        expect(
          theme.checkboxTheme.checkColor?.resolve({WidgetState.selected}),
          HakoColors.onAccent,
        );
        expect(
          contrastRatio(
            theme.switchTheme.thumbColor!.resolve({WidgetState.selected})!,
            theme.switchTheme.trackColor!.resolve({WidgetState.selected})!,
          ),
          greaterThanOrEqualTo(3.0),
        );
        expect(
          contrastRatio(
            theme.colorScheme.onSecondaryContainer,
            theme.colorScheme.secondaryContainer,
          ),
          greaterThanOrEqualTo(7.0),
        );
        expect(
          contrastRatio(Colors.white, HakoColors.dangerFill),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    testWidgets('实装组件在亮暗主题与半透明叠底上均满足 WCAG 对比度与 tonal 区分',
        (tester) async {
      double contrastRatio(Color fg, Color bg) {
        final l1 = fg.computeLuminance();
        final l2 = bg.computeLuminance();
        final lighter = l1 > l2 ? l1 : l2;
        final darker = l1 > l2 ? l2 : l1;
        return (lighter + 0.05) / (darker + 0.05);
      }

      for (final brightness in Brightness.values) {
        final cardBg = HakoColors.card(brightness);
        final pageBg = HakoColors.background(brightness);
        final tagInput = TextEditingController();
        addTearDown(tagInput.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: HakoTheme.build(brightness, platform: TargetPlatform.android),
            home: Scaffold(
              body: Builder(
                builder: (context) => SingleChildScrollView(
                  child: Column(
                    children: [
                      FilledButton(
                        onPressed: () {},
                        child: const Text('主按钮'),
                      ),
                      FilledButton.tonal(
                        style: channelTonalButtonStyle(context),
                        onPressed: () {},
                        child: const Text('次级填充'),
                      ),
                      OutlinedButton(
                        style: channelSecondaryButtonStyle(
                          context,
                          accent: true,
                        ),
                        onPressed: () {},
                        child: const Text('强调次按钮'),
                      ),
                      OutlinedButton(
                        style: channelSecondaryButtonStyle(
                          context,
                          destructive: true,
                        ),
                        onPressed: () {},
                        child: const Text('危险次按钮'),
                      ),
                      const ChannelPillBadge(label: 'NSFW', highlight: true),
                      ChannelNsfwBanner(
                        filter: NsfwFilter.nsfwOnly,
                        onReset: () {},
                      ),
                      TapModeToggle(
                        excludeMode: false,
                        onChanged: (_) {},
                      ),
                      TapModeToggle(
                        excludeMode: true,
                        onChanged: (_) {},
                      ),
                      const HakoAvatar(name: 'Hako'),
                      DiscoverCriteriaBanner(
                        summaries: const ['画质 HD'],
                        onClear: () {},
                      ),
                      TagChip(
                        tag: 'blocked_discover',
                        included: false,
                        excluded: true,
                        variant: TagChipVariant.discover,
                        onTap: () {},
                        onLongPress: () {},
                      ),
                      TagChip(
                        tag: 'blocked_search',
                        included: false,
                        excluded: true,
                        variant: TagChipVariant.search,
                        onTap: () {},
                        onLongPress: () {},
                      ),
                      ActiveFilterChip(
                        label: '含 anime',
                        accent: channelAccent,
                        onTap: () {},
                      ),
                      ActiveFilterChip(
                        label: '排除 -sketch',
                        accent: channelDanger,
                        onTap: () {},
                      ),
                      DiscoverTagBar(
                        controller: tagInput,
                        activeQuery: const DiscoverTagQuery(
                          includeTags: ['landscape'],
                        ),
                        selectedSources: const {},
                        popularTags: const [],
                        onFilter: (_) {},
                        onSubmit: (_) {},
                        onClear: () {},
                        onClearSource: () {},
                        onRemoveSource: (_) {},
                        onRemoveInclude: (_) {},
                        onRemoveExclude: (_) {},
                        onTapChip: (_) {},
                        onLongPressChip: (_) {},
                      ),
                      SizedBox(
                        width: 600,
                        height: 64,
                        child: CustomScrollView(
                          slivers: [
                            SearchResultCountBar(
                              mode: 'LOCAL',
                              count: 12,
                              selected: null,
                              onChanged: (_) {},
                              onReset: () {},
                            ),
                          ],
                        ),
                      ),
                      HanimeBrowsePresetsBar(
                        active: const HanimeBrowseOptions.all(),
                        onApply: (_) {},
                        store: HanimeBrowsePresets(
                          resolveFile: () async => File(
                            '${Directory.systemTemp.path}/hako_test_no_presets.json',
                          ),
                        ),
                      ),
                      HanimeUnionIncompleteNotice(
                        onRefresh: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pumpAndSettle();

        final scheme = HakoTheme.build(
          brightness,
          platform: TargetPlatform.android,
        ).colorScheme;

        // FilledButton vs FilledButton.tonal 视觉分层
        final tonalBtn = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, '次级填充'),
        );
        final tonalBg = tonalBtn.style!.backgroundColor!.resolve({})!;
        final tonalFg = tonalBtn.style!.foregroundColor!.resolve({})!;
        expect(tonalBg, scheme.secondaryContainer);
        expect(tonalFg, scheme.onSecondaryContainer);
        expect(tonalBg, isNot(channelAccent));
        expect(contrastRatio(tonalFg, tonalBg), greaterThanOrEqualTo(7.0));

        // 强调/危险次按钮为不透明叠底，在卡片底和页面三段渐变上均 >= 4.5
        final gradientStops = HakoColors.backgroundGradient(brightness);
        for (final label in const ['强调次按钮', '危险次按钮']) {
          final btn = tester.widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, label),
          );
          final fg = btn.style!.foregroundColor!.resolve({})!;
          final fill = btn.style!.backgroundColor!.resolve({})!;
          expect(fill.a, 1.0, reason: '${brightness.name} $label 需为不透明叠底');
          for (final surface in [cardBg, ...gradientStops]) {
            final blendedBg = Color.alphaBlend(fill, surface);
            expect(
              contrastRatio(fg, blendedBg),
              greaterThanOrEqualTo(4.5),
              reason: '${brightness.name} $label',
            );
          }
        }

        // NSFW 胶囊叠在最恶劣的纯白图片上仍 >= 4.5
        final badgeBox = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(ChannelPillBadge),
            matching: find.byType(DecoratedBox),
          ),
        );
        final badgeBg = Color.alphaBlend(
          (badgeBox.decoration as BoxDecoration).color!,
          Colors.white,
        );
        final badgeFg = tester.widget<Text>(find.text('NSFW')).style!.color!;
        expect(contrastRatio(badgeFg, badgeBg), greaterThanOrEqualTo(4.5));

        // ChannelNsfwBanner 文本与恢复隐藏按钮在合成底色上 >= 4.5
        final bannerBg = Color.alphaBlend(
          cardBg.withValues(alpha: 0.92),
          pageBg,
        );
        final bannerText = tester.widget<Text>(
          find.textContaining('RATING //'),
        );
        expect(
          contrastRatio(bannerText.style!.color!, bannerBg),
          greaterThanOrEqualTo(4.5),
          reason: '${brightness.name} banner',
        );

        // TapModeToggle 选中项（包含 + 与 排除 -）均 >= 4.5
        final includeText = tester.widget<Text>(find.text('包含 +').first);
        expect(includeText.style!.color, HakoColors.onAccent);
        expect(
          contrastRatio(includeText.style!.color!, channelAccent),
          greaterThanOrEqualTo(7.0),
        );
        final excludeText = tester.widget<Text>(find.text('排除 -').last);
        expect(excludeText.style!.color, Colors.white);
        expect(
          contrastRatio(excludeText.style!.color!, HakoColors.dangerFill),
          greaterThanOrEqualTo(4.5),
        );

        // HakoAvatar 占位首字在渐变三色（亮/中/暗青绿）上均 >= 4.5
        final avatarText = tester.widget<Text>(
          find.descendant(
            of: find.byType(HakoAvatar),
            matching: find.byType(Text),
          ),
        );
        expect(avatarText.style!.color, HakoColors.onAccent);
        for (final stop in const [
          HakoColors.accentLight,
          channelAccent,
          HakoColors.accentDark,
        ]) {
          expect(
            contrastRatio(avatarText.style!.color!, stop),
            greaterThanOrEqualTo(4.5),
          );
        }

        // 叠在页面渐变上的横幅、清除/重置/管理/刷新按钮与筛选胶囊均 >= 4.5
        for (final label in const ['清除全部', '重置筛选', '管理', '刷新']) {
          final btn = tester.widget<TextButton>(
            find.widgetWithText(TextButton, label),
          );
          final fg = btn.style!.foregroundColor!.resolve({})!;
          for (final stop in gradientStops) {
            expect(
              contrastRatio(fg, stop),
              greaterThanOrEqualTo(4.5),
              reason: '${brightness.name} 渐变按钮 $label',
            );
          }
        }
        final resetText = tester.widget<Text>(find.text('重置筛选'));
        for (final stop in gradientStops) {
          expect(
            contrastRatio(resetText.style!.color!, stop),
            greaterThanOrEqualTo(4.5),
            reason: '${brightness.name} SearchCountStrip 重置筛选',
          );
        }
        void expectOpaqueReadable(
          Finder containerFinder,
          Color fg,
          String label,
        ) {
          final box = tester.widget<Container>(containerFinder);
          final fill = (box.decoration! as BoxDecoration).color!;
          expect(fill.a, 1.0, reason: '${brightness.name} $label 需为不透明叠底');
          for (final stop in gradientStops) {
            final actualBg = Color.alphaBlend(fill, stop);
            expect(
              contrastRatio(fg, actualBg),
              greaterThanOrEqualTo(4.5),
              reason: '${brightness.name} $label',
            );
          }
        }

        final criteriaClear = tester.widget<Text>(find.text('清空精细筛选'));
        expectOpaqueReadable(
          find.descendant(
            of: find.byType(DiscoverCriteriaBanner),
            matching: find.byType(Container),
          ),
          criteriaClear.style!.color!,
          'DiscoverCriteriaBanner',
        );
        for (final tag in const ['-#blocked_discover', '-#blocked_search']) {
          final tagText = tester.widget<Text>(find.text(tag));
          expectOpaqueReadable(
            find
                .ancestor(
                  of: find.text(tag),
                  matching: find.byType(Container),
                )
                .first,
            tagText.style!.color!,
            tag,
          );
        }
        for (final chipLabel in const ['含 anime', '排除 -sketch']) {
          final chipText = tester.widget<Text>(find.text(chipLabel));
          expectOpaqueReadable(
            find
                .ancestor(
                  of: find.text(chipLabel),
                  matching: find.byType(Container),
                )
                .first,
            chipText.style!.color!,
            chipLabel,
          );
        }
      }

      // SearchFilterSheet 应用筛选按钮副标题继承按钮实际前景色（onAccent）
      await tester.pumpWidget(
        MaterialApp(
          theme: HakoTheme.build(Brightness.light,
              platform: TargetPlatform.android),
          home: Scaffold(
            body: SearchFilterSheet(
              isOnline: false,
              initialQuery: const DiscoverTagQuery(),
              recommendedTags: (_) => const ['anime'],
              recentTags: const [],
              localTags: const [],
              availableSources: const [],
              initialSelectedSources: const {},
              initialMedia: null,
              initialAspect: AspectRatioFilter.all,
              initialSort: FeedSortOrder.newest,
              initialDanbooruSort: null,
              initialShowDanbooruRank: false,
              initialHanime: const HanimeBrowseOptions.all(),
              collections: const [],
              initialCollectionId: null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final subtitle = tester.widget<Text>(find.text('标签 0 · 来源 全部'));
      expect(subtitle.style?.color, HakoColors.onAccent);
    });
  });
}
