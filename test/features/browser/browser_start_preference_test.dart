import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/browser_start_preference.dart';

void main() {
  test('default home and explicit URLs remain the same', () {
    expect(browserStartPage().toString(), browserDefaultHome);
    expect(browserStartPage(startBlank: true).toString(), 'about:blank');
    for (final url in [
      'https://www.pixiv.net/artworks/123',
      'https://accounts.pixiv.net/login',
      'https://x.com/i/flow/login',
    ]) {
      expect(
          browserStartPage(initialUrl: url, startBlank: true).toString(), url);
    }
  });

  test('blank start preference defaults off and persists only after save',
      () async {
    final directory = await Directory.systemTemp.createTemp('hako-start-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/browser_open_blank.txt');
    BrowserStartPreference store() =>
        BrowserStartPreference(resolveFile: () async => file);
    final first = store();
    addTearDown(first.dispose);
    await first.load();
    expect(first.openBlank, isFalse);
    expect(await file.exists(), isFalse);
    await first.setOpenBlank(true);
    final reopened = store();
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.openBlank, isTrue);
    await reopened.setOpenBlank(false);
    final latest = store();
    addTearDown(latest.dispose);
    await latest.load();
    expect(latest.openBlank, isFalse);
  });
}
