import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';

enum SourceInstallChange { added, updated, unchanged }

typedef InstalledSource = SourceInstallation<SourceManifest>;

final class SourceInstallPreview {
  const SourceInstallPreview(
      this.manifest, this.change, this.baseRevision, this.enabled);
  final SourceManifest manifest;
  final SourceInstallChange change;
  final int baseRevision;
  final bool enabled;
}

final class PluginSnapshot {
  PluginSnapshot(this.revision, Map<String, InstalledSource> sources)
      : sources = Map.unmodifiable(sources);
  final int revision;
  final Map<String, InstalledSource> sources;
}

/// A write of one bounded, fully validated snapshot is the only commit point.
final class SourceInstallations {
  SourceInstallations({this.directory});

  final Future<Directory> Function()? directory;
  static const _limit = 4 * 1024 * 1024;
  static const maxSources = 100;
  PluginSnapshot _snapshot = PluginSnapshot(0, {});
  PluginSnapshot get snapshot => _snapshot;
  bool _loaded = false;
  String? warning;
  Future<void> _tail = Future.value();

  Future<T> _serialize<T>(Future<T> Function() run) {
    final next = _tail.then((_) => run());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> load() => _serialize(_load);

  Future<void> _load() async {
    if (_loaded) return;
    final resolver = directory;
    if (resolver != null) {
      final files = await resolver();
      final current = File(path.join(files.path, 'index.json'));
      final previous = File(path.join(files.path, 'index.previous.json'));
      final exists = await current.exists();
      if (exists || await previous.exists()) {
        try {
          _snapshot = await _read(current);
        } on Exception {
          try {
            _snapshot = await _read(previous);
            warning = '当前插件索引无法读取，已使用上一份有效快照。';
          } on Exception {
            warning = '插件索引及备份均不可读，未启用插件或改写文件。';
            rethrow;
          }
        }
      }
    }
    _loaded = true;
  }

  SourceInstallPreview preview(SourceManifest manifest) {
    final existing = _snapshot.sources[manifest.id];
    if (existing == null) {
      return SourceInstallPreview(
          manifest, SourceInstallChange.added, _snapshot.revision, true);
    }
    final old = existing.current;
    final order = compareSourceVersion(manifest.version, old.version);
    if (order == 0 && old.canonical == manifest.canonical) {
      return SourceInstallPreview(manifest, SourceInstallChange.unchanged,
          _snapshot.revision, existing.enabled);
    }
    if (order <= 0) {
      throw const SourceManifestProblem('version', '同版本冲突；降级请使用回退。');
    }
    if (old.base.host != manifest.base.host ||
        !old.descriptor.mediaHosts
            .containsAll(manifest.descriptor.mediaHosts)) {
      throw const SourceManifestProblem('domains', '更新不得更换站点或扩大媒体域。');
    }
    return SourceInstallPreview(manifest, SourceInstallChange.updated,
        _snapshot.revision, existing.enabled);
  }

  Future<void> install(SourceInstallPreview reviewed, {bool? enableNew}) =>
      _serialize(() async {
        await _load();
        if (reviewed.baseRevision != _snapshot.revision) {
          throw const SourceManifestProblem('index', '插件列表已变，请重新预览。');
        }
        final ready = preview(reviewed.manifest);
        if (ready.change == SourceInstallChange.unchanged) return;
        final before = _snapshot.sources[ready.manifest.id];
        final next = {
          ..._snapshot.sources,
          ready.manifest.id: SourceInstallation(
            current: ready.manifest,
            previous: before?.current,
            enabled: before?.enabled ?? enableNew ?? ready.enabled,
          ),
        };
        await _commit(next);
      });

  Future<void> setEnabled(String id, bool enabled) => _edit(
      id,
      (item) => item.enabled == enabled
          ? item
          : SourceInstallation(
              current: item.current,
              previous: item.previous,
              enabled: enabled));

  Future<void> rollback(String id) => _edit(id, (item) {
        final last = item.previous;
        if (last == null) return item;
        return SourceInstallation(current: last, enabled: item.enabled);
      });

  Future<void> uninstall(String id) => _edit(id, (_) => null);

  Future<void> _edit(
          String id, InstalledSource? Function(InstalledSource) edit) =>
      _serialize(() async {
        await _load();
        final old = _snapshot.sources[id];
        if (old == null) return;
        final next = edit(old);
        if (identical(next, old)) return;
        final entries = {..._snapshot.sources};
        if (next == null) {
          entries.remove(id);
        } else {
          entries[id] = next;
        }
        await _commit(entries);
      });

  Future<void> _commit(Map<String, InstalledSource> sources) async {
    if (sources.length > maxSources) {
      throw const SourceManifestProblem('index', '插件数量已达上限。');
    }
    final next = PluginSnapshot(_snapshot.revision + 1, sources);
    final resolver = directory;
    if (resolver != null) {
      final dir = await (await resolver()).create(recursive: true);
      final current = File(path.join(dir.path, 'index.json'));
      final previous = File(path.join(dir.path, 'index.previous.json'));
      final staging = File(path.join(dir.path, 'index.next.json'));
      final backupStaging = File(path.join(dir.path, 'index.backup.next.json'));
      await _write(next, staging);
      await _write(_snapshot, backupStaging);
      await backupStaging.rename(previous.path);
      await staging.rename(current.path);
    }
    warning = null;
    _snapshot = next;
  }

  static Future<void> _write(PluginSnapshot snapshot, File file) async {
    final body = jsonEncode({
      'version': 1,
      'revision': snapshot.revision,
      'entries': [
        for (final entry in snapshot.sources.values)
          {
            'enabled': entry.enabled,
            'current': entry.current.canonical,
            'previous': entry.previous?.canonical,
          },
      ],
    });
    if (utf8.encode(body).length > _limit) {
      throw const SourceManifestProblem('index', '插件索引超过大小限制。');
    }
    await file.writeAsString(body, flush: true);
    final confirmed = await _read(file);
    if (confirmed.revision != snapshot.revision ||
        confirmed.sources.length != snapshot.sources.length ||
        await file.readAsString() != body) {
      throw const FileSystemException('Plugin index write verification failed');
    }
  }

  static Future<PluginSnapshot> _read(File file) async {
    if (await file.length() > _limit) {
      throw const FormatException('Oversized index');
    }
    final object = jsonDecode(await file.readAsString());
    if (object is! Map ||
        object['version'] != 1 ||
        object['revision'] is! int ||
        (object['revision'] as int) < 0 ||
        object['entries'] is! List ||
        (object['entries'] as List).length > maxSources) {
      throw const FormatException('Invalid index');
    }
    final sources = <String, InstalledSource>{};
    for (final row in object['entries'] as List) {
      if (row is! Map ||
          row['enabled'] is! bool ||
          row['current'] is! String ||
          (row['previous'] != null && row['previous'] is! String)) {
        throw const FormatException('Invalid index entry');
      }
      final manifest =
          SourceManifest.fromBytes(utf8.encode(row['current'] as String));
      final old = row['previous'] == null
          ? null
          : SourceManifest.fromBytes(utf8.encode(row['previous'] as String));
      if (sources.containsKey(manifest.id) ||
          (old != null &&
              (old.id != manifest.id || old.base.host != manifest.base.host))) {
        throw const FormatException('Conflicting plugin index entry');
      }
      sources[manifest.id] = SourceInstallation(
        current: manifest,
        previous: old,
        enabled: row['enabled'] as bool,
      );
    }
    return PluginSnapshot(object['revision'] as int, sources);
  }
}
