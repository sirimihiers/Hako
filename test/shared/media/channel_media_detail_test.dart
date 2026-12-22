import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/channel_style.dart';
import 'package:hako/shared/media/channel_media_detail.dart';
import 'package:hako/shared/media/local_author_follows.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(void Function(BuildContext context) onOpen) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => onOpen(context),
            child: const Text('open'),
          ),
        ),
      ),
    );

void main() {
  for (final video in [false, true]) {
    testWidgets('主操作在作者后、标签和可复制长链接前：video=$video', (tester) async {
      const url =
          'https://example.test/artwork/12345678901234567890?source=fixture';
      await tester.pumpWidget(_host((context) {
        showChannelMediaDetail(
            context,
            ChannelMediaDetail(
              isVideo: video,
              authorName: '画师',
              sourceLabel: 'Fixture',
              pageUrl: url,
              tags: const ['风景'],
              onTapTag: (_) {},
              onPlayVideo: video ? () {} : null,
              customActionsWidget: const Text('收藏'),
              actions: [
                MediaDetailAction(
                  id: 'delete',
                  role: MediaDetailActionRole.destructive,
                  label: '删除',
                  onPressed: () {},
                ),
              ],
              localFollows: LocalAuthorFollows.memory(),
            ));
      }));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final order = ['画师', if (video) '播放', '收藏', '#风景', '作品链接', '删除']
          .map((text) => tester.getCenter(find.text(text)).dy)
          .toList();
      expect(order, orderedEquals([...order]..sort()));
      expect(find.text(url), findsNothing);
      expect(find.text('example.test'), findsOneWidget);
      await tester.ensureVisible(find.text('展开'));
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<SelectableText>(find.byType(SelectableText)).data, url);
      await tester.tap(find.text('收起'));
      await tester.pumpAndSettle();
      expect(find.text(url), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('社团显示身份而不改关注键；原出处与作品页分列，不占空头像', (tester) async {
    final store = LocalAuthorFollows.memory();
    await tester.pumpWidget(_host((context) {
      showChannelMediaDetail(
          context,
          ChannelMediaDetail(
            isVideo: false,
            authorName: '绘组',
            isCircle: true,
            sourceLabel: '聚合站',
            pageUrl: 'https://example.test/post/1',
            originSourceUrl: 'https://art.example.test/image/1',
            localFollows: store,
          ));
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('社团 · 绘组'), findsOneWidget);
    expect(find.byType(ChannelAvatar), findsNothing);
    expect(find.text('原出处'), findsOneWidget);
    expect(find.text('https://art.example.test/image/1'), findsOneWidget);
    expect(find.text('https://example.test/post/1'), findsOneWidget);
    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(await store.contains((host: 'example.test', name: '绘组')), isTrue);
    expect(
        await store.contains((host: 'example.test', name: '社团 · 绘组')), isFalse);
  });

  testWidgets('ChannelMediaDetail 渲染统一详情字段并回调标签', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(_host((context) {
      showChannelMediaDetail(
        context,
        ChannelMediaDetail(
          isVideo: false,
          authorName: '画师甲',
          sourceLabel: 'Fixture Site',
          pageUrl: 'https://example.test/artworks/1',
          title: '作品标题',
          savedAtText: '2026-12-13 10:00',
          tags: const ['original', 'tag with space'],
          footerHint: '在线收藏 · 查看时联网',
          onTapTag: tapped.add,
          localFollows: LocalAuthorFollows.memory(),
        ),
      );
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Pic.'), findsOneWidget);
    expect(find.text('// Fixture Site'), findsOneWidget);
    expect(find.text('作品标题'), findsOneWidget);
    expect(find.text('画师甲'), findsWidgets);
    expect(find.text('保存于：2026-12-13 10:00'), findsOneWidget);
    expect(find.text('#original'), findsOneWidget);
    expect(find.text('#tag with space'), findsOneWidget);
    expect(find.text('https://example.test/artworks/1'), findsOneWidget);
    expect(find.text('在线收藏 · 查看时联网'), findsOneWidget);

    await tester.tap(find.text('#original'));
    await tester.pumpAndSettle();
    expect(tapped, ['original']);
    // 点标签后详情已关闭。
    expect(find.text('Pic.'), findsNothing);
  });

  testWidgets('视频详情显示 Vid. 标识与播放按钮', (tester) async {
    var played = 0;
    await tester.pumpWidget(_host((context) {
      showChannelMediaDetail(
        context,
        ChannelMediaDetail(
          isVideo: true,
          authorName: '画师甲',
          sourceLabel: 'Fixture Site',
          pageUrl: 'https://example.test/videos/1',
          onPlayVideo: () => played++,
          localFollows: LocalAuthorFollows.memory(),
        ),
      );
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Vid.'), findsOneWidget);
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(played, 1);
  });

  testWidgets('敏感视频封面可飞入统一详情容器', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChannelMediaDetail(
              context,
              ChannelMediaDetail(
                isVideo: true,
                authorName: '画师甲',
                sourceLabel: 'Fixture Site',
                pageUrl: 'https://example.test/videos/1',
                sensitive: true,
                ratingBadge: 'NSFW',
                preview: const SizedBox(height: 80),
                motion: ChannelDetailMotionConfig(
                  tag: 'revealed-video-cover',
                  frame: NetworkImage('https://example.test/cover.jpg'),
                ),
                useMotionSheet: true,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(Hero, skipOffstage: false), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ChannelSheetHandle), findsOneWidget);
  });

  testWidgets('无帧冷路径仍使用统一淡入详情容器', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showChannelMediaDetail(
              context,
              const ChannelMediaDetail(
                isVideo: false,
                authorName: '画师甲',
                sourceLabel: 'Fixture Site',
                pageUrl: 'https://example.test/artworks/1',
                useMotionSheet: true,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(ChannelSheetHandle), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(Hero, skipOffstage: false), findsNothing);
  });

  testWidgets('动作按角色渲染：primary 实心、secondary 轻量、destructive 危险色',
      (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(_host((context) {
      showChannelMediaDetail(
        context,
        ChannelMediaDetail(
          isVideo: false,
          authorName: '画师甲',
          sourceLabel: 'Fixture Site',
          pageUrl: 'https://example.test/1',
          localFollows: LocalAuthorFollows.memory(),
          actions: [
            MediaDetailAction(
              id: 'save',
              label: '保存到收藏库',
              icon: Icons.download_rounded,
              role: MediaDetailActionRole.primary,
              onPressed: () => taps.add('save'),
            ),
            MediaDetailAction(
              id: 'open',
              label: '打开原站',
              icon: Icons.open_in_new,
              role: MediaDetailActionRole.secondary,
              onPressed: () => taps.add('open'),
            ),
            MediaDetailAction(
              id: 'delete',
              label: '移入回收站',
              icon: Icons.delete_outline,
              role: MediaDetailActionRole.destructive,
              onPressed: () => taps.add('delete'),
            ),
          ],
        ),
      );
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final save = find.byKey(const ValueKey('media-detail-action-save'));
    final open = find.byKey(const ValueKey('media-detail-action-open'));
    final delete = find.byKey(const ValueKey('media-detail-action-delete'));

    expect(tester.widget(save), isA<FilledButton>());
    expect(tester.widget(open), isA<OutlinedButton>());
    final deleteButton = tester.widget<OutlinedButton>(delete);
    expect(deleteButton.style?.foregroundColor?.resolve(<WidgetState>{}),
        HakoColors.dangerText(Brightness.light));

    await tester.tap(save);
    await tester.tap(open);
    await tester.tap(delete);
    expect(taps, ['save', 'open', 'delete']);
  });

  testWidgets('图片预览容器使用 14px 圆角与柔和中性底色', (tester) async {
    await tester.pumpWidget(_host((context) {
      showChannelMediaDetail(
        context,
        ChannelMediaDetail(
          isVideo: false,
          authorName: '画师甲',
          sourceLabel: 'Fixture Site',
          pageUrl: 'https://example.test/1',
          preview: const SizedBox(
            key: ValueKey('test-preview-box'),
            height: 180,
          ),
          onOpenFullImage: () {},
        ),
      );
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final clip = tester.widget<ClipRRect>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('test-preview-box')),
            matching: find.byType(ClipRRect),
          )
          .first,
    );
    expect(clip.borderRadius, BorderRadius.circular(14));
    final backdrop = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byWidget(clip),
            matching: find.byType(DecoratedBox),
          ),
        )
        .first
        .decoration as BoxDecoration;
    expect(backdrop.color, const Color(0xFFF3F5F6));
  });
}
