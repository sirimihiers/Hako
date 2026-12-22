import 'package:material_ui/material_ui.dart';

import 'app_lock_preference.dart';
import 'channel_style.dart';
import 'device_biometric_auth.dart';

/// 应用锁遮罩：冷启动已启用锁、或后台停留超过自动锁定时间时覆盖整个界面。
///
/// - 未开启应用锁时直接透传 [child]，不额外插入任何层，冷启动与现有体验不变；
/// - 解锁前用 [AbsorbPointer] 与 [ExcludeSemantics] 遮住底层内容，页面状态保留；
/// - 支持 PIN 验证，设备支持系统凭据 / 生物识别时额外提供系统解锁按钮。
class AppLockGate extends StatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
    this.preference,
    this.biometrics,
    this.clock,
  });

  final Widget child;

  /// 测试可注入独立偏好；不传则使用全局共享实例。
  final AppLockPreference? preference;

  /// 测试可注入假的系统验证实现。
  final DeviceBiometricAuth? biometrics;

  /// 测试可注入时钟。
  final DateTime Function()? clock;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate>
    with WidgetsBindingObserver {
  late final AppLockPreference _preference =
      widget.preference ?? AppLockPreference.shared;
  late final DeviceBiometricAuth _biometrics =
      widget.biometrics ?? DeviceBiometricAuth.instance;
  final TextEditingController _pin = TextEditingController();

  bool _locked = false;
  bool _initialized = false;
  bool _biometricsAvailable = false;
  bool _authenticating = false;
  int _failedAttempts = 0;
  String? _error;
  DateTime? _pausedAt;

  DateTime Function() get _clock => widget.clock ?? DateTime.now;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _preference.addListener(_onPreferenceChanged);
    _biometrics.isAvailable().then((available) {
      if (!mounted || !available) return;
      setState(() => _biometricsAvailable = true);
    });
    if (_preference.loaded) {
      _locked = _preference.enabled;
      _initialized = true;
    } else {
      _preference.load().whenComplete(() {
        if (!mounted || _initialized) return;
        setState(() {
          _initialized = true;
          _locked = _preference.enabled;
        });
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _preference.removeListener(_onPreferenceChanged);
    _pin.dispose();
    super.dispose();
  }

  void _onPreferenceChanged() {
    if (!mounted) return;
    if (_locked && !_preference.enabled) {
      setState(() => _locked = false);
      return;
    }
    if (_locked) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _pausedAt ??= _clock();
      case AppLifecycleState.resumed:
        final paused = _pausedAt;
        _pausedAt = null;
        if (paused == null || _locked || !_preference.enabled) return;
        if (_preference.shouldLockAfterBackground(paused, _clock())) {
          setState(() => _locked = true);
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _submitPin() async {
    final pin = _pin.text.trim();
    if (!AppLockPreference.isValidPin(pin)) {
      setState(() => _error = '请输入 4–8 位数字 PIN');
      return;
    }
    final ok = await _preference.verifyPin(pin);
    if (!mounted) return;
    if (ok) {
      _unlock();
      return;
    }
    _pin.clear();
    setState(() {
      _failedAttempts++;
      _error = 'PIN 不正确（已连续错误 $_failedAttempts 次），请重试。';
    });
  }

  Future<void> _authenticateWithDevice() async {
    if (_authenticating) return;
    setState(() {
      _authenticating = true;
      _error = null;
    });
    final ok = await _biometrics.authenticate('解锁 Hako');
    if (!mounted) return;
    setState(() => _authenticating = false);
    if (ok) {
      _unlock();
    } else {
      setState(() => _error = '系统验证未通过，请使用 PIN 解锁。');
    }
  }

  void _unlock() {
    _pin.clear();
    setState(() {
      _locked = false;
      _error = null;
      _failedAttempts = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_locked) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: true,
          child: AbsorbPointer(absorbing: true, child: widget.child),
        ),
        Positioned.fill(child: _LockScreen(
          pinController: _pin,
          error: _error,
          authenticating: _authenticating,
          showBiometrics: _biometricsAvailable && _preference.useBiometrics,
          onSubmit: _submitPin,
          onBiometrics: _authenticateWithDevice,
        )),
      ],
    );
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({
    required this.pinController,
    required this.error,
    required this.authenticating,
    required this.showBiometrics,
    required this.onSubmit,
    required this.onBiometrics,
  });

  final TextEditingController pinController;
  final String? error;
  final bool authenticating;
  final bool showBiometrics;
  final VoidCallback onSubmit;
  final VoidCallback onBiometrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Semantics(
      label: 'Hako 应用锁',
      container: true,
      child: Material(
        color: channelBackground(theme.brightness),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: channelAccent.withValues(
                            alpha: isDark ? 0.18 : 0.12,
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: const Icon(
                          Icons.lock_outline,
                          size: 30,
                          color: channelAccent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Text(
                        'HAKO // LOCKED',
                        style: channelMono(
                          context,
                          size: 11,
                          fontWeight: FontWeight.w700,
                          color: channelAccent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '应用已锁定',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '输入 4–8 位数字 PIN 解锁',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: pinController,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      maxLength: 8,
                      onSubmitted: (_) => onSubmit(),
                      decoration: const InputDecoration(
                        hintText: 'PIN',
                        counterText: '',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: channelDanger,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: onSubmit,
                      child: const Text('解锁'),
                    ),
                    if (showBiometrics) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor:
                              Theme.of(context).colorScheme.onSurface,
                        ),
                        onPressed: authenticating ? null : onBiometrics,
                        icon: const Icon(Icons.fingerprint, size: 20),
                        label: Text(authenticating ? '等待系统验证…' : '使用系统生物识别 / 锁屏凭据解锁'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
