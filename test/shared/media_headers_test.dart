import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/media_headers.dart';

void main() {
  group('networkMediaHeaders 默认行为保持不变', () {
    test('Pixiv 媒体使用固定主站 Referer', () {
      final headers = networkMediaHeaders(
        mediaUrl: 'https://i.pximg.net/img-master/a.jpg?token=secret',
        pageUrl: 'https://example.test/posts/1?token=page-secret',
      );
      expect(headers['User-Agent'], hakoUserAgent);
      expect(headers['Referer'], pixivWebReferer);
    });

    test('其他站点继续使用完整作品页地址', () {
      final headers = networkMediaHeaders(
        mediaUrl: 'https://img.example.test/a.png',
        pageUrl: 'https://example.test/posts/1?x=1#frag',
      );
      expect(headers['User-Agent'], hakoUserAgent);
      expect(headers['Referer'], 'https://example.test/posts/1?x=1#frag');
    });

    test('没有页面地址时不发送 Referer', () {
      final headers = networkMediaHeaders(
        mediaUrl: 'https://img.example.test/a.png',
      );
      expect(headers['User-Agent'], hakoUserAgent);
      expect(headers.containsKey('Referer'), isFalse);
    });
  });

  group('browserMediaHeaders', () {
    test('Pixiv / pximg 媒体主机或页面主机维持固定 Referer', () {
      final pximg = browserMediaHeaders(
        mediaUrl: 'https://i.pximg.net/img-master/a.jpg?token=secret',
        pageUrl: 'https://example.test/works/7?token=page-secret#frag',
      );
      expect(pximg['User-Agent'], hakoUserAgent);
      expect(pximg['Referer'], pixivWebReferer);

      final pixivPage = browserMediaHeaders(
        mediaUrl: 'https://img.example.test/a.png',
        pageUrl: 'https://www.pixiv.net/artworks/7?token=secret#frag',
      );
      expect(pixivPage['Referer'], pixivWebReferer);
    });

    test('公开 HTTPS 跨域只发送 origin，不带路径、查询、片段或用户信息', () {
      final headers = browserMediaHeaders(
        mediaUrl: 'https://img.example.test/a.png?token=media-secret',
        pageUrl:
            'https://user:pass@www.example.test/works/7?token=page-secret#frag',
      );
      expect(headers['User-Agent'], hakoUserAgent);
      expect(headers['Referer'], 'https://www.example.test/');
      expect(headers['Referer'], isNot(contains('/works')));
      expect(headers['Referer'], isNot(contains('secret')));
      expect(headers['Referer'], isNot(contains('user')));
      expect(headers['Referer'], isNot(contains('#')));
    });

    test('跨域保留非默认端口', () {
      final headers = browserMediaHeaders(
        mediaUrl: 'https://img.example.test/a.png',
        pageUrl: 'https://www.example.test:8443/works/7?q=1',
      );
      expect(headers['Referer'], 'https://www.example.test:8443/');
    });

    test('同源公开页面只保留路径并去掉查询、片段与用户信息', () {
      final headers = browserMediaHeaders(
        mediaUrl: 'https://img.example.test:443/a.png?token=media-secret',
        pageUrl:
            'https://user:pass@img.example.test/works/7?token=page-secret#frag',
      );
      expect(headers['Referer'], 'https://img.example.test/works/7');
      expect(headers['Referer'], isNot(contains('?')));
      expect(headers['Referer'], isNot(contains('#')));
      expect(headers['Referer'], isNot(contains('user')));
      expect(headers['Referer'], isNot(contains('secret')));
    });

    test('同源根路径保持 origin', () {
      final headers = browserMediaHeaders(
        mediaUrl: 'https://img.example.test/a.png',
        pageUrl: 'https://img.example.test/?token=secret#frag',
      );
      expect(headers['Referer'], 'https://img.example.test/');
    });

    test('HTTPS 页面请求 HTTP 媒体（协议降级）不发送 Referer', () {
      final headers = browserMediaHeaders(
        mediaUrl: 'http://img.example.test/a.png',
        pageUrl: 'https://www.example.test/works/7',
      );
      expect(headers.containsKey('Referer'), isFalse);
    });

    test('私有、本地与无法验证的来源不发送 Referer', () {
      for (final pageUrl in [
        'http://localhost:8080/works/1',
        'http://127.0.0.1/works/1',
        'http://10.0.0.5/works/1',
        'http://172.16.0.5/works/1',
        'http://192.168.1.5/works/1',
        'http://169.254.1.5/works/1',
        'http://[::1]/works/1',
        'http://[fe80::1]/works/1',
        'http://[fd00::1]/works/1',
        'http://printer.local/works/1',
        'http://intranet/works/1',
        'ftp://example.test/works/1',
        'file:///tmp/page.html',
        'javascript:alert(1)',
        '',
        'not a url',
      ]) {
        final headers = browserMediaHeaders(
          mediaUrl: 'https://img.example.test/a.png',
          pageUrl: pageUrl,
        );
        expect(headers.containsKey('Referer'), isFalse, reason: pageUrl);
      }

      final privateMedia = browserMediaHeaders(
        mediaUrl: 'http://192.168.1.5/a.png',
        pageUrl: 'https://www.example.test/works/7',
      );
      expect(privateMedia.containsKey('Referer'), isFalse);
    });

    test('无页面地址或媒体地址无法验证时只有 UA', () {
      expect(
        browserMediaHeaders(mediaUrl: 'https://img.example.test/a.png'),
        {'User-Agent': hakoUserAgent},
      );
      expect(
        browserMediaHeaders(
          mediaUrl: 'file:///tmp/a.png',
          pageUrl: 'https://www.example.test/works/7',
        ),
        {'User-Agent': hakoUserAgent},
      );
    });
  });

  group('browserPreviewHeaders', () {
    test('Pixiv 媒体与页面仍使用固定主站 Referer', () {
      expect(
        browserPreviewHeaders(
          mediaUrl: 'https://i.pximg.net/img-master/a.jpg?token=secret',
          pageUrl: 'https://example.test/works/7?token=page-secret#frag',
        )['Referer'],
        pixivWebReferer,
      );
      expect(
        browserPreviewHeaders(
          mediaUrl: 'https://img.example.test/a.png',
          pageUrl: 'https://www.pixiv.net/artworks/7?token=secret#frag',
        )['Referer'],
        pixivWebReferer,
      );
    });

    test('同源与跨域公开页面都只发送 origin，不带路径、查询、片段或用户信息', () {
      for (final pageUrl in [
        'https://user:pass@img.example.test/works/7?token=page-secret#frag',
        'https://www.example.test:8443/works/7?token=page-secret#frag',
      ]) {
        final headers = browserPreviewHeaders(
          mediaUrl: 'https://img.example.test/a.png?token=media-secret',
          pageUrl: pageUrl,
        );
        expect(headers['User-Agent'], hakoUserAgent);
        final referer = headers['Referer']!;
        expect(referer, isNot(contains('/works')));
        expect(referer, isNot(contains('secret')));
        expect(referer, isNot(contains('user')));
        expect(referer, isNot(contains('#')));
        expect(referer, endsWith('/'));
      }
      expect(
        browserPreviewHeaders(
          mediaUrl: 'https://img.example.test/a.png',
          pageUrl: 'https://img.example.test/works/7?token=secret',
        )['Referer'],
        'https://img.example.test/',
      );
      expect(
        browserPreviewHeaders(
          mediaUrl: 'https://img.example.test/a.png',
          pageUrl: 'https://www.example.test:8443/works/7?q=1',
        )['Referer'],
        'https://www.example.test:8443/',
      );
    });

    test('协议降级、私有与无法验证来源不发送 Referer', () {
      expect(
        browserPreviewHeaders(
          mediaUrl: 'http://img.example.test/a.png',
          pageUrl: 'https://www.example.test/works/7',
        ).containsKey('Referer'),
        isFalse,
      );
      for (final pageUrl in [
        'http://localhost:8080/works/1',
        'http://127.0.0.1/works/1',
        'http://192.168.1.5/works/1',
        'http://printer.local/works/1',
        'ftp://example.test/works/1',
        '',
      ]) {
        expect(
          browserPreviewHeaders(
            mediaUrl: 'https://img.example.test/a.png',
            pageUrl: pageUrl,
          ).containsKey('Referer'),
          isFalse,
          reason: pageUrl,
        );
      }
      expect(
        browserPreviewHeaders(
          mediaUrl: 'http://192.168.1.5/a.png',
          pageUrl: 'https://www.example.test/works/7',
        ).containsKey('Referer'),
        isFalse,
      );
    });
  });
}
