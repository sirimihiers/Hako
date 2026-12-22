import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../design_system/tokens/hako_colors.dart';
import '../../design_system/tokens/hako_radius.dart';

/// 播放器全屏设备控制通道名。
const String kPlayerControlsChannelName = 'hako/player_controls';

/// 将输入归一化到 `0..1`，非有限值安全兜底。
double clampNormalizedControlValue(double value, {double fallback = 0.5}) {
  if (value.isNaN) return fallback.clamp(0.0, 1.0);
  if (value == double.negativeInfinity) return 0.0;
  if (value == double.infinity) return 1.0;
  return value.clamp(0.0, 1.0);
}

/// 封装原生亮度 / 音量通道，非移动端或缺少实现时安全降级。
class FullscreenDeviceControls {
  FullscreenDeviceControls({
    MethodChannel? channel,
    bool Function()? isMobilePlatform,
  })  : _channel = channel ?? const MethodChannel(kPlayerControlsChannelName),
        _isMobilePlatform = isMobilePlatform ?? _defaultIsMobilePlatform;

  static const MethodChannel defaultChannel =
      MethodChannel(kPlayerControlsChannelName);

  final MethodChannel _channel;
  final bool Function() _isMobilePlatform;

  static bool _defaultIsMobilePlatform() =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// 读取当前屏幕亮度（0..1）；不可用或不支持时返回 null。
  Future<double?> getBrightness() async {
    if (!_isMobilePlatform()) return null;
    try {
      final raw = await _channel.invokeMethod<num>('getBrightness');
      if (raw == null) return null;
      return clampNormalizedControlValue(raw.toDouble());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 设置当前窗口/屏幕亮度（0..1）；非移动端或不支持时静默忽略。
  Future<void> setBrightness(double value) async {
    if (!_isMobilePlatform()) return;
    final clamped = clampNormalizedControlValue(value);
    try {
      await _channel.invokeMethod<void>(
        'setBrightness',
        <String, Object>{'value': clamped},
      );
    } on MissingPluginException {
      // 桌面端或测试环境无原生实现时忽略。
    } on PlatformException {
      // 部分设备拒绝调节亮度时不中断播放。
    }
  }

  /// 恢复进入全屏前的系统亮度；非移动端或不支持时静默忽略。
  Future<void> resetBrightness() async {
    if (!_isMobilePlatform()) return;
    try {
      await _channel.invokeMethod<void>('resetBrightness');
    } on MissingPluginException {
      // 桌面端或测试环境无原生实现时忽略。
    } on PlatformException {
      // 忽略恢复失败，避免影响退出全屏流程。
    }
  }

  /// 读取当前媒体音量（0..1）；不可用或不支持时返回 null。
  Future<double?> getVolume() async {
    if (!_isMobilePlatform()) return null;
    try {
      final raw = await _channel.invokeMethod<num>('getVolume');
      if (raw == null) return null;
      return clampNormalizedControlValue(raw.toDouble());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 设置媒体音量（0..1）。原生不可用时回退到 `player.setVolume(value * 100)`。
  Future<void> setVolume(double value, {Player? player}) async {
    final clamped = clampNormalizedControlValue(value);
    var handledByNative = false;
    if (_isMobilePlatform()) {
      try {
        await _channel.invokeMethod<void>(
          'setVolume',
          <String, Object>{'value': clamped},
        );
        handledByNative = true;
      } on MissingPluginException {
        handledByNative = false;
      } on PlatformException {
        handledByNative = false;
      }
    }
    if (!handledByNative && player != null) {
      await player.setVolume(clamped * 100.0);
    }
  }
}

/// 单个播放器实例的全屏亮度 / 音量会话状态。
///
/// 负责：
/// 1. 在播放就绪与进入全屏前同步真实系统亮度/音量；
/// 2. 避免 `media_kit_video` 因初值滞后导致首滑跳变（以增量叠加到真实值上）；
/// 3. 通过 [ValueListenable] 为胶囊 HUD 提供实时准确的显示数值；
/// 4. 退出全屏或销毁时恢复系统亮度。
class FullscreenDeviceControlsSession {
  FullscreenDeviceControlsSession({FullscreenDeviceControls? controls})
      : controls = controls ?? FullscreenDeviceControls();

  final FullscreenDeviceControls controls;

  final ValueNotifier<double> brightnessListenable = ValueNotifier<double>(0.5);
  final ValueNotifier<double> volumeListenable = ValueNotifier<double>(0.5);

  /// 用于在同步到真实初值后通知外层更新 `MaterialVideoControlsTheme`。
  final ValueNotifier<int> themeRevision = ValueNotifier<int>(0);

  double _materialBrightnessAnchor = 0.5;
  double _materialVolumeAnchor = 0.5;
  double? _lastMaterialBrightness;
  double? _lastMaterialVolume;
  bool _inFullscreen = false;
  bool _brightnessOverridden = false;
  bool _disposed = false;
  int _syncToken = 0;

  double get brightness => brightnessListenable.value;
  double get volume => volumeListenable.value;

  /// 记录即将进入全屏时传递给主题的初始值，清除上次手势锚点。
  void prepareForFullscreen() {
    _inFullscreen = true;
    _materialBrightnessAnchor = brightnessListenable.value;
    _materialVolumeAnchor = volumeListenable.value;
    _lastMaterialBrightness = null;
    _lastMaterialVolume = null;
  }

  /// 从原生或播放器同步真实亮度/音量。
  Future<void> sync(Player player) async {
    final token = ++_syncToken;
    final results = await Future.wait<double?>([
      controls.getBrightness(),
      controls.getVolume(),
    ]);
    if (_disposed || token != _syncToken) return;

    var changed = false;
    final nativeBrightness = results[0];
    if (nativeBrightness != null) {
      final clamped = clampNormalizedControlValue(nativeBrightness);
      if (clamped != brightnessListenable.value) {
        brightnessListenable.value = clamped;
        changed = true;
      }
      if (!_inFullscreen && _lastMaterialBrightness == null) {
        _materialBrightnessAnchor = clamped;
      }
    }

    final nativeVolume = results[1];
    final resolvedVolume = nativeVolume ??
        clampNormalizedControlValue(player.state.volume / 100.0);
    if (resolvedVolume != volumeListenable.value) {
      volumeListenable.value = resolvedVolume;
      changed = true;
    }
    if (!_inFullscreen && _lastMaterialVolume == null) {
      _materialVolumeAnchor = resolvedVolume;
    }

    if (changed && !_inFullscreen) {
      themeRevision.value++;
    }
  }

  /// 处理来自 `MaterialVideoControls` 的亮度手势回调。
  ///
  /// 若进入全屏前原生读取尚未完成，用增量叠加到当前真实亮度，避免首滑跳变。
  Future<void> applyBrightnessFromGesture(double materialValue) {
    final reported = clampNormalizedControlValue(
      materialValue,
      fallback: brightnessListenable.value,
    );
    final previous = _lastMaterialBrightness ?? _materialBrightnessAnchor;
    final delta = reported - previous;
    _lastMaterialBrightness = reported;
    final next = clampNormalizedControlValue(
      brightnessListenable.value + delta,
      fallback: brightnessListenable.value,
    );
    _brightnessOverridden = true;
    if (!_disposed) {
      brightnessListenable.value = next;
    }
    return controls.setBrightness(next);
  }

  /// 处理来自 `MaterialVideoControls` 的音量手势回调。
  ///
  /// 若进入全屏前原生读取尚未完成，用增量叠加到当前真实音量，避免首滑跳变。
  Future<void> applyVolumeFromGesture(double materialValue, Player player) {
    final reported = clampNormalizedControlValue(
      materialValue,
      fallback: volumeListenable.value,
    );
    final previous = _lastMaterialVolume ?? _materialVolumeAnchor;
    final delta = reported - previous;
    _lastMaterialVolume = reported;
    final next = clampNormalizedControlValue(
      volumeListenable.value + delta,
      fallback: volumeListenable.value,
    );
    if (!_disposed) {
      volumeListenable.value = next;
    }
    return controls.setVolume(next, player: player);
  }

  /// 退出全屏或页面销毁时恢复系统亮度（仅在确实修改过时调用原生恢复）。
  Future<void> resetBrightness() {
    _inFullscreen = false;
    _lastMaterialBrightness = null;
    _lastMaterialVolume = null;
    if (!_disposed) {
      _materialBrightnessAnchor = brightnessListenable.value;
      _materialVolumeAnchor = volumeListenable.value;
    }
    if (!_brightnessOverridden) return Future<void>.value();
    _brightnessOverridden = false;
    return controls.resetBrightness();
  }

  void dispose() {
    _disposed = true;
    _syncToken++;
    brightnessListenable.dispose();
    volumeListenable.dispose();
    themeRevision.dispose();
  }
}

/// Hako 统一的普通态（非全屏）播放器控件主题。
MaterialVideoControlsThemeData buildHakoNormalVideoControlsTheme({
  List<Widget>? bottomButtonBar,
}) {
  final base = kDefaultMaterialVideoControlsThemeData;
  return base.copyWith(
    backdropColor: const Color(0x52000000),
    controlsTransitionDuration: const Duration(milliseconds: 180),
    seekBarHeight: 3.0,
    seekBarColor: const Color(0x40FFFFFF),
    seekBarBufferColor: const Color(0x66FFFFFF),
    seekBarPositionColor: channelAccent,
    seekBarThumbColor: channelAccent,
    seekBarThumbSize: 12.0,
    bottomButtonBar: bottomButtonBar ?? base.bottomButtonBar,
  );
}

/// Hako 统一的全屏移动端播放器控件主题（手势 + 频道风胶囊 HUD + 进度条配色）。
MaterialVideoControlsThemeData buildHakoFullscreenVideoControlsTheme({
  required Player player,
  required FullscreenDeviceControlsSession session,
  List<Widget>? topButtonBar,
  List<Widget>? bottomButtonBar,
}) {
  final base = kDefaultMaterialVideoControlsThemeDataFullscreen;
  return base.copyWith(
    volumeGesture: true,
    brightnessGesture: true,
    seekGesture: true,
    gesturesEnabledWhileControlsVisible: true,
    seekOnDoubleTap: true,
    seekOnDoubleTapEnabledWhileControlsVisible: true,
    seekOnDoubleTapBackwardDuration: const Duration(seconds: 10),
    seekOnDoubleTapForwardDuration: const Duration(seconds: 10),
    speedUpOnLongPress: true,
    speedUpFactor: 2.0,
    verticalGestureSensitivity: 220,
    horizontalGestureSensitivity: 2200,
    backdropColor: const Color(0x73000000),
    controlsHoverDuration: const Duration(seconds: 3),
    controlsTransitionDuration: const Duration(milliseconds: 180),
    initialBrightness: session.brightness,
    initialVolume: session.volume,
    onBrightnessChanged: (value) {
      unawaited(session.applyBrightnessFromGesture(value));
    },
    onVolumeChanged: (value) {
      unawaited(session.applyVolumeFromGesture(value, player));
    },
    onBrightnessReset: () {
      unawaited(session.resetBrightness());
    },
    brightnessIndicatorBuilder: (context, _) => ValueListenableBuilder<double>(
      valueListenable: session.brightnessListenable,
      builder: (_, value, __) => _FullscreenLevelHud(
        icon: value < 1.0 / 3.0
            ? Icons.brightness_low_rounded
            : value < 2.0 / 3.0
                ? Icons.brightness_medium_rounded
                : Icons.brightness_high_rounded,
        value: value,
      ),
    ),
    volumeIndicatorBuilder: (context, _) => ValueListenableBuilder<double>(
      valueListenable: session.volumeListenable,
      builder: (_, value, __) => _FullscreenLevelHud(
        icon: value <= 0.001
            ? Icons.volume_off_rounded
            : value < 0.5
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
        value: value,
      ),
    ),
    seekIndicatorBuilder: (context, delta) => _FullscreenSeekHud(
      position: player.state.position,
      duration: player.state.duration,
      delta: delta,
    ),
    speedUpIndicatorBuilder: (context, speed) => Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: _FullscreenSpeedHud(speed: speed),
      ),
    ),
    topButtonBar: <Widget>[
      const FullscreenBackButton(),
      ...(topButtonBar ?? const <Widget>[Spacer()]),
    ],
    topButtonBarMargin: const EdgeInsets.symmetric(
      horizontal: 12.0,
      vertical: 4.0,
    ),
    bottomButtonBar: bottomButtonBar ??
        const [
          MaterialPositionIndicator(
            style: TextStyle(
              height: 1.0,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          Spacer(),
          MaterialFullscreenButton(),
        ],
    bottomButtonBarMargin: const EdgeInsets.only(
      left: 16.0,
      right: 8.0,
      bottom: 6.0,
    ),
    buttonBarHeight: 48.0,
    buttonBarButtonSize: 24.0,
    buttonBarButtonColor: Colors.white,
    seekBarMargin: const EdgeInsets.only(
      left: 16.0,
      right: 16.0,
      bottom: 54.0,
    ),
    seekBarHeight: 3.2,
    seekBarContainerHeight: 32.0,
    seekBarColor: const Color(0x40FFFFFF),
    seekBarBufferColor: const Color(0x66FFFFFF),
    seekBarPositionColor: channelAccent,
    seekBarThumbColor: channelAccent,
    seekBarThumbSize: 13.0,
  );
}

/// Hako 统一的桌面端播放器控件主题（配色与间距一致）。
MaterialDesktopVideoControlsThemeData buildHakoDesktopVideoControlsTheme({
  required bool fullscreen,
  List<Widget>? topButtonBar,
  List<Widget>? bottomButtonBar,
}) {
  final base = fullscreen
      ? kDefaultMaterialDesktopVideoControlsThemeDataFullscreen
      : kDefaultMaterialDesktopVideoControlsThemeData;
  return base.copyWith(
    seekBarColor: const Color(0x40FFFFFF),
    seekBarBufferColor: const Color(0x66FFFFFF),
    seekBarPositionColor: channelAccent,
    seekBarThumbColor: channelAccent,
    topButtonBar: fullscreen
        ? <Widget>[
            const FullscreenBackButton(),
            ...(topButtonBar ?? const <Widget>[Spacer()]),
          ]
        : (topButtonBar ?? base.topButtonBar),
    bottomButtonBar: bottomButtonBar ?? base.bottomButtonBar,
  );
}

/// 全屏顶栏左上角返回按钮：点击后退出全屏并触发原生方向与亮度恢复。
class FullscreenBackButton extends StatelessWidget {
  const FullscreenBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: '退出全屏',
      color: Colors.white,
      iconSize: 24,
      onPressed: () => unawaited(exitFullscreen(context)),
      icon: const Icon(Icons.arrow_back_rounded),
    );
  }
}

class _FullscreenHudPill extends StatelessWidget {
  const _FullscreenHudPill({
    required this.padding,
    required this.child,
  });

  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCC121418),
        borderRadius: BorderRadius.circular(HakoRadius.pill),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: padding,
        child: child,
      ),
    );
  }
}

