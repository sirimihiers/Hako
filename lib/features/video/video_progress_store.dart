import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../shared/incognito_preference.dart';
import '../discover/model/feed_item.dart';

/// A progress key contains only a digest. Stream URLs and request headers
/// never enter the progress store.
class VideoProgressKey {
  const VideoProgressKey._(this.digest);

  static VideoProgressKey forWork(FeedItem item) =>
      _fromIdentity('work:${item.source.name}:${item.id}');

  static VideoProgressKey? forFile(String sha256) {
    final hash = sha256.toLowerCase();
    return _digestPattern.hasMatch(hash) ? _fromIdentity('file:$hash') : null;
  }

  static VideoProgressKey _fromIdentity(String identity) =>
      VideoProgressKey._(sha256.convert(utf8.encode(identity)).toString());

  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');

  final String digest;
}

/// Keeps resume positions and the recording preference in application support.
///
/// Incognito browsing suppresses new checkpoints without clearing the ones
/// recorded before the mode was enabled.
class VideoProgressStore extends ChangeNotifier {
  VideoProgressStore({
    Future<File> Function()? resolveFile,
    bool Function()? isIncognito,
  })  : _resolveFile = resolveFile,
        _isIncognito = isIncognito ?? (() => IncognitoPreference.shared.enabled);

  static final instance = VideoProgressStore(resolveFile: () async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, 'video_playback_progress.json'));
  });

  static const int maxEntries = 500;

  final Future<File> Function()? _resolveFile;
  final bool Function() _isIncognito;
  final _positions = <String, int>{};
  Future<void>? _loadFuture;
  Future<void> _writes = Future.value();
  bool _enabled = true;
  int _generation = 0;

  bool get enabled => _enabled;

  /// Clearing or changing the preference invalidates writes from old sessions.
  int get generation => _generation;

  Future<void> load() => _loadFuture ??= _load();

  Future<void> _load() async {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return;
    try {
      final file = await resolveFile();
      if (!await file.exists()) return;
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic>) return;
      _enabled = data['enabled'] != false;
      final positions = data['positions'];
      if (positions is! Map<String, dynamic>) return;
      for (final entry in positions.entries) {
        final milliseconds = entry.value;
        if (VideoProgressKey._digestPattern.hasMatch(entry.key) &&
            milliseconds is int &&
            milliseconds >= 1000) {
          _positions[entry.key] = milliseconds;
        }
      }
      _evictOverflow();
    } on Exception {
      // Missing or damaged preferences fall back to this session's defaults.
    }
  }

  /// Map 的插入顺序即最近更新顺序；超限时从最久未更新的条目开始淘汰。
  void _evictOverflow() {
    while (_positions.length > maxEntries) {
      _positions.remove(_positions.keys.first);
    }
  }

  Duration? positionFor(VideoProgressKey key) {
    final milliseconds = _enabled ? _positions[key.digest] : null;
    return milliseconds == null ? null : Duration(milliseconds: milliseconds);
  }

  /// Returns only supplied candidates with a checkpoint, most recent first.
  /// Persisted progress order preserves recency without storing work metadata.
  List<({FeedItem item, Duration position})> recentWorks(
    Iterable<FeedItem> candidates, {
    required int limit,
  }) {
    if (!_enabled || _positions.isEmpty || limit <= 0) return const [];
    final byDigest = {
      for (final item in candidates)
        VideoProgressKey.forWork(item).digest: item,
    };
    final recent = <({FeedItem item, Duration position})>[];
    for (final entry in _positions.entries.toList().reversed) {
      final item = byDigest[entry.key];
      if (item == null) continue;
      recent.add((item: item, position: Duration(milliseconds: entry.value)));
      if (recent.length == limit) break;
    }
    return recent;
  }

  /// Checkpoints start after one second and expire in the final 5% (up to 10 s).
  static Duration? resumablePosition(Duration position, Duration duration) {
    final endMargin = Duration(
      milliseconds: math.min(10000, (duration.inMilliseconds / 20).ceil()),
    );
    if (position < const Duration(seconds: 1) ||
        position >= duration - endMargin) {
      return null;
    }
    return Duration(milliseconds: position.inMilliseconds);
  }

  Future<void> update(
    VideoProgressKey key,
    Duration? position, {
    required int generation,
  }) async {
    await load();
    if (!_enabled || _isIncognito() || generation != _generation) return;
    final raw = position?.inMilliseconds;
    final milliseconds = raw != null && raw >= 1000 ? raw : null;
    if (_positions[key.digest] == milliseconds) return;
    _positions.remove(key.digest);
    if (milliseconds != null) _positions[key.digest] = milliseconds;
    _evictOverflow();
    notifyListeners();
    await _persist();
  }

  Future<bool> setEnabled(bool enabled) async {
    await load();
    if (_enabled != enabled) {
      _generation++;
      _enabled = enabled;
      notifyListeners();
    }
    return _persist();
  }

  Future<bool> clear() async {
    await load();
    _generation++;
    _positions.clear();
    notifyListeners();
    return _persist();
  }

  Future<bool> _persist() {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return Future.value(true);
    final write = _writes.then((_) async {
      try {
        final file = await resolveFile();
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        final json = jsonEncode({'enabled': _enabled, 'positions': _positions});
        await temporary.writeAsString(json, flush: true);
        await temporary.rename(file.path);
        return true;
      } on Exception {
        return false;
      }
    });
    _writes = write.then((_) {});
    return write;
  }
}
