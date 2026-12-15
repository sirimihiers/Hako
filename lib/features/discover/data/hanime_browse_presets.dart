import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'hanime_browse_options.dart';

final defaultHanimeBrowsePresets = List<HanimeBrowseOptions>.unmodifiable([
  HanimeBrowseOptions(sort: HanimeSort.daily, genres: [HanimeGenre.cg3d]),
  HanimeBrowseOptions(sort: HanimeSort.weekly, genres: [HanimeGenre.anime]),
]);

String hanimeBrowsePresetLabel(HanimeBrowseOptions options) {
  final genres = options.genres;
  final visible = genres
      .take(2)
      .map((genre) => genre == HanimeGenre.cg3d ? '3D' : genre.label)
      .join('＋');
  final label = genres.isEmpty
      ? HanimeGenre.all.label
      : genres.length > 2
          ? '$visible等${genres.length}项'
          : visible;
  return '$label · ${options.sort.label}';
}

/// Persists enum pairs only. Neither keyword text nor any content/NSFW
/// preferences are part of a preset.
class HanimeBrowsePresets {
  HanimeBrowsePresets({required Future<File> Function() resolveFile})
      : _resolveFile = resolveFile;

  static final shared = HanimeBrowsePresets(
    resolveFile: () async {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'hanime_browse_presets.json'));
    },
  );

  final Future<File> Function() _resolveFile;
  Future<void> _pending = Future.value();

  Future<List<HanimeBrowseOptions>> load() async {
    await _pending;
    try {
      final file = await _resolveFile();
      if (!await file.exists()) return defaultHanimeBrowsePresets;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map ||
          !{1, 2}.contains(json['version']) ||
          json['presets'] is! List) {
        return defaultHanimeBrowsePresets;
      }
      final entries = json['presets'] as List;
      final parsed = <HanimeBrowseOptions>{};
      for (final entry in entries) {
        if (entry is! Map) continue;
        final sort = HanimeSort.values.where((s) => s.name == entry['sort']);
        if (sort.isEmpty) continue;
        final names = json['version'] == 1 ? [entry['genre']] : entry['genres'];
        if (names is! List) continue;
        final validNames = <String, HanimeGenre>{
          for (final genre in HanimeGenre.values) genre.name: genre,
        };
        if (names
            .any((name) => name is! String || !validNames.containsKey(name))) {
          continue; // Malformed presets must not silently become “all”.
        }
        if (json['version'] == 2 && names.contains(HanimeGenre.all.name)) {
          continue;
        }
        parsed.add(HanimeBrowseOptions(
          sort: sort.single,
          genres: names.map((name) => validNames[name]!),
        ));
      }
      return List.unmodifiable(parsed);
    } on Exception {
      return defaultHanimeBrowsePresets;
    }
  }

  Future<void> save(Iterable<HanimeBrowseOptions> presets) {
    final unique = presets.toSet();
    final operation = _pending.then((_) async {
      final file = await _resolveFile();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': 2,
          'presets': [
            for (final preset in unique)
              {
                'sort': preset.sort.name,
                'genres': [for (final genre in preset.genres) genre.name]
              },
          ],
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    });
    // A failed write is reported to the caller, but doesn't prevent retrying.
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}
