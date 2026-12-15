import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/settings/app_lock_settings_page.dart';
import 'package:hako/shared/app_lock_gate.dart';
import 'package:hako/shared/app_lock_preference.dart';
import 'package:hako/shared/device_biometric_auth.dart';

class _FakeBiometrics extends DeviceBiometricAuth {
  _FakeBiometrics({this.available = true});

  bool available;
  bool approved = false;
  int authenticateCalls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate(String reason) async {
    authenticateCalls++;
    return approved;
  }
}

Future<void> _pumpGate(
  WidgetTester tester, {
  required AppLockPreference preference,
  DeviceBiometricAuth? biometrics,
  DateTime Function()? clock,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: AppLockGate(
        preference: preference,
        biometrics: biometrics ?? _FakeBiometrics(available: false),
        clock: clock,
        child: const Scaffold(body: Center(child: Text('敏感内容'))),
      ),
    ),
  );
  await tester.pump();
}

bool _blocked(WidgetTester tester) => tester
    .widgetList<AbsorbPointer>(find.byType(AbsorbPointer))
    .any((widget) => widget.absorbing);

Future<void> _unlockWithPin(WidgetTester tester, String pin) async {
  await tester.enterText(find.byType(TextField), pin);
  await tester.tap(find.text('解锁'));
  await tester.pumpAndSettle();
}

