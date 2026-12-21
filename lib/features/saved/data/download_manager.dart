import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../discover/model/feed_item.dart';
import '../../discover/model/plugin_work_access.dart';

enum DownloadTaskStatus {
  queued,
  downloading,
  paused,
  completed,
  failed,
  cancelled,
}

/// 下载失败分类：仅 [retryable] 允许单条或批量重新排入队列。
enum DownloadFailureKind {
  retryable,
  reconfirmRequired,
  sourceUnavailable,
  policyBlocked;

  String get label => switch (this) {
        DownloadFailureKind.retryable => '可重试',
        DownloadFailureKind.reconfirmRequired => '需重新确认',
        DownloadFailureKind.sourceUnavailable => '来源不可用',
        DownloadFailureKind.policyBlocked => '规则限制',
      };

  bool get canRetry => this == DownloadFailureKind.retryable;
}

/// 下载队列里的一条任务。
///
/// 只保存发起下载所需的公开信息；不保存 Cookie、请求头或登录凭据。
@immutable
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.itemId,
    required this.mediaUrl,
    required this.pageUrl,
    required this.kind,
    required this.title,
    required this.authorName,
    required this.source,
    required this.rating,
    required this.tags,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.errorMessage,
    this.failureKind,
    this.savedItemId,
    this.interruptedByRestart = false,
    this.videoQuality,
    this.pluginAccess,
  });

  final String id;
  final String itemId;
  final String mediaUrl;

  /// 站点确认的下载档位，旧任务为空。绝不持久化临时播放/下载地址。
  final String? videoQuality;

  /// Never serialize a plugin grant. A restored task cannot authorize a URL.
  final PluginWorkAccess? pluginAccess;
  bool get needsPluginAccess =>
      itemId.startsWith('plugin:') && pluginAccess?.canSaveLocally != true;
  final String pageUrl;
  final MediaKind kind;
  final String title;
  final String authorName;
  final SourceId source;
  final ContentRating rating;
  final List<String> tags;
  final DownloadTaskStatus status;
  final int receivedBytes;
  final int totalBytes;
  final String? errorMessage;
  final DownloadFailureKind? failureKind;
  final String? savedItemId;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 上次进程异常退出时仍在下载，启动后已自动暂停等待用户确认。
  final bool interruptedByRestart;

  DownloadFailureKind? get effectiveFailureKind {
    if (status != DownloadTaskStatus.failed) return null;
    final stored = failureKind;
    if (needsPluginAccess &&
        (stored == null || stored == DownloadFailureKind.retryable)) {
      return DownloadFailureKind.reconfirmRequired;
    }
    return stored ?? DownloadFailureKind.retryable;
  }

  bool get canRetry => switch (status) {
        DownloadTaskStatus.failed =>
          effectiveFailureKind == DownloadFailureKind.retryable,
        DownloadTaskStatus.cancelled => !needsPluginAccess,
        _ => false,
      };

  bool get isActive =>
      status == DownloadTaskStatus.queued ||
      status == DownloadTaskStatus.downloading;

  /// 0–1 的进度；总大小未知时为 `null`。
  double? get progress {
    if (totalBytes <= 0) return null;
    final ratio = receivedBytes / totalBytes;
    return ratio < 0 ? 0 : (ratio > 1 ? 1 : ratio);
  }

  static const Object _unset = Object();

  DownloadTask copyWith({
    DownloadTaskStatus? status,
    int? receivedBytes,
    int? totalBytes,
    Object? errorMessage = _unset,
    Object? failureKind = _unset,
    Object? savedItemId = _unset,
    DateTime? updatedAt,
    bool? interruptedByRestart,
  }) {
    return DownloadTask(
      id: id,
      itemId: itemId,
      pluginAccess:
          status == DownloadTaskStatus.completed ? null : pluginAccess,
      videoQuality: videoQuality,
      mediaUrl: mediaUrl,
      pageUrl: pageUrl,
      kind: kind,
      title: title,
      authorName: authorName,
      source: source,
      rating: rating,
      tags: tags,
      status: status ?? this.status,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      failureKind: identical(failureKind, _unset)
          ? this.failureKind
          : failureKind as DownloadFailureKind?,
      savedItemId: identical(savedItemId, _unset)
          ? this.savedItemId
          : savedItemId as String?,
      interruptedByRestart: interruptedByRestart ?? this.interruptedByRestart,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'itemId': itemId,
        if (videoQuality != null) 'videoQuality': videoQuality,
        'mediaUrl': mediaUrl,
        'pageUrl': pageUrl,
        'kind': kind.name,
        'title': title,
        'authorName': authorName,
        'source': source.name,
        'rating': rating.name,
        'tags': tags,
        'status': status.name,
        'receivedBytes': receivedBytes,
        'totalBytes': totalBytes,
        'errorMessage': errorMessage,
        if (failureKind case final kind?) 'failureKind': kind.name,
        'savedItemId': savedItemId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'interruptedByRestart': interruptedByRestart,
      };

  static DownloadTask? fromJson(Object? data) {
    if (data is! Map<String, dynamic>) return null;
    final id = data['id'];
    final itemId = data['itemId'];
    final mediaUrl = data['mediaUrl'];
    final pageUrl = data['pageUrl'];
    final title = data['title'];
    final authorName = data['authorName'];
    final kind = _enumByName(MediaKind.values, data['kind']);
    final source = _enumByName(SourceId.values, data['source']);
    final rating = _enumByName(ContentRating.values, data['rating']);
    final status = _enumByName(DownloadTaskStatus.values, data['status']);
    final createdAt = DateTime.tryParse('${data['createdAt']}');
    final updatedAt = DateTime.tryParse('${data['updatedAt']}');
    if (id is! String ||
        id.isEmpty ||
        itemId is! String ||
        mediaUrl is! String ||
        mediaUrl.isEmpty ||
        pageUrl is! String ||
        title is! String ||
        authorName is! String ||
        kind == null ||
        source == null ||
        rating == null ||
        status == null ||
        createdAt == null ||
        updatedAt == null) {
      return null;
    }
    final quality = data['videoQuality'];
    if (quality != null && (quality is! String || !_isVideoQuality(quality))) {
      return null;
    }
    final rawTags = data['tags'];
    final rawError = data['errorMessage'];
    final rawSavedId = data['savedItemId'];
    final failureKind =
        _enumByName(DownloadFailureKind.values, data['failureKind']);
    return DownloadTask(
      id: id,
      itemId: itemId,
      videoQuality: quality as String?,
      mediaUrl: mediaUrl,
      pageUrl: pageUrl,
      kind: kind,
      title: title,
      authorName: authorName,
      source: source,
      rating: rating,
      tags: rawTags is List
          ? [
              for (final tag in rawTags)
                if (tag is String && tag.isNotEmpty) tag,
            ]
          : const [],
      status: status,
      receivedBytes: _nonNegativeInt(data['receivedBytes']),
      totalBytes: _nonNegativeInt(data['totalBytes']),
      errorMessage: rawError is String ? rawError : null,
      failureKind: failureKind,
      savedItemId: rawSavedId is String ? rawSavedId : null,
      createdAt: createdAt,
      updatedAt: updatedAt,
      interruptedByRestart: data['interruptedByRestart'] == true,
    );
  }

  static T? _enumByName<T extends Enum>(List<T> values, Object? name) {
    if (name is! String) return null;
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }

  static int _nonNegativeInt(Object? value) =>
      value is int && value > 0 ? value : 0;
}

