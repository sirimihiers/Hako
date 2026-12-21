import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../shared/bounded_http.dart';
import '../../shared/local_media_exporter.dart';
import '../../shared/media_headers.dart';
import '../saved/data/saved_repository.dart';
import '../video/video_link.dart';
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
  if (item.isPluginWork) {
    final access = item.pluginAccess;
    if (item.kind != MediaKind.image ||
        item.source != SourceId.custom ||
        access == null ||
        access.workId != item.id ||
        !access.canSaveLocally ||
        item.rating == ContentRating.adult ||
        item.hasExplicitAdultRating ||
        !item.tags.any((tag) => tag.trim().isNotEmpty) ||
        access.detailTags.any(rules.isBlocked) ||
        !contentBlockPreferences.value
            .allows(item, tags: [...item.tags, ...access.detailTags]) ||
        isStreamingOnlySite(Uri.tryParse(item.pageUrl) ?? Uri())) {
      throw const ImageDownloadException('该插件作品未通过保存检查。');
    }
  }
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

/// Resolve an original under the live grant. The list cover may be replaced
/// by a detail result. Never fall back to a preview or another gallery page.
Future<({String handle, FeedItem stored})> _pluginOriginal(
    FeedItem item, String? selected, void Function() check) async {
  check();
  final access = item.pluginAccess!;
  final pages = await access.gallery(() => access.canSaveLocally);
  check();
  final handle = selected == null ||
          (selected == item.mediaUrl && !pages.contains(selected))
      ? pages.firstOrNull
      : selected;
  if (handle == null || !pages.contains(handle)) {
    throw const ImageDownloadException('该页原图暂不可用。');
  }
  final url = access.originalImageUrl(handle);
  if (url == null || isStreamingOnlySite(Uri.parse(url))) {
    throw const ImageDownloadException('原图未通过来源校验。');
  }
  final key =
      sha256.convert(utf8.encode('${item.id}/${pages.indexOf(handle)}'));
  final stored = item.copyWithMediaUrl(
    reusableOnlineImageLink(url) ?? 'https://reference.invalid/$key',
    page: reusableOnlineWorkPage(item.pageUrl) ?? '',
    tags: List.unmodifiable({...item.tags, ...access.detailTags}),
  );
  return (handle: handle, stored: stored);
}

Future<Uint8List> _readPluginImage(
    FeedItem item, String handle, void Function() check) async {
  check();
  final access = item.pluginAccess!;
  final bytes = await access.readImage(handle, () => access.canSaveLocally);
  check();
  if (bytes.length > FeedImageSaver.maxBytes ||
      LocalMediaExporter.rasterExtension(bytes) == null) {
    throw const ImageDownloadException('返回的图片格式或大小不符合保存要求。');
  }
  return bytes;
}

Future<String> exportFeedImage(
  FeedItem item, {
  required bool Function() canAccess,
  CustomBlockedTagsStore? customBlockedTagsStore,
  String? knownOriginalUrl,
  Future<String?> Function()? resolvePixiv,
}) async {
  void check() => checkFeedImageAccess(item,
      customBlockedTagsStore: customBlockedTagsStore, canAccess: canAccess);
  check();
  final exporter = LocalMediaExporter.instance;
  if (item.isPluginWork) {
    final original = await _pluginOriginal(item, knownOriginalUrl, check);
    final bytes = await _readPluginImage(item, original.handle, check);
    return (await exporter.saveImageBytesToGallery(bytes, checkAccess: check))
        .message;
  }
  final url = await originalFeedImageDownloadUrl(item,
      knownOriginalUrl: knownOriginalUrl, resolvePixiv: resolvePixiv);
  check();
  return (await exporter.saveNetworkImageToGallery(url,
          referer: item.pageUrl.isEmpty ? null : item.pageUrl))
      .message;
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
    if (item.isPluginWork) {
      return (await savePluginOriginal(item, canAccess: canAccess)).outcome;
    }
    final alreadySaved = await repository.isSaved(item.mediaUrl);
    checkAccess();
    if (alreadySaved) return SaveOutcome.alreadySaved;

    final uri = Uri.tryParse(item.mediaUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const ImageDownloadException('图片地址无效。');
    }

    final http.StreamedResponse response;
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll(
          networkMediaHeaders(
            mediaUrl: item.mediaUrl,
            pageUrl: item.pageUrl,
          ),
        );
      response = await sendWithTimeout(
        _client,
        request,
        timeout: const Duration(seconds: 30),
      );
    } on TimeoutException {
      throw const ImageDownloadException('连接超时，请稍后重试。');
    } on http.ClientException {
      throw const ImageDownloadException('连接失败，请检查网络后重试。');
    } on SocketException {
      throw const ImageDownloadException('连接失败，请检查网络后重试。');
    } catch (_) {
      throw const ImageDownloadException('连接失败，请检查网络后重试。');
    }

    if (response.statusCode != 200) {
      discardHttpResponse(response);
      throw ImageDownloadException('下载失败（HTTP ${response.statusCode}）');
    }

    final contentType = _contentTypeOf(response.headers).toLowerCase();
    final lowerPath = uri.path.toLowerCase();
    final isOctetImage = contentType.startsWith('application/octet-stream') &&
        _imageExts.any(lowerPath.endsWith);
    if (!contentType.startsWith('image/') && !isOctetImage) {
      discardHttpResponse(response);
      throw const ImageDownloadException('返回的不是图片。');
    }

    final Uint8List bytes;
    try {
      bytes = await readBoundedHttpBytes(
        response,
        maxBytes: maxBytes,
        chunkTimeout: const Duration(seconds: 30),
      );
    } on HttpBodyTooLargeException {
      throw const ImageDownloadException('图片超过 40 MB，已跳过。');
    } on TimeoutException {
      throw const ImageDownloadException('下载超时，请稍后重试。');
    } catch (_) {
      throw const ImageDownloadException('下载失败，请稍后重试。');
    }
    if (bytes.isEmpty) throw const ImageDownloadException('图片文件是空的。');

    checkAccess();
    return repository.save(item: item, bytes: bytes);
  }

  Future<({SaveOutcome outcome, String hash, FeedItem stored})>
      savePluginOriginal(FeedItem item,
          {String? handle, bool Function()? canAccess}) async {
    if (!item.isPluginWork) throw const ImageDownloadException('无法核验作品来源。');
    void check() => checkFeedImageAccess(item,
        customBlockedTagsStore: customBlockedTagsStore, canAccess: canAccess);
    final original = await _pluginOriginal(item, handle, check);
    final existing =
        await repository.database.findByMediaUrl(original.stored.mediaUrl);
    check();
    if (existing != null) {
      return (
        outcome: SaveOutcome.alreadySaved,
        hash: existing.sha256,
        stored: original.stored
      );
    }
    final bytes = await _readPluginImage(item, original.handle, check);
    final outcome = await repository.save(
        item: original.stored, bytes: bytes, checkAccess: check);
    return (
      outcome: outcome,
      hash: sha256.convert(bytes).toString(),
      stored: original.stored
    );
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
