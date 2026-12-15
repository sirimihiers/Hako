import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/settings/sources_settings_page.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_inappwebview_platform.dart';

void main() {
  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform();
  });

  for (final saved in [false, true]) {
    testWidgets('Pixiv 登录入口始终打开官方账号页（已保存会话：$saved）', (tester) async {
      final store = SourcesStore.memory(
        initial: SourcesPreferences(
          pixivCookie: saved ? 'PHPSESSID=fake_fixture' : '',
        ),
      );
      addTearDown(store.dispose);
      await tester
          .pumpWidget(MaterialApp(home: SourcesSettingsPage(store: store)));
      final login = find.text(saved ? '重新登录 Pixiv' : '去网页登录 Pixiv').first;
      await tester.ensureVisible(login);
      await tester.tap(login);
      await tester.pumpAndSettle();
      final webView = tester.widget<InAppWebView>(find.byType(InAppWebView));
      expect(webView.platform.params.initialUrlRequest!.url.toString(),
          'https://accounts.pixiv.net/login');
    });
  }
}
