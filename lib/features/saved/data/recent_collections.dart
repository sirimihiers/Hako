part of 'saved_repository.dart';

/// 仅记录本机上明确使用过的收藏夹 ID，不从历史关联推算，不参加备份。
class RecentCollections extends ChangeNotifier {
  RecentCollections({Future<File> Function()? resolveFile})
      : _resolveFile = resolveFile;

  static const fileName = 'recent_collections.json';

  final Future<File> Function()? _resolveFile;
  Future<void>? _loading;
  List<int> _ids = const [];
  bool _persistenceFailed = false;

  bool get persistenceFailed => _persistenceFailed;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return;
    try {
      final file = await resolveFile();
      if (!await file.exists()) return;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! List) return;
      _ids = raw.whereType<int>().where((id) => id > 0).toSet().toList();
      if (_ids.isNotEmpty) notifyListeners();
    } on Exception {
      // 偏好损坏不影响收藏夹、作品或已有归属。
      _persistenceFailed = true;
    }
  }

  /// 始终返回当前库里的最新对象，自动排除已删除收藏夹，改名后位置不变。
  List<CollectionSummary> recent(Iterable<CollectionSummary> current) {
    final byId = {for (final row in current) row.collection.id: row};
    return [
      for (final id in _ids)
        if (byId[id] case final row?) row,
    ];
  }

  /// 已使用的置顶，其余沿用数据库顺序。
  List<CollectionSummary> ordered(Iterable<CollectionSummary> current) {
    final byId = {for (final row in current) row.collection.id: row};
    return [
      for (final id in _ids)
        if (byId.remove(id) case final row?) row,
      ...byId.values,
    ];
  }

  // 在同一收藏库写锁内、归类事务提交后调用。一次批量确认只写一次。
  Future<void> _record(Set<int> ids) async {
    if (ids.isEmpty) return;
    await load();
    _ids = [...ids, ..._ids.where((id) => !ids.contains(id))];
    final resolveFile = _resolveFile;
    if (resolveFile != null) {
      try {
        final file = await resolveFile();
        await file.parent.create(recursive: true);
        final staging = File('${file.path}.tmp');
        await staging.writeAsString(jsonEncode(_ids), flush: true);
        await staging.rename(file.path);
        _persistenceFailed = false;
      } on Exception {
        // 数据库归类已提交；偏好不可写时，仍保留会话内顺序，下一次重试。
        _persistenceFailed = true;
      }
    }
    notifyListeners();
  }
}
