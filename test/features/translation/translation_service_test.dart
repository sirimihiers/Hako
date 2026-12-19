import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/translation/translation_service.dart';
import 'package:hako/shared/incognito_preference.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _endpoint = Uri.parse('https://translate.example/translate');

void main() {
  test('未配置、未启用、地址带凭据或不安全时不发请求', () async {
    var calls = 0;
    final settings = TranslationSettings(
      service: LibreTranslateService(createClient: () {
        calls++;
        throw StateError('unexpected request');
      }),
    );
    expect(settings.enabled, isFalse);
    await expectLater(settings.translate(['tag'], 'zh'), throwsFormatException);
    for (final input in [
      'http://translate.example/translate',
      'https://user:pass@translate.example/translate',
      'https://translate.example/translate?key=fixture',
      'https://translate.example/translate#fragment',
      'https:///translate',
      'https://translate.example:99999/translate',
    ]) {
      await expectLater(
        settings.configure(endpoint: Uri.tryParse(input), enabled: true),
        throwsFormatException,
      );
    }
    await settings.configure(endpoint: _endpoint, enabled: false);
    await expectLater(settings.translate(['tag'], 'zh'), throwsFormatException);
    expect(calls, 0);
  });

  test('批量请求只含所选原文与翻译参数，顺序、重复项和目标语言独立', () async {
    final calls = <http.Request>[];
    final incognito = IncognitoPreference();
    final service = LibreTranslateService(
      createClient: () => MockClient((request) async {
        calls.add(request);
        final body = jsonDecode(request.body);
        final q = body['q'];
        String convert(String value) => '${body['target']}-$value';
        return http.Response.bytes(
          utf8.encode(jsonEncode({
            'translatedText': q is String
                ? convert(q)
                : [for (final value in q) convert(value)],
          })),
          200,
        );
      }),
    );
    final settings =
        TranslationSettings(service: service, incognito: incognito);
    addTearDown(settings.dispose);
    await settings.configure(endpoint: _endpoint, enabled: true);
    expect(calls, isEmpty);
    const originals = ['sea', '空', 'sea'];
    expect(await settings.translate(originals, 'zh'),
        ['zh-sea', 'zh-空', 'zh-sea']);
    expect(calls.single.url, _endpoint);
    expect(calls.single.method, 'POST');
    expect(calls.single.followRedirects, isFalse);
    expect(calls.single.headers.keys.map((k) => k.toLowerCase()),
        ['content-type']);
    expect(jsonDecode(calls.single.body), {
      'q': ['sea', '空'],
      'source': 'auto',
      'target': 'zh',
      'format': 'text',
    });
    await settings.translate(['空', 'sea'], 'zh');
    expect(calls, hasLength(1));
    await settings.translate(['sea', 'sky'], 'zh');
    expect(jsonDecode(calls.last.body)['q'], 'sky');
    await settings.translate(['sea'], 'ja');
    expect(calls, hasLength(3));
    await settings.configure(
        endpoint: Uri.parse('https://new.example/translate'), enabled: true);
    await settings.translate(['sea'], 'ja');
    expect(calls.last.url.host, 'new.example');
    expect(calls, hasLength(4));
    await incognito.setEnabled(true);
    await settings.translate(['sea'], 'ja');
    await settings.translate(['sea'], 'ja');
    await incognito.setEnabled(false);
    await settings.translate(['sea'], 'ja');
    expect(calls, hasLength(7));
  });

  test('响应错误、数量不符、空译文、跳转时不污染缓存或暴露正文', () async {
    final responses = [
      http.Response('private text', 403),
      http.Response('private text', 307),
      http.Response('private text', 200),
      http.Response('{"translatedText":["a"]}', 200),
      http.Response('{"translatedText":["a",123]}', 200),
      http.Response('{"translatedText":["a",""]}', 200),
      http.Response('{"translatedText":["a","b"]}', 200),
    ];
    final settings = TranslationSettings(
      service: LibreTranslateService(
          createClient: () => MockClient((_) async => responses.removeAt(0))),
    );
    await settings.configure(endpoint: _endpoint, enabled: true);
    for (var i = 0; i < 6; i++) {
      await expectLater(
          settings.translate(['x', 'y'], 'zh'),
          throwsA(
            isA<FormatException>().having((e) => e.toString(), 'message',
                isNot(contains('private text'))),
          ));
    }
    expect(await settings.translate(['x', 'y'], 'zh'), ['a', 'b']);
  });

  test('重开仅保留配置，损坏的配置保持停用；关闭后丢弃迟到结果', () async {
    final dir = await Directory.systemTemp.createTemp('translation_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/settings.json');
    final delayed = Completer<http.Response>();
    final settings = TranslationSettings(
      resolveFile: () async => file,
      service: LibreTranslateService(
          createClient: () => MockClient((_) => delayed.future)),
    );
    await settings.configure(endpoint: _endpoint, enabled: true);
    final other = TranslationSettings(resolveFile: () async => file);
    await other.load();
    expect(other.enabled, isTrue);
    expect(other.endpoint, _endpoint);
    expect(jsonDecode(await file.readAsString()), {
      'enabled': true,
      'endpoint': _endpoint.toString(),
    });

    final pending = settings.translate(['original'], 'zh');
    await settings.configure(endpoint: _endpoint, enabled: false);
    delayed.complete(http.Response('{"translatedText":"late"}', 200));
    await expectLater(pending, throwsFormatException);
    await file.writeAsString('malformed');
    await other.load();
    expect(other.enabled, isFalse);
    expect(other.endpoint, isNull);
  });
}
