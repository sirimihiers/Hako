import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:hako/features/browser/candidate_saver.dart';
import 'package:hako/features/browser/page_scan.dart';
import 'package:hako/features/browser/save_rules.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/shared/media_headers.dart';

void main() {
  test('PageScan 解析视频候选并去重，纯视频页面可通过保存规则', () {
    final pageUrl = Uri.parse('https://example.test/post/42');
    final scan = PageScan.fromJson(
      {
        'tags': ['anime', 'sakuga'],
        'images': [
          {'src': '/tiny.png', 'width': 32, 'height': 32},
        ],
        'videos': [
          {
            'src': '/media/clip.mp4',
            'poster': '/media/poster.jpg',
            'width': 1920,
            'height': 1080,
          },
          {
            'src': 'https://example.test/media/clip.mp4',
            'poster': '',
          },
          {
            'src': 'blob:https://example.test/ignore-me',
          },
        ],
      },
      pageUrl: pageUrl,
    );

    expect(scan.videos, hasLength(1));
    expect(scan.videos.single.url.toString(),
        'https://example.test/media/clip.mp4');
    expect(
      scan.videos.single.posterUrl.toString(),
      'https://example.test/media/poster.jpg',
    );

    final decision = decideSave(scan);
    expect(decision, isA<SaveAllowed>());
    final allowed = decision as SaveAllowed;
    expect(allowed.candidates, isEmpty);
    expect(allowed.videos, hasLength(1));
  });

  test('CandidateSaver.saveSelected 支持同时保存网页图片和视频并按隐私策略携带 Referer', () async {
    final dir = await Directory.systemTemp.createTemp('browser_video_save_');
    addTearDown(() => dir.delete(recursive: true));
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SavedRepository(
      database: db,
      filesDirectory: Directory(p.join(dir.path, 'files'))..createSync(),
    );

    final seenReferers = <String, String?>{};
    final client = MockClient((request) async {
      seenReferers[request.url.path] = request.headers['Referer'];
      if (request.url.path == '/img.png') {
        return http.Response.bytes(
          [1, 2, 3, 4],
          200,
          headers: {'content-type': 'image/png'},
        );
      }
      if (request.url.path == '/clip.mp4') {
        return http.Response.bytes(
          [10, 20, 30, 40, 50],
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      }
      if (request.url.path == '/poster.jpg') {
        return http.Response.bytes(
          [0xff, 0xd8, 0xff],
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      }
      return http.Response('not found', 404);
    });

    final pageUrl =
        Uri.parse('https://example.test/watch/99?token=page-secret#part');
    final scan = PageScan(
      pageUrl: pageUrl,
      tags: const ['anime', 'animated'],
      images: [ImageCandidate(url: Uri.parse('https://example.test/img.png'))],
      videos: [
        VideoCandidate(
          url: Uri.parse('https://example.test/clip.mp4'),
          posterUrl: Uri.parse('https://example.test/poster.jpg'),
          width: 1280,
          height: 720,
        ),
      ],
    );

    final report =
        await CandidateSaver(repository: repo, client: client).saveSelected(
      scan: scan,
      images: scan.images,
      videos: scan.videos,
    );

    expect(report.saved, 2);
    expect(report.savedVideos, 1);
    expect(report.failures, isEmpty);
    expect(report.summary, '已下载 2 项并加入收藏库（图片 1 · 视频 1）。');
    expect(seenReferers['/clip.mp4'], 'https://example.test/watch/99');
    expect(seenReferers['/poster.jpg'], 'https://example.test/watch/99');
    for (final referer in seenReferers.values) {
      expect(referer, isNot(contains('page-secret')));
      expect(referer, isNot(contains('#')));
    }

    final rows = await db.watchActive().first;
    expect(rows, hasLength(2));
    final videoRow = rows.firstWhere((r) => r.kind == 'video');
    expect(File(repo.filePathOf(videoRow)).readAsBytesSync(),
        [10, 20, 30, 40, 50]);
    expect(File(repo.thumbnailPathOf(videoRow)).readAsBytesSync(),
        [0xff, 0xd8, 0xff]);
  });

  test('跨域视频与封面只携带页面 origin，封面独立计算且不泄露查询参数', () async {
    final dir = await Directory.systemTemp.createTemp('browser_video_origin_');
    addTearDown(() => dir.delete(recursive: true));
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SavedRepository(
      database: db,
      filesDirectory: Directory(p.join(dir.path, 'files'))..createSync(),
    );

    final seenReferers = <String, String?>{};
    final client = MockClient((request) async {
      seenReferers[request.url.host] = request.headers['Referer'];
      if (request.url.host == 'video.example.test') {
        return http.Response.bytes(
          [10, 20, 30, 40, 50],
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      }
      return http.Response.bytes(
        [0xff, 0xd8, 0xff],
        200,
        headers: {'content-type': 'image/jpeg'},
      );
    });

    final scan = PageScan(
      pageUrl: Uri.parse(
        'https://user:pass@page.example.test/watch/99?token=secret#part',
      ),
      tags: const ['anime'],
      images: const [],
      videos: [
        VideoCandidate(
          url: Uri.parse('https://video.example.test/clip.mp4'),
          posterUrl: Uri.parse(
            'https://poster.example.test/poster.jpg?token=poster-secret',
          ),
        ),
      ],
    );

    final report = await CandidateSaver(repository: repo, client: client)
        .saveSelected(scan: scan, images: const [], videos: scan.videos);

    expect(report.saved, 1);
    expect(report.failures, isEmpty);
    expect(seenReferers['video.example.test'], 'https://page.example.test/');
    expect(seenReferers['poster.example.test'], 'https://page.example.test/');
    for (final referer in seenReferers.values) {
      expect(referer, isNot(contains('watch')));
      expect(referer, isNot(contains('secret')));
      expect(referer, isNot(contains('user')));
    }
  });

  test('网页视频 HLS 跨域子清单与分片按目标地址重算请求头', () async {
    final dir = await Directory.systemTemp.createTemp('browser_hls_headers_');
    addTearDown(() => dir.delete(recursive: true));
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SavedRepository(
      database: db,
      filesDirectory: Directory(p.join(dir.path, 'files'))..createSync(),
    );
    final seen = <String, Map<String, String>>{};
    final client = MockClient.streaming((request, _) async {
      seen[request.url.toString()] = Map<String, String>.of(request.headers);
      switch (request.url.path) {
        case '/v/master.m3u8':
          return http.StreamedResponse(
            Stream.value(utf8.encode('''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=720x1280
https://cdn.example.test/hls/720p/video.m3u8
''')),
            200,
            headers: {'content-type': 'application/vnd.apple.mpegurl'},
          );
        case '/hls/720p/video.m3u8':
          return http.StreamedResponse(
            Stream.value(utf8.encode('''
#EXTM3U
#EXTINF:2.0,
seg0.ts
#EXT-X-ENDLIST
''')),
            200,
            headers: {'content-type': 'application/vnd.apple.mpegurl'},
          );
        case '/hls/720p/seg0.ts':
          return http.StreamedResponse(
            Stream.value([0x47, 1, 2, 3]),
            200,
            headers: {'content-type': 'video/mp2t'},
          );
      }
      return http.StreamedResponse(const Stream.empty(), 404);
    });
    addTearDown(client.close);
    final pageUrl =
        Uri.parse('https://page.example.test/watch/1?token=secret#part');
    final scan = PageScan(
      pageUrl: pageUrl,
      tags: const ['anime'],
      images: const [],
      videos: [
        VideoCandidate(
          url: Uri.parse('https://page.example.test/v/master.m3u8'),
        ),
      ],
    );

    final report = await CandidateSaver(repository: repo, client: client)
        .saveSelected(scan: scan, videos: scan.videos);

    expect(report.saved, 1);
    expect(report.savedVideos, 1);
    expect(report.failures, isEmpty);
    final master = seen['https://page.example.test/v/master.m3u8']!;
    expect(master['Referer'], 'https://page.example.test/watch/1');
    for (final url in [
      'https://cdn.example.test/hls/720p/video.m3u8',
      'https://cdn.example.test/hls/720p/seg0.ts',
    ]) {
      final headers = seen[url]!;
      expect(headers['User-Agent'], hakoUserAgent, reason: url);
      expect(headers['Referer'], 'https://page.example.test/', reason: url);
      expect(headers['Referer'], isNot(contains('watch')), reason: url);
      expect(headers['Referer'], isNot(contains('secret')), reason: url);
    }
    final row = (await db.watchActive().first).single;
    expect(File(repo.filePathOf(row)).readAsBytesSync(), [0x47, 1, 2, 3]);
  });

  test('网页视频主清单重定向后相对分片基于最终 URI 解析', () async {
    final dir = await Directory.systemTemp.createTemp('browser_hls_redirect_');
    addTearDown(() => dir.delete(recursive: true));
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SavedRepository(
      database: db,
      filesDirectory: Directory(p.join(dir.path, 'files'))..createSync(),
    );
    final requested = <Uri>[];
    final client = MockClient.streaming((request, _) async {
      requested.add(request.url);
      switch (request.url.path) {
        case '/v/start.m3u8':
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://cdn.example.test/final/video.m3u8'},
          );
        case '/final/video.m3u8':
          return http.StreamedResponse(
            Stream.value(utf8.encode('''
#EXTM3U
#EXTINF:2.0,
seg0.ts
#EXT-X-ENDLIST
''')),
            200,
            headers: {'content-type': 'application/vnd.apple.mpegurl'},
          );
        case '/final/seg0.ts':
          return http.StreamedResponse(
            Stream.value([0x47, 9, 9, 9]),
            200,
            headers: {'content-type': 'video/mp2t'},
          );
      }
      return http.StreamedResponse(const Stream.empty(), 404);
    });
    addTearDown(client.close);
    final scan = PageScan(
      pageUrl: Uri.parse('https://page.example.test/watch/1?token=secret'),
      tags: const ['anime'],
      images: const [],
      videos: [
        VideoCandidate(
          url: Uri.parse('https://page.example.test/v/start.m3u8'),
        ),
      ],
    );

    final report = await CandidateSaver(repository: repo, client: client)
        .saveSelected(scan: scan, videos: scan.videos);

    expect(report.saved, 1);
    expect(report.failures, isEmpty);
    expect(requested.map((uri) => uri.toString()), [
      'https://page.example.test/v/start.m3u8',
      'https://cdn.example.test/final/video.m3u8',
      'https://cdn.example.test/final/seg0.ts',
    ]);
    final row = (await db.watchActive().first).single;
    expect(File(repo.filePathOf(row)).readAsBytesSync(), [0x47, 9, 9, 9]);
  });

  test('网页视频封面重定向跨源时重算请求头，跳转流媒体站点时丢弃封面', () async {
    final dir =
        await Directory.systemTemp.createTemp('browser_poster_redirect_');
    addTearDown(() => dir.delete(recursive: true));
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SavedRepository(
      database: db,
      filesDirectory: Directory(p.join(dir.path, 'files'))..createSync(),
    );
    final captured = <String, Map<String, String>>{};
    final client = MockClient((request) async {
      captured[request.url.toString()] =
          Map<String, String>.of(request.headers);
      if (request.url.path == '/poster.jpg') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://cdn.example.test/final/poster.jpg'},
        );
      }
      if (request.url.path == '/final/poster.jpg') {
        return http.Response.bytes(
          [0xff, 0xd8, 0xff],
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      }
      if (request.url.path == '/blocked-poster.jpg') {
        return http.Response(
          '',
          302,
          headers: {'location': 'https://www.youtube.com/watch?v=1'},
        );
      }
      if (request.url.path == '/clip.mp4') {
        return http.Response.bytes(
          [10, 20, 30],
          200,
          headers: {'content-type': 'video/mp4'},
        );
      }
      if (request.url.path == '/clip2.mp4') {
        return http.Response.bytes(
          [40, 50, 60],
          200,
          headers: {'content-type': 'video/mp4'},
        );
      }
      return http.Response('not found', 404);
    });
    addTearDown(client.close);
    final saver = CandidateSaver(repository: repo, client: client);

    final scan = PageScan(
      pageUrl: Uri.parse('https://page.example.test/watch/1?token=secret#part'),
      tags: const ['anime'],
      images: const [],
      videos: [
        VideoCandidate(
          url: Uri.parse('https://page.example.test/clip.mp4'),
          posterUrl: Uri.parse('https://page.example.test/poster.jpg'),
        ),
        VideoCandidate(
          url: Uri.parse('https://page.example.test/clip2.mp4'),
          posterUrl: Uri.parse('https://page.example.test/blocked-poster.jpg'),
        ),
      ],
    );

    final report = await saver.saveSelected(scan: scan, videos: scan.videos);

    expect(report.saved, 2);
    expect(report.savedVideos, 2);
    expect(report.failures, isEmpty);
    expect(
      captured['https://page.example.test/poster.jpg']?['Referer'],
      'https://page.example.test/watch/1',
    );
    final redirected = captured['https://cdn.example.test/final/poster.jpg']!;
    expect(redirected['Referer'], 'https://page.example.test/');
    expect(redirected['Referer'], isNot(contains('watch')));
    expect(redirected['Referer'], isNot(contains('secret')));
    expect(
      captured.keys.any((url) => url.contains('youtube')),
      isFalse,
    );
    final rows = await db.watchActive().first;
    expect(rows, hasLength(2));
    final withPoster =
        rows.firstWhere((row) => row.mediaUrl.endsWith('clip.mp4'));
    expect(File(repo.thumbnailPathOf(withPoster)).readAsBytesSync(),
        [0xff, 0xd8, 0xff]);
    final withoutPoster =
        rows.firstWhere((row) => row.mediaUrl.endsWith('clip2.mp4'));
    expect(File(repo.thumbnailPathOf(withoutPoster)).existsSync(), isFalse);
  });

  test('网页视频失败信息不泄露媒体地址或原始异常', () async {
    final dir = await Directory.systemTemp.createTemp('browser_video_fail_');
    addTearDown(() => dir.delete(recursive: true));
    final db = SavedDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = SavedRepository(
      database: db,
      filesDirectory: Directory(p.join(dir.path, 'files'))..createSync(),
    );

    final client = MockClient((request) async {
      throw http.ClientException(
        'reset https://video.example.test/secret-clip.mp4?token=secret',
      );
    });

    final report =
        await CandidateSaver(repository: repo, client: client).saveSelected(
      scan: PageScan(
        pageUrl: Uri.parse('https://page.example.test/watch/1'),
        tags: const ['anime'],
        images: const [],
      ),
      videos: [
        VideoCandidate(
          url: Uri.parse('https://video.example.test/secret-clip.mp4'),
        ),
      ],
    );

    expect(report.saved, 0);
    expect(report.failures, hasLength(1));
    expect(report.failures.single, contains('连接失败'));
    expect(report.failures.single, isNot(contains('video.example.test')));
    expect(report.failures.single, isNot(contains('secret')));
    expect(report.failures.single, isNot(contains('reset')));
  });
}
