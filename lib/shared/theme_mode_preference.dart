import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 只在当前设备记录主题；未设置或无法读取时跟随系统。
class ThemeModePreference extends ChangeNotifier {
  /// 不传文件解析器时只在内存中生效，供 Widget 测试使用。
  ThemeModePreference({this.resolveFile});

  static const fileName = 'theme_mode_prefs.json';
  static final shared = ThemeModePreference(resolveFile: () async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, fileName));
  });

  final Future<File> Function()? resolveFile;
  ThemeMode _mode = ThemeMode.system;
  ThemeMode get mode => _mode;
  Future<void> _pending = Future.value();

  Future<void> load() => _queue(() async {
        final resolve = resolveFile;
        if (resolve == null) return;
        var mode = ThemeMode.system;
        try {
          final file = await resolve();
          if (await file.exists()) {
            final data = jsonDecode(await file.readAsString());
            mode = switch (data) {
              {'mode': 'light'} => ThemeMode.light,
              {'mode': 'dark'} => ThemeMode.dark,
              _ => ThemeMode.system,
            };
          }
        } on Exception {
          // 启动不能依赖设置文件完好；保留原文件以便用户恢复。
        }
        _apply(mode);
      });

  /// 连续切换按点击顺序落盘。保存失败向调用方报错，保留上次成功状态。
  Future<void> setMode(ThemeMode mode) => _queue(() async {
        if (mode == _mode) return;
        final resolve = resolveFile;
        if (resolve != null) {
          final file = await resolve();
          await file.parent.create(recursive: true);
          final temporary = File('${file.path}.tmp');
          await temporary.writeAsString(jsonEncode({'mode': mode.name}),
              flush: true);
          await temporary.rename(file.path);
        }
        _apply(mode);
      });

  Future<void> _queue(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  void _apply(ThemeMode mode) {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
  }
}
