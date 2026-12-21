import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A live, in-memory grant from the source manager. Media handles are not
/// network addresses and cannot be reused after the plugin is replaced.
abstract interface class PluginWorkAccess {
  bool get active;
  String get workId;
  List<String> get detailTags;
  String? originalImageUrl(String handle);
  Future<void> verifyVideoDownload();
  http.Client openVideoClient();
  bool get canBookmark;
  bool get canSaveLocally;
  String? get reusableMediaUrl;
  String? get reusablePreviewUrl;
  Object get cacheScope;
  bool get hasGallery;
  Future<Uint8List> readImage(String handle, bool Function() stillNeeded);
  Future<List<String>> gallery(bool Function() stillNeeded);
}
