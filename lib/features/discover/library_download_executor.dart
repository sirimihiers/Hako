import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../shared/media_headers.dart';
import '../saved/data/download_manager.dart';
import '../saved/data/saved_repository.dart';
import 'data/content_rules.dart';
import 'image_saver.dart';
import 'model/feed_item.dart';
import 'model/source_capabilities.dart';
import 'sources_store.dart';
import '../video/video_download_catalog.dart';
import '../video/video_download_exception.dart';
import '../video/video_link.dart';
import '../video/video_saver.dart';

/// 下载队列的默认执行器：把队列里的任务交给发现页同一个安全保存链路。
///
/// 复用 [FeedImageSaver] / [VideoSaver]，因此黑名单、流媒体三站限制和保存去重
/// 与详情页完全一致，不会因为从「下载管理」重试而绕过任何门禁。
class LibraryDownloadExecutor
    implements DownloadTaskExecutor, VideoDownloadGate {
  LibraryDownloadExecutor({
    required this.repository,
    this.customBlockedTagsStore,
    this.sourcesStore,
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final Future<SavedRepository> Function() repository;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final http.Client _client;
  final bool _ownsClient;
  final SourcesStore? sourcesStore;
  late final _videos = VideoDownloadCatalog(
    client: _client,
    enabled: () => sourcesStore?.prefs.enableDanbooru == true,
    rules: () => customBlockedTagsStore?.toRules() ?? const ContentRules(),
  );

  Future<void> _loadRules() async {
    await sourcesStore?.load();
    await customBlockedTagsStore?.load();
  }

  Future<List<VideoDownloadOption>> videoOptions(FeedItem item) async {
    await _loadRules();
    return _videos.options(item);
  }

  @override
  Future<FeedItem> prepareVideo(FeedItem item, String quality) async {
    await _loadRules();
    return (await _videos.select(item, quality)).item;
  }

  @override
  Future<bool> isAlreadySaved(DownloadTask task) async {
    try {
      return await (await repository()).isSaved(task.mediaUrl);
    } on Exception {
      // 查重失败不阻止继续执行，真正保存时会再次校验。
      return false;
    }
  }

  @override
  Future<DownloadExecutionResult> download(
    DownloadTask task,
    DownloadTaskControl control,
  ) async {
    if (control.isCancelled) throw const DownloadCancelledException();
    final item = _itemFor(task);
    await _loadRules();
    _ensureAllowed(item, task);
    final repo = await repository();
    return task.kind == MediaKind.video
        ? _downloadVideo(repo, item, task, control)
        : _downloadImage(repo, item, task, control);
  }

  FeedItem _itemFor(DownloadTask task) => FeedItem(
        id: task.itemId,
        pluginAccess: task.pluginAccess,
        source: task.source,
        kind: task.kind,
        rating: task.rating,
        mediaUrl: task.mediaUrl,
        pageUrl: task.pageUrl,
        authorName: task.authorName,
        tags: task.tags,
        publishedAt: task.createdAt,
        title: task.title.isEmpty ? null : task.title,
      );

  static String? _pluginIdFromItemId(String itemId) {
    if (!itemId.startsWith('plugin:')) return null;
    final rest = itemId.substring('plugin:'.length);
    final sep = rest.indexOf(':');
    if (sep <= 0) return null;
    return rest.substring(0, sep);
  }

  DownloadTaskFailure? _policyFailure(FeedItem item, DownloadTask task) {
    if (item.source.isOnlineOnly) {
      return const DownloadTaskFailure(
        '这个来源只能在线播放，不提供保存。',
        kind: DownloadFailureKind.policyBlocked,
      );
    }
    final page = Uri.tryParse(task.pageUrl);
    final media = Uri.tryParse(task.mediaUrl);
    if ((page != null && isStreamingOnlySite(page)) ||
        (media != null && isStreamingOnlySite(media))) {
      return const DownloadTaskFailure(
        streamingOnlyMessage,
        kind: DownloadFailureKind.policyBlocked,
      );
    }
    final rules = customBlockedTagsStore?.toRules() ?? const ContentRules();
    if (!rules.isAllowedByBlacklist(item)) {
      return const DownloadTaskFailure(
        '这条内容未通过屏蔽规则检查，不能保存。',
        kind: DownloadFailureKind.policyBlocked,
      );
    }
    if (item.isPluginWork &&
        (item.rating == ContentRating.adult ||
            item.hasExplicitAdultRating ||
            item.pluginAccess?.detailTags.any(rules.isBlocked) == true)) {
      return const DownloadTaskFailure(
        '这条内容未通过屏蔽规则检查，不能保存。',
        kind: DownloadFailureKind.policyBlocked,
      );
    }
    return null;
  }

  DownloadTaskFailure? _sourceStateFailure(FeedItem item, DownloadTask task) {
    if (item.isPluginWork) {
      final store = sourcesStore;
      final pluginId = _pluginIdFromItemId(task.itemId);
      if (store != null && pluginId != null) {
        final installed = store.installedPlugins
            .where((entry) => entry.current.id == pluginId)
            .firstOrNull;
        if (installed == null || !installed.enabled) {
          return const DownloadTaskFailure(
            '当前来源已停用或卸载，无法继续下载。',
            kind: DownloadFailureKind.sourceUnavailable,
          );
        }
      }
      if (task.needsPluginAccess) {
        return const DownloadTaskFailure(
          '插件授权已失效，请回到作品重新下载。',
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
      final scope = task.pluginAccess?.cacheScope;
      if (store != null &&
          scope != null &&
          !store.prefs.pluginRuntimes.any(
            (runtime) => identical(runtime, scope) && runtime.enabled,
          )) {
        return const DownloadTaskFailure(
          '来源已更新，请回到作品重新确认。',
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
      if (task.pluginAccess?.active != true) {
        return const DownloadTaskFailure(
          '插件授权已失效，请回到作品重新下载。',
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
      return null;
    }
    if (item.kind == MediaKind.video &&
        item.source == SourceId.danbooru &&
        sourcesStore != null &&
        !sourcesStore!.prefs.enableDanbooru) {
      return const DownloadTaskFailure(
        '当前来源已停用，无法继续下载。',
        kind: DownloadFailureKind.sourceUnavailable,
      );
    }
    return null;
  }

  void _ensureAllowed(FeedItem item, DownloadTask task) {
    final failure =
        _policyFailure(item, task) ?? _sourceStateFailure(item, task);
    if (failure != null) throw failure;
  }

  DownloadFailureKind _imageFailureKind(
    FeedItem item,
    DownloadTask task,
    ImageDownloadException error,
  ) {
    final state = _policyFailure(item, task) ?? _sourceStateFailure(item, task);
    if (state != null) return state.kind;
    final message = error.message;
    if (message.contains('屏蔽') ||
        message.contains('仅支持在线播放') ||
        message.contains('未通过保存检查') ||
        message.contains('未通过来源校验')) {
      return DownloadFailureKind.policyBlocked;
    }
    if (message.contains('暂不可用') || message.contains('无法核验')) {
      return DownloadFailureKind.reconfirmRequired;
    }
    return DownloadFailureKind.retryable;
  }

  DownloadTaskFailure _classifyVideoFailure(
    FeedItem item,
    DownloadTask task,
    DownloadTaskFailure error,
  ) {
    final state = _policyFailure(item, task) ?? _sourceStateFailure(item, task);
    if (state != null) return state;
    if (error.kind != DownloadFailureKind.retryable) return error;
    final message = error.message;
    if (message == '原下载档位已不可用，请回到作品重新选择。' ||
        message == '作品文件已变化，请回到作品重新选择。' ||
        message == '这条作品没有可确认的下载许可。') {
      return DownloadTaskFailure(
        message,
        kind: DownloadFailureKind.reconfirmRequired,
      );
    }
    final statusMatch = RegExp(r'HTTP ([0-9]{3})').firstMatch(message);
    if (statusMatch != null) {
      final code = int.tryParse(statusMatch.group(1)!);
      if (code == 401 || code == 403 || code == 404 || code == 410) {
        return DownloadTaskFailure(
          message,
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
    }
    return error;
  }

  Future<DownloadExecutionResult> _downloadImage(
    SavedRepository repo,
    FeedItem item,
    DownloadTask task,
    DownloadTaskControl control,
  ) async {
    final saver = FeedImageSaver(
      repository: repo,
      customBlockedTagsStore: customBlockedTagsStore,
      client: _client,
    );
    try {
      final outcome =
          await saver.save(item, canAccess: () => !control.isCancelled);
      if (control.isCancelled) throw const DownloadCancelledException();
      if (outcome == SaveOutcome.alreadySaved) {
        return const DownloadExecutionResult(alreadySaved: true);
      }
      final saved = await repo.database.findByMediaUrl(task.mediaUrl);
      return DownloadExecutionResult(savedItemId: saved?.id.toString());
    } on ImageDownloadException catch (error) {
      throw DownloadTaskFailure(
        error.message,
        kind: _imageFailureKind(item, task, error),
      );
    }
  }

  Future<DownloadExecutionResult> _downloadVideo(
    SavedRepository repo,
    FeedItem item,
    DownloadTask task,
    DownloadTaskControl control,
  ) async {
    await sourcesStore?.load();
    if (control.isCancelled) throw const DownloadCancelledException();
    final VideoDownloadOption selected;
    try {
      selected = await _videos.select(item, task.videoQuality);
    } on DownloadTaskFailure catch (error) {
      throw _classifyVideoFailure(item, task, error);
    } on TimeoutException {
      throw const DownloadTaskFailure(
        '确认下载许可超时，请稍后重试。',
        kind: DownloadFailureKind.retryable,
      );
    } on SocketException {
      throw const DownloadTaskFailure(
        '连接失败，请检查网络后重试。',
        kind: DownloadFailureKind.retryable,
      );
    } on Exception {
      final state =
          _policyFailure(item, task) ?? _sourceStateFailure(item, task);
      if (state != null) throw state;
      throw const DownloadTaskFailure(
        '暂时无法确认视频下载许可，请回到作品重试。',
        kind: DownloadFailureKind.reconfirmRequired,
      );
    }
    if (control.isCancelled) throw const DownloadCancelledException();
    final token = VideoDownloadCancelToken();
    final watcher = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (control.isCancelled) token.cancel();
    });
    final saver = VideoSaver(
      repository: repo,
      customBlockedTagsStore: customBlockedTagsStore,
      client: _client,
    );
    try {
      final outcome = await saver.save(
        selected.item,
        transferUrl: selected.url,
        canAccess: () => !control.isCancelled && _videos.allows(selected.item),
        allowedDownloadUri: (uri) =>
            !control.isCancelled &&
            _videos.allows(selected.item) &&
            (selected.item.isPluginWork
                ? uri == selected.url
                : VideoDownloadCatalog.isDownloadUri(uri)),
        expectHls: selected.quality.startsWith('hls:'),
        revalidate: selected.item.isPluginWork
            ? null
            : () async {
                final fresh =
                    await _videos.select(selected.item, selected.quality);
                if (fresh.url.host != selected.url.host ||
                    fresh.url.path != selected.url.path) {
                  throw const DownloadTaskFailure(
                    '作品文件已变化，请回到作品重新选择。',
                    kind: DownloadFailureKind.reconfirmRequired,
                  );
                }
                return fresh.item;
              },
        headers: networkMediaHeaders(
          mediaUrl: selected.url.toString(),
          pageUrl: task.pageUrl,
        ),
        onProgress: (progress) => control.report(
          progress.receivedBytes,
          progress.totalBytes ?? 0,
        ),
        cancelToken: token,
      );
      if (control.isCancelled) throw const DownloadCancelledException();
      if (outcome == SaveOutcome.alreadySaved) {
        return const DownloadExecutionResult(alreadySaved: true);
      }
      final saved = await repo.database.findByMediaUrl(selected.item.mediaUrl);
      return DownloadExecutionResult(savedItemId: saved?.id.toString());
    } on VideoDownloadCancelled {
      throw const DownloadCancelledException();
    } on DownloadTaskFailure catch (error) {
      throw _classifyVideoFailure(selected.item, task, error);
    } on VideoDownloadException catch (error) {
      final state = _policyFailure(selected.item, task) ??
          _sourceStateFailure(selected.item, task);
      if (state != null) throw state;
      final policy = error.message.contains('屏蔽') ||
          error.message.contains('仅支持在线播放') ||
          error.message.contains('不允许');
      throw DownloadTaskFailure(
        error.message,
        kind: policy
            ? DownloadFailureKind.policyBlocked
            : DownloadFailureKind.retryable,
      );
    } on FileSystemException {
      throw const DownloadTaskFailure(
        '写入收藏目录失败，请检查可用空间后重试。',
        kind: DownloadFailureKind.retryable,
      );
    } on TimeoutException {
      throw const DownloadTaskFailure(
        '下载超时，请检查网络后重试。',
        kind: DownloadFailureKind.retryable,
      );
    } on SocketException {
      throw const DownloadTaskFailure(
        '连接失败，请检查网络后重试。',
        kind: DownloadFailureKind.retryable,
      );
    } finally {
      watcher.cancel();
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
