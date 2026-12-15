import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class HanimeVideoStream {
  const HanimeVideoStream({required this.uri, required this.height});

  final Uri uri;
  final int? height;

  String get label => height == null ? '原始画质' : '${height}p';

  static HanimeVideoStream? initial(
    List<HanimeVideoStream> streams,
    int? preferredHeight,
  ) {
    if (streams.isEmpty) return null;
    for (final height in [if (preferredHeight != null) preferredHeight, 480]) {
      for (final stream in streams) {
        if (stream.height == height) return stream;
      }
    }
    // The resolver's preferred order remains the fallback, not a quality label.
    return streams.first;
  }
}

/// Stores only an explicitly selected, successful numeric quality.
class HanimeQualityPreference {
  HanimeQualityPreference({Future<File> Function()? resolveFile})
      : _resolveFile = resolveFile;

  static final instance = HanimeQualityPreference(resolveFile: () async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'hanime_video_quality'));
  });

  final Future<File> Function()? _resolveFile;
  Future<int?>? _read;
  Future<void> _writes = Future.value();

  Future<int?> load() => _read ??= _load();

  Future<int?> _load() async {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return null;
    try {
      final height =
          int.tryParse((await (await resolveFile()).readAsString()).trim());
      return _isValid(height) ? height : null;
    } on Exception {
      return null;
    }
  }

  Future<void> save(int height) {
    if (!_isValid(height)) return Future.value();
    _read = Future.value(height);
    return _writes = _writes.then((_) async {
      try {
        await _write(height);
      } on Exception {
        // A storage failure must not interrupt playback.
      }
    });
  }

  /// Restore only when this device has no explicit quality selection.
  Future<void> fillFromBackup(int height) {
    if (!_isValid(height)) return Future.value();
    final queued = _writes.then((_) async {
      if (await load() != null) return;
      final before = _read;
      await _write(height);
      if (identical(_read, before)) _read = Future.value(height);
    });
    _writes = queued.catchError((Object _) {});
    return queued;
  }

  Future<void> _write(int height) async {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return;
    final file = await resolveFile();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    try {
      await temporary.writeAsString('$height', flush: true);
      await temporary.rename(file.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  static bool _isValid(int? height) =>
      height != null && height > 0 && height <= 8640;
}
