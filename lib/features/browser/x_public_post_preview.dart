import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

const _hosts = {'x.com', 'www.x.com', 'twitter.com', 'www.twitter.com'};
final _name = RegExp(r'^[a-zA-Z0-9_]{1,15}$');
final _postId = RegExp(r'^[1-9][0-9]{0,19}$');

class XPublicPostLink {
  const XPublicPostLink._(this.id, this.handle);
  final String id;
  final String? handle;

  Uri get url => Uri.https(
      'x.com', handle == null ? '/i/web/status/$id' : '/$handle/status/$id');

  static XPublicPostLink? parse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length > 1000 || RegExp(r'[\s\\]').hasMatch(trimmed)) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'https' ||
        !_hosts.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return null;
    }
    final parts = uri.pathSegments;
    if (parts.length == 4 &&
        parts[0] == 'i' &&
        parts[1] == 'web' &&
        parts[2] == 'status' &&
        _postId.hasMatch(parts[3])) {
      return XPublicPostLink._(parts[3], null);
    }
    if (parts.length != 3 ||
        !_name.hasMatch(parts[0]) ||
        parts[1] != 'status' ||
        !_postId.hasMatch(parts[2])) {
      return null;
    }
    return XPublicPostLink._(parts[2], parts[0].toLowerCase());
  }
}

enum XPublicPreviewFailure { unavailable, rateLimited, service, invalidResult }

class XPublicPreviewException implements Exception {
  const XPublicPreviewException(this.reason);
  final XPublicPreviewFailure reason;
}

class XPublicPostPreview {
  const XPublicPostPreview({required this.link, required this.author});
  final XPublicPostLink link;
  final String author;
}

/// Only metadata from the official public embed service. No v2 API, cookies,
/// credentials, arbitrary redirects, executable HTML, or media export.
class XPublicPostPreviewClient {
  XPublicPostPreviewClient(this._client);
  final http.Client _client;

  Future<XPublicPostPreview> fetch(XPublicPostLink post) async {
    const time = Duration(seconds: 8);
    final stop = Completer<void>();
    final deadline = Timer(time, stop.complete);
    try {
      final request = http.AbortableRequest(
        'GET',
        Uri.https('publish.x.com', '/oembed', {
          'url': post.url.toString(),
          'omit_script': 'true',
          'hide_thread': 'true',
          'dnt': 'true',
        }),
        abortTrigger: stop.future,
      )..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      final response = await _client.send(request).timeout(time);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        throw XPublicPreviewException(switch (response.statusCode) {
          401 || 403 || 404 || 410 => XPublicPreviewFailure.unavailable,
          429 => XPublicPreviewFailure.rateLimited,
          _ => XPublicPreviewFailure.service,
        });
      }
      final bytes = <int>[];
      await for (final part in response.stream.timeout(time)) {
        if (bytes.length + part.length > 32768) {
          throw const XPublicPreviewException(
              XPublicPreviewFailure.invalidResult);
        }
        bytes.addAll(part);
      }
      final x = jsonDecode(utf8.decode(bytes));
      if (x is! Map<String, dynamic> ||
          x['type'] != 'rich' ||
          (x['provider_name'] != 'X' && x['provider_name'] != 'Twitter')) {
        throw const XPublicPreviewException(
            XPublicPreviewFailure.invalidResult);
      }
      final returned = x['url'];
      final link = returned is String ? XPublicPostLink.parse(returned) : null;
      final who = x['author_name'];
      if (link == null ||
          link.id != post.id ||
          who is! String ||
          who.trim().isEmpty ||
          who.length > 120 ||
          RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(who)) {
        throw const XPublicPreviewException(
            XPublicPreviewFailure.invalidResult);
      }
      return XPublicPostPreview(link: link, author: who.trim());
    } on XPublicPreviewException {
      rethrow;
    } on FormatException {
      throw const XPublicPreviewException(XPublicPreviewFailure.invalidResult);
    } on Exception {
      throw const XPublicPreviewException(XPublicPreviewFailure.service);
    } finally {
      deadline.cancel();
      if (!stop.isCompleted) stop.complete();
    }
  }
}
