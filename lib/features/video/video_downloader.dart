import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../shared/bounded_http.dart';
import 'hls_playlist.dart';
import 'video_download_exception.dart';
import 'video_link.dart';

/// 单个视频最大 500 MB，超过就不保存。
const maxVideoBytes = 500 * 1024 * 1024;

/// 播放列表本身是文字，不会大。超过这个大小说明地址指向的不是播放列表。
const _maxPlaylistBytes = 2 * 1024 * 1024;

/// MPEG-TS 每个包的第一个字节。HLS 分片是 TS，开头对不上说明拿到的不是视频。
const _tsSyncByte = 0x47;

/// 连接、响应头与单个数据分片的等待上限。
const _ioTimeout = Duration(seconds: 30);

class VideoDownloadProgress {
  const VideoDownloadProgress({
    required this.receivedBytes,
    this.totalBytes,
    this.completedSegments = 0,
    this.totalSegments = 0,
  });

  final int receivedBytes;

  /// 直链视频在服务器给出大小时才有。
  final int? totalBytes;

  /// HLS 已经下载完的分片数和分片总数；直链视频都是 0。
  final int completedSegments;
  final int totalSegments;

  /// 完成比例，0 到 1。总量不知道时是 null，界面上显示成不确定的进度。
  double? get fraction {
    if (totalSegments > 0) return completedSegments / totalSegments;
    final total = totalBytes;
    if (total != null && total > 0) return receivedBytes / total;
    return null;
  }
}

class DownloadedVideo {
  const DownloadedVideo({
    required this.file,
    required this.sha256,
    required this.size,
  });

  /// 下载好的临时文件，调用方负责把它移走或删除。
  final File file;
  final String sha256;
  final int size;
}

/// 在线视频下载器：边下边写临时文件，同时边算 SHA-256，不把整个视频读进内存。
///
/// - 直链视频（mp4 等）：原样写入。
/// - HLS：先选最高一档画质，再按顺序下载分片，直接拼接成一个 TS 文件。
/// 失败或取消时临时文件会被删除。
class VideoDownloader {
  VideoDownloader({
    required this.client,
    required this.tempDirectory,
    this.maxBytes = maxVideoBytes,
    this.allowedDownloadUri,
    this.expectHls,
    this.headersForUri,
  });

  final http.Client client;
  final Directory tempDirectory;
  final int maxBytes;

  /// 有明确下载档位时，不自动跳转、不从子清单切回最高档。
  final bool Function(Uri uri)? allowedDownloadUri;
  final bool? expectHls;

  /// 按当前目标地址动态计算最小请求头；用于 HLS 子清单、分片与重定向逐跳计算。
  final Map<String, String> Function(Uri target)? headersForUri;

