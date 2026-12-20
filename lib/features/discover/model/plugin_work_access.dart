import 'dart:typed_data';

/// A live, in-memory grant from the source manager. Media handles are not
/// network addresses and cannot be reused after the plugin is replaced.
abstract interface class PluginWorkAccess {
  bool get active;
  bool get canBookmark;
  Object get cacheScope;
  bool get hasGallery;
  Future<Uint8List> readImage(String handle, bool Function() stillNeeded);
  Future<List<String>> gallery(bool Function() stillNeeded);
}
