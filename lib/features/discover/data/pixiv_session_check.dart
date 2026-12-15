import 'dart:convert';

import 'pixiv_http_bridge.dart';

const pixivLoginUrl = 'https://accounts.pixiv.net/login';
const pixivSessionCheckPath = '/ajax/follow_latest/illust?p=1&mode=all&lang=zh';

enum PixivSessionCheck { verified, rejected, unavailable }

/// The presence of PHPSESSID alone does not prove a logged-in session.
PixivSessionCheck checkPixivSessionResponse(PixivHttpResponse response) {
  if (response.statusCode == 401) return PixivSessionCheck.rejected;
  // A 403 may be a network/access restriction rather than an expired session.
  if (!response.isOk) return PixivSessionCheck.unavailable;
  try {
    final json = jsonDecode(response.body);
    if (json is! Map) return PixivSessionCheck.unavailable;
    if (json['error'] == true) return PixivSessionCheck.rejected;
    final body = json['body'];
    final thumbnails = body is Map ? body['thumbnails'] : null;
    if (json['error'] == false &&
        body is Map &&
        thumbnails is Map &&
        thumbnails['illust'] is List) {
      return PixivSessionCheck.verified;
    }
  } on FormatException {
    // An HTML error or login page is not proof of a session.
  }
  return PixivSessionCheck.unavailable;
}
