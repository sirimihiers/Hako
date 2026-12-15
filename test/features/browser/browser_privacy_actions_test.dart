import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/browser_privacy_actions.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/shared/webview_cookie_reset.dart';

import '../../support/memory_source_session_vault.dart';

const _fixturePixiv = 'PHPSESSID=synthetic-pixiv-fixture';
const _fixtureX = 'auth_token=synthetic-x-fixture; ct0=test-fixture';

void main() {
  late Directory dir;
  late MemorySourceSessionVault vault;
  SourcesStore makeStore() => SourcesStore(
        resolveFile: () async => File('${dir.path}/sources_prefs.json'),
        sessionVault: vault,
      );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hako-browser-privacy-');
    vault = MemorySourceSessionVault()
      ..value = (pixivCookie: _fixturePixiv, xCookie: _fixtureX);
    addTearDown(() => dir.delete(recursive: true));
  });

  test('capabilities match the pinned implementations', () {
    for (final mobile in [TargetPlatform.android, TargetPlatform.iOS]) {
      final actions = BrowserPrivacyActions(platform: mobile);
      expect(actions.supportsCache, isTrue);
      expect(actions.supportsCookies, isTrue);
      expect(actions.supportsWebsiteStorage, isTrue);
    }
    final windows = BrowserPrivacyActions(platform: TargetPlatform.windows);
    expect(windows.supportsCache, isFalse);
    expect(windows.supportsCookies, isTrue);
    expect(windows.supportsWebsiteStorage, isFalse);
    final web = BrowserPrivacyActions(
      platform: TargetPlatform.android,
      isWeb: true,
    );
    expect(web.supportsCache, isFalse);
    expect(web.supportsCookies, isFalse);
    expect(web.supportsWebsiteStorage, isFalse);
  });

  test('cache and website storage do not touch cookies or either session',
      () async {
    final calls = <String>[];
    final store = makeStore();
    addTearDown(store.dispose);
    await store.load();
    final actions = BrowserPrivacyActions(
      platform: TargetPlatform.android,
      clearNativeCache: () async => calls.add('cache'),
      clearNativeCookies: () async {
        calls.add('cookie');
        return true;
      },
      stopPixivWebView: () async => calls.add('stop'),
      clearNativeStorage: () async => calls.add('storage'),
    );
    expect((await actions.clearCache()).success, isTrue);
    expect(calls, ['cache']);
    expect((await actions.clearWebsiteStorage()).success, isTrue);
    expect(calls, ['cache', 'storage']);
    expect(store.prefs.hasPixivSession, isTrue);
    expect(store.prefs.hasXSession, isTrue);
    expect(vault.value, (pixivCookie: _fixturePixiv, xCookie: _fixtureX));
  });

  test('cookie reset invalidates both mirrored reads and closes headless first',
      () async {
    final calls = <String>[];
    final enteredNative = Completer<void>();
    final doneNative = Completer<bool>();
    final store = makeStore();
    addTearDown(store.dispose);
    await store.load();
    await store.update(store.prefs.copyWith(enableDanbooru: true));
    final generations = {
      for (final site in SourceSessionSite.values)
        site: store.sessionClearGeneration(site),
    };
    final actions = BrowserPrivacyActions(
      platform: TargetPlatform.android,
      clearNativeCache: () async => calls.add('cache'),
      clearNativeStorage: () async => calls.add('storage'),
      stopPixivWebView: () async {
        expect(WebViewCookieReset.inProgress, isTrue);
        expect(store.prefs.hasPixivSession, isFalse);
        expect(store.prefs.hasXSession, isFalse);
        calls.add('headless');
      },
      clearNativeCookies: () {
        expect(WebViewCookieReset.inProgress, isTrue);
        calls.add('cookies');
        enteredNative.complete();
        return doneNative.future;
      },
    );
    final result = actions.clearCookies(store);
    await enteredNative.future;
    expect((await actions.clearCookies(store)).success, isFalse);
    expect(calls, ['headless', 'cookies']);
    for (final site in SourceSessionSite.values) {
      expect(store.sessionClearGeneration(site), generations[site]! + 1);
    }
    expect(
        await applyPixivCookie(store, _fixturePixiv,
            expectedClearGeneration: generations[SourceSessionSite.pixiv]),
        isFalse);
    expect(
        await applyXCookie(store, _fixtureX,
            expectedClearGeneration: generations[SourceSessionSite.x]),
        isFalse);
    doneNative.complete(true);
    expect((await result).success, isTrue);
    expect(WebViewCookieReset.inProgress, isFalse);
    expect(vault.value, (pixivCookie: '', xCookie: ''));
    final reopened = makeStore();
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.prefs.hasPixivSession, isFalse);
    expect(reopened.prefs.hasXSession, isFalse);
    expect(reopened.prefs.enableDanbooru, isTrue);
  });

  test('vault failure still attempts native removal and reports partial result',
      () async {
    final store = makeStore();
    addTearDown(store.dispose);
    await store.load();
    vault.failWrite = true;
    var nativeCalls = 0;
    final actions = BrowserPrivacyActions(
      platform: TargetPlatform.android,
      stopPixivWebView: () async {},
      clearNativeCookies: () async {
        nativeCalls++;
        return true;
      },
    );
    final result = await actions.clearCookies(store);
    expect(nativeCalls, 1);
    expect(result.success, isFalse);
    expect(result.message, contains('未能清除 Hako 保存的'));
    expect(result.message, isNot(contains(_fixturePixiv)));
    expect(WebViewCookieReset.inProgress, isFalse);
    final marker = File('${dir.path}/sources_session_revocations.json');
    expect(await marker.readAsString(), '["pixiv","x"]');
  });

  test('Android empty/unconfirmed response is not false success', () async {
    final store = makeStore();
    addTearDown(store.dispose);
    final actions = BrowserPrivacyActions(
      platform: TargetPlatform.android,
      stopPixivWebView: () async {},
      clearNativeCookies: () async => false,
    );
    final result = await actions.clearCookies(store);
    expect(result.success, isFalse);
    expect(result.message, contains('没有可删除的 Cookie，或系统未确认清除'));
    expect(result.message, contains('Hako 保存的 Pixiv / X 登录态已清除'));
  });
}
