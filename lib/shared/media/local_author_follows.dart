import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A local marker for the author text provided by a particular website.
/// It is not an account ID and must never be used to call a follow endpoint.
typedef LocalAuthor = ({String host, String name});

LocalAuthor? localAuthorFor({
  required String pageUrl,
  required String authorName,
  required String sourceLabel,
}) {
  final uri = Uri.tryParse(pageUrl.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final name = authorName.trim();
  final lower = name.toLowerCase();
  if (name.isEmpty ||
      name.length > 320 ||
      lower == sourceLabel.trim().toLowerCase() ||
      const {
        '未知作者',
        '未知',
        '匿名',
        '不明',
        '佚名',
        'unknown',
        'unknown author',
        'anonymous',
        'deleted',
        '[deleted]',
        '-',
        '—',
        'n/a',
      }.contains(lower)) {
    return null;
  }
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
  return (host: host, name: name);
}

/// 与历史 host + name 分开存储，绝不按同名推测旧标记的账号归属。
LocalAuthor stableLocalAuthor(String key) => (host: '#author-id', name: key);

class LocalAuthorFollows extends ChangeNotifier {
  LocalAuthorFollows({required Future<File> Function() resolveFile})
      : _resolveFile = resolveFile;

  LocalAuthorFollows.memory() : _resolveFile = null;

  static final shared = LocalAuthorFollows(resolveFile: () async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, 'local_author_follows.json'));
  });

  final Future<File> Function()? _resolveFile;
  final Set<LocalAuthor> _inMemory = {};
  Future<void> _pending = Future.value();

  Future<Set<LocalAuthor>> _read(File file) async {
    if (!await file.exists()) return {};
    final raw = jsonDecode(await file.readAsString());
    if (raw is! Map || raw['version'] != 1 || raw['authors'] is! List) {
      throw const FormatException('无法读取本地关注');
    }
    return {
      for (final entry in raw['authors'] as List)
        if (entry is Map && entry['host'] is String && entry['name'] is String)
          (host: entry['host'] as String, name: entry['name'] as String),
    };
  }

  Future<bool> contains(LocalAuthor author) async {
    await _pending;
    final resolveFile = _resolveFile;
    return (resolveFile == null ? _inMemory : await _read(await resolveFile()))
        .contains(author);
  }

  Future<void> setFollowing(LocalAuthor author, bool following) {
    final operation = _pending.then((_) async {
      final resolveFile = _resolveFile;
      if (resolveFile == null) {
        following ? _inMemory.add(author) : _inMemory.remove(author);
        return;
      }
      final file = await resolveFile();
      final authors = await _read(file);
      if (!(following ? authors.add(author) : authors.remove(author))) return;
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': 1,
          'authors': [
            for (final entry in authors)
              {'host': entry.host, 'name': entry.name},
          ],
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    });
    _pending = operation.catchError((Object _) {});
    return operation.then((_) => notifyListeners());
  }
}
