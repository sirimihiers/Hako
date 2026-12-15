import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 应用退到后台后多久自动锁定。
enum AppLockTimeout {
  immediate('立即', Duration.zero),
  oneMinute('1 分钟', Duration(minutes: 1)),
  fiveMinutes('5 分钟', Duration(minutes: 5)),
  fifteenMinutes('15 分钟', Duration(minutes: 15));

  const AppLockTimeout(this.label, this.duration);

  final String label;
  final Duration duration;

  static AppLockTimeout fromName(Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return immediate;
  }
}

/// 应用锁偏好：开启状态、PIN 校验材料、自动锁定时间与生物识别开关。
///
/// - PIN 只保存「随机盐 + SHA-256(`$salt:$pin`)」，绝不保存明文；
/// - 开启应用锁必须先设置 4–8 位数字 PIN；关闭或修改 PIN 必须验证当前 PIN；
/// - 文件先写临时文件再重命名，写入失败不会留下半个状态。
class AppLockPreference extends ChangeNotifier {
  AppLockPreference({this.resolveFile});

  /// app 全局实例；测试环境只留在内存，不触碰磁盘。
  static final shared = AppLockPreference(resolveFile: defaultAppLockFile);

  static const String fileName = 'app_lock.json';
  static const int _formatVersion = 1;

  final Future<File?> Function()? resolveFile;
  bool _enabled = false;
  String? _pinSalt;
  String? _pinHash;
  AppLockTimeout _autoLock = AppLockTimeout.immediate;
  bool _useBiometrics = true;
  bool _loaded = false;
  Future<void> _pending = Future.value();

  bool get enabled => _enabled;
  bool get loaded => _loaded;
  bool get hasPin => _pinSalt != null && _pinHash != null;

  /// 尚未看过系统能力前默认跟随系统；真正是否显示按钮由 [DeviceBiometricAuth] 决定。
  bool get useBiometrics => _useBiometrics;

  AppLockTimeout get autoLockTimeout => _autoLock;

  /// 设置页入口的副标题。
  String get statusLabel {
    if (!_enabled || !hasPin) return '未开启';
    return '已开启 · ${_autoLock.label}锁定';
  }

  static bool isValidPin(String pin) => RegExp(r'^[0-9]{4,8}$').hasMatch(pin);

  Future<void> load() => _queue(() async {
        final resolve = resolveFile;
        if (resolve != null) {
          try {
            final file = await resolve();
            if (file != null && await file.exists()) {
              final data = jsonDecode(await file.readAsString());
              if (data is Map<String, dynamic>) {
                _applyDecoded(data);
                _loaded = true;
                notifyListeners();
                return;
              }
            }
          } on Exception {
            // 文件损坏时按未开启启动，不阻断冷启动。
          }
        }
        _applyDecoded(const {});
        _loaded = true;
        notifyListeners();
      });

  void _applyDecoded(Map<String, dynamic> data) {
    final salt = data['pinSalt'];
    final hash = data['pinHash'];
    final valid = salt is String &&
        salt.isNotEmpty &&
        hash is String &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(hash);
    _pinSalt = valid ? salt : null;
    _pinHash = valid ? hash : null;
    // 没有有效 PIN 材料的锁视为未开启，避免把用户锁在外面。
    _enabled = data['enabled'] == true && valid;
    _autoLock = AppLockTimeout.fromName(data['autoLock']);
    _useBiometrics = data['useBiometrics'] != false;
  }

  /// 开启应用锁并写入 PIN；PIN 非法时返回 false 且不改动状态。
  Future<bool> enableWithPin(String pin) async {
    if (!isValidPin(pin)) return false;
    final salt = _newSalt();
    final hash = _hash(salt, pin);
    final ok = await _write(
      enabled: true,
      salt: salt,
      hash: hash,
      timeout: _autoLock,
      biometrics: _useBiometrics,
    );
    if (!ok) return false;
    _pinSalt = salt;
    _pinHash = hash;
    _enabled = true;
    notifyListeners();
    return true;
  }

