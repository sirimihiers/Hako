import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Persists the first-run display choices without changing existing content data.
///
/// The defaults intentionally match Hako's current safe behavior: adult content
/// is hidden and sensitive thumbnails are masked. The onboarding screen can
/// override these once; the values are then used as cold-start defaults.
class OnboardingPreference extends ChangeNotifier {
  OnboardingPreference({this.resolveFile});

  static const fileName = 'onboarding_prefs.json';

  static final shared = OnboardingPreference(resolveFile: () async {
    if (kIsWeb) return null;
    try {
      final directory = await getApplicationSupportDirectory();
      return File(p.join(directory.path, fileName));
    } on Exception {
      return null;
    }
  });

  final Future<File?> Function()? resolveFile;
  bool _completed = false;
  bool _hideAdult = true;
  bool _maskSensitive = true;
  bool _loaded = false;
  Future<void> _pending = Future.value();

  bool get completed => _completed;
  bool get hideAdult => _hideAdult;
  bool get maskSensitive => _maskSensitive;
  bool get loaded => _loaded;

  Future<void> load() => _queue(() async {
        final resolve = resolveFile;
        if (resolve != null) {
          try {
            final file = await resolve();
            if (file != null && await file.exists()) {
              final decoded = jsonDecode(await file.readAsString());
              if (decoded is Map) {
                _completed = decoded['completed'] == true;
                if (decoded['hideAdult'] is bool) {
                  _hideAdult = decoded['hideAdult'] as bool;
                }
                if (decoded['maskSensitive'] is bool) {
                  _maskSensitive = decoded['maskSensitive'] as bool;
                }
              }
            }
          } on Exception {
            // Corrupt or inaccessible first-run state falls back to safe defaults.
          }
        }
        _loaded = true;
        notifyListeners();
      });

  Future<void> complete({
    required bool hideAdult,
    required bool maskSensitive,
  }) =>
      _queue(() async {
        final next = <String, Object?>{
          'completed': true,
          'hideAdult': hideAdult,
          'maskSensitive': maskSensitive,
        };
        final resolve = resolveFile;
        if (resolve != null) {
          final file = await resolve();
          if (file != null) {
            await file.parent.create(recursive: true);
            final temporary = File('${file.path}.tmp');
            await temporary.writeAsString(jsonEncode(next), flush: true);
            await temporary.rename(file.path);
          }
        }
        _completed = true;
        _hideAdult = hideAdult;
        _maskSensitive = maskSensitive;
        _loaded = true;
        notifyListeners();
      });

  Future<void> _queue(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.catchError((Object _) {});
    return next;
  }
}
