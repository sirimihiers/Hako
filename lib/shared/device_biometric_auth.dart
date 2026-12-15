import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 系统锁屏凭据 / 生物识别桥接。
///
/// Android 侧通过 `hako/device_auth` 调起系统确认设备凭据（PIN / 图案 / 密码，
/// 设备已登记指纹或人脸时由系统一并处理）。桌面端、Web 和未实现该通道的平台
/// 一律返回不可用，由 PIN 解锁兜底，不抛错。
///
/// 测试可以把自己实现的子类赋给 [override]，从而完全离线地驱动解锁流程。
class DeviceBiometricAuth {
  const DeviceBiometricAuth({this.channel});

  static const String channelName = 'hako/device_auth';

  /// 当前使用的实现；测试通过 [override] 替换。
  static DeviceBiometricAuth instance = const DeviceBiometricAuth();

  static set override(DeviceBiometricAuth? value) {
    instance = value ?? const DeviceBiometricAuth();
  }

  final MethodChannel? channel;

  MethodChannel get _channel => channel ?? const MethodChannel(channelName);

  Future<bool> isAvailable() async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 返回 `true` 表示系统验证通过；取消或失败都返回 `false`。
  Future<bool> authenticate(String reason) async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'authenticate',
            {'reason': reason},
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
