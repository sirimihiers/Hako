import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/video/hanime_video_stream.dart';
import 'package:path/path.dart' as p;

FeedItem _feed(
  String name, {
  List<String> tags = const ['anime'],
  String? mediaUrl,
}) =>
    FeedItem(
      id: name,
      source: SourceId.bluesky,
      kind: MediaKind.image,
      rating: ContentRating.sensitive,
      mediaUrl: mediaUrl ?? 'https://private.test/$name?token=synthetic-secret',
      pageUrl: 'https://synthetic:password@private.test/$name',
      authorName: '画师',
      tags: tags,
      publishedAt: DateTime.utc(2026),
      width: 1200,
      height: 1600,
    );

Uint8List _bytes(String raw) => Uint8List.fromList(utf8.encode(raw));

Future<void> _rewriteManifest(
  File file,
  void Function(Map<String, dynamic>) edit,
) async {
  final bytes = await file.readAsBytes();
  final length = ByteData.sublistView(bytes, 8, 12).getUint32(0);
  final json = jsonDecode(utf8.decode(bytes.sublist(44, 44 + length)))
      as Map<String, dynamic>;
  edit(json);
  final encoded = utf8.encode(jsonEncode(json));
  final size = ByteData(4)..setUint32(0, encoded.length);
  await file.writeAsBytes([
    ...bytes.take(8),
    ...size.buffer.asUint8List(),
    ...sha256.convert(encoded).bytes,
    ...encoded,
    ...bytes.skip(44 + length),
  ]);
}

