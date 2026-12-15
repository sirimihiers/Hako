import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/browser/browser_start_preference.dart';
import 'package:hako/features/settings/about_page.dart';
import 'package:hako/features/settings/app_lock_settings_page.dart';
import 'package:hako/features/settings/backup_document_picker.dart';
import 'package:hako/features/settings/feed_diagnostic_log_page.dart';
import 'package:hako/features/settings/sources_settings_page.dart';
import 'package:hako/shared/theme_mode_preference.dart';
import 'package:hako/shared/app_lock_preference.dart';
import 'package:hako/shared/incognito_preference.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/settings/settings_page.dart';
import 'package:hako/features/settings/data_maintenance_page.dart';
import 'package:hako/features/settings/widgets/settings_components.dart';
import 'package:hako/shared/app_privacy_cover.dart';
import 'package:hako/shared/app_privacy_preference.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/network_proxy.dart';

import '../../support/fake_inappwebview_platform.dart';

class _AndroidPicker extends BackupDocumentPicker {
  @override
  bool get supported => true;

  @override
  Future<bool> export(File file) => throw StateError('No native access');

  @override
  Future<bool> import(File file) => throw StateError('No native access');
}

Future<SavedRepository> _openRepository(WidgetTester tester) async {
  final repository = await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('settings_page_test_');
    final filesDir = Directory(p.join(dir.path, 'files'))..createSync();
    final repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: filesDir,
    );
    await repo.save(
      item: FeedItem(
        id: 'test:1',
        source: SourceId.bluesky,
        kind: MediaKind.image,
        rating: ContentRating.general,
        mediaUrl: 'https://example.test/1.jpg',
        pageUrl: 'https://example.test/1',
        authorName: '画师甲',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 9),
      ),
      bytes: Uint8List.fromList(utf8.encode('img-1')),
    );
    await repo.save(
      item: FeedItem(
        id: 'test:2',
        source: SourceId.bluesky,
        kind: MediaKind.video,
        rating: ContentRating.general,
        mediaUrl: 'https://example.test/2.mp4',
        pageUrl: 'https://example.test/2',
        authorName: '画师乙',
        tags: const ['anime'],
        publishedAt: DateTime.utc(2026, 12, 9),
      ),
      bytes: Uint8List.fromList(utf8.encode('vid-2')),
    );
    return repo;
  });
  return repository!;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
    PackageInfo.setMockInitialValues(
      appName: 'Hako',
      packageName: 'fixture',
      version: '9.8.7',
      buildNumber: '65',
      buildSignature: '',
    );
  });

  testWidgets(
      'theme choice saves on restart, failure keeps previous mode; no Android backup on iOS',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = await _openRepository(tester);
    final file = File(p.join(repo.filesDirectory.parent.path, 'theme.fixture'));
    var failed = false;
    ThemeModePreference fresh() => ThemeModePreference(resolveFile: () async {
          if (failed) throw const FileSystemException();
          return file;
        });
    final preference = fresh();
    final home = SettingsPage(
      repository: repo,
      backupPicker: _AndroidPicker(),
      themeModePreference: preference,
      appLockPreference: AppLockPreference(),
      incognitoPreference: IncognitoPreference(),
      customBlockedTagsStore: CustomBlockedTagsStore.memory(),
      sensitiveBlurStore: SensitiveBlurStore.memory(),
      networkProxyStore: NetworkProxyStore.memory(),
    );
    await tester.pumpWidget(ListenableBuilder(
        listenable: preference,
        builder: (context, _) => MaterialApp(
              theme: HakoTheme.build(Brightness.light,
                  platform: TargetPlatform.iOS),
              darkTheme: HakoTheme.build(Brightness.dark,
                  platform: TargetPlatform.iOS),
              themeMode: preference.mode,
              home: home,
            )));
    await _settle(tester);
    expect(find.text('本地备份'), findsNothing);
    expect(find.byTooltip('导入本地备份'), findsNothing);
    expect(find.byTooltip('导出本地备份'), findsNothing);
    expect(find.text('本地收藏库'), findsOneWidget);
    expect(find.text('浏览器与缓存'), findsOneWidget);
    Future<void> pick(String current, String next) async {
      await tester.tap(find.byTooltip('切换主题：$current'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(CheckedPopupMenuItem<ThemeMode>, next));
      await tester.pumpAndSettle();
    }

    // Theme confirmation waits for async filesystem replace before publishing.
    // Poll the actual state under native builds/test concurrency, not elapsed frames.
    Future<void> waitForThemeUpdate(bool Function() ready) async {
      for (var i = 0; i < 100 && !ready(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ready(), isTrue, reason: '主题保存或失败提示必须在文件操作结束后可见');
    }

    for (final (before, after, mode) in [
      ('跟随系统', '深色', ThemeMode.dark),
      ('深色', '浅色', ThemeMode.light),
      ('浅色', '跟随系统', ThemeMode.system),
    ]) {
      await pick(before, after);
      await waitForThemeUpdate(() => preference.mode == mode);
      expect(preference.mode, mode);
      expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode, mode);
      final reloaded = fresh();
      await tester.runAsync(reloaded.load);
      expect(reloaded.mode, mode);
      reloaded.dispose();
    }
    failed = true;
    await pick('跟随系统', '深色');
    await waitForThemeUpdate(
        () => find.text('主题未保存，请重试。').evaluate().isNotEmpty);
    expect(preference.mode, ThemeMode.system);
    expect(find.text('主题未保存，请重试。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await repo.database.close();
      await repo.filesDirectory.parent.delete(recursive: true);
    });
    preference.dispose();
  });

  for (final compact in [false, true]) {
    testWidgets(
        'settings router covers four groups, dedicated routes, actions and return, compact=$compact',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(compact ? 320 : 390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = await _openRepository(tester);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: HakoTheme.build(compact ? Brightness.dark : Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(compact ? 1.6 : 1)),
          child: child!,
        ),
        home: SettingsPage(
          repository: repo,
          backupPicker: _AndroidPicker(),
          appLockPreference: AppLockPreference(),
          incognitoPreference: IncognitoPreference(),
          themeModePreference: ThemeModePreference(),
          browserStartPreference: BrowserStartPreference(
              resolveFile: () async => throw const FileSystemException()),
          customBlockedTagsStore: CustomBlockedTagsStore.memory(),
          sensitiveBlurStore: SensitiveBlurStore.memory(),
          networkProxyStore: NetworkProxyStore.memory(),
        ),
      ));
      await _settle(tester);
      await tester.pumpAndSettle();
      Future<void> open(String title) async {
        final target = find.text(title);
        if (target.evaluate().isEmpty) {
          await tester.scrollUntilVisible(target, 160,
              scrollable: find.byType(Scrollable).first);
        }
        await Scrollable.ensureVisible(
          tester.element(target),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        for (final duplicate in ['收藏夹', '下载管理', '回收站', '浏览历史']) {
          expect(find.text(duplicate), findsNothing);
        }
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(find.text('Sources.'), findsOneWidget);
      expect(find.text('Storage.'), findsOneWidget);
      for (final (title, page) in [
        ('内置网页抓图 / 登录', BrowserPage),
        ('发现页订阅源', SourcesSettingsPage),
        ('订阅源日志', FeedDiagnosticLogPage),
        ('本地收藏库', AlertDialog),
        ('浏览器与缓存', DataMaintenancePage),
        ('分级与安全规则', SafetySettingsPage),
        ('应用锁与自动锁定', AppLockSettingsPage),
        ('网络代理', AlertDialog),
        ('关于 Hako', HakoAboutPage),
      ]) {
        await open(title);
        await _settle(tester);
        expect(
            page == AlertDialog
                ? find.byWidgetPredicate((w) => w is AlertDialog)
                : find.byType(page),
            findsOneWidget,
            reason: title);
        if (page == HakoAboutPage) {
          expect(find.textContaining('9.8.7 (65)'), findsOneWidget);
          expect(find.text(repo.database.schemaVersion.toString()),
              findsOneWidget);
        }
        if (page == AlertDialog) {
          await tester.tap(find.text(title == '网络代理' ? '取消' : '关闭'));
        } else {
          if (page != BrowserPage) {
            expect(find.byType(SettingsSubpage), findsOneWidget);
            final list = find.byType(CustomScrollView).first;
            await tester.fling(list, const Offset(0, -5000), 4000);
            await tester.pumpAndSettle();
          }
          await tester.pageBack();
        }
        await tester.pumpAndSettle();
        expect(find.byType(SettingsPage), findsOneWidget);
      }
      expect(find.text('Privacy.'), findsOneWidget);
      expect(find.text('System.'), findsOneWidget);
      final header = find.text('设置');
      await tester.tap(header);
      await tester.pump(const Duration(milliseconds: 70));
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.text('内置网页抓图 / 登录').hitTestable(), findsOneWidget);
      final backup = find.text('本地备份');
      final backupRow = find.ancestor(
        of: backup,
        matching: find.byType(SettingsRow),
      );
      expect(tester.widget<SettingsRow>(backupRow).onTap, isNull);
      await Scrollable.ensureVisible(tester.element(backup), alignment: 0.5);
      await tester.pumpAndSettle();
      Rect actionBounds(String name) {
        final action = find.descendant(
          of: backupRow,
          matching: find.byTooltip('$name本地备份'),
        );
        expect(action.hitTestable(), findsOneWidget);
        final rect = tester.getRect(action);
        expect(rect.width, greaterThanOrEqualTo(44));
        expect(rect.height, greaterThanOrEqualTo(44));
        return rect;
      }

      final export = actionBounds('导出');
      final import = actionBounds('导入');
      expect(import.left - export.right, greaterThanOrEqualTo(8));
      expect(export.top > tester.getRect(backup).bottom, compact);
      expect(find.text('后台切换时隐藏画面'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await repo.database.close();
        await repo.filesDirectory.parent.delete(recursive: true);
      });
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
  tearDown(() {
    sensitiveBlurEnabled.value = true;
    contentBlockPreferences.value = const ContentBlockPreferences();
  });

  testWidgets('设置中的浏览器与缓存打开独立管理页，收藏占用单独列出', (tester) async {
    final repo = await _openRepository(tester);
    await tester.pumpWidget(MaterialApp(
        home: SettingsPage(
      repository: repo,
      customBlockedTagsStore: CustomBlockedTagsStore.memory(),
      sensitiveBlurStore: SensitiveBlurStore.memory(),
      networkProxyStore: NetworkProxyStore.memory(),
    )));
    await _settle(tester);
    await tester.tap(find.text('浏览器与缓存'));
    await _settle(tester);
    expect(find.byType(DataMaintenancePage), findsOneWidget);
    expect(find.byType(SettingsSubpage), findsOneWidget);
    expect(find.byType(SettingsCard), findsAtLeastNWidgets(2));
    expect(find.byType(ListTile), findsNothing);
    expect(find.text('图片内存缓存'), findsOneWidget);
    expect(find.text('收藏占用（不清理）'), findsOneWidget);
    expect(find.textContaining('含回收站文件，不含相册'), findsOneWidget);
    final actions = tester
        .widget<DataMaintenancePage>(find.byType(DataMaintenancePage))
        .browserActions;
    expect(
      {for (final action in actions) action.title: action.destructive},
      {'清除内置网页缓存': false, '清除网页存储': true, '清除 Cookie': true},
    );
    expect(actions.every((action) => action.confirmation != null), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() => repo.database.close());
  });

  testWidgets('多任务预览遮罩开关切换后生效并在重启时保留，不修改内容模糊', (tester) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() =>
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    final repo = await _openRepository(tester);
    final temp = await tester.runAsync(
        () => Directory.systemTemp.createTemp('hako-task-preview-toggle.'));
    addTearDown(() => temp!.delete(recursive: true));
    final file = File(p.join(temp!.path, 'cover'));
    final preference = AppPrivacyPreference(resolveFile: () async => file);
    final customTags = CustomBlockedTagsStore.memory();
    final blur = SensitiveBlurStore.memory();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        builder: (context, child) => ListenableBuilder(
          listenable: preference,
          child: child,
          builder: (context, child) =>
              AppPrivacyCover(enabled: preference.enabled, child: child!),
        ),
        home: SettingsPage(
          repository: repo,
          customBlockedTagsStore: customTags,
          sensitiveBlurStore: blur,
          privacyPreference: preference,
        ),
      ),
    );
    await _settle(tester);
    final title = find.text('多任务预览遮罩');
    final switchControl = find.byType(Switch);
    final covered = find.semantics.byLabel('Hako 隐私遮盖');
    Future<void> waitForSetting(bool expected) async {
      final target = expected ? 'on' : 'off';
      // Drive the widget's fake clock and let the real file operation complete
      // before evaluating the real state assertions below.
      for (var i = 0; i < 350; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        final persisted = await tester.runAsync(() async {
          if (await file.exists() &&
              (await file.readAsString()).trim() == target) {
            return true;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return false;
        });
        if (persisted == true && preference.enabled == expected) {
          await tester.pump();
          return;
        }
      }
      fail('未等到多任务预览遮罩设置落盘：$target');
    }

    await tester.scrollUntilVisible(
      title,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(tester.element(switchControl),
        alignment: 0.5);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(switchControl).value, isTrue);
    await tester.runAsync(() => tester.tap(switchControl));
    await waitForSetting(false);
    expect(tester.widget<Switch>(switchControl).value, isFalse);
    expect(ratingRequiresBlur(ContentRating.adult), isTrue);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(covered, findsNothing);
    final reloaded = AppPrivacyPreference(resolveFile: () async => file);
    await tester.runAsync(reloaded.load);
    expect(reloaded.enabled, isFalse);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(switchControl),
        alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(switchControl));
    await waitForSetting(true);
    expect(tester.widget<Switch>(switchControl).value, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(covered, findsOneWidget);
    await tester.runAsync(reloaded.load);
    expect(reloaded.enabled, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(repo.database.close);
    reloaded.dispose();
    preference.dispose();
    customTags.dispose();
    blur.dispose();
  });

  testWidgets('设置页精简结构：去掉独立安全卡片，保留高频入口与底部低调规则入口', (tester) async {
    final repository = await _openRepository(tester);
    final customTagsStore = CustomBlockedTagsStore.memory();
    final blurStore = SensitiveBlurStore.memory();
    var opened = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          repository: repository,
          customBlockedTagsStore: customTagsStore,
          sensitiveBlurStore: blurStore,
          onOpenBrowser: () => opened++,
        ),
      ),
    );
    await _settle(tester);

    expect(find.textContaining('共 2 项（图片 1 · 视频 1）'), findsOneWidget);
    expect(find.text('OneDrive 云同步'), findsNothing);
    expect(find.text('收藏与备份'), findsOneWidget);

    // 首页不再展示显眼且无交互的独立 Safety. 卡片。
    expect(find.text('Safety.'), findsNothing);
    expect(find.text('分级与安全'), findsNothing);
    expect(find.text('顶栏 NSFW 快捷筛选'), findsNothing);

    // Privacy. 卡片内保留低调可交互入口。
    await tester.scrollUntilVisible(
      find.text('分级与安全规则'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('分级与安全规则'), findsOneWidget);
    expect(find.text('永久黑名单已启用'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('内置网页抓图 / 登录'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('内置网页抓图 / 登录')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('内置网页抓图 / 登录'));
    await tester.pump();
    expect(opened, 1);

    final logEntry = find.text('订阅源日志');
    await tester.scrollUntilVisible(
      logEntry,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(
      tester.element(logEntry),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(logEntry);
    await tester.pumpAndSettle();
    expect(find.textContaining('暂无日志。'), findsOneWidget);
    expect(find.byType(SettingsSubpage), findsOneWidget);
    expect(find.byType(SettingsCard), findsOneWidget);
    expect(find.byType(Checkbox), findsNWidgets(3));
    expect(find.text('INFO'), findsOneWidget);
    expect(find.text('ERROR'), findsOneWidget);
    expect(find.byType(ChannelEmptyCard), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    blurStore.dispose();
    customTagsStore.dispose();
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('本地收藏库入口显示只读文件检查结果', (tester) async {
    final repository = await _openRepository(tester);
    final customTagsStore = CustomBlockedTagsStore.memory();
    final blurStore = SensitiveBlurStore.memory();
    final orphan = File(p.join(repository.filesDirectory.path, 'orphan'));
    await tester.runAsync(() async {
      final items = await repository.database.watchActive().first;
      final image = items.singleWhere((item) => item.kind == 'image');
      final video = items.singleWhere((item) => item.kind == 'video');
      await File(repository.filePathOf(image)).delete();
      await repository.moveToTrash(video);
      await orphan.writeAsString('old');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          repository: repository,
          customBlockedTagsStore: customTagsStore,
          sensitiveBlurStore: blurStore,
        ),
      ),
    );
    await _settle(tester);
    await tester.ensureVisible(find.text('本地收藏库'));
    await tester.tap(find.text('本地收藏库'));
    await _settle(tester);
    await tester.pumpAndSettle();

    expect(find.text('本地收藏库检查'), findsOneWidget);
    expect(find.textContaining('收藏 1 项 · 回收站 1 项'), findsOneWidget);
    expect(find.textContaining('缺失媒体 1 个'), findsOneWidget);
    expect(find.textContaining('孤立文件 1 个 · 3 B'), findsOneWidget);
    expect(find.textContaining('共 2 个文件 · 8 B'), findsOneWidget);
    expect(orphan.existsSync(), isTrue);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('本地收藏库检查'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    // 设置页的 StreamBuilder 订阅了 drift 流查询。卸载页面后，drift 用零延时
    // 定时器回收流查询缓存；这些定时器挂在 widget 测试的 fake-async 上，只有
    // 推进 fake 时钟才会触发。若不推进就直接在 runAsync 里 close()，close()
    // 会一直等待这些定时器而卡死。这里只推进 fake 时钟，不引入真实等待。
    await tester.pump(const Duration(milliseconds: 20));
    customTagsStore.dispose();
    blurStore.dispose();
    await tester.runAsync(() async {
      await repository.database.close();
      await repository.filesDirectory.parent.delete(recursive: true);
    });
  });

  testWidgets('点击底部「分级与安全规则」打开二级页并支持自定义屏蔽标签增删', (tester) async {
    final repository = await _openRepository(tester);
    final customTagsStore = CustomBlockedTagsStore.memory();
    final blurStore = SensitiveBlurStore.memory();

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          repository: repository,
          customBlockedTagsStore: customTagsStore,
          sensitiveBlurStore: blurStore,
        ),
      ),
    );
    await _settle(tester);

    await tester.scrollUntilVisible(
      find.text('分级与安全规则'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('分级与安全规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分级与安全规则'));
    await tester.pumpAndSettle();

    // 二级页展示顶栏 NSFW 快捷筛选说明、默认开启的模糊开关，以及不可关闭的永久黑名单统计。
    expect(find.byType(SafetySettingsPage), findsOneWidget);
    expect(find.text('顶栏 NSFW 快捷筛选'), findsOneWidget);
    expect(find.text('隐藏 NSFW（默认）'), findsOneWidget);
    expect(find.text('含 NSFW'), findsOneWidget);
    expect(find.text('仅 NSFW'), findsOneWidget);
    expect(find.text('敏感 / NSFW 缩略图模糊'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
    expect(
      find.text('已启用 ${ContentRules.blockedTags.length} 条永久规则'),
      findsOneWidget,
    );
    expect(find.text('已锁定'), findsOneWidget);

    // 添加自定义屏蔽标签（自动去 # 与小写化）。
    await tester.scrollUntilVisible(
      find.byType(TextField),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byType(TextField), '  #Gore  ');
    await tester.tap(find.byTooltip('添加屏蔽标签'));
    await tester.pumpAndSettle();

    expect(customTagsStore.tags, ['gore']);
    await tester.scrollUntilVisible(
      find.text('#gore'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('#gore'), findsOneWidget);

    // 尝试添加永久黑名单中已有的标签：提示且不重复加入自定义列表。
    await tester.enterText(find.byType(TextField), 'loli');
    await tester.tap(find.byTooltip('添加屏蔽标签'));
    await tester.pumpAndSettle();

    expect(find.text('该标签已在永久黑名单中，无需重复添加'), findsOneWidget);
    expect(customTagsStore.tags, ['gore']);

    // 尝试重复添加同一标签：提示且不重复。
    await tester.enterText(find.byType(TextField), 'GORE');
    await tester.tap(find.byTooltip('添加屏蔽标签'));
    await tester.pumpAndSettle();

    expect(find.text('该标签已在自定义屏蔽列表中'), findsOneWidget);
    expect(customTagsStore.tags, ['gore']);

    // 返回设置页后，底部入口副标题同步反映自定义屏蔽数量。
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      find.text('永久黑名单 + 1 条自定义屏蔽'),
      findsOneWidget,
    );

    // 再次进入二级页，点击芯片的 × 删除自定义屏蔽标签。
    await tester.ensureVisible(find.text('分级与安全规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分级与安全规则'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byTooltip('移除 gore'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byTooltip('移除 gore'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移除 gore'));
    await tester.pumpAndSettle();

    expect(customTagsStore.tags, isEmpty);
    expect(find.text('#gore'), findsNothing);
    expect(find.textContaining('暂无自定义屏蔽标签'), findsOneWidget);

    blurStore.dispose();
    customTagsStore.dispose();
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('设置页可配置手动 HTTP 代理，手动代理优先并可切回跟随系统', (tester) async {
    final repository = await _openRepository(tester);
    final customTagsStore = CustomBlockedTagsStore.memory();
    final blurStore = SensitiveBlurStore.memory();
    final proxyStore = NetworkProxyStore.memory();
    final applied = <NetworkProxy?>[];

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          repository: repository,
          customBlockedTagsStore: customTagsStore,
          sensitiveBlurStore: blurStore,
          networkProxyStore: proxyStore,
          onNetworkProxyChanged: applied.add,
        ),
      ),
    );
    await _settle(tester);

    await tester.scrollUntilVisible(
      find.text('网络代理'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('跟随系统代理'), findsOneWidget);

    await tester.ensureVisible(find.text('网络代理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网络代理'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '127.0.0.1:7890');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(proxyStore.manualProxy?.authority, '127.0.0.1:7890');
    expect(applied.single?.authority, '127.0.0.1:7890');
    expect(find.textContaining('手动代理：127.0.0.1:7890'), findsOneWidget);

    await tester.tap(find.text('网络代理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随系统'));
    await tester.pumpAndSettle();

    expect(proxyStore.manualProxy, isNull);
    expect(applied.last, isNull);

    proxyStore.dispose();
    blurStore.dispose();
    customTagsStore.dispose();
    await tester.runAsync(() => repository.database.close());
  });

  test('自定义屏蔽标签支持本地持久化并与永久黑名单共同生效', () async {
    final dir = await Directory.systemTemp.createTemp('custom_tags_store_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, 'custom_blocked_tags.json'));

    final store = CustomBlockedTagsStore(resolveFile: () async => file);
    expect(await store.add('  #Spoiler '), CustomTagAddResult.added);
    expect(await store.add('loli'), CustomTagAddResult.alreadyPermanent);
    expect(await store.add('spoiler'), CustomTagAddResult.duplicate);
    expect(store.tags, ['spoiler']);

    final reloaded = CustomBlockedTagsStore(resolveFile: () async => file);
    await reloaded.load();
    expect(reloaded.tags, ['spoiler']);

    final rules = reloaded.toRules();
    FeedItem makeItem(List<String> tags) => FeedItem(
          id: 'item:${tags.join(',')}',
          source: SourceId.bluesky,
          kind: MediaKind.image,
          rating: ContentRating.general,
          mediaUrl: 'https://example.test/a.jpg',
          pageUrl: 'https://example.test/a',
          authorName: 'tester',
          tags: tags,
          publishedAt: DateTime.utc(2026, 12, 10),
        );

    expect(rules.isVisible(makeItem(['anime', 'spoiler'])), isFalse);
    expect(rules.isVisible(makeItem(['anime', 'loli'])), isFalse);
    expect(rules.isVisible(makeItem(['anime', 'original'])), isTrue);

    expect(await reloaded.remove('spoiler'), isTrue);
    expect(reloaded.tags, isEmpty);

    store.dispose();
    reloaded.dispose();
  });

  testWidgets('敏感与 NSFW 模糊开关默认开启，切换后持久化并同步更新设置页副标题', (tester) async {
    final repository = await _openRepository(tester);
    final customTagsStore = CustomBlockedTagsStore.memory();
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('sensitive_blur_store_'),
    );
    addTearDown(() async {
      sensitiveBlurEnabled.value = true;
      await dir!.delete(recursive: true);
    });
    final file = File(p.join(dir!.path, 'sensitive_blur_prefs.json'));
    final blurStore = SensitiveBlurStore(resolveFile: () async => file);

    expect(sensitiveBlurEnabled.value, isTrue);
    expect(ratingRequiresBlur(ContentRating.general), isFalse);
    expect(ratingRequiresBlur(ContentRating.sensitive), isTrue);
    expect(ratingRequiresBlur(ContentRating.adult), isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          repository: repository,
          customBlockedTagsStore: customTagsStore,
          sensitiveBlurStore: blurStore,
        ),
      ),
    );
    await _settle(tester);

    await tester.scrollUntilVisible(
      find.text('分级与安全规则'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('分级与安全规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分级与安全规则'));
    await tester.pumpAndSettle();

    expect(find.text('敏感 / NSFW 缩略图模糊'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);

    // 点击开关关闭模糊。
    await tester.tap(find.byType(Switch).first);
    await _settle(tester);

    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    expect(blurStore.enabled, isFalse);
    expect(sensitiveBlurEnabled.value, isFalse);
    expect(ratingRequiresBlur(ContentRating.general), isFalse);
    expect(ratingRequiresBlur(ContentRating.sensitive), isFalse);
    expect(ratingRequiresBlur(ContentRating.adult), isFalse);
    expect(find.textContaining('已关闭'), findsOneWidget);

    // 返回设置首页，副标题同步提示「已关闭模糊」。
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      find.text('已关闭模糊 · 永久黑名单已启用'),
      findsOneWidget,
    );

    // 持久化的快速切换与落盘由 content_rules_test 覆盖；这里只验 UI 与内存状态。
    expect(blurStore.enabled, isFalse);
    expect(sensitiveBlurEnabled.value, isFalse);
    expect(ratingRequiresBlur(ContentRating.adult), isFalse);

    blurStore.dispose();
    customTagsStore.dispose();
    // 先卸载页面，让 drift 流查询的零延时回收定时器在 fake 时钟里执行，
    // 再关数据库；否则 close() 会等这些定时器而卡住。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(() => repository.database.close());
  });

  testWidgets('ChannelMediaCard 实时响应敏感模糊全局开关并保留敏感/NSFW 角标', (tester) async {
    addTearDown(() => sensitiveBlurEnabled.value = true);
    sensitiveBlurEnabled.value = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: ChannelMediaCard(
              isVideo: false,
              aspectRatio: 1,
              media: const ColoredBox(color: Colors.blue),
              authorName: '画师丙',
              sourceLabel: 'Safebooru',
              sensitive: true,
              badgeLabel: ratingBadgeLabel(ContentRating.adult),
              blurred: true,
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    // 默认开启模糊时存在 ImageFiltered 模糊层，且保留 NSFW 角标。
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.text('NSFW'), findsOneWidget);

    // 关闭全局模糊后，卡片实时清晰，但 NSFW 角标依然保留。
    sensitiveBlurEnabled.value = false;
    await tester.pump();
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.text('NSFW'), findsOneWidget);

    // 重新开启全局模糊后，卡片立刻恢复模糊。
    sensitiveBlurEnabled.value = true;
    await tester.pump();
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.text('NSFW'), findsOneWidget);

    // 关闭态下初次构建的敏感卡片，在重新开启模糊时也应立刻恢复模糊。
    sensitiveBlurEnabled.value = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: ChannelMediaCard(
              key: const ValueKey('cold-off-card'),
              isVideo: false,
              aspectRatio: 1,
              media: const ColoredBox(color: Colors.green),
              authorName: '画师丁',
              sourceLabel: 'Safebooru',
              sensitive: false,
              badgeLabel: ratingBadgeLabel(ContentRating.sensitive),
              blurred: false,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.text('敏感'), findsOneWidget);

    sensitiveBlurEnabled.value = true;
    await tester.pump();
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.text('敏感'), findsOneWidget);
  });

  testWidgets('分级与安全规则页采用三卡布局，支持在线内容屏蔽组弹窗开关、重置与持久化',
      (tester) async {
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('safety_groups_ui_'),
    );
    addTearDown(() async {
      await dir!.delete(recursive: true);
    });
    final file = File(p.join(dir!.path, 'sensitive_blur_prefs.json'));
    final blurStore = SensitiveBlurStore(resolveFile: () async => file);
    final customTagsStore = CustomBlockedTagsStore.memory();

    await tester.pumpWidget(
      MaterialApp(
        theme: HakoTheme.build(Brightness.light),
        home: SafetySettingsPage(
          store: customTagsStore,
          blurStore: blurStore,
          incognitoPreference: IncognitoPreference(),
        ),
      ),
    );
    await _settle(tester);

    expect(find.text('Display.'), findsOneWidget);
    expect(find.text('浏览与显示'), findsOneWidget);
    expect(find.text('Filter.'), findsOneWidget);
    expect(find.text('内容过滤'), findsOneWidget);
    expect(find.text('Custom.'), findsOneWidget);
    expect(find.text('自定义屏蔽标签'), findsOneWidget);
    expect(find.text('Permanent.'), findsNothing);
    expect(find.text('在线内容屏蔽组'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
    expect(find.text('0/8'), findsOneWidget);

    await tester.tap(find.text('在线内容屏蔽组'));
    await tester.pumpAndSettle();

    expect(find.byType(ChannelSheetHandle), findsOneWidget);
    expect(find.text('通用屏蔽'), findsOneWidget);
    expect(find.text('NSFW 屏蔽'), findsOneWidget);
    expect(find.text('重置'), findsNothing);

    await tester.tap(find.text('AI 生成'));
    await _settle(tester);
    expect(find.text('重置'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('男性'),
      160,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('男性'));
    await _settle(tester);

    expect(
      blurStore.blockedGroups,
      {ContentBlockGroup.aiGenerated, ContentBlockGroup.nsfwMale},
    );
    expect(
      contentBlockPreferences.value.enabledGroups,
      {ContentBlockGroup.aiGenerated, ContentBlockGroup.nsfwMale},
    );

    // 关闭弹窗查看摘要与计数
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('已开启 2 项：AI 生成、NSFW 男性'), findsOneWidget);
    expect(find.text('2/8'), findsOneWidget);

    // 打开弹窗再启用第 3 项，验证摘要省略与重置按钮
    await tester.tap(find.text('在线内容屏蔽组'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重口'));
    await _settle(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('已开启 3 项：AI 生成、重口…'), findsOneWidget);
    expect(find.text('3/8'), findsOneWidget);

    // 验证落盘后重新读取（交替推进 FakeAsync 与真实文件 I/O，避免半写态读空）
    for (var i = 0; i < 50; i++) {
      final ready = await tester.runAsync(() async {
        if (!await file.exists()) return false;
        try {
          final decoded = jsonDecode(await file.readAsString());
          return decoded is Map &&
              decoded['blockedGroups'] is List &&
              (decoded['blockedGroups'] as List)
                  .contains(ContentBlockGroup.heavy.key);
        } on FormatException {
          return false;
        }
      });
      if (ready == true) break;
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    final reloaded = SensitiveBlurStore(resolveFile: () async => file);
    await tester.runAsync(reloaded.load);
    expect(
      reloaded.blockedGroups,
      {
        ContentBlockGroup.aiGenerated,
        ContentBlockGroup.heavy,
        ContentBlockGroup.nsfwMale,
      },
    );
    reloaded.dispose();

    // 重置所有屏蔽组
    await tester.tap(find.text('在线内容屏蔽组'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await _settle(tester);
    expect(blurStore.blockedGroups, isEmpty);
    expect(find.text('重置'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('未开启'), findsOneWidget);
    expect(find.text('0/8'), findsOneWidget);

    blurStore.dispose();
    customTagsStore.dispose();
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      '分级与安全规则页在 320dp + 1.6x 字体放大下零溢出 ($brightness)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final blurStore = SensitiveBlurStore.memory();
        final customTagsStore = CustomBlockedTagsStore.memory(
          initial: const ['spoiler', 'gore'],
        );
        await blurStore.setGroupBlocked(ContentBlockGroup.aiGenerated, true);
        await blurStore.setGroupBlocked(ContentBlockGroup.nsfwMale, true);

        await tester.pumpWidget(
          MaterialApp(
            theme: HakoTheme.build(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.6),
              ),
              child: child!,
            ),
            home: SafetySettingsPage(
              store: customTagsStore,
              blurStore: blurStore,
              incognitoPreference: IncognitoPreference(),
            ),
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('在线内容屏蔽组'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ChannelSheetHandle), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('触手 / 异种'),
          160,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        blurStore.dispose();
        customTagsStore.dispose();
      },
    );
  }
}
