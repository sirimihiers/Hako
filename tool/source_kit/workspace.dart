import 'dart:convert';
import 'dart:io';

import 'package:hako/features/discover/data/plugins/manifest/source_manifest.dart';
import 'package:path/path.dart' as p;

import 'parsers.dart';

typedef Json = Map<String, Object?>;

final class KitProblem implements Exception {
  const KitProblem(this.message);
  final String message;
}

List<int> readBounded(File file, [int limit = maxSourceFileBytes]) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw const KitProblem('找不到普通文件或文件为符号链接。');
  }
  final reader = file.openSync();
  try {
    final data = reader.readSync(limit + 1);
    if (data.length > limit) throw KitProblem('文件超过 $limit 字节。');
    return data;
  } finally {
    reader.closeSync();
  }
}

final class Site {
  Site(this.directory) {
    final config = File(p.join(directory.path, 'source.json'));
    final suite = decodeSourceObject(
        readBounded(File(p.join(directory.path, 'cases.json'))));
    if (suite.keys.any((key) => key != 'parser' && key != 'cases')) {
      throw const KitProblem('cases.json 顶层字段有误。');
    }
    if (suite.containsKey('parser')) {
      if (config.existsSync() || !parsers.containsKey(suite['parser'])) {
        throw const KitProblem(
            '解析器须在 tool/source_kit/parsers.dart 注册，且不可与 source.json 混用。');
      }
      parser = suite['parser'] as String;
      manifest = null;
    } else {
      parser = null;
      manifest = SourceManifest.fromBytes(readBounded(config));
    }
    final rows = suite['cases'];
    if (rows is! List || rows.isEmpty || rows.length > 100) {
      throw const KitProblem('cases.json 需要 1 到 100 条用例。');
    }
    cases = [];
    for (final row in rows) {
      if (row is! Json ||
          row['expect'] is! Json ||
          (row['expect'] as Json).isEmpty ||
          row.keys.any((key) => !{
                'file',
                'query',
                'cursor',
                'channel',
                'request',
                'detailFile',
                'detailRequest',
                'expect',
              }.contains(key))) {
        throw KitProblem('第 ${cases.length + 1} 条用例字段或 expect 不正确。');
      }
      for (final entry in row.entries) {
        if (entry.key != 'expect' && entry.value is! String) {
          throw const KitProblem('用例参数应为字符串。');
        }
      }
      if (parser != null &&
          row.keys.any((k) => !{'file', 'request', 'expect'}.contains(k))) {
        throw const KitProblem('解析阶段仅接受 file、request 和 expect。');
      }
      final expected = row['expect'] as Json;
      final items = expected['items'];
      final failure = expected['failure'];
      if (failure != null
          ? failure is! String || expected.length != 1
          : items is! List ||
              items.any((item) => item is! Json || item.isEmpty) ||
              expected.keys.any(
                  (key) => !{'items', 'next', 'incomplete'}.contains(key))) {
        throw KitProblem(
            '第 ${cases.length + 1} 条 expect 需要 items 数组或单独的 failure。');
      }
      for (final key in ['request', 'detailRequest']) {
        if (row[key] case final String route) {
          if (!route.startsWith('/') ||
              route.startsWith('//') ||
              route.contains('#') ||
              route.contains(r'\') ||
              Uri.tryParse(route) == null) {
            throw KitProblem('$key 应为同站路径。');
          }
        }
      }
      if (row.containsKey('detailRequest') && !row.containsKey('detailFile')) {
        throw const KitProblem('detailRequest 缺少 detailFile。');
      }
      fixture(row['file']);
      if (row.containsKey('detailFile')) fixture(row['detailFile']);
      cases.add(row);
    }
  }

  final Directory directory;
  late final String? parser;
  late final SourceManifest? manifest;
  late final List<Json> cases;
  String get id => manifest?.id ?? parser!;

  File fixture(Object? name) {
    final dir = Directory(p.join(directory.path, 'fixtures'));
    if (name is! String ||
        !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*\.(json|html|txt)$')
            .hasMatch(name) ||
        FileSystemEntity.typeSync(dir.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const KitProblem('样本须为 fixtures 目录下的 JSON、HTML 或 TXT 文件。');
    }
    final file = File(p.join(dir.path, name));
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const KitProblem('找不到样本文件或样本为符号链接。');
    }
    return file;
  }
}

List<Directory> discover(Directory root) {
  bool site(Directory d) => ['source.json', 'cases.json']
      .any((name) => File(p.join(d.path, name)).existsSync());
  if (site(root)) return [root];
  final sites = root
      .listSync(followLinks: false)
      .whereType<Directory>()
      .where(site)
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  if (sites.isEmpty) throw const KitProblem('没有找到站点目录。');
  return sites;
}

void pack(SourceManifest manifest, Directory output) {
  final data = utf8.encode(manifest.canonical);
  // Verify the exact byte sequence accepted by the application.
  if (SourceManifest.fromBytes(data).canonical != manifest.canonical) {
    throw const KitProblem('清单回读不一致。');
  }
  output.createSync(recursive: true);
  final file = File(
      p.join(output.path, '${manifest.id}-${manifest.version}.hakosource'));
  if (file.existsSync()) {
    if (utf8.decode(readBounded(file)) != manifest.canonical) {
      throw const KitProblem('同版本已有不同内容，请提高版本号。');
    }
    return;
  }
  file.createSync(exclusive: true);
  file.writeAsBytesSync(data, flush: true);
}
