import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:hako/shared/network_proxy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NetworkProxy.tryParse', () {
    test('解析 host:port 与 http URL', () {
      final a = NetworkProxy.tryParse('127.0.0.1:7890');
      expect(a?.host, '127.0.0.1');
      expect(a?.port, 7890);
      expect(a?.authority, '127.0.0.1:7890');

      final b = NetworkProxy.tryParse('http://proxy.local:8080');
      expect(b?.host, 'proxy.local');
      expect(b?.port, 8080);
    });

    test('拒绝无效输入', () {
      expect(NetworkProxy.tryParse(''), isNull);
      expect(NetworkProxy.tryParse('127.0.0.1'), isNull);
      expect(NetworkProxy.tryParse('127.0.0.1:0'), isNull);
      expect(NetworkProxy.tryParse('127.0.0.1:70000'), isNull);
      expect(NetworkProxy.tryParse('http://'), isNull);
    });
  });

  group('HakoHttpOverrides', () {
    test('给所有 HttpClient 安装 PROXY findProxy', () {
      final overrides = HakoHttpOverrides(
        proxy: const NetworkProxy(host: '127.0.0.1', port: 7890),
      );
      expect(
        overrides.findProxyFor(Uri.parse('https://www.pixiv.net/')),
        'PROXY 127.0.0.1:7890',
      );
      final client = overrides.createHttpClient(null);
      addTearDown(client.close);
    });

    test('没有代理时返回 DIRECT', () {
      final overrides = HakoHttpOverrides();
      expect(
        overrides.findProxyFor(Uri.parse('https://www.pixiv.net/')),
        'DIRECT',
      );
      final client = overrides.createHttpClient(null);
      addTearDown(client.close);
    });

    test('有代理时回环地址仍然直连', () {
      final overrides = HakoHttpOverrides(
        proxy: const NetworkProxy(host: '127.0.0.1', port: 7890),
      );
      for (final url in [
        'http://127.0.0.1:18765/qa-image.png',
        'http://127.0.0.2:8080/',
        'http://localhost:18765/',
        'http://[::1]:18765/',
      ]) {
        expect(overrides.findProxyFor(Uri.parse(url)), 'DIRECT', reason: url);
      }
      expect(
        overrides.findProxyFor(Uri.parse('https://i.pximg.net/a.jpg')),
        'PROXY 127.0.0.1:7890',
      );
    });
  });

  group('NetworkProxyStore 持久化', () {
    test('手动代理保存后可以从同一文件恢复，清空后回到跟随系统', () async {
      final dir = await Directory.systemTemp.createTemp('hako_proxy_test_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'network_proxy.json'));

      final store = NetworkProxyStore(resolveFile: () async => file);
      await store.setManualProxy(
        const NetworkProxy(host: '127.0.0.1', port: 7890),
      );
      expect(store.manualProxy?.authority, '127.0.0.1:7890');

      final reloaded = NetworkProxyStore(resolveFile: () async => file);
      await reloaded.load();
      expect(reloaded.manualProxy?.authority, '127.0.0.1:7890');

      await reloaded.setManualProxy(null);
      expect(reloaded.manualProxy, isNull);

      final cleared = NetworkProxyStore(resolveFile: () async => file);
      await cleared.load();
      expect(cleared.manualProxy, isNull);

      store.dispose();
      reloaded.dispose();
      cleared.dispose();
    });

    test('写入先落临时文件再改名，不留半截文件', () async {
      final dir = await Directory.systemTemp.createTemp('hako_proxy_atomic_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File(p.join(dir.path, 'network_proxy.json'));
      final store = NetworkProxyStore(resolveFile: () async => file);
      addTearDown(store.dispose);

      await store.setManualProxy(
        const NetworkProxy(host: '10.0.0.2', port: 1080),
      );

      expect(await file.exists(), isTrue);
      expect(await File('${file.path}.tmp').exists(), isFalse);
      expect(
        jsonDecode(await file.readAsString()),
        {
          'proxy': {'host': '10.0.0.2', 'port': 1080},
        },
      );

      await store.setManualProxy(null);
      expect(jsonDecode(await file.readAsString()), {'proxy': null});
    });
  });

  group('readSystemProxy', () {
    test('读取原生通道返回的 host/port', () async {
      const channel = MethodChannel('hako/test_network_proxy');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getProxy');
        return {'host': '10.0.2.2', 'port': 7890};
      });

      final proxy = await readSystemProxy(channel: channel);
      expect(proxy?.host, '10.0.2.2');
      expect(proxy?.port, 7890);
    });

    test('通道未实现时返回 null', () async {
      const channel = MethodChannel('hako/test_network_proxy_missing');
      final proxy = await readSystemProxy(channel: channel);
      expect(proxy, isNull);
    });
  });
}
