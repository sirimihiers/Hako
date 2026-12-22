import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/shared/bounded_http.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('sendWithTimeout', () {
    test('在响应头返回前超时并抛出 TimeoutException', () async {
      final client = MockClient.streaming((request, bodyStream) {
        return Completer<http.StreamedResponse>().future;
      });
      addTearDown(client.close);

      await expectLater(
        sendWithTimeout(
          client,
          http.Request('GET', Uri.parse('https://example.test/never')),
          timeout: const Duration(milliseconds: 30),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('在超时前返回响应头时正常完成', () async {
      final client = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(Stream.value(const [1, 2, 3]), 200);
      });
      addTearDown(client.close);

      final response = await sendWithTimeout(
        client,
        http.Request('GET', Uri.parse('https://example.test/ok')),
        timeout: const Duration(seconds: 1),
      );
      expect(response.statusCode, 200);
    });

    test('超时后迟到的响应会被自动取消清理', () async {
      var cancelled = false;
      final pending = Completer<http.StreamedResponse>();
      final client = MockClient.streaming((request, bodyStream) {
        return pending.future;
      });
      addTearDown(client.close);
      final controller = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      addTearDown(controller.close);

      await expectLater(
        sendWithTimeout(
          client,
          http.Request('GET', Uri.parse('https://example.test/late')),
          timeout: const Duration(milliseconds: 30),
        ),
        throwsA(isA<TimeoutException>()),
      );

      pending.complete(http.StreamedResponse(controller.stream, 200));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
      expect(controller.hasListener, isFalse);
    });
  });

  group('readBoundedHttpBytes', () {
    test('未超限时完整读取所有分片', () async {
      final response = http.StreamedResponse(
        Stream.fromIterable([
          [1, 2, 3],
          [4, 5],
        ]),
        200,
      );

      final bytes = await readBoundedHttpBytes(response, maxBytes: 5);
      expect(bytes, Uint8List.fromList([1, 2, 3, 4, 5]));
    });

    test('声明的 contentLength 超过上限时不读取并取消响应流', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      final response = http.StreamedResponse(
        controller.stream,
        200,
        contentLength: 11,
      );

      await expectLater(
        readBoundedHttpBytes(response, maxBytes: 10),
        throwsA(isA<HttpBodyTooLargeException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
      expect(controller.hasListener, isFalse);
    });

    test('没有 contentLength 时累计超过上限立即取消流并抛出超限异常', () async {
      var cancelled = false;
      late StreamController<List<int>> controller;
      controller = StreamController<List<int>>(
        onListen: () {
          controller.add([1, 2, 3, 4, 5, 6]);
          controller.add([7, 8, 9, 10, 11, 12]);
        },
        onCancel: () {
          cancelled = true;
        },
      );
      final response = http.StreamedResponse(controller.stream, 200);

      await expectLater(
        readBoundedHttpBytes(response, maxBytes: 10),
        throwsA(isA<HttpBodyTooLargeException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
      expect(controller.hasListener, isFalse);
    });

    test('分片之间长时间没有数据时超时并取消流', () async {
      var cancelled = false;
      late final StreamController<List<int>> controller;
      controller = StreamController<List<int>>(
        onListen: () => controller.add([1, 2, 3]),
        onCancel: () {
          cancelled = true;
        },
      );
      final response = http.StreamedResponse(controller.stream, 200);

      await expectLater(
        readBoundedHttpBytes(
          response,
          maxBytes: 100,
          chunkTimeout: const Duration(milliseconds: 30),
        ),
        throwsA(isA<TimeoutException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
      expect(controller.hasListener, isFalse);
    });

    test('异常流的 cancel 永不结束时不会阻塞拒绝路径', () async {
      final never = Completer<void>();
      final controller = StreamController<List<int>>(
        onCancel: () => never.future,
      );
      addTearDown(() {
        if (!never.isCompleted) never.complete();
      });
      final response = http.StreamedResponse(
        controller.stream,
        200,
        contentLength: 11,
      );

      await expectLater(
        readBoundedHttpBytes(response, maxBytes: 10)
            .timeout(const Duration(seconds: 6)),
        throwsA(isA<HttpBodyTooLargeException>()),
      );
    });

    test('丢弃未读取的响应流会取消订阅', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      final response = http.StreamedResponse(controller.stream, 500);

      discardHttpResponse(response);
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
    });
  });

  group('脱敏错误文案', () {
    const markers = ['127.0.0.1:7890', 'private-contract-token'];

    test('按异常类型返回固定文案，不拼接原始异常内容', () {
      final errors = <Object>[
        TimeoutException(markers.join(' ')),
        http.ClientException(markers.join(' ')),
        SocketException(markers.join(' ')),
        HandshakeException(markers.join(' ')),
        TlsException(markers.join(' ')),
        StateError(markers.join(' ')),
        const HttpBodyTooLargeException(10),
      ];
      for (final error in errors) {
        final message = sanitizedHttpFailureMessage(error);
        expect(message, isNotEmpty);
        for (final marker in markers) {
          expect(message, isNot(contains(marker)));
        }
        expect(message, isNot(contains('127.0.0.1')));
        expect(message, isNot(contains('private-contract-token')));
      }
      expect(
        sanitizedHttpFailureMessage(TimeoutException('x')),
        '连接超时，请稍后重试。',
      );
      expect(
        sanitizedHttpFailureMessage(http.ClientException('x')),
        '连接失败，请检查网络后重试。',
      );
    });

    test('按状态码返回固定文案', () {
      expect(sanitizedHttpStatusMessage(401), '需要登录或授权已失效。');
      expect(sanitizedHttpStatusMessage(403), '站点拒绝访问。');
      expect(sanitizedHttpStatusMessage(404), '请求的内容不存在。');
      expect(sanitizedHttpStatusMessage(429), '请求过于频繁，请稍后重试。');
      expect(sanitizedHttpStatusMessage(503), '站点暂时不可用，请稍后重试。');
      expect(sanitizedHttpStatusMessage(418), contains('HTTP 418'));
    });
  });
}
