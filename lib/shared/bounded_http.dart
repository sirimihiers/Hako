import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// 默认的连接与响应头超时。
const Duration boundedHttpTimeout = Duration(seconds: 20);

/// 默认的单个响应分片读取超时，防止半开连接一直挂住。
const Duration boundedHttpChunkTimeout = Duration(seconds: 30);

/// 响应正文超过调用方设定的字节上限。
class HttpBodyTooLargeException implements Exception {
  const HttpBodyTooLargeException(this.maxBytes);

  final int maxBytes;

  @override
  String toString() => '响应内容超过大小上限';
}

/// 取消异常响应流的最长等待时间，避免异常的流实现永久阻塞拒绝路径。
const Duration boundedHttpCancelTimeout = Duration(seconds: 2);

/// 发送请求，并对连接与响应头等待施加超时。
///
/// 超时后如果底层请求迟到返回响应，立即丢弃其响应流以释放连接。
Future<http.StreamedResponse> sendWithTimeout(
  http.Client client,
  http.BaseRequest request, {
  Duration timeout = boundedHttpTimeout,
}) async {
  final pending = client.send(request);
  try {
    return await pending.timeout(timeout);
  } catch (error, stackTrace) {
    if (error is TimeoutException) {
      unawaited(pending.then(discardHttpResponse, onError: (Object _) {}));
    }
    Error.throwWithStackTrace(error, stackTrace);
  }
}

/// 逐块读取响应正文并限制总字节数；超限或读取超时立刻取消订阅。
///
/// 先检查声明的 `contentLength`，缺失或被压缩时也会在累计超限的当下中止，
/// 不会把整个响应无上限地读进内存。
Future<Uint8List> readBoundedHttpBytes(
  http.StreamedResponse response, {
  required int maxBytes,
  Duration chunkTimeout = boundedHttpChunkTimeout,
  Future<void>? cancelTrigger,
}) async {
  final declared = response.contentLength;
  if (declared != null && declared > maxBytes) {
    await _cancelResponse(response);
    throw HttpBodyTooLargeException(maxBytes);
  }

  final builder = BytesBuilder(copy: false);
  final completer = Completer<Uint8List>();
  StreamSubscription<List<int>>? subscription;
  Timer? timer;
  var settled = false;

  void cancelSubscription() {
    final active = subscription;
    subscription = null;
    if (active != null) {
      unawaited(active.cancel().catchError((Object _) {}));
    }
  }

  void fail(Object error, [StackTrace? stackTrace]) {
    if (settled) return;
    settled = true;
    timer?.cancel();
    cancelSubscription();
    if (!completer.isCompleted) completer.completeError(error, stackTrace);
  }

  void armTimer() {
    timer?.cancel();
    timer = Timer(chunkTimeout, () {
      fail(TimeoutException('读取响应超时', chunkTimeout));
    });
  }

  if (cancelTrigger != null) {
    unawaited(cancelTrigger.then((_) {
      fail(http.RequestAbortedException(response.request?.url));
    }));
  }
  armTimer();
  subscription = response.stream.listen(
    (chunk) {
      if (settled) return;
      if (builder.length + chunk.length > maxBytes) {
        fail(HttpBodyTooLargeException(maxBytes));
        return;
      }
      builder.add(chunk);
      armTimer();
    },
    onDone: () {
      if (settled) return;
      settled = true;
      timer?.cancel();
      if (!completer.isCompleted) completer.complete(builder.takeBytes());
    },
    onError: (Object error, StackTrace stackTrace) {
      fail(error, stackTrace);
    },
    cancelOnError: true,
  );
  if (settled) cancelSubscription();
  return completer.future;
}

/// 丢弃不再读取的响应流，释放连接。
void discardHttpResponse(http.StreamedResponse response) {
  try {
    unawaited(
      response.stream
          .listen(null, onError: (Object _) {}, cancelOnError: true)
          .cancel()
          .catchError((Object _) {}),
    );
  } catch (_) {
    // 流已经被消费或结束时无需再清理。
  }
}

Future<void> _cancelResponse(http.StreamedResponse response) async {
  try {
    final subscription = response.stream
        .listen(null, onError: (Object _) {}, cancelOnError: true);
    final cancellation = subscription.cancel().catchError((Object _) {});
    await cancellation.timeout(boundedHttpCancelTimeout);
  } catch (_) {
    // 清理超时或失败不影响上层的受控异常。
  }
}

/// 仅按异常类型映射为固定脱敏文案，不拼接原始异常、主机、代理或路径。
String sanitizedHttpFailureMessage(Object error) {
  if (error is TimeoutException) return '连接超时，请稍后重试。';
  if (error is HttpBodyTooLargeException) return '响应内容过大，已停止读取。';
  if (error is HandshakeException || error is TlsException) {
    return '安全连接失败，请检查网络后重试。';
  }
  if (error is SocketException) return '网络连接失败，请检查网络后重试。';
  if (error is http.ClientException) return '连接失败，请检查网络后重试。';
  return '请求失败，请稍后重试。';
}

/// 仅按 HTTP 状态码映射为固定脱敏文案。
String sanitizedHttpStatusMessage(int statusCode) {
  if (statusCode == 401) return '需要登录或授权已失效。';
  if (statusCode == 403) return '站点拒绝访问。';
  if (statusCode == 404) return '请求的内容不存在。';
  if (statusCode == 429) return '请求过于频繁，请稍后重试。';
  if (statusCode >= 500) return '站点暂时不可用，请稍后重试。';
  return '请求失败（HTTP $statusCode）。';
}
