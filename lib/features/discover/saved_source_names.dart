import 'sources_store.dart';

final _privateName = RegExp(
  r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|://|'
  r'(?:token|secret|password|api[_-]?key|cookie|authorization|signature)\s*[:=]|bearer\s+',
  caseSensitive: false,
);

String? safeSourceName(String raw) {
  final name = raw.trim();
  return name.isEmpty || name.length > 128 || _privateName.hasMatch(raw)
      ? null
      : name;
}

/// Only display names cross the boundary. Never pass session data to a local
/// list or persist this snapshot; it is rebuilt from the current preferences.
Map<String, String> savedSourceNames(SourcesPreferences? preferences) {
  if (preferences == null) return const {};
  final names = <String, String>{};
  for (final source in preferences.customSources) {
    final host = source.host.trim().toLowerCase();
    final name = safeSourceName(source.name);
    if (name == null ||
        !RegExp(r'^[a-z0-9.-]+(?::[0-9]{1,5})?$').hasMatch(host)) {
      continue;
    }
    names.putIfAbsent(host, () => name);
  }
  return Map.unmodifiable(names);
}
