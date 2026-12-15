import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/app_lock_preference.dart';
import '../../shared/channel_style.dart';
import '../../shared/device_biometric_auth.dart';
import 'widgets/settings_components.dart';

/// 应用锁与自动锁定二级页：设置 / 修改 PIN、切换系统验证、选择自动锁定时间。
class AppLockSettingsPage extends StatefulWidget {
  const AppLockSettingsPage({
    super.key,
    this.preference,
    this.biometrics,
  });

  /// 测试可注入独立偏好；不传则使用全局共享实例。
  final AppLockPreference? preference;

  /// 测试可注入假的系统验证实现。
  final DeviceBiometricAuth? biometrics;

  @override
  State<AppLockSettingsPage> createState() => _AppLockSettingsPageState();
}

class _AppLockSettingsPageState extends State<AppLockSettingsPage> {
  late final AppLockPreference _preference =
      widget.preference ?? AppLockPreference.shared;
  late final DeviceBiometricAuth _biometrics =
      widget.biometrics ?? DeviceBiometricAuth.instance;
  bool _biometricsAvailable = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _preference.addListener(_onChanged);
    if (!_preference.loaded) _preference.load();
    _biometrics.isAvailable().then((available) {
      if (!mounted || !available) return;
      setState(() => _biometricsAvailable = true);
    });
  }

  @override
  void dispose() {
    _preference.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _enable() async {
    final pin = await _promptPin(
      title: '设置应用锁 PIN',
      description: '设置 4–8 位数字 PIN。只保存随机盐与哈希，不保存明文。',
      confirm: true,
    );
    if (pin == null || !mounted) return;
    await _run(() => _preference.enableWithPin(pin), fallback: '应用锁未能开启，请重试。');
  }

  Future<void> _changePin() async {
    final current = await _promptPin(
      title: '验证当前 PIN',
      description: '修改 PIN 前需要先验证当前 PIN。',
    );
    if (current == null || !mounted) return;
    final next = await _promptPin(
      title: '设置新 PIN',
      description: '设置 4–8 位数字 PIN。',
      confirm: true,
    );
    if (next == null || !mounted) return;
    await _run(
      () => _preference.changePin(currentPin: current, newPin: next),
      fallback: '当前 PIN 不正确或新 PIN 无效，未修改。',
    );
  }

  Future<void> _disable() async {
    final current = await _promptPin(
      title: '关闭应用锁',
      description: '关闭前需要验证当前 PIN。关闭后会清除已保存的 PIN 校验材料。',
    );
    if (current == null || !mounted) return;
    await _run(
      () => _preference.disableWithPin(current),
      fallback: 'PIN 不正确，应用锁仍保持开启。',
    );
  }

  Future<void> _run(
    Future<bool> Function() action, {
    required String fallback,
  }) async {
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (!ok) _notice(fallback);
  }

  Future<void> _setBiometrics(bool value) async {
    try {
      await _preference.setUseBiometrics(value);
    } on FileSystemException {
      _notice('系统验证设置保存失败，请重试。');
    }
  }

  Future<void> _setTimeout(AppLockTimeout timeout) async {
    try {
      await _preference.setAutoLockTimeout(timeout);
    } on FileSystemException {
      _notice('自动锁定时间保存失败，请重试。');
    }
  }

  /// 弹出 PIN 输入框；[confirm] 为 true 时要求两次输入一致。取消返回 `null`。
  Future<String?> _promptPin({
    required String title,
    required String description,
    bool confirm = false,
  }) {
    final first = TextEditingController();
    final second = TextEditingController();
    String? error;
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog.adaptive(
          surfaceTintColor: Colors.transparent,
          scrollable: true,
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(description),
              const SizedBox(height: 12),
              TextField(
                controller: first,
                autofocus: true,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.number,
                maxLength: 8,
                decoration: InputDecoration(
                  labelText: confirm ? '新 PIN' : 'PIN',
                  counterText: '',
                  border: const OutlineInputBorder(),
                  errorText: error,
                ),
              ),
              if (confirm) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: second,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  decoration: const InputDecoration(
                    labelText: '再次输入',
                    counterText: '',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            buildAdaptiveDialogAction(
              dialogContext,
              label: '取消',
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            buildAdaptiveDialogAction(
              dialogContext,
              label: confirm ? '保存' : '验证',
              isDefault: true,
              onPressed: () {
                final pin = first.text.trim();
                if (!AppLockPreference.isValidPin(pin)) {
                  setDialogState(() => error = '请输入 4–8 位数字');
                  return;
                }
                if (confirm && pin != second.text.trim()) {
                  setDialogState(() => error = '两次输入的 PIN 不一致');
                  return;
                }
                Navigator.of(dialogContext).pop(pin);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _preference.enabled;
    return SettingsSubpage(
      title: '应用锁与自动锁定',
      word: 'LOCK',
      subtitle: 'HAKO // APP LOCK\nPIN · DEVICE AUTH · TIMEOUT',
      slivers: [
        SliverList.list(
          children: [
            SettingsCard(
              code: 'Lock.',
              title: '应用锁',
              children: [
                SettingsSwitchRow(
                  icon: enabled ? Icons.lock_outline : Icons.lock_open_outlined,
                  title: '应用锁',
                  value: enabled,
                  onChanged:
                      _busy ? null : (value) => value ? _enable() : _disable(),
                ),
                const SettingsRowDivider(),
                SettingsReadout(
                  icon: Icons.verified_user_outlined,
                  title: '当前状态',
                  subtitle: _preference.statusLabel,
                ),
                if (enabled) ...[
                  const SettingsRowDivider(),
                  SettingsRow(
                    icon: Icons.password_outlined,
                    title: '修改 PIN',
                    enabled: !_busy,
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _changePin,
                  ),
                ],
                const SettingsRowDivider(),
                if (_biometricsAvailable)
                  SettingsSwitchRow(
                    icon: Icons.fingerprint,
                    title: '使用系统生物识别 / 锁屏凭据解锁',
                    value: _preference.useBiometrics,
                    onChanged: !enabled || _busy ? null : _setBiometrics,
                  )
                else
                  const SettingsReadout(
                    icon: Icons.fingerprint,
                    title: '系统验证不可用',
                    subtitle: '仅支持 PIN 解锁',
                  ),
              ],
            ),
            const SettingsNote('开启后，重新启动或离开超时需解锁。PIN 只在本机保存加盐哈希，忘记后无法找回。'),
            const SizedBox(height: 12),
            SettingsCard(
              code: 'Timeout.',
              title: '自动锁定时间',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final timeout in AppLockTimeout.values)
                        ChoiceChip(
                          label: Text(timeout.label),
                          selected: _preference.autoLockTimeout == timeout,
                          onSelected: _busy || !enabled
                              ? null
                              : (_) => _setTimeout(timeout),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (!enabled) const SettingsNote('开启应用锁后可设置锁定时间。'),
          ],
        ),
      ],
    );
  }
}