/// 一次下载的返回值。
class DownloadExecutionResult {
  const DownloadExecutionResult({this.savedItemId, this.alreadySaved = false});

  final String? savedItemId;

  /// 执行器发现资源已在收藏库里，没有产生新副本。
  final bool alreadySaved;
}

/// 执行器主动取消时抛出；引擎会把任务保留在暂停 / 已取消状态。
class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => '下载已取消';
}

/// 执行器可以展示给用户的安全失败原因，不包含私有地址或凭据。
class DownloadTaskFailure implements Exception {
  const DownloadTaskFailure(
    this.message, {
    this.kind = DownloadFailureKind.retryable,
  });

  final String message;
  final DownloadFailureKind kind;

  @override
  String toString() => message;
}

/// 单次下载的进度与取消控制。
///
/// 执行器需要周期性检查 [isCancelled]，并在取消时抛出
/// [DownloadCancelledException]，让暂停 / 取消尽快生效。
class DownloadTaskControl {
  DownloadTaskControl({required this.onProgress});

  final void Function(int receivedBytes, int totalBytes) onProgress;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  void report(int receivedBytes, int totalBytes) =>
      onProgress(receivedBytes, totalBytes);
}

/// 下载执行器由调用方注入，队列引擎只负责调度、状态与持久化。
abstract class DownloadTaskExecutor {
  /// 是否已经在收藏库里；用于入队前去重，避免重复下载。
  Future<bool> isAlreadySaved(DownloadTask task);