  Future<DownloadedVideo> download(
    Uri url, {
    Map<String, String> headers = const {},
    void Function(VideoDownloadProgress progress)? onProgress,
    VideoDownloadCancelToken? cancelToken,
  }) async {
    if (url.scheme != 'http' && url.scheme != 'https') {
      throw const VideoDownloadException(
        '视频地址不是 http 或 https。',
        reason: VideoDownloadFailureReason.policyBlocked,
      );
    }
    await tempDirectory.create(recursive: true);
    final file = File(
      p.join(
          tempDirectory.path, '${DateTime.now().microsecondsSinceEpoch}.part'),
    );
    final writer = _Writer(file, maxBytes);
    try {
      final opened = await _open(url, headers);
      final response = opened.response;
      final finalUri = opened.finalUri;
      final contentType =
          (response.headers['content-type'] ?? '').toLowerCase();
      final isPlaylist = contentType.contains('mpegurl') ||
          finalUri.path.toLowerCase().endsWith('.m3u8') ||
          url.path.toLowerCase().endsWith('.m3u8');
      if (expectHls != null && expectHls != isPlaylist) {
        discardHttpResponse(response);
        throw const VideoDownloadException(
          '下载格式已变化，请重新选择。',
          reason: VideoDownloadFailureReason.formatChanged,
        );
      }
      if (isPlaylist) {
        final text = await _readText(response);
        await _downloadHls(
          text,
          finalUri,
          writer,
          headers: headers,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      } else {
        await _downloadDirect(
          response,
          finalUri,
          contentType,
          writer,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      }
      return await writer.finish();
    } catch (_) {
      await writer.discard();
      rethrow;
    }
  }

  Future<_OpenedResponse> _open(
    Uri url,
    Map<String, String> headers,
  ) async {
    _checkTarget(url);
    if (allowedDownloadUri == null) {
      return _openWithRedirectPolicy(url, headers);
    }
    final response = await _send(url, headers);
    if (response.statusCode != 200) {
      discardHttpResponse(response);
      throw _statusFailure(response.statusCode);
    }
    return _OpenedResponse(response, url);
  }

  Future<http.StreamedResponse> _send(
    Uri target,
    Map<String, String> headers,
  ) async {
    try {
      final request = http.Request('GET', target)..followRedirects = false;
      final effective = headersForUri?.call(target) ?? headers;
      if (effective.isNotEmpty) request.headers.addAll(effective);
      return await sendWithTimeout(client, request, timeout: _ioTimeout);
    } on TimeoutException {
      throw const VideoDownloadException(
        '连接超时，请稍后重试。',
        reason: VideoDownloadFailureReason.timeout,
      );
    } on http.ClientException {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    } on SocketException {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    } catch (_) {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    }
  }

  void _checkTarget(Uri url) {
    if (isStreamingOnlySite(url) ||
        (url.scheme != 'https' && url.scheme != 'http') ||
        allowedDownloadUri?.call(url) == false) {
      throw const VideoDownloadException(
        '该地址不提供下载。',
        reason: VideoDownloadFailureReason.policyBlocked,
      );
    }
  }

  Future<_OpenedResponse> _openWithRedirectPolicy(
    Uri url,
    Map<String, String> headers,
  ) async {
    var current = url;
    var currentHeaders = Map<String, String>.of(headers);
    var redirects = 0;
    while (true) {
      _checkTarget(current);
      final response = await _send(current, currentHeaders);
      final location = _headerValue(response.headers, 'location');
      if (_isRedirect(response.statusCode) &&
          location != null &&
          location.isNotEmpty) {
        discardHttpResponse(response);
        if (++redirects > 5) {
          throw const VideoDownloadException(
            '重定向次数过多。',
            reason: VideoDownloadFailureReason.network,
          );
        }
        final next = current.resolve(location);
        if (next.scheme != 'http' && next.scheme != 'https') {
          throw const VideoDownloadException(
            '该地址不提供下载。',
            reason: VideoDownloadFailureReason.policyBlocked,
          );
        }
        if (isStreamingOnlySite(next)) {
          throw const VideoDownloadException(
            '该地址不提供下载。',
            reason: VideoDownloadFailureReason.policyBlocked,
          );
        }
        if (headersForUri == null && !_sameOrigin(current, next)) {
          currentHeaders = {
            for (final entry in currentHeaders.entries)
              if (!_isRestrictedHeader(entry.key)) entry.key: entry.value,
          };
        }
        current = next;
        continue;
      }
      if (response.statusCode != 200) {
        discardHttpResponse(response);
        throw _statusFailure(response.statusCode);
      }
      return _OpenedResponse(response, current);
    }
  }

  VideoDownloadException _statusFailure(int status) {
    final reason = switch (status) {
      401 || 403 || 404 || 410 => VideoDownloadFailureReason.clientRejected,
      408 => VideoDownloadFailureReason.timeout,
      429 => VideoDownloadFailureReason.serverError,
      >= 500 => VideoDownloadFailureReason.serverError,
      >= 300 && < 400 => VideoDownloadFailureReason.policyBlocked,
      >= 400 && < 500 => VideoDownloadFailureReason.clientRejected,
      _ => VideoDownloadFailureReason.serverError,
    };
    return VideoDownloadException(
      '服务器返回 HTTP $status。',
      reason: reason,
      httpStatus: status,
    );
  }

  HlsPlaylist _parsePlaylist(String text, Uri base) {
    try {
      return parseHlsPlaylist(text, base);
    } on VideoDownloadException catch (error) {
      if (error.reason != null) rethrow;
      throw VideoDownloadException(
        error.message,
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
  }

  Future<String> _readText(http.StreamedResponse response) async {
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream.timeout(_ioTimeout)) {
        bytes.add(chunk);
        if (bytes.length > _maxPlaylistBytes) {
          throw const VideoDownloadException(
            'HLS 播放列表太大，不像是播放列表。',
            reason: VideoDownloadFailureReason.tooLarge,
          );
        }
      }
    } on TimeoutException {
      throw const VideoDownloadException(
        '下载超时，请稍后重试。',
        reason: VideoDownloadFailureReason.timeout,
      );
    } on http.ClientException {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    } on SocketException {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    } on VideoDownloadException {
      rethrow;
    } catch (_) {
      throw const VideoDownloadException(
        '下载失败，请稍后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  Future<void> _downloadDirect(
    http.StreamedResponse response,
    Uri url,
    String contentType,
    _Writer writer, {
    void Function(VideoDownloadProgress progress)? onProgress,
    VideoDownloadCancelToken? cancelToken,
  }) async {
    final lowerPath = url.path.toLowerCase();
    final hasVideoExt = lowerPath.endsWith('.mp4') ||
        lowerPath.endsWith('.webm') ||
        lowerPath.endsWith('.mov') ||
        lowerPath.endsWith('.m4v');
    final isOctetStreamVideo =
        hasVideoExt && contentType.startsWith('application/octet-stream');
    if (!contentType.startsWith('video/') && !isOctetStreamVideo) {
      discardHttpResponse(response);
      throw const VideoDownloadException(
        '地址返回的不是视频。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
    final total = response.contentLength;
    if (total != null && total > maxBytes) {
      discardHttpResponse(response);
      throw const VideoDownloadException(
        '视频超过 500 MB，不保存。',
        reason: VideoDownloadFailureReason.tooLarge,
      );
    }
    try {
      await for (final chunk in response.stream.timeout(_ioTimeout)) {
        _throwIfCancelled(cancelToken);
        await writer.add(chunk);
        onProgress?.call(
          VideoDownloadProgress(
            receivedBytes: writer.size,
            totalBytes: total,
          ),
        );
      }
    } on TimeoutException {
      throw const VideoDownloadException(
        '下载超时，请稍后重试。',
        reason: VideoDownloadFailureReason.timeout,
      );
    } on http.ClientException {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    } on SocketException {
      throw const VideoDownloadException(
        '连接失败，请检查网络后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    } on VideoDownloadException {
      rethrow;
    } on VideoDownloadCancelled {
      rethrow;
    } catch (_) {
      throw const VideoDownloadException(
        '下载失败，请稍后重试。',
        reason: VideoDownloadFailureReason.network,
      );
    }
    _throwIfCancelled(cancelToken);
    if (writer.size == 0) {
      throw const VideoDownloadException(
        '下载到的文件是空的。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
  }

  Future<void> _downloadHls(
    String playlistText,
    Uri playlistUrl,
    _Writer writer, {
    Map<String, String> headers = const {},
    void Function(VideoDownloadProgress progress)? onProgress,
    VideoDownloadCancelToken? cancelToken,
  }) async {
    var playlist = _parsePlaylist(playlistText, playlistUrl);
    if (playlist is HlsMasterPlaylist) {
      if (expectHls != null) {
        throw const VideoDownloadException(
          '原下载档位已不可用，请回到作品重新选择。',
          reason: VideoDownloadFailureReason.variantUnavailable,
        );
      }
      final mediaUrl = playlist.best.url;
      final opened = await _open(mediaUrl, headers);
      playlist =
          _parsePlaylist(await _readText(opened.response), opened.finalUri);
    }
    if (playlist is! HlsMediaPlaylist) {
      throw const VideoDownloadException(
        'HLS 播放列表嵌套得太深，不支持保存。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }

    final segments = playlist.segments;
    for (var i = 0; i < segments.length; i++) {
      _throwIfCancelled(cancelToken);
      final opened = await _open(segments[i], headers);
      final response = opened.response;
      var first = true;
      try {
        await for (final chunk in response.stream.timeout(_ioTimeout)) {
          _throwIfCancelled(cancelToken);
          if (first && chunk.isNotEmpty) {
            if (chunk.first != _tsSyncByte) {
              throw VideoDownloadException(
                '第 ${i + 1} 个分片不是视频数据。',
                reason: VideoDownloadFailureReason.formatChanged,
              );
            }
            first = false;
          }
          await writer.add(chunk);
        }
      } on TimeoutException {
        throw const VideoDownloadException(
          '下载超时，请稍后重试。',
          reason: VideoDownloadFailureReason.timeout,
        );
      } on http.ClientException {
        throw const VideoDownloadException(
          '连接失败，请检查网络后重试。',
          reason: VideoDownloadFailureReason.network,
        );
      } on SocketException {
        throw const VideoDownloadException(
          '连接失败，请检查网络后重试。',
          reason: VideoDownloadFailureReason.network,
        );
      } on VideoDownloadException {
        rethrow;
      } on VideoDownloadCancelled {
        rethrow;
      } catch (_) {
        throw const VideoDownloadException(
          '下载失败，请稍后重试。',
          reason: VideoDownloadFailureReason.network,
        );
      }
      onProgress?.call(
        VideoDownloadProgress(
          receivedBytes: writer.size,
          completedSegments: i + 1,
          totalSegments: segments.length,
        ),
      );
    }
    _throwIfCancelled(cancelToken);
    if (writer.size == 0) {
      throw const VideoDownloadException(
        '下载到的文件是空的。',
        reason: VideoDownloadFailureReason.formatChanged,
      );
    }
  }

  void _throwIfCancelled(VideoDownloadCancelToken? token) {
    if (token != null && token.isCancelled) {
      throw const VideoDownloadCancelled();
    }
  }
}

class _OpenedResponse {
  const _OpenedResponse(this.response, this.finalUri);

  final http.StreamedResponse response;
  final Uri finalUri;
}

/// 把数据块依次写进文件，同时累计 SHA-256 和大小，超过上限就报错。
class _Writer {
  _Writer(this._file, this._maxBytes) {
    _sink = _file.openWrite();
    _hash = sha256.startChunkedConversion(_digest);
  }

  final File _file;
  final int _maxBytes;
  late final IOSink _sink;
  late final ByteConversionSink _hash;
  final _digest = _DigestSink();
  int size = 0;
  bool _closed = false;

  Future<void> add(List<int> chunk) async {
    size += chunk.length;
    if (size > _maxBytes) {
      throw const VideoDownloadException(
        '视频超过 500 MB，不保存。',
        reason: VideoDownloadFailureReason.tooLarge,
      );
    }
    _hash.add(chunk);
    _sink.add(chunk);
    // 等写入队列排空，避免下载比写盘快时数据堆在内存里。
    await _sink.flush();
  }

  Future<DownloadedVideo> finish() async {
    _closed = true;
    _hash.close();
    await _sink.close();
    return DownloadedVideo(
      file: _file,
      sha256: _digest.value.toString(),
      size: size,
    );
  }

  /// 出错或取消时关掉文件并删除。
  Future<void> discard() async {
    if (!_closed) {
      _closed = true;
      try {
        await _sink.close();
      } on Object {
        // 文件已经出错，关不上也要继续删除。
      }
    }
    if (await _file.exists()) await _file.delete();
  }
}

String? _headerValue(Map<String, String> headers, String name) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == name) return entry.value;
  }
  return null;
}

const _restrictedHeaderNames = {
  'referer',
  'authorization',
  'cookie',
  'proxy-authorization',
};

bool _isRestrictedHeader(String name) =>
    _restrictedHeaderNames.contains(name.toLowerCase());

bool _isRedirect(int status) =>
    status == 301 ||
    status == 302 ||
    status == 303 ||
    status == 307 ||
    status == 308;

bool _sameOrigin(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    a.port == b.port;

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