void main() {
  late Directory dir;
  late SavedRepository source, target;
  late File archive;

  SavedRepository repo(String name) => SavedRepository(
        database: SavedDatabase(NativeDatabase.memory()),
        filesDirectory: Directory(p.join(dir.path, name, 'saved_files'))
          ..createSync(recursive: true),
      );

  Future<SavedBackupExport> makeArchive({
    SavedBackupPreferences prefs = const SavedBackupPreferences(),
  }) async =>
      source.exportPortableBackup(archive, prefs);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hako-backup-test-');
    archive = File(p.join(dir.path, 'synthetic.hakobak'));
    source = repo('source');
    target = repo('target');
  });

  tearDown(() async {
    await source.database.close();
    await target.database.close();
    await dir.delete(recursive: true);
  });

  test(
      'exports real original bytes, bounded metadata, empty folders and safe preferences; reimport idempotent',
      () async {
    final original = _bytes('synthetic original bytes');
    await source.save(item: _feed('private'), bytes: original);
    final saved = (await source.database.watchActive().first).single;
    final col = await source.database.createCollection('漫画');
    await source.database.createCollection('空');
    await source.database.setItemCollections(saved.id, {col});
    final oldCol = await target.database.createCollection('漫画');
    await target.save(item: _feed('existing'), bytes: _bytes('existing'));
    final existing = (await target.database.watchActive().first).single;
    await target.database.setItemCollections(existing.id, {oldCol});
    final exported = await makeArchive(
      prefs: const SavedBackupPreferences(
        hanimeBookmarks: ['123', '123', '456'],
        blockedTags: ['spoiler', 'auth_token=synthetic-session'],
        blur: true,
        videoHeight: 720,
      ),
    );
    expect(exported.items, 1);
    final text = utf8.decode(await archive.readAsBytes(), allowMalformed: true);
    for (final secret in [
      'private.test',
      'synthetic-secret',
      'password',
      'synthetic-session',
      'pixivCookie',
      'xCookie',
      'proxy'
    ]) {
      expect(text, isNot(contains(secret)));
    }
    final prepared = await target.preparePortableBackup(archive);
    expect(prepared.items, 1);
    expect(prepared.collections, 2);
    expect(prepared.preferences.hanimeBookmarks, ['123', '456']);
    expect(prepared.preferences.blockedTags, ['spoiler']);
    expect(prepared.preferences.videoHeight, 720);
    // Staged exact bytes, not subsequently reopened user file.
    await archive.rename(p.join(dir.path, 'moved.hakobak'));
    expect((await target.database.watchActive().first), hasLength(1));
    final first = await target.mergePortableBackup(prepared);
    expect(first.addedItems, 1);
    expect(first.addedCollections, 1);
    final restored = (await target.database.watchActive().first)
        .firstWhere((row) => row.id != existing.id);
    expect(await File(target.filePathOf(restored)).readAsBytes(), original);
    expect(restored.rating, 'sensitive');
    expect(restored.mediaUrl, startsWith('https://backup.invalid/'));
    expect(restored.pageUrl, isEmpty);
    expect(
        await target.database.getCollectionIdsForItem(restored.id), {oldCol});
    expect(
        await target.database.getCollectionIdsForItem(existing.id), {oldCol});
    final repeat = await target
        .preparePortableBackup(File(p.join(dir.path, 'moved.hakobak')));
    final second = await target.mergePortableBackup(repeat);
    expect(second.addedItems, 0);
    expect(second.skippedItems, 1);
    expect(second.addedCollections, 0);
    expect((await target.database.watchActive().first), hasLength(2));
  });

  test('throws on corrupted, truncated and appended-media; cleans staging',
      () async {
    await source.save(item: _feed('file'), bytes: _bytes('test original'));
    await makeArchive();
    final bytes = await archive.readAsBytes();
    final variants = [
      [...bytes.take(bytes.length - 1), bytes.last ^ 1],
      bytes.sublist(0, bytes.length - 1),
      [...bytes, 0x42],
      [...bytes.take(12), bytes[12] ^ 1, ...bytes.skip(13)],
      [..._bytes('BADMAGIC'), ...bytes.skip(8)],
    ];
    for (final variant in variants) {
      await archive.writeAsBytes(variant);
      await expectLater(
          target.preparePortableBackup(archive), throwsFormatException);
      expect(await target.tempDirectory.list().toList(), isEmpty);
    }
    expect((await target.database.watchActive().first), isEmpty);
  });

  test('valid-checksum traversal and malformed schema rejected before writes',
      () async {
    await source.save(item: _feed('file'), bytes: _bytes('payload'));
    await makeArchive();
    final good = await archive.readAsBytes();
    final variants = <void Function(Map<String, dynamic>)>[
      (json) => json['items'][0]['sha256'] = '../target',
      (json) => json['items'][0]['path'] = '../../escape',
      (json) => json['items'][0]['size'] = maxSavedBackupBytes + 1,
      (json) => json['preferences']['pixivCookie'] = 'synthetic',
      (json) => json['preferences']['hanimeBookmarks'] = ['https://private/'],
      (json) => json['items'][0]['media'] = 'file:///private/target',
      (json) => json['items'][0]['page'] =
          'https://www.pixiv.net/artworks/5?token=synthetic',
      (json) => json['collections'] = [
            {
              'name': 'bad ref',
              'createdAt': 0,
              'hashes': ['a' * 64]
            },
          ],
      (json) => json['items'].add(json['items'][0]),
    ];
    for (final edit in variants) {
      await archive.writeAsBytes(good);
      await _rewriteManifest(archive, edit);
      await expectLater(
          target.preparePortableBackup(archive), throwsFormatException);
      expect(await target.tempDirectory.list().toList(), isEmpty);
    }
  });

  test(
      'merges same-hash memberships but never revives trash or replaces same URL',
      () async {
    final original = _bytes('will be trashed');
    await source.save(item: _feed('first'), bytes: original);
    await target.save(item: _feed('other'), bytes: original);
    final targetId = (await target.database.watchActive().first).single.id;
    await target.database.moveToTrash(targetId);
    const public =
        'https://i.pximg.net/img-original/img/2026/12/12/12/12/12/123_p0.jpg';
    await source.save(
        item: _feed('incoming', mediaUrl: public), bytes: _bytes('new bytes'));
    await target.save(
        item: _feed('current', mediaUrl: public),
        bytes: _bytes('current bytes'));
    final sourceItems = await source.database.watchActive().first;
    final col = await source.database.createCollection('不复活');
    await source.database.setItemCollections(sourceItems.first.id, {col});
    await makeArchive();
    final result = await target
        .mergePortableBackup(await target.preparePortableBackup(archive));
    expect(result.addedItems, 0);
    expect(result.skippedItems, 2);
    expect((await target.database.getDeleted()).single.id, targetId);
    final current = (await target.database.watchActive().first).single;
    expect(
        await File(target.filePathOf(current)).readAsString(), 'current bytes');
    expect(await target.database.getCollectionIdsForItem(current.id), isEmpty);
  });

  test(
      'rollback removes fully published originals and new rows if a later insert fails',
      () async {
    await source.save(item: _feed('first'), bytes: _bytes('first'));
    await source.save(item: _feed('second'), bytes: _bytes('second'));
    final secondHash = sha256.convert(_bytes('second')).toString();
    await target.database.customStatement('''
      CREATE TRIGGER no_second BEFORE INSERT ON saved_items
      WHEN new.sha256 = '$secondHash'
      BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END;
    ''');
    await makeArchive();
    await expectLater(
      target.mergePortableBackup(await target.preparePortableBackup(archive)),
      throwsA(anything),
    );
    expect((await target.database.watchActive().first), isEmpty);
    expect(await target.filesDirectory.list().toList(), isEmpty);
    expect(await target.tempDirectory.list().toList(), isEmpty);
  });

  test(
      'missing originals omitted, cancel has no durable effect and blocked tags rechecked',
      () async {
    await source.save(item: _feed('gone'), bytes: _bytes('gone'));
    final missing = (await source.database.watchActive().first).single;
    await File(source.filePathOf(missing)).delete();
    await source.save(
        item: _feed('blocked', tags: ['my-block']), bytes: _bytes('blocked'));
    final result = await makeArchive();
    expect(result.omittedItems, 1);
    expect(result.items, 1);
    final planned = await target.preparePortableBackup(archive);
    await planned.discard();
    expect((await target.database.watchActive().first), isEmpty);
    expect(await target.tempDirectory.list().toList(), isEmpty);
    final restore = await target.mergePortableBackup(
      await target.preparePortableBackup(archive),
      currentBlockedTags: ['my-block'],
    );
    expect(restore.skippedItems, 1);
    expect((await target.database.watchActive().first), isEmpty);
  });

  test(
      'bookmark merge never touches cookies or enables Hanime; settings only strengthen/fill',
      () async {
    final sources = SourcesStore.memory(
        initial: const SourcesPreferences(
      hanimeBookmarks: ['123'],
      pixivCookie: 'synthetic-pixiv',
      xCookie: 'synthetic-x',
      xMirrorHost: 'private.test',
    ));
    addTearDown(sources.dispose);
    await sources.mergeHanimeBookmarkIds(['123', '456', '../history']);
    expect(sources.prefs.enableHanime, isFalse);
    expect(sources.prefs.hanimeBookmarks, ['123', '456']);
    expect(sources.prefs.pixivCookie, 'synthetic-pixiv');
    expect(sources.prefs.xCookie, 'synthetic-x');
    expect(sources.prefs.xMirrorHost, 'private.test');
    final blocks = CustomBlockedTagsStore.memory(initial: ['preexisting']);
    addTearDown(blocks.dispose);
    await blocks.mergeBackupTags(['#New', 'preexisting']);
    expect(blocks.tags, ['preexisting', 'new']);
    final protection = SensitiveBlurStore.memory();
    addTearDown(protection.dispose);
    await protection.setBlockHeavy(true);
    await protection.mergeBackupProtection(
        blur: false, heavy: false, guro: true);
    expect(protection.enabled, isTrue);
    expect(protection.blockHeavy, isTrue);
    expect(protection.blockGuro, isTrue);
    final setting = File(p.join(dir.path, 'quality'));
    final preference =
        HanimeQualityPreference(resolveFile: () async => setting);
    await preference.fillFromBackup(720);
    await preference.fillFromBackup(480);
    expect(await preference.load(), 720);
    expect(await setting.readAsString(), '720');
  });

  test('backup preferences preserve blockedGroups and stay backward compatible',
      () async {
    await source.save(item: _feed('safe'), bytes: _bytes('safe'));
    await makeArchive(
      prefs: const SavedBackupPreferences(
        blur: true,
        blockHeavy: true,
        blockedGroups: ['aiGenerated', 'heavy', 'nsfwMale'],
      ),
    );
    final prepared = await target.preparePortableBackup(archive);
    expect(prepared.preferences.blockedGroups, ['aiGenerated', 'heavy', 'nsfwMale']);
    expect(prepared.preferences.contentBlockGroups, [
      ContentBlockGroup.aiGenerated,
      ContentBlockGroup.heavy,
      ContentBlockGroup.nsfwMale,
    ]);
    await prepared.discard();

    final protection = SensitiveBlurStore.memory();
    addTearDown(protection.dispose);
    await protection.setGroupBlocked(ContentBlockGroup.nsfwFurry, true);
    await protection.mergeBackupProtection(
      blur: false,
      blockedGroups: prepared.preferences.contentBlockGroups,
    );
    expect(protection.blockedGroups, {
      ContentBlockGroup.nsfwFurry,
      ContentBlockGroup.aiGenerated,
      ContentBlockGroup.heavy,
      ContentBlockGroup.nsfwMale,
    });

    // 旧备份不含 blockedGroups 字段时可正常解析
    await _rewriteManifest(archive, (json) {
      (json['preferences'] as Map<String, dynamic>).remove('blockedGroups');
    });
    final legacyPrepared = await target.preparePortableBackup(archive);
    expect(legacyPrepared.preferences.blockedGroups, isEmpty);
    expect(legacyPrepared.preferences.blockHeavy, isTrue);
    await legacyPrepared.discard();

    // 畸形或含凭据字样的 blockedGroups 被拒绝
    for (final invalid in [
      'not-a-list',
      ['auth_token=secret'],
    ]) {
      await _rewriteManifest(archive, (json) {
        json['preferences']['blockedGroups'] = invalid;
      });
      await expectLater(
        target.preparePortableBackup(archive),
        throwsFormatException,
      );
    }
  });
}
