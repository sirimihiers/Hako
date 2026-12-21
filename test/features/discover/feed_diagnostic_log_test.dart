import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/custom_booru_source.dart';
import 'package:hako/features/discover/data/danbooru_source.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';

class _Source extends FeedSource {
  _Source(this.read);
  final Future<FeedPage> Function() read;
  @override
  SourceId get id => SourceId.custom;
  @override
  String get key => 'pixiv:tag_search:private-search-keyword';
  @override
  Future<FeedPage> fetchPage({String? cursor}) => read();
}

class _PluginNamedSource extends FeedSource {
  @override
  SourceId get id => SourceId.custom;
  @override
  String get key => 'plugin:subscription:pixiv-ranking';
  @override
  String get displayName => 'Pixiv 排行榜';
  @override
  Future<FeedPage> fetchPage({String? cursor}) async =>
      const FeedPage(items: []);
}

void main() {
  test('records safe categories, counts and actual HTTP statuses, bounded',
      () async {
    final log = FeedDiagnosticLog(capacity: 2);
    addTearDown(log.dispose);
    var n = 0;
    final controller = FeedController(
      diagnosticLog: log,
      diagnosticContext: FeedDiagnosticContext.search,
      sources: [
        _Source(() async {
          switch (n++) {
            case 0:
              return const FeedPage(
                  items: [], availability: FeedAvailability.upstreamEmpty);
            case 1:
              return FeedPage(items: [
                FeedItem(
                  id: 'private-id',
                  source: SourceId.custom,
                  kind: MediaKind.image,
                  rating: ContentRating.adult,
                  mediaUrl: 'https://private.test/image',
                  pageUrl: 'https://private.test/page',
                  authorName: 'private-author',
                  tags: const [],
                  publishedAt: DateTime.utc(2026),
                ),
              ]);
            case 2:
              throw const FeedSourceException('Cookie=secret', httpStatus: 403);
            case 3:
              throw const FeedSourceException('Cookie=secret', httpStatus: 429);
            default:
              return const FeedPage(
                  items: [], availability: FeedAvailability.incomplete);
          }
        })
      ],
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(log.entries.single.statusLabel, '站点返回空列表');
    expect(log.entries.single.level, FeedDiagnosticLevel.info);
    await controller.refresh();
    expect(log.entries.first.statusLabel, '本页作品被内容分级或屏蔽规则过滤');
    expect(log.entries.first.itemCount, 1);
    expect(log.entries.first.isFailure, false);
    await controller.refresh();
    expect(log.entries, hasLength(2));
    final denied = log.entries.first;
    expect(denied.sourceLabel, 'Pixiv 标签搜索');
    expect(denied.operation, '搜索 · 第一页');
    expect(denied.statusLabel, '站点拒绝访问');
    expect(denied.httpStatus, 403);
    expect(denied.isFailure, true);
    expect(denied.level, FeedDiagnosticLevel.error);
    await controller.refresh();
    expect(log.entries.first.level, FeedDiagnosticLevel.warning);
    expect(log.entries.first.statusLabel, '请求过于频繁');
    expect(log.entries.first.isFailure, true);
    await controller.refresh();
    expect(log.entries.first.level, FeedDiagnosticLevel.warning);
    expect(log.entries.first.statusLabel, '仅获得部分结果');
    expect(log.entries.first.isFailure, false);
    log.clear();
    expect(log.entries, isEmpty);
  });

  test('uses safe displayName while keeping custom host whitelist and parseError label',
      () {
    expect(FeedDiagnosticLog.sourceName(PixivTopFeedSource()), 'Pixiv 热门推荐');
    expect(FeedDiagnosticLog.sourceName(DanbooruFeedSource()), 'Danbooru');
    expect(
      FeedDiagnosticLog.sourceName(
        CustomBooruFeedSource(
          config: const CustomSourceConfig(
            id: 'private_id',
            name: 'My Secret Site',
            type: CustomSourceType.moebooru,
            host: 'secret.example.invalid',
          ),
        ),
      ),
      '自定义 Booru',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const FeedSourceException(
          'Danbooru 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        ),
      ),
      '响应格式异常',
    );
  });

  test('插件来源即使伪装成白名单名称也固定归为本地来源插件', () async {
    final source = _PluginNamedSource();
    expect(source.displayName, 'Pixiv 排行榜');
    expect(FeedDiagnosticLog.sourceName(source), '本地来源插件');

    final log = FeedDiagnosticLog();
    addTearDown(log.dispose);
    final controller = FeedController(
      diagnosticLog: log,
      diagnosticContext: FeedDiagnosticContext.discover,
      sources: [source],
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(log.entries.single.sourceLabel, '本地来源插件');
  });

  test('records Hanime verificationRequired with safe label and no leakage',
      () async {
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 403,
        ),
      ),
      '站点要求手动验证',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
          httpStatus: 503,
          stage: HanimeFeedStage.details,
        ),
      ),
      '站点要求手动验证',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(
          HanimeFeedFailureKind.verificationRequired,
        ),
      ),
      '站点要求手动验证',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(
          HanimeFeedFailureKind.accessDenied,
          httpStatus: 403,
          stage: HanimeFeedStage.listing,
        ),
      ),
      '列表访问被拒',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(
          HanimeFeedFailureKind.accessDenied,
          httpStatus: 403,
          stage: HanimeFeedStage.details,
        ),
      ),
      '作品详情访问被拒',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(HanimeFeedFailureKind.offline),
      ),
      '设备离线',
    );
    expect(
      FeedDiagnosticLog.failureLabel(
        const HanimeFeedFailure(HanimeFeedFailureKind.transport),
      ),
      'TLS/代理/传输失败',
    );

    final log = FeedDiagnosticLog();
    addTearDown(log.dispose);
    final controller = FeedController(
      diagnosticLog: log,
      diagnosticContext: FeedDiagnosticContext.discover,
      sources: [
        _Source(() async {
          throw const HanimeFeedFailure(
            HanimeFeedFailureKind.verificationRequired,
            httpStatus: 403,
          );
        }),
      ],
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final entry = log.entries.single;
    expect(entry.statusLabel, '站点要求手动验证');
    expect(entry.httpStatus, 403);
    expect(entry.isFailure, isTrue);
    expect(entry.level, FeedDiagnosticLevel.error);
  });
}
