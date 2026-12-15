import 'dart:io';

import 'video_fixtures.dart';

/// 本地视频服务：/sample.mp4、/thumb.png，以及 /hls/ 下的主播放列表、播放列表和两个分片。
/// 支持 Range 请求，记录被请求过的路径，其余路径返回 404（404 的请求不记录）。
class VideoServer {
  VideoServer(this._server);

  final HttpServer _server;
  final requested = <String>[];

  String url(String path) => 'http://127.0.0.1:${_server.port}$path';

  Future<void> close({bool force = false}) => _server.close(force: force);

  void handle(HttpRequest request) async {
    final path = request.uri.path;
    final response = request.response;
    final body = switch (path) {
      '/sample.mp4' => (sampleMp4, ContentType('video', 'mp4')),
      '/thumb.png' => (samplePng, ContentType('image', 'png')),
      '/hls/master.m3u8' => (
          sampleHlsMasterPlaylist.codeUnits,
          ContentType('application', 'vnd.apple.mpegurl'),
        ),
      '/hls/index.m3u8' => (
          sampleHlsPlaylist.codeUnits,
          ContentType('application', 'vnd.apple.mpegurl'),
        ),
      '/hls/seg0.ts' => (sampleHlsSegment0, ContentType('video', 'mp2t')),
      '/hls/seg1.ts' => (sampleHlsSegment1, ContentType('video', 'mp2t')),
      _ => null,
    };
    if (body == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    requested.add(path);
    final (bytes, contentType) = body;
    response.headers
      ..contentType = contentType
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');

    final range = RegExp(r'bytes=(\d+)-(\d*)')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    if (range == null) {
      response.contentLength = bytes.length;
      response.add(bytes);
    } else {
      final start = int.parse(range.group(1)!);
      final requestedEnd = range.group(2)!.isEmpty
          ? bytes.length - 1
          : int.parse(range.group(2)!);
      final end = requestedEnd.clamp(start, bytes.length - 1).toInt();
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${bytes.length}',
      );
      response.contentLength = end - start + 1;
      response.add(bytes.sublist(start, end + 1));
    }
    await response.close();
  }
}

Future<VideoServer> startVideoServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final videoServer = VideoServer(server);
  server.listen(videoServer.handle);
  return videoServer;
}
