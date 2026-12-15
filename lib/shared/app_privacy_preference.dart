import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Device-only task-preview preference. Missing or unreadable data keeps the
/// cover enabled; it does not share storage with content/safety preferences.
class AppPrivacyPreference extends ChangeNotifier {
  AppPrivacyPreference({required Future<File> Function() resolveFile})
      : _resolveFile = resolveFile;

  static final shared = AppPrivacyPreference(resolveFile: () async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, 'task_preview_cover.txt'));
  });

  final Future<File> Function() _resolveFile;
  bool _enabled = true;
  bool get enabled => _enabled;
  Future<void> _pending = Future.value();

  Future<void> load() => _queue(() async {
        try {
          final file = await _resolveFile();
          final enabled = !await file.exists() ||
              (await file.readAsString()).trim() != 'off';
          _apply(enabled);
        } on Exception {
          _apply(true);
        }
      });

  Future<void> setEnabled(bool value) => _queue(() async {
        if (_enabled == value) return;
        final file = await _resolveFile();
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(value ? 'on' : 'off', flush: true);
        await temp.rename(file.path);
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
