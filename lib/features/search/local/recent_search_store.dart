import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../search_models.dart';

/// 只保存主动提交的完整查询，不存来源配置或返回作品。两种模式分别去重、清空。
/// 授权检查必须同时覆盖入队、实际执行和异步恢复；无痕期间不解析文件路径。
class RecentSearchStore {
  RecentSearchStore({this.resolveFile});

  static RecentSearchStore forApp() =>
      Platform.environment['FLUTTER_TEST'] == 'true'
          ? RecentSearchStore()
          : _shared;

  static final _shared = RecentSearchStore(resolveFile: () async {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, 'recent_searches.json'));
  });

  static const limit = 8;
  final Future<File?> Function()? resolveFile;
  Map<SearchMode, List<String>> _records = {};
  bool _loaded = false;
  Future<void> _pending = Future.value();

  List<String> queries(SearchMode mode) =>
      List.unmodifiable(_records[mode] ?? const <String>[]);

  Future<void> load({required bool Function() allowed}) => _enqueue(allowed);

  Future<void> remember(SearchMode mode, String query,
      {required bool Function() allowed}) {
    final value = query.trim();
    if (value.isEmpty || value.length > 1024) return Future.value();
    return _enqueue(allowed, mode: mode, query: value);
  }

  Future<void> clear(SearchMode mode, {required bool Function() allowed}) =>
      _enqueue(allowed, mode: mode);

  Future<void> _enqueue(bool Function() allowed,
      {SearchMode? mode, String? query}) {
    if (!allowed()) return Future.value();
    final operation = _pending.then((_) async {
      if (!allowed() || (_loaded && mode == null)) return;
      final file = await resolveFile?.call();
      if (!allowed()) return;
      if (!_loaded) {
        if (file != null && await file.exists()) {
          if (!allowed()) return;
          final text = await file.readAsString();
          if (!allowed()) return;
          _records = _decode(text);
        }
        _loaded = true;
      }
      if (mode == null || !allowed()) return;
      final updated = <SearchMode, List<String>>{
        ..._records,
        mode: query == null ? const [] : _sanitize([query, ...queries(mode)]),
      };
      if (file != null) {
        await file.parent.create(recursive: true);
        if (!allowed()) return;
        final temporary = File('${file.path}.tmp');
        try {
          await temporary.writeAsString(
              jsonEncode({
                for (final entry in updated.entries)
                  entry.key.name: entry.value,
              }),
              flush: true);
          if (!allowed()) return;
          await temporary.rename(file.path);
        } finally {
          if (await temporary.exists()) await temporary.delete();
        }
      }
      _records = updated;
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }

  static Map<SearchMode, List<String>> _decode(String text) {
    try {
      final data = jsonDecode(text);
      if (data is Map<String, dynamic>) {
        return {
          for (final mode in SearchMode.values)
            if (data[mode.name] case final List<dynamic> list)
              mode: _sanitize(list.whereType<String>()),
        };
      }
    } on FormatException {
      // 文件损坏时不展示残缺记录，也不主动覆写。
    }
    return {};
  }

  static List<String> _sanitize(Iterable<String> values) {
    final seen = <String>{};
    return values
        .map((s) => s.trim())
        .where((s) =>
            s.isNotEmpty && s.length <= 1024 && seen.add(s.toLowerCase()))
        .take(limit)
        .toList();
  }
}
