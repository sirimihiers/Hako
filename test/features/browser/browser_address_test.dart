import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/browser_address.dart';

void main() {
  test('允许 HTTP(S)、省略协议、带端口及 IPv6；保留参数与锚点', () {
    final cases = {
      '  example.test/a?x=%2B&y=2#view  ':
          'https://example.test/a?x=%2B&y=2#view',
      'http://localhost:8080/foo': 'http://localhost:8080/foo',
      'example.test:8443/path': 'https://example.test:8443/path',
      '[::1]:8443/path': 'https://[::1]:8443/path',
      'HTTPS://xn--fiqs8s.example/': 'https://xn--fiqs8s.example/',
    };
    for (final entry in cases.entries) {
      expect(parseBrowserAddress(entry.key)?.toString(), entry.value);
    }
  });

  test('不发送非法协议、凭据地址、空主机、错误转义或端口', () {
    for (final input in [
      '',
      'javascript:alert(1)',
      'javascript:123',
      'https://host.test:',
      'data:text/html,hello',
      'https:///a',
      'https://',
      'file:///etc/hosts',
      'https://anything@host.test',
      'https://@host.test',
      'https://host.test:invalid',
      'https://host.test:99999',
      'https://host.test:0',
      'https://host..test',
      'https://bad_host.test',
      'https://host.test/a%2',
      'https://safe.test\\@other.test',
      'two words',
      'https://host.test\n/path',
    ]) {
      expect(parseBrowserAddress(input), isNull, reason: input);
    }
  });
}
