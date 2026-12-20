import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../discover/data/content_rules.dart';
import '../discover/model/feed_item.dart';
import '../saved/data/saved_repository.dart';
import '../video/video_link.dart';
import '../video/video_saver.dart';
import '../../shared/media_headers.dart';
import 'page_scan.dart';
import 'save_rules.dart';

/// 下载失败的原因，文字直接显示给 yuu 看。
class DownloadException implements Exception {
  const DownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 一批图片与视频的保存结果。
class SaveReport {
  const SaveReport({
    required this.saved,
    required this.alreadySaved,
    required this.failures,
    this.savedVideos = 0,
  });

  final int saved;
  final int alreadySaved;

  /// 其中新下载并加入收藏库的视频数（包含在 [saved] 中）。
  final int savedVideos;

  /// 失败的媒体地址和原因。
  final List<String> failures;

  String get summary {
    final savedImages = saved - savedVideos;
    final parts = <String>[];
    if (savedVideos == 0) {
      parts.add('已下载 $saved 张并加入收藏库');
    } else if (savedImages == 0) {
      parts.add('已下载 $savedVideos 个视频并加入收藏库');
    } else {
      parts.add('已下载 $saved 项并加入收藏库（图片 $savedImages · 视频 $savedVideos）');
    }
    if (alreadySaved > 0) {
      parts.add(
        savedVideos == 0 ? '已在收藏库里 $alreadySaved 张' : '已在收藏库里 $alreadySaved 项',
      );
    }
    if (failures.isNotEmpty) {
      parts.add(
        savedVideos == 0
            ? '失败 ${failures.length} 张'
            : '失败 ${failures.length} 项',
      );
    }
    return '${parts.join('，')}。';
  }
}

/// 下载页面上勾选的图片和视频，并保存到收藏库。
///
/// 请求媒体时带上原页面地址作为 Referer。Pixiv 等站点没有它就不返回文件。
class CandidateSaver {
  CandidateSaver({
    required this.repository,
    required this.client,
    this.customBlockedTagsStore,
  });

  final SavedRepository repository;
  final http.Client client;
  final CustomBlockedTagsStore? customBlockedTagsStore;

  /// 单张图片的上限，防止误选超大文件。
  static const maxBytes = 40 * 1024 * 1024;

  /// 逐张下载并保存勾选的图片（保留兼容接口）。
  Future<SaveReport> saveAll({
    required PageScan scan,
    required List<ImageCandidate> selected,
  }) {
    return saveSelected(scan: scan, images: selected);
  }

  /// 逐项下载并保存勾选的图片与视频。单条失败不影响其余条目。
  Future<SaveReport> saveSelected({
    required PageScan scan,
    List<ImageCandidate> images = const [],
    List<VideoCandidate> videos = const [],
  }) async {
    final store =
        customBlockedTagsStore ?? createDefaultCustomBlockedTagsStore();
    try {
      await store.load();
      return await _saveSelected(scan, images, videos, store);
    } finally {
      if (customBlockedTagsStore == null) store.dispose();
    }
  }

  Future<SaveReport> _saveSelected(
    PageScan scan,
    List<ImageCandidate> images,
    List<VideoCandidate> videos,
    CustomBlockedTagsStore store,
  ) async {
    SaveBlocked? restriction() =>
        pageSaveRestriction(scan, customBlockedTagsStore: store);
    final blocked = restriction();
    if (blocked != null) {
      return SaveReport(
        saved: 0,
        alreadySaved: 0,
        failures: [blocked.reason],
      );
    }
    var saved = 0;
    var savedVideos = 0;
    var alreadySaved = 0;
    final failures = <String>[];
    final refererHeaders = {'Referer': scan.pageUrl.toString()};

    for (final image in images) {
      try {
        _checkSaveRules(restriction(), image.url);
        final bytes = await _download(image.url, referer: scan.pageUrl);
        _checkSaveRules(restriction(), image.url);
        final outcome = await repository.save(
          item: _feedItemForImage(scan, image),
          bytes: bytes,
        );
        if (outcome == SaveOutcome.saved) {
          saved++;
        } else {
          alreadySaved++;
        }
      } on Exception catch (error) {
        failures.add('${image.url}：$error');
      }
    }

    if (videos.isNotEmpty) {
      final videoSaver = VideoSaver(
        repository: repository,
        client: client,
        customBlockedTagsStore: store,
      );
      for (final video in videos) {
        try {
          _checkSaveRules(restriction(), video.url);
          final outcome = await videoSaver.save(
            _feedItemForVideo(scan, video),
            headers: refererHeaders,
            canAccess: () => restriction() == null,
          );
          if (outcome == SaveOutcome.saved) {
            saved++;
            savedVideos++;
          } else {
            alreadySaved++;
          }
        } on Exception catch (error) {
          failures.add('${video.url}：$error');
        }
      }
    }

    return SaveReport(
      saved: saved,
      alreadySaved: alreadySaved,
      failures: failures,
      savedVideos: savedVideos,
    );
  }

  void _checkSaveRules(SaveBlocked? restriction, Uri mediaUrl) {
    if (restriction != null) throw DownloadException(restriction.reason);
    if (isStreamingOnlySite(mediaUrl)) {
      throw const DownloadException(streamingOnlyMessage);
    }
  }

  Future<Uint8List> _download(Uri url, {required Uri referer}) async {
    final response = await client.get(
      url,
      headers: networkMediaHeaders(
        mediaUrl: url.toString(),
        pageUrl: referer.toString(),
      ),
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode == 403) {
      throw const DownloadException('站点拒绝下载（可能需要登录或受防盗链限制）');
    }
    if (response.statusCode != 200) {
      throw DownloadException('下载失败（HTTP ${response.statusCode}）');
    }
    final contentType = _contentTypeOf(response.headers);
    if (!contentType.toLowerCase().startsWith('image/')) {
      throw DownloadException('返回的不是图片（$contentType）');
    }
    final bytes = response.bodyBytes;
    if (bytes.isEmpty) throw const DownloadException('文件是空的');
    if (bytes.length > maxBytes) {
      throw const DownloadException('文件超过 40 MB，已跳过');
    }
    return bytes;
  }

  FeedItem _feedItemForImage(PageScan scan, ImageCandidate image) {
    return FeedItem(
      id: 'browser:${image.url}',
      source: SourceId.browser,
      kind: MediaKind.image,
      // 网页来源暂时不判断分级，统一按敏感处理，默认模糊。
      rating: ContentRating.sensitive,
      mediaUrl: image.url.toString(),
      pageUrl: scan.pageUrl.toString(),
      // 通用扫描拿不到作者，标为未知；Pixiv 等专门适配的页面会带上作者名。
      authorName: scan.authorName ?? '未知作者',
      tags: scan.tags,
      publishedAt: DateTime.now(),
      width: image.width,
      height: image.height,
    );
  }

  FeedItem _feedItemForVideo(PageScan scan, VideoCandidate video) {
    return FeedItem(
      id: 'browser:${video.url}',
      source: SourceId.browser,
      kind: MediaKind.video,
      rating: ContentRating.sensitive,
      mediaUrl: video.url.toString(),
      thumbnailUrl: video.posterUrl?.toString(),
      pageUrl: scan.pageUrl.toString(),
      authorName: scan.authorName ?? '未知作者',
      tags: scan.tags,
      publishedAt: DateTime.now(),
      width: video.width,
      height: video.height,
    );
  }
}

String _contentTypeOf(Map<String, String> headers) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == 'content-type') return entry.value;
  }
  return '';
}