  /// 执行一次完整下载。取消时抛 [DownloadCancelledException]。
  Future<DownloadExecutionResult> download(
    DownloadTask task,
    DownloadTaskControl control,
  );
}

/// 视频任务须由执行器重新取得逐作品下载许可，返回仅含稳定引用的队列数据。
abstract interface class VideoDownloadGate {
  Future<FeedItem> prepareVideo(FeedItem item, String quality);
}

bool _isVideoQuality(String value) =>
    RegExp(r'^(mp4|webm|hls):(original|[1-9]\d{0,4}x[1-9]\d{0,4})$')
        .hasMatch(value);

/// 格式和分辨率来自已验证的档位，队列与选择菜单共用同一文案。
String videoQualityLabel(String quality) {
  final parts = quality.split(':');
  final size =
      parts.last == 'original' ? '原始文件' : parts.last.replaceFirst('x', ' × ');
  return '$size · ${parts.first.toUpperCase()}';
}

/// 统一下载队列：并发上限、暂停继续、取消重试、去重与异常退出恢复。
class DownloadManager extends ChangeNotifier {
  DownloadManager({
    Future<File?> Function()? resolveFile,
    DownloadTaskExecutor? executor,
    DateTime Function()? clock,
    int maxConcurrent = defaultMaxConcurrent,
    Directory? partialDirectory,
    Future<Directory?> Function()? resolvePartialDirectory,
  })  : _resolveFile = resolveFile,
        _executor = executor,
        _clock = clock ?? DateTime.now,
        _maxConcurrent = maxConcurrent.clamp(minConcurrent, maxConcurrentLimit),
        _partialDirectory = partialDirectory,
        _resolvePartialDirectory = resolvePartialDirectory;

  /// app 全局实例；测试环境默认不读写磁盘。
  static final shared = DownloadManager(
    resolveFile: defaultDownloadQueueFile,
    resolvePartialDirectory: defaultDownloadPartialDirectory,
  );

  static const int minConcurrent = 1;
  static const int maxConcurrentLimit = 4;
  static const int defaultMaxConcurrent = 2;
  static const int maxTasks = 200;
  static const String fileName = 'download_queue.json';

  final Future<File?> Function()? _resolveFile;
  final DateTime Function() _clock;
  final Directory? _partialDirectory;
  final Future<Directory?> Function()? _resolvePartialDirectory;
  final List<DownloadTask> _tasks = [];
  final Map<String, DownloadTaskControl> _controls = {};
  final Set<String> _running = {};
  Future<void>? _loadFuture;
  Future<void>? _writes;
  DownloadTaskExecutor? _executor;
  int _maxConcurrent;
  int _sequence = 0;
  bool _loaded = false;
  bool _disposed = false;

  DownloadTaskExecutor? get executor => _executor;

  set executor(DownloadTaskExecutor? value) {
    _executor = value;
    _pump();
  }

  /// 最新的任务在前。
  List<DownloadTask> get tasks => List.unmodifiable(_tasks);

  int get maxConcurrent => _maxConcurrent;

  String? _preferredVideoQuality;
  String? get preferredVideoQuality => _preferredVideoQuality;

  int get activeCount => _tasks.where((task) => task.isActive).length;

  int get downloadingCount => _tasks
      .where((task) => task.status == DownloadTaskStatus.downloading)
      .length;

