import 'dart:io';

import 'package:http/http.dart' as http;

import '../../shared/media_headers.dart';
import '../saved/data/saved_repository.dart';
import 'data/content_rules.dart';
import 'data/pixiv_original_resolver.dart';
import 'model/feed_item.dart';
import 'model/source_capabilities.dart';

/// 发现页图片下载失败原因，可直接展示给用户。
class ImageDownloadException implements Exception {
  const ImageDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 校验图库导出与收藏共用的标签规则，可叠加详情页掌握的跨来源证据。
void checkFeedImageAccess(
  FeedItem item, {
  CustomBlockedTagsStore? customBlockedTagsStore,
  bool Function()? canAccess,
}) {
  if (item.source.isOnlineOnly) {
    throw const ImageDownloadException('此来源仅支持在线播放。');
  }
  final rules = customBlockedTagsStore?.toRules() ?? const ContentRules();
  if (customBlockedTagsStore?.loaded == false ||
      !rules.isAllowedByBlacklist(item) ||
      canAccess?.call() == false) {
    throw const ImageDownloadException('这条内容未通过屏蔽规则检查，不能保存。');
  }
}

/// Obtain a real original for an explicit download only. Never silently
/// export a Pixiv thumbnail or master as the original.
Future<String> originalFeedImageDownloadUrl(
  FeedItem item, {
  String? knownOriginalUrl,
  Future<String?> Function()? resolvePixiv,
}) async {
  if (RegExp(r'^pixiv:[0-9]+$').hasMatch(item.id)) {
    final original = pixivOriginalUrl(knownOriginalUrl) ??
        pixivOriginalUrl(item.mediaUrl) ??
        pixivOriginalUrl(await resolvePixiv?.call());
    if (original == null) {
      throw const ImageDownloadException('暂未获取 Pixiv 原图，请打开作品页或稍后重试。');
    }
    return original;
  }
  return item.mediaUrl;
}

/// 保存发现页的一张图片条目：先查去重、下载校验，再按 SHA-256 写入本地收藏库。
class FeedImageSaver {
  FeedImageSaver({
    required this.repository,
    this.customBlockedTagsStore,
    http.Client? client,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null;

  final SavedRepository repository;
  final CustomBlockedTagsStore? customBlockedTagsStore;
  final http.Client _client;
  final bool _ownsClient;

  /// 单张图片上限 40 MB。
  static const maxBytes = 40 * 1024 * 1024;

  static const _imageExts = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};

  Future<SaveOutcome> save(FeedItem item, {bool Function()? canAccess}) async {
    if (item.kind != MediaKind.image) {
      throw ArgumentError.value(item.kind, 'item.kind', '只能保存图片条目');
    }
    void checkAccess() => checkFeedImageAccess(
          item,
          customBlockedTagsStore: customBlockedTagsStore,
          canAccess: canAccess,
        );
    checkAccess();
    final alreadySaved = await repository.isSaved(item.mediaUrl);
    checkAccess();
    if (alreadySaved) {
      return SaveOutcome.alreadySaved;
    }

    final uri = Uri.tryParse(item.mediaUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const ImageDownloadException('图片地址无效。');
    }

    final http.Response response;
    try {
      response = await _client
          .get(
            uri,
            headers: networkMediaHeaders(
              mediaUrl: item.mediaUrl,
              pageUrl: item.pageUrl,
            ),
          )
          .timeout(const Duration(seconds: 30));
    } on http.ClientException catch (e) {
      throw ImageDownloadException('连接失败：${e.message}');
    } on SocketException catch (e) {
      throw ImageDownloadException('连接失败：${e.message}');
    }

    if (response.statusCode != 200) {
      throw ImageDownloadException('下载失败（HTTP ${response.statusCode}）');
    }

    final contentType = _contentTypeOf(response.headers).toLowerCase();
    final lowerPath = uri.path.toLowerCase();
    final isOctetImage = contentType.startsWith('application/octet-stream') &&
        _imageExts.any(lowerPath.endsWith);
    if (!contentType.startsWith('image/') && !isOctetImage) {
      throw ImageDownloadException(
        '返回的不是图片（${contentType.isEmpty ? '未知类型' : contentType}）',
      );
    }

    final bytes = response.bodyBytes;
    if (bytes.isEmpty) throw const ImageDownloadException('图片文件是空的。');
    if (bytes.length > maxBytes) {
      throw const ImageDownloadException('图片超过 40 MB，已跳过。');
    }

    checkAccess();
    return repository.save(item: item, bytes: bytes);
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

String _contentTypeOf(Map<String, String> headers) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == 'content-type') return entry.value;
  }
  return '';
}
