import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/hanime_feed_failure.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_source_failures.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/source_capabilities.dart';

/// 每次都直接失败的来源，用来覆盖按能力声明区分的失败展示与登录恢复逻辑。
class _FailingSource extends FeedSource {
  _FailingSource(
    this.key,
    this.error, {
    SourceCapabilities capabilities = const SourceCapabilities(),
    String? displayName,
  })  : _capabilities = capabilities,
        _displayName = displayName;

  @override
  final String key;
  final FeedSourceException error;
  final SourceCapabilities _capabilities;
  final String? _displayName;

  @override
  SourceId get id => SourceId.custom;

  @override
  SourceCapabilities get capabilities => _capabilities;

  @override
  String get displayName => _displayName ?? super.displayName;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async => throw error;
}

PixivTopFeedSource _pixivSource(int status) => PixivTopFeedSource(
      pixivCookie: 'PHPSESSID=sess_qa',
      client: MockClient((_) async => http.Response('', status)),
    );

Future<void> _pump(
  WidgetTester tester,
  FeedSource source, {
  VoidCallback? onOpenPixivLogin,
}) async {
  final controller = FeedController(sources: [source]);
  addTearDown(controller.dispose);
  await controller.refresh();
  expect(controller.errors.keys, [source.key]);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FeedSourceFailures(
          controller: controller,
          onOpenPixivLogin: onOpenPixivLogin,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('320dp 160% 字号 $brightness 显示完整操作', (tester) async {
      tester.view.physicalSize = const Size(320, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = _FailingSource(
        'long_name',
        const FeedSourceException('private', httpStatus: 401),
        displayName: '非常长的自定义来源名称用于测试窄屏自动换行',
        capabilities:
            const SourceCapabilities(supportsInAppLoginRecovery: true),
      );
      final controller = FeedController(sources: [source]);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
            body: FeedSourceFailures(
                controller: controller, onOpenPixivLogin: () {})),
      ));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(TextButton).first).height,
          greaterThanOrEqualTo(44));
      expect(tester.getSize(find.byType(TextButton).last).height,
          greaterThanOrEqualTo(44));
      expect(find.text('去登录'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
    });
  }

  testWidgets('7 个网络类失败按脱敏分类合并，大字、减少动态效果下可展开逐频道重试', (tester) async {
    tester.view.physicalSize = const Size(320, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = FeedController(sources: [
      _FailingSource(
          'opaque-0', const HanimeFeedFailure(HanimeFeedFailureKind.connection),
          displayName: 'Hanime1'),
      for (var i = 1; i < 7; i++)
        _FailingSource(
            'opaque-$i',
            const FeedSourceException(
              'private-connection-detail',
              failureKind: FeedFailureKind.network,
            ),
            displayName: '测试频道 $i'),
    ]);
    addTearDown(controller.dispose);
    await controller.refresh();
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.6), disableAnimations: true),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: FeedSourceFailures(controller: controller, summarize: true),
        ),
      ),
    ));
    expect(find.text('7 个频道加载失败'), findsOneWidget);
    expect(find.text('无法连接到站点，请检查网络后再试。'), findsOneWidget);
    expect(find.text('全部重试'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsNWidgets(7));
    expect(find.textContaining('private-connection-detail'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('收起详情'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('失败汇总直接保留登录恢复入口，不将 401 纳入批量重试', (tester) async {
    var logins = 0;
    final controller = FeedController(sources: [
      _pixivSource(401),
      _FailingSource(
          'timeout', const FeedSourceException('private', httpStatus: 408)),
    ]);
    addTearDown(controller.dispose);
    await controller.refresh();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FeedSourceFailures(
          controller: controller,
          summarize: true,
          onOpenPixivLogin: () => logins++,
        ),
      ),
    ));
    expect(find.text('全部重试'), findsNothing);
    expect(find.text('重试 1 个频道'), findsOneWidget);
    await tester.tap(find.text('去登录'));
    expect(logins, 1);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('登录态已失效'), findsOneWidget);
    await tester.tap(find.text('去登录'));
    expect(logins, 2);
  });

  testWidgets('Pixiv 401 显示登录态失效，并给出「去登录」入口', (tester) async {
    var opened = 0;
    await _pump(tester, _pixivSource(401), onOpenPixivLogin: () => opened++);

    expect(find.textContaining('登录态已失效'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('去登录'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('Pixiv 403 显示访问受限/需验证，同样可以切换去登录', (tester) async {
    await _pump(tester, _pixivSource(403), onOpenPixivLogin: () {});

    expect(find.textContaining('访问受限或需验证'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
  });

  testWidgets('Pixiv 429 显示请求过于频繁，不提供登录入口', (tester) async {
    await _pump(tester, _pixivSource(429), onOpenPixivLogin: () {});

    expect(find.textContaining('请求过于频繁'), findsOneWidget);
    expect(find.text('去登录'), findsNothing);
  });

  testWidgets('没有传入登录回调时只显示状态与重试', (tester) async {
    await _pump(tester, _pixivSource(401));

    expect(find.textContaining('登录态已失效'), findsOneWidget);
    expect(find.text('去登录'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('非 Pixiv 来源显示访问受限文案', (tester) async {
    await _pump(
      tester,
      _FailingSource(
        'custom:qa',
        const FeedSourceException('boom', httpStatus: 403),
      ),
      onOpenPixivLogin: () {},
    );

    expect(find.textContaining('访问受限或需验证'), findsOneWidget);
    expect(find.text('去登录'), findsNothing);
  });

  testWidgets('基于 supportsInAppLoginRecovery 与 failureKind 驱动登录恢复，不依赖 key 前缀',
      (tester) async {
    var opened = 0;
    await _pump(
      tester,
      _FailingSource(
        'opaque_channel_key',
        const FeedSourceException(
          'need auth',
          failureKind: FeedFailureKind.authExpired,
        ),
        capabilities: const SourceCapabilities(
          supportsInAppLoginRecovery: true,
        ),
        displayName: '认证测试源',
      ),
      onOpenPixivLogin: () => opened++,
    );

    expect(find.text('认证测试源 登录态已失效'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
    await tester.tap(find.text('去登录'));
    await tester.pump();
    expect(opened, 1);

    await _pump(
      tester,
      _FailingSource(
        'opaque_channel_key',
        const FeedSourceException(
          'slow down',
          failureKind: FeedFailureKind.rateLimited,
        ),
        capabilities: const SourceCapabilities(
          supportsInAppLoginRecovery: true,
        ),
        displayName: '认证测试源',
      ),
      onOpenPixivLogin: () => opened++,
    );
    expect(find.text('认证测试源 请求过于频繁'), findsOneWidget);
    expect(find.text('去登录'), findsNothing);
  });
}