  int get pausedCount =>
      _tasks.where((task) => task.status == DownloadTaskStatus.paused).length;

  int get failedCount =>
      _tasks.where((task) => task.status == DownloadTaskStatus.failed).length;

  int get retryableFailedCount => _tasks
      .where(
          (task) => task.status == DownloadTaskStatus.failed && task.canRetry)
      .length;

  int get completedCount => _tasks
      .where((task) => task.status == DownloadTaskStatus.completed)
      .length;

  int get interruptedCount => _tasks
      .where((task) =>
          task.status == DownloadTaskStatus.paused && task.interruptedByRestart)
      .length;

  @override
  void dispose() {
    _disposed = true;
    for (final control in _controls.values) {
      control.cancel();
    }
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _loadFuture ??= _load();

  Future<void> _load() async {
    final resolveFile = _resolveFile;
    var recovered = false;
    if (resolveFile != null) {
      try {
        final file = await resolveFile();
        if (file != null && await file.exists()) {
          final data = jsonDecode(await file.readAsString());
          if (data is Map<String, dynamic>) {
            final preferred = data['preferredVideoQuality'];
            if (preferred is String && _isVideoQuality(preferred)) {
              _preferredVideoQuality = preferred;
            }
            final rawMax = data['maxConcurrent'];
            if (rawMax is int) {
              _maxConcurrent = rawMax.clamp(minConcurrent, maxConcurrentLimit);
            }
            final rawTasks = data['tasks'];
            if (rawTasks is List) {
              for (final raw in rawTasks) {
                final task = DownloadTask.fromJson(raw);
                if (task == null) continue;
                if (_tasks.any((existing) => existing.id == task.id)) {
                  continue;
                }
                final restored = _restoredTask(task);
                if (restored.status != task.status ||
                    restored.failureKind != task.failureKind ||
                    restored.interruptedByRestart !=
                        task.interruptedByRestart) {
                  recovered = true;
                }
                _tasks.add(restored);
                if (_tasks.length >= maxTasks) break;
              }
            }
          }
        }
      } on Exception {
        // 队列文件缺失或损坏时从空队列开始，不影响新任务。
      }
    }
    await _cleanPartialFiles();
    _loaded = true;
    _notify();
    if (recovered) await _persist();
    _pump();
  }

  /// 上次退出时仍在下载的任务不盲目续传：转为已暂停并标记中断。
  DownloadTask _restoredTask(DownloadTask task) {
    if (task.needsPluginAccess &&
        (task.isActive || task.status == DownloadTaskStatus.paused)) {
      return task.copyWith(
        status: DownloadTaskStatus.failed,
        failureKind: DownloadFailureKind.reconfirmRequired,
        errorMessage: '插件授权已失效，请回到作品重新下载。',
        updatedAt: _clock(),
      );
    }
    if (task.needsPluginAccess &&
        task.status == DownloadTaskStatus.failed &&
        (task.failureKind == null ||
            task.failureKind == DownloadFailureKind.retryable)) {
      return task.copyWith(
        failureKind: DownloadFailureKind.reconfirmRequired,
        errorMessage: task.errorMessage ?? '插件授权已失效，请回到作品重新下载。',
        updatedAt: _clock(),
      );
    }
    if (task.status != DownloadTaskStatus.downloading) return task;
    return task.copyWith(
      status: DownloadTaskStatus.paused,
      interruptedByRestart: true,
      updatedAt: _clock(),
    );
  }

  Future<void> _cleanPartialFiles() async {
    var directory = _partialDirectory;
    if (directory == null) {
      try {
        directory = await _resolvePartialDirectory?.call();
      } on Exception {
        directory = null;
      }
    }
    if (directory == null) return;
    try {
      if (!await directory.exists()) return;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.part')) continue;
        try {
          await entity.delete();
        } on FileSystemException {
          // 单个文件删不掉时继续清理其余文件。
        }
      }
    } on FileSystemException {
      // 临时目录不可读时跳过清理。
    }
  }

