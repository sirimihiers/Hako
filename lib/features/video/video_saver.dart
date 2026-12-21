import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../discover/data/content_rules.dart';
import '../discover/data/feed_source.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../saved/data/saved_repository.dart';
import '../../shared/bounded_http.dart';
import '../../shared/media_headers.dart';
import 'video_download_catalog.dart';
import 'video_download_exception.dart';
import 'video_downloader.dart';
import 'video_link.dart';

/// 缩略图是一张图，不会大。超过这个大小就不要了。
const _maxThumbnailBytes = 5 * 1024 * 1024;

/// 保存一条视频条目：下载（边下边写盘）、校验、写进收藏库。
///
/// 下载前先查：地址已经保存过就不再下载。和图片一样，成人内容和命中标签黑名单的内容不保存。
class VideoSaver {
  VideoSaver({
    required this.repository,
    http.Client? client,
    this.customBlockedTagsStore,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final SavedRepository repository;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final http.Client _client;
  final bool _ownsClient;

  Future<SaveOutcome> save(
    FeedItem item, {
    Map<String, String> headers = const {},
    void Function(VideoDownloadProgress progress)? onProgress,
    VideoDownloadCancelToken? cancelToken,
    bool Function()? canAccess,
    Uri? transferUrl,
    bool Function(Uri uri)? allowedDownloadUri,
    bool? expectHls,
    Future<FeedItem> Function()? revalidate,
  }) async {
    if (item.kind != MediaKind.video) {
      throw ArgumentError.value(item.kind, 'item.kind', '只能保存视频条目');
    }
    if (item.source.isOnlineOnly ||
        isStreamingOnlySite(Uri.parse(item.pageUrl)) ||
        isStreamingOnlySite(Uri.parse(item.mediaUrl))) {
      throw const VideoDownloadException(streamingOnlyMessage);
    }
    await customBlockedTagsStore?.load();
    _checkAccess(item, canAccess);
    final alreadySaved = await repository.isSaved(item.mediaUrl);
    _checkAccess(item, canAccess);
    if (alreadySaved) return SaveOutcome.alreadySaved;

    final url = transferUrl ?? Uri.parse(item.mediaUrl);
    final plugin = item.isPluginWork;
    if (plugin && (url.toString() != item.mediaUrl || expectHls == true)) {
      throw const VideoDownloadException('插件视频文件与作品不符。');
    }
    Future<void> verifyFile() async {
      try {
        await item.pluginAccess!.verifyVideoDownload();
      } on FeedSourceException {
        throw const VideoDownloadException('来源未能确认视频文件和下载许可。');
      }
      _checkAccess(item, canAccess);
    }

    if (plugin && transferUrl == null) await verifyFile();
    final fileClient = plugin ? item.pluginAccess!.openVideoClient() : null;
    final watcher = fileClient == null
        ? null
        : Timer.periodic(
            const Duration(milliseconds: 150),
            (timer) {
              if (item.pluginAccess?.canSaveLocally != true ||
                  cancelToken?.isCancelled == true ||
                  canAccess?.call() == false) {
                timer.cancel();
                fileClient.close();
              }
            },
          );
    final DownloadedVideo downloaded;
    try {
      downloaded = await VideoDownloader(
        client: fileClient ?? _client,
        tempDirectory: repository.tempDirectory,
        allowedDownloadUri: plugin
            ? (uri) =>
                uri == url &&
                item.pluginAccess!.canSaveLocally &&
                (allowedDownloadUri?.call(uri) ?? true)
            : allowedDownloadUri,
        expectHls: plugin ? false : expectHls,
      ).download(
        url,
        headers: plugin ? const {} : headers,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );
    } on TimeoutException {
      throw const VideoDownloadException('视频下载超时，请重试。');
    } finally {
      watcher?.cancel();
      fileClient?.close();
    }
    try {
      _checkAccess(item, canAccess);
      if (plugin) {
        final header = await downloaded.file
            .openRead(0, 12)
            .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk));
        final valid = url.path.toLowerCase().endsWith('.webm')
            ? header.length >= 4 &&
                header[0] == 0x1a &&
                header[1] == 0x45 &&
                header[2] == 0xdf &&
                header[3] == 0xa3
            : header.length >= 12 &&
                String.fromCharCodes(header, 4, 8) == 'ftyp';
        if (!valid) throw const VideoDownloadException('视频文件格式与来源声明不符。');
        await verifyFile();
        item = item.copyWithMediaUrl(item.mediaUrl,
            tags: List.unmodifiable(
                {...item.tags, ...item.pluginAccess!.detailTags}));
      }
      final thumbnail = plugin ? null : await _fetchThumbnail(item);
      _checkAccess(item, canAccess);
      if (revalidate != null) {
        final fresh = await revalidate();
        if (fresh.mediaUrl != item.mediaUrl ||
            fresh.id != item.id ||
            fresh.source != item.source ||
            fresh.pageUrl != item.pageUrl) {
          throw const VideoDownloadException('作品已变化，请重新选择。');
        }
        item = fresh;
        _checkAccess(item, canAccess);
      }
      return await repository.saveFile(
        item: item,
        file: downloaded.file,
        hash: downloaded.sha256,
        thumbnail: thumbnail,
        checkAccess: plugin ? () => _checkAccess(item, canAccess) : null,
      );
    } catch (_) {
      if (await downloaded.file.exists()) await downloaded.file.delete();
      rethrow;
    }
  }

  void _checkAccess(FeedItem item, bool Function()? canAccess) {
    final rules = customBlockedTagsStore?.toRules() ?? const ContentRules();
    if ((item.isPluginWork &&
            !VideoDownloadCatalog.allowsPlugin(item, rules)) ||
        item.rating == ContentRating.adult ||
        !rules.isAllowedByBlacklist(item) ||
        canAccess?.call() == false) {
      throw const VideoDownloadException('这条内容不符合保存规则，不能保存。');
    }
  }

  /// 缩略图只是列表里的预览图。取不到就不存，视频本身照常保存，已保存页会显示占位图标。
  ///
  /// 封面请求头按封面自身的地址与作品页面独立计算，不复用视频下载的请求头。
  Future<Uint8List?> _fetchThumbnail(FeedItem item) async {
    final url = item.thumbnailUrl;
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final headers = item.source == SourceId.browser
        ? browserMediaHeaders(mediaUrl: url, pageUrl: item.pageUrl)
        : networkMediaHeaders(mediaUrl: url, pageUrl: item.pageUrl);
    final http.StreamedResponse response;
    try {
      final request = http.Request('GET', uri);
      if (headers.isNotEmpty) request.headers.addAll(headers);
      response = await sendWithTimeout(
        _client,
        request,
        timeout: const Duration(seconds: 30),
      );
    } catch (_) {
      return null;
    }
    final isImage = (response.headers['content-type'] ?? '')
        .toLowerCase()
        .startsWith('image/');
    if (response.statusCode != 200 || !isImage) {
      discardHttpResponse(response);
      return null;
    }
    try {
      final bytes = await readBoundedHttpBytes(
        response,
        maxBytes: _maxThumbnailBytes,
        chunkTimeout: const Duration(seconds: 30),
      );
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
