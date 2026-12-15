import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/data/pixiv_original_resolver.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/settings/feed_diagnostic_export.dart';

FeedItem _item(String id) => FeedItem(
      id: 'pixiv:$id',
      source: SourceId.custom,
      sourceLabelOverride: 'Pixiv 榜单',
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://i.pximg.net/img-master/img/2026/01/01/00/00/00/'
          '$id' '_p0_master1200.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/$id',
      authorName: 'qa',
      tags: const ['原创'],
      publishedAt: DateTime.utc(2026),
    );

void main() {
  test('解析原图遇到 403 时写一条脱敏诊断，不落网址或异常文本', () async {
    final log = FeedDiagnosticLog();
    final resolver = PixivOriginalResolver(
      bridge: PixivHttpBridge(
        client: MockClient((_) async => http.Response('forbidden', 403)),
      ),
      log: log,
    );
    addTearDown(resolver.dispose);

    final pages = await resolver.resolvePages(
      _item('375001'),
      cookie: 'PHPSESSID=sess_qa',
      stillNeeded: () => true,
    );

    expect(pages, isNull);
    final entry = log.entries.single;
    expect(entry.sourceLabel, 'Pixiv 原图');
    expect(entry.operation, '发现 · 解析原图');
    expect(entry.statusLabel, '站点拒绝访问');
    expect(entry.httpStatus, 403);
    expect(entry.isFailure, isTrue);
    expect(entry.level, FeedDiagnosticLevel.error);

    final exported = formatFeedDiagnosticExport(log.entries);
    expect(exported, contains('Pixiv 原图'));
    expect(exported, contains('HTTP 403'));
    expect(exported, isNot(contains('375001')));
    expect(exported, isNot(contains('pximg')));
    expect(exported, isNot(contains('PHPSESSID')));
    expect(exported, isNot(contains('artworks')));
  });

  test('解析原图遇到 401 时区分登录失效文案', () async {
    final log = FeedDiagnosticLog();
    final resolver = PixivOriginalResolver(
      bridge: PixivHttpBridge(
        client: MockClient((_) async => http.Response('', 401)),
      ),
      log: log,
    );
    addTearDown(resolver.dispose);

    await resolver.resolve(
      _item('375002'),
      cookie: 'PHPSESSID=sess_qa',
      stillNeeded: () => true,
    );

    final entry = log.entries.single;
    expect(entry.httpStatus, 401);
    expect(entry.statusLabel, '需要登录或授权已失效');
  });

  test('解析成功时不写诊断日志', () async {
    final log = FeedDiagnosticLog();
    final resolver = PixivOriginalResolver(
      bridge: PixivHttpBridge(
        client: MockClient(
          (_) async => http.Response(
            '{"error":false,"body":[{"urls":{"original":'
            '"https://i.pximg.net/img-original/img/2026/01/01/00/00/00/'
            '375003_p0.png"}}]}',
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
      log: log,
    );
    addTearDown(resolver.dispose);

    final pages = await resolver.resolvePages(
      _item('375003'),
      cookie: 'PHPSESSID=sess_qa',
      stillNeeded: () => true,
    );

    expect(pages?.single, endsWith('375003_p0.png'));
    expect(log.entries, isEmpty);
  });
}
