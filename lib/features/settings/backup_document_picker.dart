import 'dart:io';

import 'package:flutter/services.dart';

/// Each request passes only a private temporary archive path. The platform
/// streams through the system document picker; no archive bytes cross channels.
class BackupDocumentPicker {
  const BackupDocumentPicker();

  static const _channel = MethodChannel('hako/backup_document');
  bool get supported => Platform.isAndroid;

  Future<bool> export(File file) => _select('export', file);
  Future<bool> import(File file) => _select('import', file);

  Future<bool> _select(String method, File file) async =>
      await _channel.invokeMethod<bool>(method, {'path': file.path}) ?? false;
}
