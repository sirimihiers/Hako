import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 无痕浏览模式：只保存一个开关，默认关闭。
///
/// 开启后，浏览历史、视频观看进度与搜索页的近期标签都不再写入；
/// 已经存在的记录不会删除，用户仍可在对应页面手动清理。
/// 文件先写临时文件再重命名，写入失败时不会留下半个状态。
class IncognitoPreference extends ChangeNotifier {
  IncognitoPreference({this.resolveFile});

  /// app 全局实例；测试环境只留在内存，不触碰磁盘。
  static final shared = IncognitoPreference(resolveFile: defaultIncognitoFile);

  static const String fileName = 'incognito_mode.txt';

  final Future<File?> Function()? resolveFile;
  bool _enabled = false;
  bool _loaded = false;
  Future<void> _pending = Future.value();

  bool get enabled => _enabled;

  /// [load] 是否已经跑过一次；冷启动读取完成前保持默认的关闭状态。
  bool get loaded => _loaded;

  Future<void> load() => _queue(() async {
        final resolve = resolveFile;
        if (resolve != null) {
          try {
            final file = await resolve();
            final enabled = file != null &&
                await file.exists() &&
                (await file.readAsString()).trim() == 'on';
            _loaded = true;
            _apply(enabled);
            return;
          } on Exception {
            // 文件损坏时按关闭启动，不影响本次会话。
          }
        }
        _loaded = true;
        _apply(false);
      });

  Future<void> setEnabled(bool value) => _queue(() async {
        final resolve = resolveFile;
        if (resolve != null) {
          final file = await resolve();
          if (file == null) throw const FileSystemException('无痕设置不可写');
          await file.parent.create(recursive: true);
          final temporary = File('${file.path}.tmp');
          await temporary.writeAsString(value ? 'on' : 'off', flush: true);
          await temporary.rename(file.path);
        }
        _loaded = true;
        _apply(value);
      });

  Future<void> _queue(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  void _apply(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
  }
}

/// 默认无痕设置文件；测试环境和无法取得目录时退回内存模式。
Future<File?> defaultIncognitoFile() async {
  if (kIsWeb) return null;
  if (_isFlutterTest) return null;
  try {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, IncognitoPreference.fileName));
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
