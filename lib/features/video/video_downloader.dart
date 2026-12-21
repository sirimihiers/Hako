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
  });

  final http.Client client;
  final Directory tempDirectory;
  final int maxBytes;

  /// 有明确下载档位时，不自动跳转、不从子清单切回最高档。
  final bool Function(Uri uri)? allowedDownloadUri;
  final bool? expectHls;

  Future<DownloadedVideo> download(
    Uri url, {
    Map<String, String> headers = const {},
    void Function(VideoDownloadProgress progress)? onProgress,
    VideoDownloadCancelToken? cancelToken,
  }) async {
    if (url.scheme != 'http' && url.scheme != 'https') {
      throw const VideoDownloadException('视频地址不是 http 或 https。');
    }
    await tempDirectory.create(recursive: true);
    final file = File(
      p.join(
          tempDirectory.path, '${DateTime.now().microsecondsSinceEpoch}.part'),
    );
    final writer = _Writer(file, maxBytes);
    try {
      final response = await _open(url, headers);
      final contentType =
          (response.headers['content-type'] ?? '').toLowerCase();
      final isPlaylist =
          contentType.contains('mpegurl') || url.path.endsWith('.m3u8');
      if (expectHls != null && expectHls != isPlaylist) {
        await response.stream.listen(null).cancel();
        throw const VideoDownloadException('下载格式已变化，请重新选择。');
      }
      if (isPlaylist) {
        final text = await _readText(response);
        await _downloadHls(
          text,
          url,
          writer,
          headers: headers,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
      } else {
        await _downloadDirect(
          response,
          url,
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

  Future<http.StreamedResponse> _open(
    Uri url,
    Map<String, String> headers,
  ) async {
    _checkTarget(url);
    if (allowedDownloadUri == null && headers.keys.any(_isRestrictedHeader)) {
      return _openWithRedirectPolicy(url, headers);
    }
    final http.StreamedResponse response;
    try {
      final request = http.Request('GET', url);
      if (allowedDownloadUri != null) request.followRedirects = false;
      if (headers.isNotEmpty) request.headers.addAll(headers);
      response = await sendWithTimeout(client, request, timeout: _ioTimeout);
    } on TimeoutException {
      throw const VideoDownloadException('连接超时，请稍后重试。');
    } on http.ClientException {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    } on SocketException {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    } catch (_) {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    }
    if (response.statusCode != 200) {
      // 把没用的响应读完关掉，避免连接一直占着。
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw VideoDownloadException('服务器返回 HTTP ${response.statusCode}。');
    }
    return response;
  }

  void _checkTarget(Uri url) {
    if (isStreamingOnlySite(url) ||
        (url.scheme != 'https' && url.scheme != 'http') ||
        allowedDownloadUri?.call(url) == false) {
      throw const VideoDownloadException('该地址不提供下载。');
    }
  }

  Future<http.StreamedResponse> _openWithRedirectPolicy(
    Uri url,
    Map<String, String> headers,
  ) async {
    var current = url;
    var currentHeaders = Map<String, String>.of(headers);
    var redirects = 0;
    while (true) {
      _checkTarget(current);
      final http.StreamedResponse response;
      try {
        final request = http.Request('GET', current)..followRedirects = false;
        if (currentHeaders.isNotEmpty) {
          request.headers.addAll(currentHeaders);
        }
        response = await sendWithTimeout(client, request, timeout: _ioTimeout);
      } on TimeoutException {
        throw const VideoDownloadException('连接超时，请稍后重试。');
      } on http.ClientException {
        throw const VideoDownloadException('连接失败，请检查网络后重试。');
      } on SocketException {
        throw const VideoDownloadException('连接失败，请检查网络后重试。');
      } catch (_) {
        throw const VideoDownloadException('连接失败，请检查网络后重试。');
      }
      final location = _headerValue(response.headers, 'location');
      if (_isRedirect(response.statusCode) &&
          location != null &&
          location.isNotEmpty) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        if (++redirects > 5) {
          throw const VideoDownloadException('重定向次数过多。');
        }
        final next = current.resolve(location);
        if (next.scheme != 'http' && next.scheme != 'https') {
          throw const VideoDownloadException('该地址不提供下载。');
        }
        if (!_sameOrigin(current, next)) {
          currentHeaders = {
            for (final entry in currentHeaders.entries)
              if (!_isRestrictedHeader(entry.key)) entry.key: entry.value,
          };
        }
        current = next;
        continue;
      }
      if (response.statusCode != 200) {
        unawaited(response.stream.drain<void>().catchError((_) {}));
        throw VideoDownloadException('服务器返回 HTTP ${response.statusCode}。');
      }
      return response;
    }
  }

  Future<String> _readText(http.StreamedResponse response) async {
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream.timeout(_ioTimeout)) {
        bytes.add(chunk);
        if (bytes.length > _maxPlaylistBytes) {
          throw const VideoDownloadException('HLS 播放列表太大，不像是播放列表。');
        }
      }
    } on TimeoutException {
      throw const VideoDownloadException('下载超时，请稍后重试。');
    } on http.ClientException {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    } on SocketException {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    } on VideoDownloadException {
      rethrow;
    } catch (_) {
      throw const VideoDownloadException('下载失败，请稍后重试。');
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
      throw const VideoDownloadException('地址返回的不是视频。');
    }
    final total = response.contentLength;
    if (total != null && total > maxBytes) {
      throw const VideoDownloadException('视频超过 500 MB，不保存。');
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
      throw const VideoDownloadException('下载超时，请稍后重试。');
    } on http.ClientException {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    } on SocketException {
      throw const VideoDownloadException('连接失败，请检查网络后重试。');
    } on VideoDownloadException {
      rethrow;
    } on VideoDownloadCancelled {
      rethrow;
    } catch (_) {
      throw const VideoDownloadException('下载失败，请稍后重试。');
    }
    _throwIfCancelled(cancelToken);
    if (writer.size == 0) {
      throw const VideoDownloadException('下载到的文件是空的。');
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
    var playlist = parseHlsPlaylist(playlistText, playlistUrl);
    var mediaUrl = playlistUrl;
    if (playlist is HlsMasterPlaylist) {
      if (expectHls != null) {
        throw const VideoDownloadException('原下载档位已不可用，请回到作品重新选择。');
      }
      mediaUrl = playlist.best.url;
      final response = await _open(mediaUrl, headers);
      playlist = parseHlsPlaylist(await _readText(response), mediaUrl);
    }
    if (playlist is! HlsMediaPlaylist) {
      throw const VideoDownloadException('HLS 播放列表嵌套得太深，不支持保存。');
    }

    final segments = playlist.segments;
    for (var i = 0; i < segments.length; i++) {
      _throwIfCancelled(cancelToken);
      final response = await _open(segments[i], headers);
      var first = true;
      try {
        await for (final chunk in response.stream.timeout(_ioTimeout)) {
          _throwIfCancelled(cancelToken);
          if (first && chunk.isNotEmpty) {
            if (chunk.first != _tsSyncByte) {
              throw VideoDownloadException('第 ${i + 1} 个分片不是视频数据。');
            }
            first = false;
          }
          await writer.add(chunk);
        }
      } on TimeoutException {
        throw const VideoDownloadException('下载超时，请稍后重试。');
      } on http.ClientException {
        throw const VideoDownloadException('连接失败，请检查网络后重试。');
      } on SocketException {
        throw const VideoDownloadException('连接失败，请检查网络后重试。');
      } on VideoDownloadException {
        rethrow;
      } on VideoDownloadCancelled {
        rethrow;
      } catch (_) {
        throw const VideoDownloadException('下载失败，请稍后重试。');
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
      throw const VideoDownloadException('下载到的文件是空的。');
    }
  }

  void _throwIfCancelled(VideoDownloadCancelToken? token) {
    if (token != null && token.isCancelled) {
      throw const VideoDownloadCancelled();
    }
  }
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
      throw const VideoDownloadException('视频超过 500 MB，不保存。');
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