void main() {
  test('PIN 只保存随机盐与 SHA-256，不保存明文；错误 PIN 被拒绝', () async {
    final dir = await Directory.systemTemp.createTemp('app_lock_pin_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File(p.join(dir.path, AppLockPreference.fileName));
    final preference = AppLockPreference(resolveFile: () async => file);

    expect(await preference.enableWithPin('12'), isFalse);
    expect(await preference.enableWithPin('abcd'), isFalse);
    expect(await preference.enableWithPin('1234'), isTrue);
    expect(preference.enabled, isTrue);
    expect(preference.hasPin, isTrue);
    expect(preference.statusLabel, '已开启 · 立即锁定');

    final raw = await file.readAsString();
    expect(raw, isNot(contains('1234')));
    final json = jsonDecode(raw) as Map<String, dynamic>;
    expect(json['enabled'], isTrue);
    expect(json['pinSalt'], isNotEmpty);
    expect(
      json['pinHash'],
      matches(RegExp(r'^[0-9a-f]{64}$')),
    );

    expect(await preference.verifyPin('1234'), isTrue);
    expect(await preference.verifyPin('4321'), isFalse);

    // 修改与关闭都要求当前 PIN。
    expect(
      await preference.changePin(currentPin: '0000', newPin: '5678'),
      isFalse,
    );
    expect(await preference.verifyPin('1234'), isTrue);
    expect(
      await preference.changePin(currentPin: '1234', newPin: '5678'),
      isTrue,
    );
    expect(await preference.verifyPin('5678'), isTrue);
    expect(await preference.disableWithPin('1234'), isFalse);
    expect(await preference.disableWithPin('5678'), isTrue);
    expect(preference.enabled, isFalse);
    expect(preference.hasPin, isFalse);
    expect(preference.statusLabel, '未开启');

    // 关闭后文件里也不再保留校验材料。
    final closed = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    expect(closed['pinSalt'], isNull);
    expect(closed['pinHash'], isNull);

    preference.dispose();
  });

  test('自动锁定时间按后台停留时长判断，未开启时永不锁定', () async {
    final preference = AppLockPreference();
    final paused = DateTime.utc(2026, 12, 13, 10, 0);
    expect(
      preference.shouldLockAfterBackground(paused, paused.add(const Duration(hours: 1))),
      isFalse,
    );

    await preference.enableWithPin('1234');
    await preference.setAutoLockTimeout(AppLockTimeout.fiveMinutes);
    expect(preference.autoLockTimeout, AppLockTimeout.fiveMinutes);
    expect(
      preference.shouldLockAfterBackground(
        paused,
        paused.add(const Duration(minutes: 4, seconds: 59)),
      ),
      isFalse,
    );
    expect(
      preference.shouldLockAfterBackground(
        paused,
        paused.add(const Duration(minutes: 5)),
      ),
      isTrue,
    );
    // 时钟回拨时保守地要求解锁。
    expect(
      preference.shouldLockAfterBackground(
        paused,
        paused.subtract(const Duration(seconds: 1)),
      ),
      isTrue,
    );

    await preference.setAutoLockTimeout(AppLockTimeout.immediate);
    expect(
      preference.shouldLockAfterBackground(paused, paused),
      isTrue,
    );

    await preference.setAutoLockTimeout(AppLockTimeout.oneMinute);
    expect(
      preference.shouldLockAfterBackground(
        paused,
        paused.add(const Duration(seconds: 30)),
      ),
      isFalse,
    );

    preference.dispose();
  });

  testWidgets('已启用锁时冷启动即锁定，PIN 解锁后透传内容', (tester) async {
    final preference = AppLockPreference();
    await preference.enableWithPin('1234');

    await _pumpGate(tester, preference: preference);
    expect(find.text('应用已锁定'), findsOneWidget);
    expect(_blocked(tester), isTrue);

    await _unlockWithPin(tester, '0000');
    expect(find.text('应用已锁定'), findsOneWidget);
    expect(find.textContaining('PIN 不正确'), findsOneWidget);

    await _unlockWithPin(tester, '1234');
    expect(find.text('应用已锁定'), findsNothing);
    expect(_blocked(tester), isFalse);
    expect(find.text('敏感内容'), findsOneWidget);

    preference.dispose();
  });

  testWidgets('未开启应用锁时完全透传，不显示遮罩', (tester) async {
    final preference = AppLockPreference();
    await preference.load();
    await _pumpGate(tester, preference: preference);
    expect(find.text('应用已锁定'), findsNothing);
    expect(find.text('敏感内容'), findsOneWidget);
    preference.dispose();
  });

  testWidgets('后台停留超过自动锁定时间后重新上锁，未超时保持解锁', (tester) async {
    var now = DateTime.utc(2026, 12, 13, 9, 0);
    final preference = AppLockPreference();
    await preference.enableWithPin('1234');
    await preference.setAutoLockTimeout(AppLockTimeout.fiveMinutes);

    await _pumpGate(tester, preference: preference, clock: () => now);
    await _unlockWithPin(tester, '1234');
    expect(find.text('敏感内容'), findsOneWidget);

    // 4 分钟后返回：仍在宽限期内。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 4));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('应用已锁定'), findsNothing);

    // 再离开 6 分钟：需要重新解锁。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('应用已锁定'), findsOneWidget);
    expect(_blocked(tester), isTrue);

    await _unlockWithPin(tester, '1234');
    expect(find.text('敏感内容'), findsOneWidget);

    preference.dispose();
  });

  testWidgets('系统验证失败时回退 PIN，成功时直接解锁', (tester) async {
    var now = DateTime.utc(2026, 12, 13, 9, 0);
    final preference = AppLockPreference();
    await preference.enableWithPin('1234');
    await preference.setAutoLockTimeout(AppLockTimeout.immediate);
    final biometrics = _FakeBiometrics(available: true);

    await _pumpGate(
      tester,
      preference: preference,
      biometrics: biometrics,
      clock: () => now,
    );
    await _unlockWithPin(tester, '1234');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('应用已锁定'), findsOneWidget);

    // 系统验证被拒绝：提示改用 PIN，遮罩仍在。
    await tester.tap(find.text('使用系统生物识别 / 锁屏凭据解锁'));
    await tester.pumpAndSettle();
    expect(biometrics.authenticateCalls, 1);
    expect(find.text('系统验证未通过，请使用 PIN 解锁。'), findsOneWidget);
    expect(find.text('应用已锁定'), findsOneWidget);

    biometrics.approved = true;
    await tester.tap(find.text('使用系统生物识别 / 锁屏凭据解锁'));
    await tester.pumpAndSettle();
    expect(biometrics.authenticateCalls, 2);
    expect(find.text('应用已锁定'), findsNothing);
    expect(find.text('敏感内容'), findsOneWidget);

    preference.dispose();
  });

  testWidgets('设备不支持系统验证时不显示生物识别按钮', (tester) async {
    final preference = AppLockPreference();
    await preference.enableWithPin('1234');
    await _pumpGate(
      tester,
      preference: preference,
      biometrics: _FakeBiometrics(available: false),
    );
    expect(find.text('应用已锁定'), findsOneWidget);
    expect(find.text('使用系统生物识别 / 锁屏凭据解锁'), findsNothing);
    preference.dispose();
  });

  testWidgets('设置页可开启应用锁、切换自动锁定时间并关闭', (tester) async {
    final preference = AppLockPreference();
    final biometrics = _FakeBiometrics(available: true);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: AppLockSettingsPage(
          preference: preference,
          biometrics: biometrics,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('未开启'), findsOneWidget);

    // 打开开关 → 设置 PIN 弹窗。
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('设置应用锁 PIN'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), '1234');
    await tester.enterText(find.byType(TextField).at(1), '1234');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(preference.enabled, isTrue);
    expect(find.text('已开启 · 立即锁定'), findsOneWidget);

    // 切换自动锁定时间。
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    expect(preference.autoLockTimeout, AppLockTimeout.fiveMinutes);
    expect(find.text('已开启 · 5 分钟锁定'), findsOneWidget);

    // 关闭应用锁需要验证 PIN。
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('关闭应用锁'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '1234');
    await tester.tap(find.text('验证'));
    await tester.pumpAndSettle();

    expect(preference.enabled, isFalse);
    expect(find.text('未开启'), findsOneWidget);

    preference.dispose();
  });
}
