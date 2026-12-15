import 'package:flutter_test/flutter_test.dart';

import 'package:hako/features/browser/page_scan.dart';
import 'package:hako/features/browser/save_rules.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/video/video_link.dart';

ImageCandidate _image(String path, {int? width, int? height}) {
  return ImageCandidate(
    url: Uri.parse('https://img.example.test$path'),
    width: width,
    height: height,
  );
}

PageScan _scan({
  List<String> tags = const ['原创'],
  List<ImageCandidate> images = const [],
  String pageUrl = 'https://www.example.test/works/1',
}) {
  return PageScan(pageUrl: Uri.parse(pageUrl), tags: tags, images: images);
}

void main() {
  final large = _image('/large.png', width: 1200, height: 1600);

  test('YouTube、Bilibili、niconico 的页面只能在线观看，标签和图片正常也不能保存', () {
    for (final pageUrl in [
      'https://www.youtube.com/watch?v=AbCdEfGh123',
      'https://youtu.be/AbCdEfGh123',
      'https://www.bilibili.com/video/BV1xx411c7mD',
      'https://www.nicovideo.jp/watch/sm9',
    ]) {
      final decision = decideSave(_scan(pageUrl: pageUrl, images: [large]));

      expect(decision, isA<SaveBlocked>(), reason: pageUrl);
      expect((decision as SaveBlocked).reason, streamingOnlyMessage);
    }
  });

  test('读不到标签的页面不能保存', () {
    final decision = decideSave(_scan(tags: const [], images: [large]));

    expect(decision, isA<SaveBlocked>());
  });

  test('标签命中黑名单（不区分大小写）时整页不能保存', () {
    expect(
      decideSave(_scan(tags: const ['原创', 'LOLI'], images: [large])),
      isA<SaveBlocked>(),
    );
    expect(
      decideSave(_scan(tags: const ['ロリ'], images: [large])),
      isA<SaveBlocked>(),
    );
  });

  test('扫描实时读取自定义屏蔽标签，移除后重新允许符合规则的页面', () async {
    final store = CustomBlockedTagsStore.memory();
    addTearDown(store.dispose);
    final scan = _scan(images: [large]);

    expect(decideSave(scan, customBlockedTagsStore: store), isA<SaveAllowed>());
    await store.add('#原创');
    expect(decideSave(scan, customBlockedTagsStore: store), isA<SaveBlocked>());
    await store.remove('原创');
    expect(decideSave(scan, customBlockedTagsStore: store), isA<SaveAllowed>());
    expect(
      decideSave(
        _scan(tags: ['写真'], images: [large]),
        customBlockedTagsStore: store,
      ),
      isA<SaveBlocked>(),
    );
  });

  test('没有图片时不能保存', () {
    expect(decideSave(_scan()), isA<SaveBlocked>());
  });

  test('只有图标那样的小图时不能保存', () {
    final icon = _image('/icon.png', width: 64, height: 64);

    expect(decideSave(_scan(images: [icon])), isA<SaveBlocked>());
  });

  test('标签正常时只保留大图和尺寸未知的图片', () {
    final icon = _image('/icon.png', width: 64, height: 64);
    final unknown = _image('/unknown.jpg');
    final tall = _image('/tall.png', width: 150, height: 400);

    final decision = decideSave(_scan(images: [icon, large, unknown, tall]));

    expect(decision, isA<SaveAllowed>());
    final allowed = decision as SaveAllowed;
    expect(allowed.candidates.map((image) => image.url.path), [
      '/large.png',
      '/unknown.jpg',
      '/tall.png',
    ]);
  });
}
