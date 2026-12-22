import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../../shared/bounded_http.dart';
import 'feed_source.dart';

/// 基于 `http.Client` / `PixivHttpBridge` 的 [FeedSource] 共用请求生命周期。
///
/// 只管理请求代际、在途取消与释放标记；客户端所有权由子类在
/// [closeOwnedResources] 中释放，外部注入的客户端或桥接不得在这里关闭。
mixin ManagedHttpFeedSource on FeedSource {
  int _generation = 0;
  bool _disposed = false;
  final _activeAborts = <Completer<void>>{};

  /// 来源是否已释放；释放后 [fetchPage] 直接返回空页且不发起请求。
  bool get disposed => _disposed;

  /// 开启新一轮拉取并推进代际；此前在途请求的响应会被丢弃。
  int beginRequest() {
    _generation++;
    return _generation;
  }

  /// 该代际的请求是否仍然有效（未被取消、未过期且来源未释放）。
  bool isRequestCurrent(int generation) =>
      !_disposed && generation == _generation;

  /// 登记一个在途中止触发器，操作结束后自动移除。
  Future<T> trackAbort<T>(
    Future<T> Function(Completer<void> abort) action,
  ) async {
    final abort = Completer<void>();
    _activeAborts.add(abort);
    try {
      return await action(abort);
    } finally {
      _activeAborts.remove(abort);
    }
  }

  /// 发送单次可中止请求（仅读取响应头），支持超时同步触发 abort 与非中止客户端取消。
  Future<http.StreamedResponse?> sendAbortable(
    http.Client client,
    int generation,
    Completer<void> abort,
    http.BaseRequest request, {
    Duration timeout = boundedHttpTimeout,
  }) {
    if (!isRequestCurrent(generation) || abort.isCompleted) {
      return Future.value(null);
    }
    final completer = Completer<http.StreamedResponse?>();
    var settled = false;
    final pending = client.send(request);
    final timer = Timer(timeout, () {
      if (settled) return;
      settled = true;
      if (!abort.isCompleted) abort.complete();
      if (!isRequestCurrent(generation)) {
        completer.complete(null);
      } else {
        completer.completeError(TimeoutException('请求超时', timeout));
      }
    });
    unawaited(abort.future.then((_) {
      if (settled) return;
      settled = true;
      timer.cancel();
      completer.complete(null);
    }));
    unawaited(
      pending.then(
        (streamed) {
          timer.cancel();
          if (settled || !isRequestCurrent(generation)) {
            discardHttpResponse(streamed);
            if (!settled) {
              settled = true;
              completer.complete(null);
            }
            return;
          }
          settled = true;
          completer.complete(streamed);
        },
        onError: (Object error, StackTrace stackTrace) {
          timer.cancel();
          if (settled) return;
          settled = true;
          if (error is http.RequestAbortedException ||
              !isRequestCurrent(generation)) {
            completer.complete(null);
            return;
          }
          if (!abort.isCompleted) abort.complete();
          completer.completeError(error, stackTrace);
        },
      ),
    );
    return completer.future;
  }

  /// 发送可中止请求并读取完整响应；取消、过期或释放后返回 null。
  Future<http.Response?> sendRequest(
    http.Client client,
    int generation,
    http.BaseRequest Function(Future<void> abortTrigger) build, {
    Duration timeout = boundedHttpTimeout,
  }) {
    return trackAbort((abort) async {
      final streamed = await sendAbortable(
        client,
        generation,
        abort,
        build(abort.future),
        timeout: timeout,
      );
      if (streamed == null) return null;
      return _readResponseBytes(
        streamed,
        generation: generation,
        abort: abort,
        timeout: timeout,
      );
    });
  }

  Future<http.Response?> _readResponseBytes(
    http.StreamedResponse streamed, {
    required int generation,
    required Completer<void> abort,
    required Duration timeout,
  }) {
    final completer = Completer<http.Response?>();
    final builder = BytesBuilder(copy: false);
    StreamSubscription<List<int>>? subscription;
    var settled = false;

    void cancelSubscription() {
      final active = subscription;
      subscription = null;
      if (active != null) {
        unawaited(active.cancel().catchError((Object _) {}));
      }
    }

    void finish(http.Response? value) {
      if (settled) return;
      settled = true;
      cancelSubscription();
      if (!completer.isCompleted) completer.complete(value);
    }

    void fail(Object error, [StackTrace? stackTrace]) {
      if (settled) return;
      settled = true;
      cancelSubscription();
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }

    final timer = Timer(timeout, () {
      if (settled) return;
      if (!abort.isCompleted) abort.complete();
      if (!isRequestCurrent(generation)) {
        finish(null);
      } else {
        fail(TimeoutException('读取响应超时', timeout));
      }
    });

    unawaited(abort.future.then((_) {
      if (settled) return;
      timer.cancel();
      finish(null);
    }));

    subscription = streamed.stream.listen(
      (chunk) {
        if (settled) return;
        if (!isRequestCurrent(generation)) {
          timer.cancel();
          if (!abort.isCompleted) abort.complete();
          finish(null);
          return;
        }
        builder.add(chunk);
      },
      onDone: () {
        timer.cancel();
        if (settled) return;
        if (!isRequestCurrent(generation)) {
          finish(null);
          return;
        }
        finish(http.Response.bytes(
          builder.takeBytes(),
          streamed.statusCode,
          headers: streamed.headers,
          request: streamed.request,
          isRedirect: streamed.isRedirect,
          persistentConnection: streamed.persistentConnection,
          reasonPhrase: streamed.reasonPhrase,
        ));
      },
      onError: (Object error, StackTrace stackTrace) {
        timer.cancel();
        if (settled) return;
        if (error is http.RequestAbortedException ||
            !isRequestCurrent(generation)) {
          finish(null);
          return;
        }
        fail(error, stackTrace);
      },
      cancelOnError: true,
    );
    if (settled) cancelSubscription();
    return completer.future;
  }

  @override
  void cancelActiveRequests() {
    _generation++;
    for (final abort in _activeAborts.toList()) {
      if (!abort.isCompleted) abort.complete();
    }
    _activeAborts.clear();
  }

  @override
  void dispose() {
    if (_disposed) return;
    cancelActiveRequests();
    _disposed = true;
    closeOwnedResources();
  }

  /// 子类在这里关闭自己创建的客户端或桥接；外部注入的资源不得关闭。
  void closeOwnedResources() {}
}
