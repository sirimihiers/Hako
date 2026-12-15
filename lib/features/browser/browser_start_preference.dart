import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'browser_address.dart';

const browserDefaultHome = 'https://www.pixiv.net/';

Uri browserStartPage({String? initialUrl, bool startBlank = false}) {
  if (initialUrl != null) {
    return parseBrowserAddress(initialUrl) ?? Uri.parse(browserDefaultHome);
  }
  return Uri.parse(startBlank ? 'about:blank' : browserDefaultHome);
}

/// Device-local launch preference, independent of sessions and collections.
class BrowserStartPreference extends ChangeNotifier {
  BrowserStartPreference({required Future<File> Function() resolveFile})
      : _resolveFile = resolveFile;

  static final shared = BrowserStartPreference(resolveFile: () async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'browser_open_blank.txt'));
  });

  final Future<File> Function() _resolveFile;
  bool _openBlank = false;
  bool _loaded = false;
  Future<void> _pending = Future.value();

  bool get openBlank => _openBlank;

  Future<void> load() => _queue(() async {
        if (_loaded) return;
        try {
          final file = await _resolveFile();
          _apply(await file.exists() &&
              (await file.readAsString()).trim() == 'on');
          _loaded = true;
        } on Exception {
          // A missing platform preference service keeps the previous/default
          // choice and may recover when opening Settings again.
        }
      });

  Future<void> setOpenBlank(bool value) => _queue(() async {
        final file = await _resolveFile();
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(value ? 'on' : 'off', flush: true);
        await temp.rename(file.path);
        _loaded = true;
        _apply(value);
      });

  Future<void> _queue(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }

  void _apply(bool value) {
    if (_openBlank == value) return;
    _openBlank = value;
    notifyListeners();
  }
}
