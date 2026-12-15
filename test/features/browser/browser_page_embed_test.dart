import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hako/features/browser/browser_page.dart';
import 'package:hako/features/video/embed_player_page.dart';
import 'package:hako/features/video/video_link.dart';

import '../../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  Future<void> submitAddress(WidgetTester tester, String address) async {
    final addressField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == '输入网址',
    );
    await tester.enterText(addressField, address);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
  }

  testWidgets('地址栏输入 YouTube 视频链接，改用官方嵌入播放器并带上 Referer', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));

    await submitAddress(tester, 'https://youtu.be/AbCdEfGh123');

    expect(find.byType(EmbedPlayerPage), findsOneWidget);
    final webView = tester.widget<InAppWebView>(
      find.descendant(
        of: find.byType(EmbedPlayerPage),
        matching: find.byType(InAppWebView),
      ),
    );
    final request = webView.platform.params.initialUrlRequest!;
    expect(request.url.toString(), 'https://www.youtube.com/embed/AbCdEfGh123');
    expect(request.headers, {'Referer': youtubeEmbedReferer});
  });

  testWidgets('Bilibili 和 niconico 链接也走各自的官方嵌入地址，不带多余请求头', (tester) async {
    final cases = {
      'https://www.bilibili.com/video/BV1xx411c7mD':
          'https://player.bilibili.com/player.html?bvid=BV1xx411c7mD&p=1',
      'https://www.nicovideo.jp/watch/sm9':
          'https://embed.nicovideo.jp/watch/sm9',
    };
    for (final entry in cases.entries) {
      await tester.pumpWidget(const MaterialApp(home: BrowserPage()));

      await submitAddress(tester, entry.key);

      final webView = tester.widget<InAppWebView>(
        find.descendant(
          of: find.byType(EmbedPlayerPage),
          matching: find.byType(InAppWebView),
        ),
      );
      expect(webView.platform.params.initialUrlRequest!.url.toString(), entry.value);
      expect(webView.platform.params.initialUrlRequest!.headers, anyOf(isNull, isEmpty));
      // 回到网页页，再测下一个链接。
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('这三个站的非视频页面不拦截，仍然走普通浏览器', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: BrowserPage()));

    await submitAddress(tester, 'https://www.youtube.com/');

    expect(find.byType(EmbedPlayerPage), findsNothing);
  });
}
