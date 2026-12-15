import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/data/pixiv_session_check.dart';

void main() {
  PixivSessionCheck check(int status, String body) => checkPixivSessionResponse(
        PixivHttpResponse(statusCode: status, body: body),
      );

  test('验证成功不要求关注列表存在作品', () {
    expect(
      check(200, '{"error":false,"body":{"thumbnails":{"illust":[]}}}'),
      PixivSessionCheck.verified,
    );
  });

  test('HTTP 403、登录 HTML、缺字段或访客响应不会误报成功', () {
    expect(check(403, 'Forbidden'), PixivSessionCheck.unavailable);
    expect(check(200, '<html>login</html>'), PixivSessionCheck.unavailable);
    expect(
        check(200, '{"error":false,"body":{}}'), PixivSessionCheck.unavailable);
    expect(check(200, '{"error":true,"body":[]}'), PixivSessionCheck.rejected);
    expect(check(401, ''), PixivSessionCheck.rejected);
  });
}