class _FullscreenLevelHud extends StatelessWidget {
  const _FullscreenLevelHud({
    required this.icon,
    required this.value,
  });

  final IconData icon;
  final double value;

  @override
  Widget build(BuildContext context) {
    final clamped = clampNormalizedControlValue(value);
    final percent = (clamped * 100.0).round();
    return _FullscreenHudPill(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: channelAccent, size: 20),
          const SizedBox(width: 10),
          SizedBox(
            width: 88,
            height: 3.5,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(HakoRadius.pill),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: clamped,
                    child: const ColoredBox(
                      color: channelAccent,
                      child: SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 38,
            child: Text(
              '$percent%',
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullscreenSeekHud extends StatelessWidget {
  const _FullscreenSeekHud({
    required this.position,
    required this.duration,
    required this.delta,
  });

  final Duration position;
  final Duration duration;
  final Duration delta;

  @override
  Widget build(BuildContext context) {
    final target = _clampDuration(position + delta, duration);
    final isBackward = delta.isNegative;
    final offsetSeconds = delta.inSeconds.abs();
    final timeLabel = duration > Duration.zero
        ? '${_formatClock(target, reference: duration)} / ${_formatClock(duration, reference: duration)}'
        : _formatClock(target, reference: target);
    return _FullscreenHudPill(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isBackward ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
            color: channelAccent,
            size: 20,
          ),
          const SizedBox(width: 8),
          Text(
            timeLabel,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${isBackward ? '-' : '+'}${offsetSeconds}s',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: channelAccent,
              fontFeatures: [FontFeature.tabularFigures()],
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}

class _FullscreenSpeedHud extends StatelessWidget {
  const _FullscreenSpeedHud({required this.speed});

  final double speed;

  @override
  Widget build(BuildContext context) {
    return _FullscreenHudPill(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.fast_forward_rounded,
            color: channelAccent,
            size: 18,
          ),
          const SizedBox(width: 6),
          Text(
            '${speed.toStringAsFixed(1)}x',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}

Duration _clampDuration(Duration value, Duration max) {
  if (value <= Duration.zero) return Duration.zero;
  if (max > Duration.zero && value > max) return max;
  return value;
}

String _formatClock(Duration value, {required Duration reference}) {
  String two(int n) => n.toString().padLeft(2, '0');
  final safe = value.isNegative ? Duration.zero : value;
  final clock =
      '${two(safe.inMinutes.remainder(60))}:${two(safe.inSeconds.remainder(60))}';
  return reference.inHours > 0 || safe.inHours > 0
      ? '${safe.inHours}:$clock'
      : clock;
}
