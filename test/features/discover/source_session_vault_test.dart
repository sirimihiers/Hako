import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';

import '../../support/memory_source_session_vault.dart';

const _pixivFixture = 'PHPSESSID=pixiv-test-fixture';
const _xFixture = 'auth_token=x-test-fixture; ct0=x-csrf-fixture';

void main() {
  late Directory directory;
  late File preferences;
  late File revocations;
  late MemorySourceSessionVault vault;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hako_session_test_');
    preferences = File('${directory.path}/sources_prefs.json');
    revocations = File('${directory.path}/sources_session_revocations.json');
    vault = MemorySourceSessionVault();
    addTearDown(() => directory.delete(recursive: true));
  });

  SourcesStore openStore({Future<File> Function()? resolveFile}) {
    final store = SourcesStore(
      resolveFile: resolveFile ?? () async => preferences,
      sessionVault: vault,
    );
    addTearDown(store.dispose);
    return store;
  }

  Future<String> writeLegacy() async {
    final raw = jsonEncode({
      'pixivCookie': _pixivFixture,
      'xCookie': _xFixture,
      'enableDanbooru': true,
      'futurePreference': ['kept'],
    });
    await preferences.writeAsString(raw);
    return raw;
  }

  test('迁移两站会话并保留普通订阅和前向兼容字段', () async {
    await writeLegacy();
    final store = openStore();
    await store.load();
    expect(store.prefs.hasPixivSession, isTrue);
    expect(store.prefs.hasXSession, isTrue);
    expect(store.prefs.enableDanbooru, isTrue);
    expect(store.sessionStorageError, isNull);
    expect(vault.value, (pixivCookie: _pixivFixture, xCookie: _xFixture));
    expect(jsonDecode(await preferences.readAsString()), {
      'enableDanbooru': true,
      'futurePreference': ['kept'],
    });
    expect(store.prefs.toJson(), isNot(contains('pixivCookie')));
    expect(store.prefs.toJson(), isNot(contains('xCookie')));
    final reopened = openStore();
    await reopened.load();
    expect(reopened.prefs.hasPixivSession, isTrue);
    expect(reopened.prefs.hasXSession, isTrue);
  });

  test('安全写入失败保留旧文件，独立订阅修改在重试后一起落盘', () async {
    final raw = await writeLegacy();
    vault.failWrite = true;
    final store = openStore();
    await store.load();
    expect(store.sessionStorageError, isNotNull);
    expect(store.prefs.hasPixivSession, isFalse);
    expect(await preferences.readAsString(), raw);
    await store.update(store.prefs.copyWith(enableSakugabooru: true));
    expect(store.prefs.enableSakugabooru, isTrue);
    expect(store.preferencesStorageError, isNotNull);
    expect(await preferences.readAsString(), raw);
    expect(vault.value, isNull);

    vault.failWrite = false;
    await store.update(store.prefs);
    expect(store.sessionStorageError, isNull);
    expect(store.preferencesStorageError, isNull);
    expect(vault.value, (pixivCookie: _pixivFixture, xCookie: _xFixture));
    final saved = jsonDecode(await preferences.readAsString()) as Map;
    expect(saved, isNot(contains('pixivCookie')));
    expect(saved, isNot(contains('xCookie')));
    expect(saved['enableSakugabooru'], isTrue);
  });

  test('新的同步失败时不回退写入明文', () async {
    vault.failWrite = true;
    final store = openStore();
    expect(await applyPixivCookie(store, _pixivFixture), isFalse);
    expect(store.sessionStorageError, isNotNull);
    expect(store.prefs.hasPixivSession, isFalse);
    expect(await preferences.readAsString(), isNot(contains(_pixivFixture)));
    expect(vault.value, isNull);
  });

  test('现有配置无法解码时保留原文件', () async {
    const invalid = '{"pixivCookie":"old-fixture",';
    await preferences.writeAsString(invalid);
    final store = openStore();
    await store.update(store.prefs.copyWith(enableDanbooru: true));
    expect(store.preferencesStorageError, isNotNull);
    expect(await preferences.readAsString(), invalid);
  });

  test('安全擦除失败后重启仍保持注销，恢复后自动擦除', () async {
    vault.value = (pixivCookie: _pixivFixture, xCookie: _xFixture);
    final store = openStore();
    await store.load();
    vault.failWrite = true;
    await store.clearSession(SourceSessionSite.pixiv);
    expect(store.sessionStorageError, isNotNull);
    expect(store.prefs.hasPixivSession, isFalse);
    expect(await revocations.readAsString(), '["pixiv"]');

    final reopened = openStore();
    await reopened.load();
    expect(reopened.prefs.hasPixivSession, isFalse);
    expect(reopened.prefs.hasXSession, isTrue);
    expect(reopened.sessionStorageError, isNotNull);
    expect(vault.value?.pixivCookie, _pixivFixture);

    vault.failWrite = false;
    await reopened.update(reopened.prefs);
    expect(reopened.sessionStorageError, isNull);
    expect(vault.value, (pixivCookie: '', xCookie: _xFixture));
    expect(await revocations.exists(), isFalse);
  });

  test('读不到安全存储时也能记录对旧会话的注销意图', () async {
    final raw = await writeLegacy();
    vault.failRead = true;
    final store = openStore();
    await store.clearSession(SourceSessionSite.x);
    expect(await preferences.readAsString(), raw);
    expect(await revocations.readAsString(), '["x"]');

    vault.failRead = false;
    final reopened = openStore();
    await reopened.load();
    expect(reopened.prefs.hasPixivSession, isTrue);
    expect(reopened.prefs.hasXSession, isFalse);
    expect(vault.value, (pixivCookie: _pixivFixture, xCookie: ''));
    expect(await revocations.exists(), isFalse);
    expect(await preferences.readAsString(), isNot(contains(_xFixture)));
  });

  test('注销标记无法写入时仍尝试直接擦除安全会话', () async {
    vault.value = (pixivCookie: _pixivFixture, xCookie: _xFixture);
    final lockedTemp = await Directory('${revocations.path}.tmp').create();
    final store = openStore();
    await store.load();
    await store.clearSession(SourceSessionSite.pixiv);
    expect(store.sessionStorageError, isNull);
    expect(vault.value, (pixivCookie: '', xCookie: _xFixture));
    await lockedTemp.delete();
    final reopened = openStore();
    await reopened.load();
    expect(reopened.prefs.hasPixivSession, isFalse);
  });

  test('旧文件仍待清理时优先读取已保护的会话', () async {
    await writeLegacy();
    final lockedTemp = await Directory('${preferences.path}.tmp').create();
    vault.value = (pixivCookie: '', xCookie: _xFixture);
    final store = openStore();
    await store.load();
    expect(store.sessionStorageError, isNotNull);
    expect(store.prefs.hasPixivSession, isFalse);
    expect(store.prefs.hasXSession, isTrue);
    await lockedTemp.delete();
    await store.update(store.prefs);
    expect(store.sessionStorageError, isNull);
    expect(await preferences.readAsString(), isNot(contains(_pixivFixture)));
  });

  test('启动时提交的独立修改与已保存订阅合并', () async {
    await writeLegacy();
    final gate = Completer<File>();
    final store = openStore(resolveFile: () => gate.future);
    final loading = store.load();
    final updating =
        store.update(store.prefs.copyWith(enableSakugabooru: true));
    gate.complete(preferences);
    await Future.wait([loading, updating]);
    expect(store.prefs.enableDanbooru, isTrue);
    expect(store.prefs.enableSakugabooru, isTrue);
    expect(store.prefs.hasPixivSession, isTrue);
    expect(store.prefs.hasXSession, isTrue);
  });

  test('注销拒绝之前已发起的会话同步', () async {
    final store = openStore();
    final generation = store.sessionClearGeneration(SourceSessionSite.pixiv);
    final clearing = store.clearSession(SourceSessionSite.pixiv);
    expect(
        store.sessionClearGeneration(SourceSessionSite.pixiv), generation + 1);
    expect(
        await applyPixivCookie(store, _pixivFixture,
            expectedClearGeneration: generation),
        isFalse);
    await clearing;
    expect(store.prefs.hasPixivSession, isFalse);
    expect(await applyPixivCookie(store, _pixivFixture), isTrue);
  });

  test('安全读取期间发起注销会丢弃尚未写入的同步', () async {
    final store = openStore();
    await store.load();
    final reading = Completer<void>();
    final resume = Completer<void>();
    vault.beforeRead = () {
      if (!reading.isCompleted) reading.complete();
      return resume.future;
    };
    final syncing = applyPixivCookie(store, _pixivFixture);
    await reading.future;
    final clearing = store.clearSession(SourceSessionSite.pixiv);
    resume.complete();
    expect(await syncing, isFalse);
    await clearing;
    expect(vault.writes, isEmpty);
    expect(store.prefs.hasPixivSession, isFalse);
  });

  test('快速切换两条在线书签不会丢失修改', () async {
    final store = openStore();
    await store.update(store.prefs.copyWith(enableHanime: true));
    FeedItem item(String id) => FeedItem(
          id: 'hanime:$id',
          source: SourceId.hanime,
          kind: MediaKind.video,
          rating: ContentRating.adult,
          mediaUrl: '',
          pageUrl: 'https://hanime1.me/watch?v=$id',
          authorName: 'Test',
          tags: const ['animation', '2D動畫'],
          publishedAt: DateTime.utc(2026),
        );
    await Future.wait([
      store.toggleHanimeBookmark(item('123')),
      store.toggleHanimeBookmark(item('456'))
    ]);
    expect(store.prefs.hanimeBookmarks, ['456', '123']);
    final reopened = openStore();
    await reopened.load();
    expect(reopened.prefs.hanimeBookmarks, ['456', '123']);
  });
}
