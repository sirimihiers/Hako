import 'package:flutter_test/flutter_test.dart';

import 'package:hako/features/browser/page_scan.dart';

void main() {
  final pageUrl = Uri.parse('https://www.example.test/works/42');

  PageScan scanOf(Map<String, Object?> json) {
    return PageScan.fromJson(json, pageUrl: pageUrl);
  }

  test('解析标签：去掉空白，忽略大小写重复和非文字内容', () {
    final scan = scanOf({
      'tags': ['  原创 ', 'Original', 'original', '', 42],
      'images': <Object?>[],
    });

    expect(scan.tags, ['原创', 'Original']);
  });

  test('解析图片：相对地址按页面地址补全，丢弃非 http 地址和重复地址', () {
    final scan = scanOf({
      'tags': ['原创'],
      'images': [
        {'src': '/img/1.png', 'width': 1200, 'height': 1600},
        {'src': 'https://img.example.test/2.jpg', 'width': 0, 'height': 0},
        {'src': 'https://img.example.test/2.jpg', 'width': 800, 'height': 600},
        {'src': 'data:image/png;base64,AAAA', 'width': 10, 'height': 10},
        {'src': 'blob:https://www.example.test/abc', 'width': 10, 'height': 10},
        {'src': 'javascript:alert(1)'},
        {'width': 100, 'height': 100},
      ],
    });

    expect(scan.images.map((image) => image.url.toString()), [
      'https://www.example.test/img/1.png',
      'https://img.example.test/2.jpg',
    ]);
    expect(scan.images.first.width, 1200);
    expect(scan.images.first.height, 1600);
    // 尺寸为 0 视为未知，保留第一次出现的那条记录。
    expect(scan.images.last.width, isNull);
    expect(scan.images.last.height, isNull);
  });

  test('字段类型不对时忽略，不报错', () {
    final scan = scanOf({'tags': 'not-a-list', 'images': 'nope'});

    expect(scan.tags, isEmpty);
    expect(scan.images, isEmpty);
    expect(scan.authorName, isNull);
  });

  test('解析作者：去掉首尾空白，空白或非文字内容视为没有作者', () {
    expect(scanOf({'author': '  小牧まりあ '}).authorName, '小牧まりあ');
    expect(scanOf({'author': '   '}).authorName, isNull);
    expect(scanOf({'author': 42}).authorName, isNull);
    expect(scanOf({'tags': <Object?>[]}).authorName, isNull);
  });

  test('扫描脚本覆盖懒加载、srcset、背景图与 shadowRoot', () {
    for (final needle in [
      'currentSrc',
      'data-src',
      'data-original',
      'data-lazy-src',
      'srcset',
      'shadowRoot',
      'backgroundImage',
      // picture 里的 source 与 video 里的 source 都由 SOURCE 分支处理。
      "'SOURCE'",
    ]) {
      expect(scanPageScript, contains(needle), reason: needle);
    }
    // 视频仍然覆盖 video/source 与 m3u8 直链。
    expect(scanPageScript, contains(r'.(mp4|webm|m3u8|mov|m4v)'));
  });

  test('解析脚本产出的懒加载、srcset、背景图与视频候选', () {
    // 与 scanPageScript 的返回结构一致：宽度为 0 表示未知。
    final scan = scanOf({
      'tags': ['原创'],
      'images': [
        {'src': '/lazy.jpg', 'width': 640, 'height': 480, 'from': 'data-src'},
        {'src': '/lazy-large.jpg', 'width': 1600, 'height': 0},
        {'src': '/pic-1920.webp', 'width': 1920, 'height': 0},
        {'src': '/bg.jpg', 'width': 300, 'height': 200},
        {'src': '/shadow.jpg', 'width': 0, 'height': 0},
      ],
      'videos': [
        {
          'src': '/clip.m3u8',
          'poster': '/poster.jpg',
          'width': 1280,
          'height': 720,
        },
      ],
    });

    expect(scan.images.map((image) => image.url.toString()), [
      'https://www.example.test/lazy.jpg',
      'https://www.example.test/lazy-large.jpg',
      'https://www.example.test/pic-1920.webp',
      'https://www.example.test/bg.jpg',
      'https://www.example.test/shadow.jpg',
    ]);
    expect(scan.images.first.width, 640);
    // 宽度描述符给出候选宽度，高度未知；0 仍按未知处理。
    expect(scan.images[1].width, 1600);
    expect(scan.images[1].height, isNull);
    expect(scan.images.last.width, isNull);
    expect(scan.videos.single.url.toString(),
        'https://www.example.test/clip.m3u8');
    expect(scan.videos.single.posterUrl?.toString(),
        'https://www.example.test/poster.jpg');
  });
}
