import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/video/video_download_exception.dart';
import 'package:hako/features/video/video_downloader.dart';

/// 假服务器上的一个地址：内容和内容类型。路径不在表里的返回 404。
class _Route {
  const _Route(this.body, {this.contentType});

  final List<int> body;
  final String? contentType;
}

const _playlistType = 'application/vnd.apple.mpegurl';

/// 以 0x47 开头，是 MPEG-TS 分片的同步字节。
List<int> _segment(int fill, {int length = 50}) =>
    [0x47, ...List.filled(length - 1, fill)];

const _masterText = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,RESOLUTION=360x540
360p/video.m3u8?s=1
#EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=720x1080
720p/video.m3u8?s=1
''';

const _mediaText = '''
#EXTM3U
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:6.0,
seg0.ts?s=1
#EXTINF:4.0,
seg1.ts?s=1
#EXT-X-ENDLIST
''';

void main() {
  late Directory tempDir;
  late List<String> requested;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('video_downloader_test_');
    requested = [];
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  /// 按路径返回内容的假服务器，记录每个被请求的完整地址。
  /// 不带 content-length 时用 [withLength] 为 false 模拟服务器没给大小的情况。
  MockClient serverOf(
    Map<String, _Route> routes, {
    bool withLength = true,
  }) {
    return MockClient.streaming((request, _) async {
      requested.add(request.url.toString());
      final route = routes[request.url.path];
      if (route == null) return http.StreamedResponse(Stream.value([]), 404);
      return http.StreamedResponse(
        Stream.value(route.body),
        200,
        contentLength: withLength ? route.body.length : null,
        headers: {
          if (route.contentType != null) 'content-type': route.contentType!,
        },
      );
    });
  }

  VideoDownloader downloaderOf(MockClient client, {int? maxBytes}) {
    return VideoDownloader(
      client: client,
      tempDirectory: Directory('${tempDir.path}/tmp'),
      maxBytes: maxBytes ?? maxVideoBytes,
    );
  }

  /// 临时目录里没有残留文件。
  void expectNoLeftovers() {
    final dir = Directory('${tempDir.path}/tmp');
    expect(dir.existsSync() ? dir.listSync() : <FileSystemEntity>[], isEmpty);
  }

  Future<void> expectFailure(
    Future<Object?> Function() action,
    String reason,
  ) async {
    await expectLater(
      action(),
      throwsA(
        isA<VideoDownloadException>()
            .having((e) => e.message, 'message', contains(reason)),
      ),
    );
  }

  group('直链视频', () {
    test('边下边写临时文件，内容、大小和 SHA-256 都对，进度走到 100%', () async {
      final body = List<int>.generate(1000, (i) => i % 251);
      final progress = <VideoDownloadProgress>[];
      final downloader = downloaderOf(
        serverOf({'/a.mp4': _Route(body, contentType: 'video/mp4')}),
      );

      final result = await downloader.download(
        Uri.parse('https://cdn.example.test/a.mp4'),
        onProgress: progress.add,
      );

      expect(result.file.readAsBytesSync(), body);
      expect(result.size, 1000);
      expect(result.sha256, sha256.convert(body).toString());
      expect(progress.last.receivedBytes, 1000);
      expect(progress.last.totalBytes, 1000);
      expect(progress.last.fraction, 1.0);
    });

    test('服务器没给大小时进度是不确定的', () async {
      final progress = <VideoDownloadProgress>[];
      final downloader = downloaderOf(
        serverOf(
          {
            '/a.mp4': _Route([1, 2, 3], contentType: 'video/mp4')
          },
          withLength: false,
        ),
      );

      await downloader.download(
        Uri.parse('https://cdn.example.test/a.mp4'),
        onProgress: progress.add,
      );

      expect(progress.last.receivedBytes, 3);
      expect(progress.last.fraction, isNull);
    });

    test('返回的不是视频时失败，不留临时文件', () async {
      final downloader = downloaderOf(
        serverOf({
          '/a.mp4': _Route(utf8.encode('<html>'), contentType: 'text/html')
        }),
      );

      await expectFailure(
        () => downloader.download(Uri.parse('https://cdn.example.test/a.mp4')),
        '不是视频',
      );
      expectNoLeftovers();
    });

    test('服务器返回错误状态时失败', () async {
      final downloader = downloaderOf(serverOf({}));

      await expectFailure(
        () =>
            downloader.download(Uri.parse('https://cdn.example.test/gone.mp4')),
        'HTTP 404',
      );
      expectNoLeftovers();
    });

    test('服务器声明的大小超过上限时，不下载就失败', () async {
      final downloader = downloaderOf(
        serverOf(
            {'/a.mp4': _Route(List.filled(100, 1), contentType: 'video/mp4')}),
        maxBytes: 10,
      );

      await expectFailure(
        () => downloader.download(Uri.parse('https://cdn.example.test/a.mp4')),
        '超过',
      );
      expectNoLeftovers();
    });

    test('服务器没声明大小，下载中超过上限时中途停下，并删除临时文件', () async {
      final downloader = downloaderOf(
        serverOf(
          {'/a.mp4': _Route(List.filled(100, 1), contentType: 'video/mp4')},
          withLength: false,
        ),
        maxBytes: 10,
      );

      await expectFailure(
        () => downloader.download(Uri.parse('https://cdn.example.test/a.mp4')),
        '超过',
      );
      expectNoLeftovers();
    });

    test('空文件失败', () async {
      final downloader = downloaderOf(
        serverOf({'/a.mp4': const _Route([], contentType: 'video/mp4')}),
      );

      await expectFailure(
        () => downloader.download(Uri.parse('https://cdn.example.test/a.mp4')),
        '空的',
      );
      expectNoLeftovers();
    });

    test('不是 http 或 https 的地址直接拒绝，不发请求', () async {
      final downloader = downloaderOf(serverOf({}));

      await expectFailure(
        () => downloader.download(Uri.parse('file:///etc/passwd')),
        '不是 http',
      );
      expect(requested, isEmpty);
    });
  });

  group('网页媒体重定向请求头', () {
    test('同源重定向保留受限请求头，跨源重定向丢弃 Referer 等受限头', () async {
      final seen = <String, Map<String, String>>{};
      final client = MockClient.streaming((request, _) async {
        seen[request.url.toString()] = Map<String, String>.of(request.headers);
        if (request.url.path == '/same.mp4') {
          return http.StreamedResponse(
            Stream.value(const []),
            302,
            headers: {'location': '/same-target.mp4'},
          );
        }
        if (request.url.path == '/cross.mp4') {
          return http.StreamedResponse(
            Stream.value(const []),
            302,
            headers: {
              'location': 'https://other.example.test/cross-target.mp4'
            },
          );
        }
        return http.StreamedResponse(
          Stream.value(const [1, 2, 3]),
          200,
          headers: {'content-type': 'video/mp4'},
        );
      });

      VideoDownloader downloader() => VideoDownloader(
            client: client,
            tempDirectory: Directory('${tempDir.path}/tmp'),
          );
      const headers = {
        'Referer': 'https://page.example.test/watch/1',
        'User-Agent': 'browser-agent',
        'Authorization': 'Bearer secret',
      };

      final same = await downloader().download(
        Uri.parse('https://cdn.example.test/same.mp4'),
        headers: headers,
      );
      expect(same.size, 3);
      final sameTarget = seen['https://cdn.example.test/same-target.mp4']!;
      expect(sameTarget['Referer'], 'https://page.example.test/watch/1');
      expect(sameTarget['Authorization'], 'Bearer secret');

      final cross = await downloader().download(
        Uri.parse('https://cdn.example.test/cross.mp4'),
        headers: headers,
      );
      expect(cross.size, 3);
      final crossTarget = seen['https://other.example.test/cross-target.mp4']!;
      expect(crossTarget.containsKey('Referer'), isFalse);
      expect(crossTarget.containsKey('Authorization'), isFalse);
      expect(crossTarget['User-Agent'], 'browser-agent');
      await same.file.delete();
      await cross.file.delete();
      expectNoLeftovers();
    });

    test('重定向到禁止下载的站点会被拒绝', () async {
      final client = MockClient.streaming((request, _) async {
        if (request.url.path == '/redirect.mp4') {
          return http.StreamedResponse(
            Stream.value(const []),
            302,
            headers: {'location': 'https://www.youtube.com/watch?v=1'},
          );
        }
        return http.StreamedResponse(Stream.value(const []), 404);
      });
      final downloader = VideoDownloader(
        client: client,
        tempDirectory: Directory('${tempDir.path}/tmp'),
      );

      await expectFailure(
        () => downloader.download(
          Uri.parse('https://cdn.example.test/redirect.mp4'),
          headers: const {'Referer': 'https://page.example.test/'},
        ),
        '不提供下载',
      );
      expectNoLeftovers();
    });
  });

  group('HLS', () {
    final seg0 = _segment(1);
    final seg1 = _segment(2, length: 30);

    Map<String, _Route> fullRoutes() => {
          '/v/playlist.m3u8':
              _Route(utf8.encode(_masterText), contentType: _playlistType),
          '/v/720p/video.m3u8':
              _Route(utf8.encode(_mediaText), contentType: _playlistType),
          '/v/720p/seg0.ts': _Route(seg0, contentType: 'video/mp2t'),
          '/v/720p/seg1.ts': _Route(seg1, contentType: 'video/mp2t'),
        };

    test('选最高一档，按顺序下载分片并拼成一个文件，查询参数原样带上', () async {
      final progress = <VideoDownloadProgress>[];
      final downloader = downloaderOf(serverOf(fullRoutes()));

      final result = await downloader.download(
        Uri.parse('https://video.example.test/v/playlist.m3u8'),
        onProgress: progress.add,
      );

      final expected = [...seg0, ...seg1];
      expect(result.file.readAsBytesSync(), expected);
      expect(result.size, expected.length);
      expect(result.sha256, sha256.convert(expected).toString());
      expect(requested, [
        'https://video.example.test/v/playlist.m3u8',
        'https://video.example.test/v/720p/video.m3u8?s=1',
        'https://video.example.test/v/720p/seg0.ts?s=1',
        'https://video.example.test/v/720p/seg1.ts?s=1',
      ]);
      expect(progress.map((p) => p.completedSegments), [1, 2]);
      expect(progress.last.totalSegments, 2);
      expect(progress.last.fraction, 1.0);
    });

    test('地址直接就是媒体列表（没有主列表）时也能保存', () async {
      final routes = {
        '/v/video.m3u8':
            _Route(utf8.encode(_mediaText), contentType: _playlistType),
        '/v/seg0.ts': _Route(seg0),
        '/v/seg1.ts': _Route(seg1),
      };
      final downloader = downloaderOf(serverOf(routes));

      final result = await downloader.download(
        Uri.parse('https://video.example.test/v/video.m3u8'),
      );

      expect(result.file.readAsBytesSync(), [...seg0, ...seg1]);
    });

    test('内容类型不标明时，按地址以 .m3u8 结尾也当作播放列表', () async {
      final routes = {
        '/v/video.m3u8': _Route(utf8.encode(_mediaText)),
        '/v/seg0.ts': _Route(seg0),
        '/v/seg1.ts': _Route(seg1),
      };
      final downloader = downloaderOf(serverOf(routes));

      final result = await downloader.download(
        Uri.parse('https://video.example.test/v/video.m3u8'),
      );

      expect(result.size, seg0.length + seg1.length);
    });

    test('分片开头不是视频数据时失败，并删除临时文件', () async {
      final routes = fullRoutes()
        ..['/v/720p/seg1.ts'] = _Route(utf8.encode('<html>error page</html>'));
      final downloader = downloaderOf(serverOf(routes));

      await expectFailure(
        () => downloader.download(
          Uri.parse('https://video.example.test/v/playlist.m3u8'),
        ),
        '第 2 个分片不是视频数据',
      );
      expectNoLeftovers();
    });

    test('某个分片下载失败时整个失败，并删除临时文件', () async {
      final routes = fullRoutes()..remove('/v/720p/seg1.ts');
      final downloader = downloaderOf(serverOf(routes));

      await expectFailure(
        () => downloader.download(
          Uri.parse('https://video.example.test/v/playlist.m3u8'),
        ),
        'HTTP 404',
      );
      expectNoLeftovers();
    });

    test('不支持的格式在下载分片之前就失败', () async {
      final routes = fullRoutes()
        ..['/v/720p/video.m3u8'] = _Route(
          utf8.encode(
            '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXTINF:2.0,\na.ts\n#EXT-X-ENDLIST\n',
          ),
          contentType: _playlistType,
        );
      final downloader = downloaderOf(serverOf(routes));

      await expectFailure(
        () => downloader.download(
          Uri.parse('https://video.example.test/v/playlist.m3u8'),
        ),
        '加密',
      );
      expect(requested.any((url) => url.contains('.ts')), isFalse);
      expectNoLeftovers();
    });

    test('总大小超过上限时中途停下，并删除临时文件', () async {
      final downloader = downloaderOf(serverOf(fullRoutes()), maxBytes: 60);

      await expectFailure(
        () => downloader.download(
          Uri.parse('https://video.example.test/v/playlist.m3u8'),
        ),
        '超过',
      );
      expectNoLeftovers();
    });

    test('取消后不再下载后面的分片，抛出已取消，并删除临时文件', () async {
      final token = VideoDownloadCancelToken();
      final downloader = downloaderOf(serverOf(fullRoutes()));

      await expectLater(
        downloader.download(
          Uri.parse('https://video.example.test/v/playlist.m3u8'),
          cancelToken: token,
          // 第一个分片下完就取消。
          onProgress: (progress) {
            if (progress.completedSegments == 1) token.cancel();
          },
        ),
        throwsA(isA<VideoDownloadCancelled>()),
      );

      expect(requested.any((url) => url.contains('seg1.ts')), isFalse);
      expectNoLeftovers();
    });
  });

  group('超时与异常脱敏', () {
    const injected = '127.0.0.1:7890 private-contract-token';

    test('连接阶段超时或异常时使用固定脱敏文案', () async {
      final cases = <(Object, String)>[
        (TimeoutException(injected), '连接超时，请稍后重试。'),
        (http.ClientException(injected), '连接失败，请检查网络后重试。'),
        (StateError(injected), '连接失败，请检查网络后重试。'),
      ];
      for (final (error, expected) in cases) {
        final client = MockClient.streaming((request, bodyStream) {
          return Future<http.StreamedResponse>.error(error);
        });
        final downloader = downloaderOf(client);
        await expectLater(
          downloader.download(Uri.parse('https://cdn.example.test/a.mp4')),
          throwsA(
            isA<VideoDownloadException>()
                .having((e) => e.message, 'message', expected)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );
        expectNoLeftovers();
      }
    });

    test('读取响应流超时或中断时使用固定脱敏文案', () async {
      final cases = <(Object, String)>[
        (TimeoutException(injected), '下载超时，请稍后重试。'),
        (http.ClientException(injected), '连接失败，请检查网络后重试。'),
      ];
      for (final (error, expected) in cases) {
        final client = MockClient.streaming((request, bodyStream) async {
          final controller = StreamController<List<int>>();
          controller.add(const [1, 2, 3]);
          controller.addError(error);
          unawaited(controller.close());
          return http.StreamedResponse(
            controller.stream,
            200,
            headers: {'content-type': 'video/mp4'},
          );
        });
        final downloader = downloaderOf(client);
        await expectLater(
          downloader.download(Uri.parse('https://cdn.example.test/a.mp4')),
          throwsA(
            isA<VideoDownloadException>()
                .having((e) => e.message, 'message', expected)
                .having(
                    (e) => e.message, 'message', isNot(contains('127.0.0.1')))
                .having((e) => e.message, 'message',
                    isNot(contains('private-contract-token'))),
          ),
        );
        expectNoLeftovers();
      }
    });
  });
}
