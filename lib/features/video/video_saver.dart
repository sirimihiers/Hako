import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../discover/data/content_rules.dart';
import '../discover/model/feed_item.dart';
import '../discover/model/source_capabilities.dart';
import '../saved/data/saved_repository.dart';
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

    final downloaded = await VideoDownloader(
      client: _client,
      tempDirectory: repository.tempDirectory,
      allowedDownloadUri: allowedDownloadUri,
      expectHls: expectHls,
    ).download(
      transferUrl ?? Uri.parse(item.mediaUrl),
      headers: headers,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    try {
      _checkAccess(item, canAccess);
      final thumbnail = await _fetchThumbnail(item.thumbnailUrl, headers);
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
      );
    } catch (_) {
      if (await downloaded.file.exists()) await downloaded.file.delete();
      rethrow;
    }
  }

  void _checkAccess(FeedItem item, bool Function()? canAccess) {
    final rules = customBlockedTagsStore?.toRules() ?? const ContentRules();
    if (item.rating == ContentRating.adult ||
        !rules.isAllowedByBlacklist(item) ||
        canAccess?.call() == false) {
      throw const VideoDownloadException('这条内容不符合保存规则，不能保存。');
    }
  }

  /// 缩略图只是列表里的预览图。取不到就不存，视频本身照常保存，已保存页会显示占位图标。
  Future<Uint8List?> _fetchThumbnail(
    String? url,
    Map<String, String> headers,
  ) async {
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    try {
      final response = await _client.get(
        uri,
        headers: headers.isEmpty ? null : headers,
      );
      final isImage = (response.headers['content-type'] ?? '')
          .toLowerCase()
          .startsWith('image/');
      if (response.statusCode != 200 ||
          !isImage ||
          response.bodyBytes.isEmpty ||
          response.bodyBytes.length > _maxThumbnailBytes) {
        return null;
      }
      return response.bodyBytes;
    } on http.ClientException {
      return null;
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
