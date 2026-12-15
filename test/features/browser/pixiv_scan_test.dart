import 'package:flutter_test/flutter_test.dart';

import 'package:hako/features/browser/pixiv_scan.dart';

void main() {
  String? idOf(String url) => pixivArtworkId(Uri.parse(url));

  test('识别 Pixiv 作品页，带不带语言前缀都行', () {
    expect(idOf('https://www.pixiv.net/artworks/152890324'), '152890324');
    expect(idOf('https://www.pixiv.net/en/artworks/152890324'), '152890324');
    expect(idOf('https://www.pixiv.net/zh_tw/artworks/152890324'), '152890324');
    expect(idOf('https://pixiv.net/en/artworks/152890324/'), '152890324');
    // 地址带查询参数或锚点时仍然识别。
    expect(
      idOf('https://www.pixiv.net/en/artworks/152890324?mode=1#top'),
      '152890324',
    );
  });

  test('不是作品页的地址不识别', () {
    expect(idOf('https://www.pixiv.net/'), isNull);
    expect(idOf('https://www.pixiv.net/en/users/29008055'), isNull);
    expect(idOf('https://www.pixiv.net/en/tags/original/artworks'), isNull);
    expect(idOf('https://www.pixiv.net/en/artworks/abc'), isNull);
    expect(idOf('https://www.pixiv.net/en/artworks/152890324/extra'), isNull);
  });

  test('别的网站即使路径像作品页也不识别', () {
    expect(idOf('https://www.example.test/artworks/152890324'), isNull);
    expect(idOf('https://pixiv.net.example.test/artworks/152890324'), isNull);
    expect(idOf('https://i.pximg.net/artworks/152890324'), isNull);
  });
}
