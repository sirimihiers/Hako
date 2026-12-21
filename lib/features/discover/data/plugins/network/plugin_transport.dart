import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:http/http.dart' as http;

import '../../../model/source_capabilities.dart';
import '../../feed_source.dart';
import '../contracts/source_contract.dart';
import '../manifest/source_manifest.dart';

const pluginDocumentLimit = 2 * 1024 * 1024;

mixin class PluginCancellation {
  final _aborters = <void Function()>{};
  bool _cancelled = false;
  bool get cancelled => _cancelled;

  void addAbort(void Function() abort) {
    if (_cancelled) {
      abort();
    } else {
      _aborters.add(abort);
    }
  }

  void removeAbort(void Function() abort) => _aborters.remove(abort);

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final aborters = _aborters.toList();
    _aborters.clear();
    for (final abort in aborters) {
      abort();
    }
  }

  void check() {
    if (_cancelled) throw const PluginCancelled();
  }
}

final class PluginCancelled implements Exception {
  const PluginCancelled();
}

abstract interface class PluginTransport {
  Future<PluginResponse> fetch(PluginRequest request, PluginCancellation token);
}

abstract interface class PluginVideoTransport {
  http.Client videoClient(Uri file);
}

typedef PluginTransportFactory = PluginTransport Function(SourceDescriptor);

/// Imports never use proxy, native image, WebView, account session or install
/// cookies. The checked DNS result is passed to the socket as an IP, while TLS
/// still authenticates the original HTTPS URI host.
final class PinnedPluginTransport
    implements PluginTransport, PluginVideoTransport {
  PinnedPluginTransport(this.descriptor);

  final SourceDescriptor descriptor;
  static const _imageLimit = 24 * 1024 * 1024;
  static const _deadline = Duration(seconds: 16);
  static const _redirections = {301, 302, 303, 307, 308};
  static const _raster = {
    'image/png',
    'image/jpeg',
    'image/gif',
    'image/webp',
    'image/avif',
  };
  static const _denied = FeedSourceException(
    '目标地址不在插件的公开域名范围内。',
    failureKind: FeedFailureKind.accessDenied,
    retryable: false,
  );

  @override
  http.Client videoClient(Uri file) {
    if (pluginHttpsUri(file.toString()) == null ||
        !descriptor.mediaHosts.contains(file.host) ||
        file.hasQuery) {
      throw _denied;
    }
    return _PluginFileClient(file);
  }

  static ({HttpClient client, void Function(Uri, HttpClientResponse) verify})
      _connect(bool Function(Uri) accepts, PluginCancellation token) {
    final pinned = <String, InternetAddress>{};
    final HttpClient client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = _deadline;
    client.idleTimeout = const Duration(seconds: 2);
    client.maxConnectionsPerHost = 1;

    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      token.check();
      if (proxyHost != null || proxyPort != null || !accepts(uri)) {
        throw _denied;
      }
      final resolved =
          await InternetAddress.lookup(uri.host).timeout(_deadline);
      token.check();
      if (resolved.isEmpty ||
          resolved.any((ip) => !isPluginPublicAddress(ip))) {
        throw _denied;
      }
      final address = resolved.firstWhere(
        (ip) => ip.type == InternetAddressType.IPv4,
        orElse: () => resolved.first,
      );
      pinned[uri.host] = address;
      return Socket.startConnect(address, uri.port);
    };

    void verify(Uri uri, HttpClientResponse response) {
      final address = response.connectionInfo?.remoteAddress;
      final pin = pinned[uri.host];
      if (address == null ||
          pin == null ||
          address.address != pin.address ||
          !isPluginPublicAddress(address)) {
        throw _denied;
      }
    }

    return (client: client, verify: verify);
  }

  @override
  Future<PluginResponse> fetch(
    PluginRequest request,
    PluginCancellation token,
  ) async {
    token.check();
    final hosts = request.kind == PluginRequestKind.image
        ? descriptor.mediaHosts
        : descriptor.requestHosts;

    bool accepts(Uri uri) =>
        pluginHttpsUri(uri.toString()) != null && hosts.contains(uri.host);

    final connection = _connect(accepts, token);
    final client = connection.client;
    void abort() => client.close(force: true);
    token.addAbort(abort);

    Future<PluginResponse> read() async {
      var uri = request.uri;
      for (var hop = 0; hop <= 3; hop++) {
        token.check();
        if (!accepts(uri)) throw _denied;
        final outgoing = await client.getUrl(uri);
        outgoing.followRedirects = false;
        outgoing.headers
            .set(HttpHeaders.userAgentHeader, 'Hako/1 Source Reader');
        outgoing.headers.set(
            HttpHeaders.acceptHeader,
            request.kind == PluginRequestKind.image
                ? 'image/*'
                : 'application/json,text/html');
        final response = await outgoing.close();
        token.check();
        connection.verify(uri, response);
        if (_redirections.contains(response.statusCode)) {
          final target = response.headers.value(HttpHeaders.locationHeader);
          final next = target == null ||
                  target.length > 2048 ||
                  target.contains(RegExp(r'[\x00-\x20\x7f\\]'))
              ? null
              : Uri.tryParse(target);
          if (hop == 3 || next == null || !accepts(uri.resolveUri(next))) {
            throw _denied;
          }
          // Skip reading the redirect body; do not allow an unbounded drain.
          final subscription = response.listen((_) {});
          await subscription.cancel();
          uri = uri.resolveUri(next);
          continue;
        }
        if (response.statusCode != 200) {
          throw FeedSourceException(
            '来源返回 HTTP ${response.statusCode}。',
            httpStatus: response.statusCode,
          );
        }
        final image = request.kind == PluginRequestKind.image;
        final limit = image ? _imageLimit : pluginDocumentLimit;
        if (response.contentLength > limit) {
          throw const PluginDocumentError('来源响应超过大小限制。');
        }
        if (image &&
            !_raster.contains(response.headers.contentType?.mimeType)) {
          throw const PluginDocumentError('响应并非可预览的位图。');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response) {
          token.check();
          if (bytes.length + chunk.length > limit) {
            throw const PluginDocumentError('来源响应超过大小限制。');
          }
          bytes.add(chunk);
        }
        return PluginResponse(uri, response.statusCode, bytes.takeBytes());
      }
      throw _denied;
    }

    try {
      return await read().timeout(_deadline);
    } on PluginCancelled {
      rethrow;
    } on FeedSourceException {
      rethrow;
    } on TimeoutException {
      throw const FeedSourceException('来源请求超时。',
          failureKind: FeedFailureKind.timeout);
    } on Exception {
      token.check();
      throw const FeedSourceException('无法建立经核验的来源连接。',
          failureKind: FeedFailureKind.network);
    } finally {
      token.removeAbort(abort);
      abort();
    }
  }
}