  /// 修改 PIN：必须验证当前 PIN。
  Future<bool> changePin({
    required String currentPin,
    required String newPin,
  }) async {
    if (!await verifyPin(currentPin) || !isValidPin(newPin)) return false;
    final salt = _newSalt();
    final hash = _hash(salt, newPin);
    final ok = await _write(
      enabled: true,
      salt: salt,
      hash: hash,
      timeout: _autoLock,
      biometrics: _useBiometrics,
    );
    if (!ok) return false;
    _pinSalt = salt;
    _pinHash = hash;
    _enabled = true;
    notifyListeners();
    return true;
  }

  /// 关闭应用锁：必须验证当前 PIN，成功后清除校验材料。
  Future<bool> disableWithPin(String currentPin) async {
    if (!await verifyPin(currentPin)) return false;
    final ok = await _write(
      enabled: false,
      salt: null,
      hash: null,
      timeout: _autoLock,
      biometrics: _useBiometrics,
    );
    if (!ok) return false;
    _pinSalt = null;
    _pinHash = null;
    _enabled = false;
    notifyListeners();
    return true;
  }

  /// 校验 PIN；未开启或没有 PIN 材料时始终返回 false。
  Future<bool> verifyPin(String pin) async {
    if (!hasPin) return false;
    final salt = _pinSalt;
    final hash = _pinHash;
    if (salt == null || hash == null) return false;
    return _constantTimeEquals(_hash(salt, pin), hash);
  }

  Future<void> setAutoLockTimeout(AppLockTimeout timeout) async {
    if (_autoLock == timeout) return;
    final ok = await _write(
      enabled: _enabled,
      salt: _pinSalt,
      hash: _pinHash,
      timeout: timeout,
      biometrics: _useBiometrics,
    );
    if (!ok) throw const FileSystemException('应用锁设置不可写');
    _autoLock = timeout;
    notifyListeners();
  }

  Future<void> setUseBiometrics(bool value) async {
    if (_useBiometrics == value) return;
    final ok = await _write(
      enabled: _enabled,
      salt: _pinSalt,
      hash: _pinHash,
      timeout: _autoLock,
      biometrics: value,
    );
    if (!ok) throw const FileSystemException('应用锁设置不可写');
    _useBiometrics = value;
    notifyListeners();
  }

  /// 后台停留是否已经超过自动锁定时间；未开启时始终返回 false。
  bool shouldLockAfterBackground(DateTime pausedAt, DateTime resumedAt) {
    if (!_enabled || !hasPin) return false;
    final elapsed = resumedAt.difference(pausedAt);
    if (elapsed.isNegative) return true;
    return elapsed >= _autoLock.duration;
  }

  static String _newSalt() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static String _hash(String salt, String pin) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<bool> _write({
    required bool enabled,
    required String? salt,
    required String? hash,
    required AppLockTimeout timeout,
    required bool biometrics,
  }) =>
      _queue(() async {
        final resolve = resolveFile;
        if (resolve == null) {
          _loaded = true;
          return true;
        }
        try {
          final file = await resolve();
          if (file == null) return false;
          await file.parent.create(recursive: true);
          final temporary = File('${file.path}.tmp');
          await temporary.writeAsString(
            jsonEncode({
              'version': _formatVersion,
              'enabled': enabled,
              'pinSalt': salt,
              'pinHash': hash,
              'autoLock': timeout.name,
              'useBiometrics': biometrics,
            }),
            flush: true,
          );
          await temporary.rename(file.path);
          _loaded = true;
          return true;
        } on FileSystemException {
          return false;
        }
      });

  Future<T> _queue<T>(Future<T> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.then((_) {}, onError: (Object _) {});
    return next;
  }
}

/// 默认应用锁文件；测试环境和无法取得目录时退回内存模式。
Future<File?> defaultAppLockFile() async {
  if (kIsWeb) return null;
  if (_isFlutterTest) return null;
  try {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, AppLockPreference.fileName));
  } on Exception {
    return null;
  }
}

bool get _isFlutterTest {
  try {
    return Platform.environment['FLUTTER_TEST'] == 'true';
  } on Object {
    return false;
  }
}
