import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/app.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/library_download_executor.dart';
import 'package:hako/features/saved/data/download_manager.dart';
import 'package:hako/features/settings/settings_page.dart';
import 'package:hako/shell/home_shell.dart';

import '../support/fake_inappwebview_platform.dart';

class _ExternalExecutor implements DownloadTaskExecutor {
  @override
  Future<bool> isAlreadySaved(DownloadTask task) async => false;

  @override
  Future<DownloadExecutionResult> download(
    DownloadTask task,
    DownloadTaskControl control,
  ) async =>
      const DownloadExecutionResult();
}

void main() {
  setUpAll(() => InAppWebViewPlatform.instance = FakeInAppWebViewPlatform());

  setUp(() {
    DownloadManager.shared.executor = null;
  });

  tearDown(() {
    DownloadManager.shared.executor = null;
  });

  testWidgets('HomeShell dispose 时解绑并释放自建 LibraryDownloadExecutor', (
    tester,
  ) async {
    expect(DownloadManager.shared.executor, isNull);

    await tester.pumpWidget(const MaterialApp(home: HomeShell()));
    await tester.pump();

    expect(DownloadManager.shared.executor, isA<LibraryDownloadExecutor>());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(DownloadManager.shared.executor, isNull);
  });

  testWidgets('HomeShell 不覆盖也不误清空外部预注入的 DownloadTaskExecutor', (
    tester,
  ) async {
    final external = _ExternalExecutor();
    DownloadManager.shared.executor = external;

    await tester.pumpWidget(const MaterialApp(home: HomeShell()));
    await tester.pump();

    expect(identical(DownloadManager.shared.executor, external), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(identical(DownloadManager.shared.executor, external), isTrue);
  });

  testWidgets(
      'SensitiveBlurStore 从 HakoApp 透传至 SettingsPage 与 SafetySettingsPage', (
    tester,
  ) async {
    final blurStore = SensitiveBlurStore.memory(initial: true);
    addTearDown(blurStore.dispose);
    await blurStore.load();

    await tester.pumpWidget(HakoApp(sensitiveBlurStore: blurStore));
    await tester.pump();

    final settingsWidget = tester.widget<SettingsPage>(
      find.byType(SettingsPage, skipOffstage: false),
    );
    expect(identical(settingsWidget.sensitiveBlurStore, blurStore), isTrue);

    await tester.tap(find.text('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final safetyRow = find.text('分级与安全规则');
    await tester.ensureVisible(safetyRow);
    await tester.pump();
    await tester.tap(safetyRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    final safetyPage = tester.widget<SafetySettingsPage>(
      find.byType(SafetySettingsPage),
    );
    expect(identical(safetyPage.blurStore, blurStore), isTrue);

    // 卸载整个应用树后外部 blurStore 仍可继续使用，不会被 HomeShell/SettingsPage 提前 dispose。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await blurStore.setEnabled(false);
    expect(blurStore.enabled, isFalse);
  });

  testWidgets('同帧替换 HomeShell 时保留新实例的默认下载执行器而不置空', (tester) async {
    expect(DownloadManager.shared.executor, isNull);

    await tester.pumpWidget(
      const MaterialApp(home: HomeShell(key: ValueKey('shell-1'))),
    );
    await tester.pump();
    final firstExecutor = DownloadManager.shared.executor;
    expect(firstExecutor, isA<LibraryDownloadExecutor>());

    // 用不同 key 同帧替换：新 shell 先 initState、旧 shell 后 dispose。
    await tester.pumpWidget(
      const MaterialApp(home: HomeShell(key: ValueKey('shell-2'))),
    );
    await tester.pump();
    final secondExecutor = DownloadManager.shared.executor;
    expect(secondExecutor, isA<LibraryDownloadExecutor>());
    expect(identical(secondExecutor, firstExecutor), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(DownloadManager.shared.executor, isNull);
  });
}