/// One exact public file per client. Keep the stream under the downloader's
/// byte limit and backpressure, without redirects, cookies or caller headers.
final class _PluginFileClient extends http.BaseClient {
  _PluginFileClient(this.file);
  final Uri file;
  final _token = PluginCancellation();
  HttpClient? _client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_token.cancelled ||
        _client != null ||
        request.method != 'GET' ||
        request.url != file) {
      throw http.ClientException('该文件未获准下载。');
    }
    const timeout = PinnedPluginTransport._deadline;
    try {
      final connection =
          PinnedPluginTransport._connect((uri) => uri == file, _token);
      _client = connection.client;
      final outgoing = await connection.client.getUrl(file).timeout(timeout);
      outgoing.followRedirects = false;
      outgoing.headers.set(HttpHeaders.userAgentHeader, 'Hako/1 Source Reader');
      final response = await outgoing.close().timeout(timeout);
      connection.verify(file, response);
      return http.StreamedResponse(
        response.timeout(timeout),
        response.statusCode,
        contentLength:
            response.contentLength < 0 ? null : response.contentLength,
        headers: {'content-type': response.headers.contentType?.mimeType ?? ''},
      );
    } on Exception {
      close();
      throw http.ClientException('无法连接已核验的视频文件。');
    }
  }

  @override
  void close() {
    _token.cancel();
    _client?.close(force: true);
  }
}

/// Permit only ordinary globally routed IPv4 / IPv6. Special-purpose,
/// translated and local ranges must not be used for a plugin connection.
bool isPluginPublicAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
    if (b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224) return false;
    if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return false;
    if (b[0] == 169 && b[1] == 254) return false;
    if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return false;
    if (b[0] == 192 &&
        (b[1] == 168 ||
            (b[1] == 0 && (b[2] == 0 || b[2] == 2)) ||
            (b[1] == 88 && b[2] == 99))) {
      return false;
    }
    if (b[0] == 198 &&
        (b[1] == 18 || b[1] == 19 || (b[1] == 51 && b[2] == 100))) {
      return false;
    }
    if (b[0] == 203 && b[1] == 0 && b[2] == 113) return false;
    return true;
  }
  if (ip.type != InternetAddressType.IPv6 ||
      b.length != 16 ||
      (b[0] & 0xe0) != 0x20) {
    return false;
  }
  if (b[0] == 0x20 &&
      ((b[1] == 1 && (b[2] < 2 || (b[2] == 0x0d && b[3] == 0xb8))) ||
          b[1] == 2)) {
    return false;
  }
  return !(b[0] == 0x3f && (b[1] & 0xf0) == 0xf0);
}
