import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/x_public_post_preview.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const safe = 'https://x.com/Interior/status/507185938620219395';
final post = XPublicPostLink.parse(safe)!;
final good = {
  'type': 'rich',
  'provider_name': 'X',
  'url': safe,
  'author_name': 'Interior',
  'html': '<script src="https://bad.test/"></script>',
};

void main() {
  test('canonicalizes official links and discards all tracking parameters', () {
    expect(
        XPublicPostLink.parse(
                'https://twitter.com/Interior/status/507185938620219395?s=19#x')
            ?.url
            .toString(),
        'https://x.com/interior/status/507185938620219395');
    expect(
        XPublicPostLink.parse('https://x.com/i/web/status/507185938620219395')
            ?.id,
        post.id);
  });

  test(
      'private views, short links, authority tricks and wrong routes are not accepted',
      () {
    for (final url in [
      'https://x.com/i/bookmarks',
      'https://x.com/i/lists/123',
      'https://t.co/abc',
      'https://x.com.bad.test/interior/status/1',
      'https://name@x.com/a/status/1',
      'http://x.com/a/status/1',
      'https://x.com/a/status/1/photo/1',
      'https://x.com:91/a/status/1',
      'https://x.com/a%2Fb/status/1',
    ]) {
      expect(XPublicPostLink.parse(url), isNull, reason: url);
    }
  });

  test('makes an anonymous no-redirect request and does not return remote HTML',
      () async {
    final c = XPublicPostPreviewClient(MockClient((r) async {
      expect(r.url.host, 'publish.x.com');
      expect(r.url.path, '/oembed');
      expect(r.url.queryParameters['url'], post.url.toString());
      expect(r.url.queryParameters['dnt'], 'true');
      expect(r.headers['Authorization'], isNull);
      expect(r.headers['Cookie'], isNull);
      expect(r.followRedirects, isFalse);
      return http.Response(jsonEncode(good), 200);
    }));
    final data = await c.fetch(post);
    expect(data.author, 'Interior');
    expect(data.link.id, post.id);
  });

  test('rejects a different post and distinguishes blocked and rate-limited',
      () async {
    for (final (status, body, reason) in [
      (
        200,
        jsonEncode({...good, 'url': 'https://x.com/other/status/1'}),
        XPublicPreviewFailure.invalidResult
      ),
      (403, '', XPublicPreviewFailure.unavailable),
      (429, '', XPublicPreviewFailure.rateLimited),
      (302, '', XPublicPreviewFailure.service),
    ]) {
      final c = XPublicPostPreviewClient(
          MockClient((_) async => http.Response(body, status)));
      await expectLater(
          c.fetch(post),
          throwsA(isA<XPublicPreviewException>()
              .having((e) => e.reason, 'reason', reason)));
    }
  });
}
