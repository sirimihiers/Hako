import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/search/local/recent_search_store.dart';
import 'package:hako/features/search/search_models.dart';

void main() {
  const online = SearchMode.online;
  const local = SearchMode.local;

  bool allow() => true;
  late Directory temp;
  late File file;
  RecentSearchStore restart() =>
      RecentSearchStore(resolveFile: () async => file);
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('recent_search_');
    file = File('${temp.path}/recent.json');
  });
  tearDown(() => temp.delete(recursive: true));

  test('完整在线与本地查询分开保存，按最近使用去重，跨重启清空互不影响', () async {
    const query = 'landscape OR sky -draft';
    const localQuery = '画师 #"blue sky" -#draft';
    final store = restart();
    await Future.wait([
      store.remember(online, query.toUpperCase(), allowed: allow),
      store.remember(online, 'original', allowed: allow),
      store.remember(local, localQuery, allowed: allow),
      store.remember(online, '  $query ', allowed: allow),
      store.remember(local, ' ', allowed: allow),
    ]);
    final loaded = restart();
    await loaded.load(allowed: allow);
    expect(loaded.queries(online), [query, 'original']);
    expect(loaded.queries(local), [localQuery]);
    await loaded.clear(online, allowed: allow);
    final next = restart();
    await next.load(allowed: allow);
    expect(next.queries(online), isEmpty);
    expect(next.queries(local), [localQuery]);
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });

  test('无痕不查路径；已排队操作和等待路径时切换无痕都不读写旧记录', () async {
    await file.writeAsString('{"online":["saved"]}');
    var calls = 0;
    var enabled = false;
    bool permitted() => enabled;
    final received = Completer<void>();
    final path = Completer<File>();
    final store = RecentSearchStore(resolveFile: () async {
      calls++;
      received.complete();
      return path.future;
    });
    await store.load(allowed: permitted);
    await store.remember(online, 'private', allowed: permitted);
    await store.clear(online, allowed: permitted);
    expect(calls, 0);
    enabled = true;
    final pending = store.load(allowed: permitted);
    final queued = store.remember(local, 'queued', allowed: permitted);
    await received.future;
    enabled = false;
    path.complete(file);
    await Future.wait([pending, queued]);
    expect(store.queries(online), isEmpty);
    expect(store.queries(local), isEmpty);
    expect(calls, 1);
    expect(await file.readAsString(), '{"online":["saved"]}');
  });

  test('写入失败不假装清空；串行队列可恢复，列表有界并忽略损坏项', () async {
    await file.writeAsString('{"online":["first",null, " FIRST ",1,""]}');
    var fail = false;
    final store = RecentSearchStore(resolveFile: () async {
      if (fail) throw const FileSystemException('fixture');
      return file;
    });
    await store.load(allowed: allow);
    expect(store.queries(online), ['first']);
    fail = true;
    await expectLater(store.clear(online, allowed: allow),
        throwsA(isA<FileSystemException>()));
    expect(store.queries(online), ['first']);
    fail = false;
    final pending = [
      for (var i = 0; i < 12; i++) store.remember(online, 'q$i', allowed: allow)
    ];
    await Future.wait(pending);
    expect(store.queries(online), hasLength(RecentSearchStore.limit));
    expect(store.queries(online).first, 'q11');
    await Future.wait([
      store.remember(online, 'pending', allowed: allow),
      store.clear(online, allowed: allow),
    ]);
    final loaded = restart();
    await loaded.load(allowed: allow);
    expect(loaded.queries(online), isEmpty);
  });
}