  DownloadTask? _taskById(String id) {
    for (final task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  /// 入队；同 [mediaUrl] 已在排队 / 下载 / 暂停时不重复创建。
  ///
  /// 注入的执行器会先查收藏库：已入库时任务直接标记完成，不再下载。
  Future<DownloadTask> enqueue(
    FeedItem item, {
    String? title,
    String? videoQuality,
    bool Function()? canAccess,
  }) async {
    await load();
    final executor = _executor;
    void checkAccess() {
      if (item.isPluginWork &&
          (item.kind != MediaKind.video ||
              item.pluginAccess?.canSaveLocally != true)) {
        throw const DownloadTaskFailure(
          '请从插件作品页重新下载。',
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
      if (canAccess?.call() == false) {
        throw const DownloadTaskFailure(
          '当前作品已不可用。',
          kind: DownloadFailureKind.sourceUnavailable,
        );
      }
    }

    checkAccess();
    if (item.kind == MediaKind.video) {
      if (executor is! VideoDownloadGate ||
          videoQuality == null ||
          !_isVideoQuality(videoQuality)) {
        throw const DownloadTaskFailure(
          '未确认视频下载许可或档位。',
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
      item = await (executor as VideoDownloadGate)
          .prepareVideo(item, videoQuality);
      checkAccess();
    } else {
      videoQuality = null;
    }
    final duplicate = _activeTaskFor(item.mediaUrl);
    if (duplicate != null) return duplicate;
    final now = _clock();
    var task = DownloadTask(
      id: _nextId(now),
      videoQuality: videoQuality,
      itemId: item.id,
      pluginAccess: item.pluginAccess,
      mediaUrl: item.mediaUrl,
      pageUrl: item.pageUrl,
      kind: item.kind,
      title: title ?? item.title ?? item.authorName,
      authorName: item.authorName,
      source: item.source,
      rating: item.rating,
      tags: List<String>.of(item.tags, growable: false),
      status: DownloadTaskStatus.queued,
      createdAt: now,
      updatedAt: now,
    );
    if (executor != null) {
      try {
        if (await executor.isAlreadySaved(task)) {
          task = task.copyWith(
            status: DownloadTaskStatus.completed,
            updatedAt: _clock(),
          );
        }
      } on Exception {
        // 查重失败不阻止入队，真正的保存在执行时仍会二次校验。
      }
    }
    checkAccess();
    // 列表详情和播放器可能同时向同一队列发起下载。
    final concurrent = _activeTaskFor(item.mediaUrl);
    if (concurrent != null) return concurrent;
    if (videoQuality != null) _preferredVideoQuality = videoQuality;
    _tasks.insert(0, task);
    _trimOverflow();
    _notify();
    await _persist();
    _pump();
    return task;
  }

  DownloadTask? _activeTaskFor(String mediaUrl) {
    for (final task in _tasks) {
      if (task.mediaUrl != mediaUrl || task.needsPluginAccess) continue;
      if (task.status == DownloadTaskStatus.queued ||
          task.status == DownloadTaskStatus.downloading ||
          task.status == DownloadTaskStatus.paused) {
        return task;
      }
    }
    return null;
  }

  void _trimOverflow() {
    while (_tasks.length > maxTasks) {
      final index = _tasks.lastIndexWhere((task) =>
          task.status == DownloadTaskStatus.completed ||
          task.status == DownloadTaskStatus.failed ||
          task.status == DownloadTaskStatus.cancelled);
      if (index < 0) return;
      _tasks.removeAt(index);
    }
  }

  Future<void> pause(String id) async {
    final task = _taskById(id);
    if (task == null) return;
    if (task.status != DownloadTaskStatus.queued &&
        task.status != DownloadTaskStatus.downloading) {
      return;
    }
    _controls[id]?.cancel();
    _replace(
        id,
        (current) => current.copyWith(
              status: DownloadTaskStatus.paused,
              updatedAt: _clock(),
            ));
    _notify();
    await _persist();
  }

  Future<void> resume(String id) async {
    final task = _taskById(id);
    if (task == null || task.status != DownloadTaskStatus.paused) return;
    _replace(
        id,
        (current) => current.copyWith(
              status: DownloadTaskStatus.queued,
              errorMessage: null,
              failureKind: null,
              interruptedByRestart: false,
              updatedAt: _clock(),
            ));
    _notify();
    _pump();
    await _persist();
  }

  /// 一键继续所有异常退出后暂停的任务。
  Future<void> resumeInterrupted() async {
    // 已加载完成就不再重复等待：页面点击通常发生在启动恢复之后。
    if (!_loaded) await load();
    var changed = false;
    for (final task in List<DownloadTask>.of(_tasks)) {
      if (task.status != DownloadTaskStatus.paused ||
          !task.interruptedByRestart) {
        continue;
      }
      _replace(
          task.id,
          (current) => current.copyWith(
                status: DownloadTaskStatus.queued,
                errorMessage: null,
                failureKind: null,
                interruptedByRestart: false,
                updatedAt: _clock(),
              ));
      changed = true;
    }
    if (!changed) return;
    _notify();
    _pump();
    await _persist();
  }

  Future<void> cancel(String id) async {
    final task = _taskById(id);
    if (task == null) return;
    if (task.status == DownloadTaskStatus.completed ||
        task.status == DownloadTaskStatus.cancelled) {
      return;
    }
    _controls[id]?.cancel();
    _replace(
        id,
        (current) => current.copyWith(
              status: DownloadTaskStatus.cancelled,
              errorMessage: null,
              failureKind: null,
              interruptedByRestart: false,
              updatedAt: _clock(),
            ));
    _notify();
    await _persist();
  }

  Future<void> retry(String id) async {
    final task = _taskById(id);
    if (task == null || !task.canRetry) return;
    _replace(
        id,
        (current) => current.copyWith(
              status: DownloadTaskStatus.queued,
              receivedBytes: 0,
              totalBytes: 0,
              errorMessage: null,
              failureKind: null,
              interruptedByRestart: false,
              updatedAt: _clock(),
            ));
    _notify();
    _pump();
    await _persist();
  }

  Future<void> retryAllFailed() async {
    if (!_loaded) await load();
    var changed = false;
    for (final task in List<DownloadTask>.of(_tasks)) {
      if (task.status != DownloadTaskStatus.failed || !task.canRetry) continue;
      _replace(
          task.id,
          (current) => current.copyWith(
                status: DownloadTaskStatus.queued,
                receivedBytes: 0,
                totalBytes: 0,
                errorMessage: null,
                failureKind: null,
                updatedAt: _clock(),
              ));
      changed = true;
    }
    if (!changed) return;
    _notify();
    _pump();
    await _persist();
  }

  /// 只移除已完成记录；收藏文件与收藏库不受影响。
  Future<void> clearCompleted() async {
    await load();
    final before = _tasks.length;
    _tasks.removeWhere(
      (task) => task.status == DownloadTaskStatus.completed,
    );
    if (_tasks.length == before) return;
    _notify();
    await _persist();
  }

  Future<void> remove(String id) async {
    final task = _taskById(id);
    if (task == null) return;
    _controls[id]?.cancel();
    _tasks.removeWhere((current) => current.id == id);
    _notify();
    await _persist();
    _pump();
  }

  Future<void> setMaxConcurrent(int value) async {
    final next = value.clamp(minConcurrent, maxConcurrentLimit);
    if (next == _maxConcurrent) return;
    _maxConcurrent = next;
    _notify();
    await _persist();
    _pump();
  }

  void _pump() {
    if (_disposed || _executor == null) return;
    for (final task in List<DownloadTask>.of(_tasks)) {
      if (_running.length >= _maxConcurrent) break;
      if (task.status != DownloadTaskStatus.queued) continue;
      if (_running.contains(task.id)) continue;
      unawaited(_start(task));
    }
  }

  Future<void> _start(DownloadTask queued) async {
    final executor = _executor;
    if (executor == null) return;
    final id = queued.id;
    _running.add(id);
    final control = DownloadTaskControl(
      onProgress: (received, total) => _onProgress(id, received, total),
    );
    _controls[id] = control;
    _replace(
        id,
        (task) => task.copyWith(
              status: DownloadTaskStatus.downloading,
              errorMessage: null,
              failureKind: null,
              interruptedByRestart: false,
              updatedAt: _clock(),
            ));
    _notify();
    unawaited(_persist());
    try {
      final result = await executor.download(_taskById(id) ?? queued, control);
      if (control.isCancelled || _taskById(id) == null) return;
      _replace(
          id,
          (task) => task.copyWith(
                status: DownloadTaskStatus.completed,
                savedItemId: result.savedItemId,
                errorMessage: null,
                failureKind: null,
                interruptedByRestart: false,
                receivedBytes: result.alreadySaved || task.totalBytes <= 0
                    ? task.receivedBytes
                    : task.totalBytes,
                updatedAt: _clock(),
              ));
      _notify();
      await _persist();
    } on DownloadCancelledException {
      // 暂停 / 取消 / 删除已经把状态改好，这里不再覆盖。
    } catch (error) {
      final current = _taskById(id);
      if (current == null || current.status != DownloadTaskStatus.downloading) {
        return;
      }
      final failure = _failureFor(error);
      _replace(
          id,
          (task) => task.copyWith(
                status: DownloadTaskStatus.failed,
                errorMessage: failure.message,
                failureKind: failure.kind,
                updatedAt: _clock(),
              ));
      _notify();
      await _persist();
    } finally {
      _controls.remove(id);
      _running.remove(id);
      _pump();
    }
  }

  void _onProgress(String id, int receivedBytes, int totalBytes) {
    final task = _taskById(id);
    if (task == null || task.status != DownloadTaskStatus.downloading) return;
    _replace(
        id,
        (current) => current.copyWith(
              receivedBytes: receivedBytes < 0 ? 0 : receivedBytes,
              totalBytes: totalBytes < 0 ? 0 : totalBytes,
              updatedAt: _clock(),
            ));
    _notify();
  }

  void _replace(
    String id,
    DownloadTask Function(DownloadTask task) transform,
  ) {
    final index = _tasks.indexWhere((task) => task.id == id);
    if (index < 0) return;
    _tasks[index] = transform(_tasks[index]);
  }

  static ({String message, DownloadFailureKind kind}) _failureFor(
    Object error,
  ) {
    if (error is DownloadTaskFailure) {
      return (message: error.message, kind: error.kind);
    }
    return (
      message: '下载失败，请稍后重试。',
      kind: DownloadFailureKind.retryable,
    );
  }

  String _nextId(DateTime now) =>
      'd${now.microsecondsSinceEpoch}-${_sequence++}';

  Future<bool> _persist() {
    final resolveFile = _resolveFile;
    if (resolveFile == null) return Future.value(true);
    final previous = _writes ?? Future<void>.value();
    final write = previous.then((_) async {
      try {
        final file = await resolveFile();
        if (file == null) return true;
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        final json = jsonEncode({
          'version': 1,
          'maxConcurrent': _maxConcurrent,
          if (_preferredVideoQuality != null)
            'preferredVideoQuality': _preferredVideoQuality,
          'tasks': [for (final task in _tasks) task.toJson()],
        });
        await temporary.writeAsString(json, flush: true);
        await temporary.rename(file.path);
        return true;
      } on Exception {
        return false;
      }
    });
    _writes = write.then((_) {});
    return write;
  }
}

/// 默认队列文件；测试环境和无法取得目录时退回内存模式。
Future<File?> defaultDownloadQueueFile() async {
  if (kIsWeb) return null;
  if (_isFlutterTest) return null;
  try {
    final directory = await getApplicationSupportDirectory();
    return File(p.join(directory.path, DownloadManager.fileName));
  } on Exception {
    return null;
  }
}

/// 收藏库下载视频时的临时目录，和 `SavedRepository.tempDirectory` 一致。
Future<Directory?> defaultDownloadPartialDirectory() async {
  if (kIsWeb) return null;
  if (_isFlutterTest) return null;
  try {
    final documents = await getApplicationDocumentsDirectory();
    return Directory(p.join(documents.path, 'saved_tmp'));
  } on Exception {
    return null;
  }
}

bool get _isFlutterTest {
  try {
    return Platform.environment['FLUTTER_TEST'] == 'true';
  } on Object {
    return false;
  }
}
