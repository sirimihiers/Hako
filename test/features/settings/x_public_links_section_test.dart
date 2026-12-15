import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/settings/widgets/x_public_links_section.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('author and media links are distinct canonical X routes', () {
    expect(
      xPublicAuthorLink(' @XCorpIndia ').toString(),
      'https://x.com/XCorpIndia',
    );
    expect(
      xPublicAuthorLink('XCorpIndia', media: true).toString(),
      'https://x.com/XCorpIndia/media',
    );
    for (final input in [
      'bookmarks',
      'i',
      'user/media',
      'https://x.com/user',
      '@@X',
      '含汉字',
    ]) {
      expect(xPublicAuthorLink(input), isNull);
    }
  });
  test('both public-list URL shapes strip pasted query and fragment', () {
    expect(
      xPublicListLink('https://twitter.com/i/lists/1387356896475062275?s=1#x')
          .toString(),
      'https://x.com/i/lists/1387356896475062275',
    );
    expect(
      xPublicListLink(
        'https://www.x.com/XCorpIndia/lists/covid-19-relief-work-15151',
      ).toString(),
      'https://x.com/XCorpIndia/lists/covid-19-relief-work-15151',
    );
  });
  test(
    'wrong host, private bookmarks route, and ambiguous paths fail closed',
    () {
      for (final input in [
        'https://x.com.evil.test/i/lists/123',
        'https://x.com@evil.test/i/lists/123',
        'https://user@x.com/i/lists/123',
        'https://x.com:443/i/lists/123',
        'http://x.com/i/lists/123',
        'https://x.com/i/bookmarks',
        'https://x.com/user/lists/hello%2Fthere',
        'https://x.com/i/lists/0',
        'https://x.com/i/lists/123/members',
      ]) {
        expect(xPublicListLink(input), isNull, reason: input);
      }
    },
  );
  testWidgets(
    'section only opens on a button tap and reports launch failure plainly',
    (tester) async {
      final opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: XPublicLinksSection(
              openLink: (url) async {
                opened.add(url);
                return opened.length != 3;
              },
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, '@XCorpIndia');
      await tester.enterText(
        find.byType(TextField).last,
        'https://x.com/i/lists/123?s=1',
      );
      expect(opened, isEmpty);
      for (final label in ['在 X 打开作者动态', '在 X 打开作者媒体', '在 X 打开列表']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(opened.map((url) => url.toString()), [
        'https://x.com/XCorpIndia',
        'https://x.com/XCorpIndia/media',
        'https://x.com/i/lists/123',
      ]);
      expect(find.text('无法打开 X，请检查系统是否有浏览器'), findsOneWidget);
    },
  );
}
