import 'dart:async';
import 'dart:convert';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import '../../shared/bounded_http.dart';
import '../../shared/media_headers.dart';
import '../discover/data/content_rules.dart';
import '../discover/model/feed_item.dart';
import '../saved/data/download_manager.dart';
import '../saved/data/saved_repository.dart'
    show reusableOnlineImageLink, reusableOnlineWorkPage;
import 'hls_playlist.dart';
import 'video_download_exception.dart';
import 'video_link.dart';

const _denied = DownloadTaskFailure(
  '这条作品没有可确认的下载许可。',
  kind: DownloadFailureKind.policyBlocked,
);
const _missing = DownloadTaskFailure(
  '原下载档位已不可用，请回到作品重新选择。',
  kind: DownloadFailureKind.reconfirmRequired,
);

/// 地址只在本次请求中使用。任务和收藏记录仅使用作品页与下载档位组成的稳定标识。
class VideoDownloadOption {
  const VideoDownloadOption(
      {required this.item, required this.url, required this.quality});

  final FeedItem item;
  final Uri url;
  final String quality;

  String get label => videoQualityLabel(quality);
}

/// 只接受站方作品页为本作品列出的下载入口。播放地址不能授予下载权限。
class VideoDownloadCatalog {
  VideoDownloadCatalog({
    required this.client,
    required this.enabled,
    required this.rules,
  });

  final http.Client client;
  final bool Function() enabled;
  final ContentRules Function() rules;

  bool allows(FeedItem item) {
    if (item.isPluginWork) return allowsPlugin(item, rules());
    if (item.source != SourceId.danbooru ||
        item.kind != MediaKind.video ||
        !item.hasVerifiedOriginal ||
        !enabled() ||
        item.rating == ContentRating.adult ||
        item.hasExplicitAdultRating ||
        !item.tags.any((tag) => tag.trim().isNotEmpty) ||
        !rules().isAllowedByBlacklist(item)) {
      return false;
    }
    final id = RegExp(r'^danbooru:([1-9]\d*)$').firstMatch(item.id)?.group(1);
    final media = Uri.tryParse(item.mediaUrl);
    return id != null &&
        item.pageUrl == 'https://danbooru.donmai.us/posts/$id' &&
        media != null &&
        isDownloadUri(media);
  }

