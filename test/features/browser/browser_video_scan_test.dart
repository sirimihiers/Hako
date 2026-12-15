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
    expect(scan.videos.single.url.toString(), 'https://example.test/media/clip.mp4');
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

  test('CandidateSaver.saveSelected 支持同时保存网页图片和视频并携带 Referer', () async {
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

    final pageUrl = Uri.parse('https://example.test/watch/99');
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

    final report = await CandidateSaver(repository: repo, client: client)
        .saveSelected(
      scan: scan,
      images: scan.images,
      videos: scan.videos,
    );

    expect(report.saved, 2);
    expect(report.savedVideos, 1);
    expect(report.failures, isEmpty);
    expect(report.summary, '已下载 2 项并加入收藏库（图片 1 · 视频 1）。');
    expect(seenReferers['/clip.mp4'], pageUrl.toString());
    expect(seenReferers['/poster.jpg'], pageUrl.toString());

    final rows = await db.watchActive().first;
    expect(rows, hasLength(2));
    final videoRow = rows.firstWhere((r) => r.kind == 'video');
    expect(File(repo.filePathOf(videoRow)).readAsBytesSync(), [10, 20, 30, 40, 50]);
    expect(File(repo.thumbnailPathOf(videoRow)).readAsBytesSync(), [0xff, 0xd8, 0xff]);
  });
}