  static bool isDownloadUri(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      uri.host.endsWith('.donmai.us') &&
      !isStreamingOnlySite(uri);

  static bool allowsPlugin(FeedItem item, ContentRules rules) {
    final grant = item.pluginAccess;
    final media = Uri.tryParse(item.mediaUrl);
    return item.isPluginWork &&
        item.source == SourceId.custom &&
        item.kind == MediaKind.video &&
        item.hasVerifiedOriginal &&
        grant != null &&
        grant.canSaveLocally &&
        grant.workId == item.id &&
        grant.reusableMediaUrl == item.mediaUrl &&
        item.rating != ContentRating.adult &&
        !item.hasExplicitAdultRating &&
        item.tags.any((tag) => tag.trim().isNotEmpty) &&
        rules.isAllowedByBlacklist(item) &&
        !grant.detailTags.any(rules.isBlocked) &&
        contentBlockPreferences.value
            .allows(item, tags: [...item.tags, ...grant.detailTags]) &&
        (item.pageUrl.isEmpty ||
            (reusableOnlineWorkPage(item.pageUrl) != null &&
                !isStreamingOnlySite(Uri.parse(item.pageUrl)))) &&
        media != null &&
        !isStreamingOnlySite(media) &&
        reusableOnlineImageLink(item.mediaUrl) != null &&
        RegExp(r'\.(mp4|webm)$', caseSensitive: false).hasMatch(media.path);
  }

  Future<VideoDownloadOption> select(FeedItem item, String? quality) async {
    final choices = await options(item);
    for (final choice in choices) {
      if (quality == choice.quality) return choice;
      // 旧版任务没有档位字段，仅在原下载地址完全吻合时恢复。
      if (quality == null && item.mediaUrl == choice.url.toString()) {
        return choice;
      }
    }
    throw _missing;
  }

  Future<List<VideoDownloadOption>> options(FeedItem item) async {
    if (!allows(item)) throw _denied;
    if (item.isPluginWork) {
      await item.pluginAccess!.verifyVideoDownload();
      if (!allows(item)) throw _denied;
      final url = Uri.parse(item.mediaUrl);
      final format = url.path.toLowerCase().endsWith('.webm') ? 'webm' : 'mp4';
      return [
        VideoDownloadOption(
          item: item.copyWithMediaUrl(item.mediaUrl,
              tags: List.unmodifiable(
                  {...item.tags, ...item.pluginAccess!.detailTags})),
          url: url,
          quality: '$format:original',
        ),
      ];
    }
    final page = Uri.parse(item.pageUrl);
    final document = html.parse(await _read(page));
    final info = document.querySelector('.image-container');
    if (info == null ||
        info.attributes['data-id'] != page.pathSegments.last ||
        RegExp(r'\b(banned|deleted|flagged)\b')
            .hasMatch(info.attributes['data-flags'] ?? '')) {
      throw _denied;
    }
    final freshTags = (info.attributes['data-tags'] ?? '').trim();
    final rating = switch (info.attributes['data-rating']) {
      'g' => item.rating,
      's' || 'q' => ContentRating.sensitive,
      _ => throw _denied,
    };
    final tags = {...item.tags, ...freshTags.split(RegExp(r'\s+'))}.toList();
    if (freshTags.isEmpty || tags.any(rules().isBlocked) || !allows(item)) {
      throw _denied;
    }
    final choices = <String, VideoDownloadOption>{};
    void add(Uri uri, String format, int? width, int? height) {
      if (!isDownloadUri(uri)) return;
      final size =
          width == null || height == null ? 'original' : '${width}x$height';
      final quality = '$format:$size';
      choices.putIfAbsent(
          quality,
          () => VideoDownloadOption(
                quality: quality,
                url: uri,
                item: FeedItem(
                  id: item.id,
                  source: item.source,
                  kind: item.kind,
                  authorName: item.authorName,
                  title: item.title,
                  rating: rating,
                  tags: tags,
                  publishedAt: item.publishedAt,
                  width: width,
                  height: height,
                  pageUrl: item.pageUrl,
                  mediaUrl:
                      page.replace(fragment: 'download-$quality').toString(),
                ),
              ));
    }

    final links =
        document.querySelectorAll('#post-option-download a[download][href]');
    VideoDownloadException? variantFormatFailure;
    var hasPolicyRejectedCandidate = false;
    for (final link in links) {
      if (['data-drm', 'data-live', 'data-encrypted']
          .any(link.attributes.containsKey)) {
        hasPolicyRejectedCandidate = true;
        continue;
      }
      final url = page.resolve(link.attributes['href']!);
      if (!isDownloadUri(url)) {
        hasPolicyRejectedCandidate = true;
        continue;
      }
      final path = url.path.toLowerCase();
      final dims = links.length == 1 ? info : link;
      final width = _dimension(dims.attributes['data-width']);
      final height = _dimension(dims.attributes['data-height']);
      if (path.endsWith('.mp4') || path.endsWith('.webm')) {
        if (links.length > 1 && (width == null || height == null)) continue;
        add(url, path.split('.').last, width, height);
      } else if (path.endsWith('.m3u8')) {
        final playlist = parseHlsPlaylist(await _read(url), url);
        if (playlist is HlsMediaPlaylist) {
          if (playlist.segments.every(isDownloadUri)) {
            add(url, 'hls', width, height);
          } else {
            hasPolicyRejectedCandidate = true;
          }
        } else if (playlist is HlsMasterPlaylist) {
          for (final variant in playlist.variants) {
            if (!isDownloadUri(variant.url)) {
              hasPolicyRejectedCandidate = true;
              continue;
            }
            if (variant.width == null || variant.height == null) {
              continue;
            }
            if (!allows(item)) throw _denied;
            try {
              final media =
                  parseHlsPlaylist(await _read(variant.url), variant.url);
              if (media is HlsMediaPlaylist) {
                if (media.segments.every(isDownloadUri)) {
                  add(variant.url, 'hls', variant.width, variant.height);
                } else {
                  hasPolicyRejectedCandidate = true;
                }
              }
            } on VideoDownloadException catch (error) {
              // 直播、加密或不支持的分片格式不参与选档；仅在所有候选均因格式失效且
              // 不存在策略拒绝候选时，按 reconfirmRequired 归类。
              variantFormatFailure ??= error;
            }
          }
        }
      }
    }
    if (!allows(item) || tags.any(rules().isBlocked)) {
      throw _denied;
    }
    if (choices.isEmpty) {
      if (variantFormatFailure != null && !hasPolicyRejectedCandidate) {
        throw DownloadTaskFailure(
          variantFormatFailure.message,
          kind: DownloadFailureKind.reconfirmRequired,
        );
      }
      throw _denied;
    }
    return choices.values.toList();
  }

  static int? _dimension(String? text) {
    final value = int.tryParse(text ?? '');
    return value != null && value > 0 && value < 100000 ? value : null;
  }

  Future<String> _read(Uri url) async {
    if (!isDownloadUri(url) || !enabled()) throw _denied;
    final request = http.Request('GET', url)
      ..followRedirects = false
      ..headers['User-Agent'] = hakoUserAgent;
    const timeout = Duration(seconds: 10);
    final response = await sendWithTimeout(client, request, timeout: timeout);
    if (response.statusCode != 200) {
      final status = response.statusCode;
      discardHttpResponse(response);
      final kind = switch (status) {
        401 || 403 || 404 || 410 => DownloadFailureKind.reconfirmRequired,
        _ => DownloadFailureKind.retryable,
      };
      throw DownloadTaskFailure(
        '无法确认下载许可（HTTP $status）。',
        kind: kind,
      );
    }
    try {
      final bytes = await readBoundedHttpBytes(
        response,
        maxBytes: 2 * 1024 * 1024,
        chunkTimeout: timeout,
      );
      return utf8.decode(bytes);
    } on HttpBodyTooLargeException {
      throw _denied;
    }
  }
}
