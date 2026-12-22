import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/actions/online_media_actions.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/saved_source_names.dart';
import 'package:hako/features/discover/sources_store.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/feed_item_access_guard.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/model/plugin_work_access.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/data/saved_source_label.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

final class _OfflinePluginAccess implements PluginWorkAccess {
  _OfflinePluginAccess(this.workId);

  @override
  final String workId;

  @override
  bool get active => true;

  @override
  bool get hasGallery => false;

  @override
  bool get canBookmark => true;

  @override
  bool get canSaveLocally => true;

  @override
  List<String> get detailTags => const [];

  @override
  String? get reusableMediaUrl => null;

  @override
  String? get reusablePreviewUrl => null;

  @override
  Object get cacheScope => workId;

  @override
  String? originalImageUrl(String handle) => null;

  @override
  Future<List<String>> gallery(bool Function() stillNeeded) async => const [];

  @override
  Future<Uint8List> readImage(String handle, bool Function() stillNeeded) =>
      throw UnimplementedError();

  @override
  Future<void> verifyVideoDownload() => throw UnimplementedError();

  @override
  http.Client openVideoClient() => throw UnimplementedError();
}

FeedItem _online({
  String id = '101',
  SourceId source = SourceId.custom,
  String? workId,
  String? thumbnail,
  ContentRating rating = ContentRating.general,
  String? url,
  String? page,
  List<String> tags = const ['illustration'],
}) =>
    FeedItem(
      id: workId ?? 'pixiv:$id',
      source: source,
      kind: MediaKind.image,
      rating: rating,
      thumbnailUrl: thumbnail,
      mediaUrl: url ?? 'https://i.pximg.net/private.jpg?token=secret',
      pageUrl: page ?? 'https://www.pixiv.net/artworks/$id',
      title: 'Synthetic Artwork $id',
      authorName: 'QA Pixiv Artist $id',
      tags: tags,
      publishedAt: DateTime.utc(2026),
    );

class _OnlineSource extends FeedSource {
  @override
  SourceId get id => SourceId.custom;

  @override
  Future<FeedPage> fetchPage({String? cursor}) async =>
      FeedPage(items: [_online(url: '')]);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  late SavedRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hako-online-favorite-test-');
    repo = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory(p.join(dir.path, 'saved_files'))..createSync(),
    );
  });
  tearDown(() async {
    await repo.database.close();
    await dir.delete(recursive: true);
  });

  test(
      'favorite stores a deduplicated reference, never requests HTTP or writes media',
      () async {
    final outcome = await http.runWithClient(
      () => repo.bookmarkImage(_online()),
      () => throw StateError('Favorite must not create an HTTP client'),
    );
    expect(outcome.status, BookmarkStatus.added);
    expect(
      (await repo.bookmarkImage(_online(
        url: 'https://i.pximg.net/other.jpg?token=rotated-secret',
      )))
          .status,
      BookmarkStatus.existing,
    );
    final row = (await repo.database.watchActive().first).single;
    expect(outcome.itemId, row.id);
    expect(row.isOnlineReference, isTrue);
    expect(row.onlineImageUrl, isNull);
    expect(row.onlinePreviewUrl, isNull);
    expect(row.pageUrl, 'https://www.pixiv.net/artworks/101');
    expect(row.mediaUrl, startsWith('https://reference.invalid/'));
    expect(repo.filesDirectory.listSync(), isEmpty);
    final usage = await repo.checkStorage();
    expect(usage.missingMediaCount, 0);
    expect(usage.onlineReferenceCount, 1);
    expect(usage.totalBytes, 0);
    await repo.moveToTrash(row);
    await repo.restoreFromTrash(row);
    final active = (await repo.database.watchActive().first).single;
    await repo.deletePermanently(active);
    expect(await repo.database.watchActive().first, isEmpty);
    expect(repo.filesDirectory.listSync(), isEmpty);
  });

  test('rejects unsafe fallback links and preserves current block rules',
      () async {
    for (final page in [
      'https://private:secret@www.pixiv.net/artworks/101',
      'https://127.0.0.1/artworks/101',
      'https://pixiv.local/artworks/101',
      'https://www.pixiv.net/artworks/101?token=secret',
      'https://www.pixiv.net/%74oken/secret',
      'https://www.pixiv.net/%2574oken/secret',
      r'https://www.pixiv.net/one\two',
      'https://www.pixiv.net/one%5ctwo',
      'https://%77ww.pixiv.net/artworks/101',
      'https://www.pixiv.net:${'9' * 512}/artworks/101',
    ]) {
      await expectLater(
          repo.bookmarkImage(_online(page: page)), throwsFormatException);
    }
    await expectLater(
      repo.bookmarkImage(_online(), canAccess: () => false),
      throwsFormatException,
    );
    await expectLater(
      repo.bookmarkImage(_online(tags: ['blocked']), blockedTags: ['blocked']),
      throwsFormatException,
    );
    expect(await repo.database.watchActive().first, isEmpty);
  });

  test('Safebooru 保存精确作品路由，不扩大图片、凭据或额外参数的白名单', () async {
    const page = 'https://safebooru.org/index.php?page=post&s=view&id=123';
    expect(reusableOnlineImageLink(page), isNull);
    final result = await repo
        .bookmarkImage(_online(workId: 'custom:safe:123', page: page));
    final row = (await repo.database.watchActive().first).single;
    expect(row.id, result.itemId);
    expect(row.pageUrl, page);
    expect(row.onlineImageUrl, isNull);
    expect(
        resolveSavedSourceLabel(source: SourceId.custom, pageUrl: row.pageUrl),
        'Safebooru');
    expect(resolveSavedSourceLabel(source: SourceId.custom, pageUrl: ''),
        SourceId.custom.label);
    for (final invalid in [
      '$page&token=secret',
      '$page&id=1',
      '$page#secret',
      page.replaceFirst('123', '0'),
      page.replaceFirst('123', '1%32'),
      page.replaceFirst('123', '-3'),
      page.replaceFirst('/index', '/x/index'),
      page.replaceFirst('safebooru.org', 'name@example.org'),
      page.replaceFirst('safebooru.org', '127.0.0.1'),
    ]) {
      expect(reusableOnlineWorkPage(invalid), isNull);
      await expectLater(
          repo.bookmarkImage(_online(workId: 'custom:safe:123', page: invalid)),
          throwsA(isA<BookmarkFailure>()));
    }
  });

  test('同作品并发收藏，返回事务内的同一 ID；错配站点或作品不能借用 Pixiv 身份', () async {
    final results = await Future.wait([
      repo.bookmarkImage(_online()),
      repo.bookmarkImage(_online(page: 'https://pixiv.net/en/artworks/101')),
      repo.bookmarkImage(_online(url: 'https://i.pximg.net/other.jpg')),
    ]);
    final row = (await repo.database.watchActive().first).single;
    expect(results.map((r) => r.itemId), everyElement(row.id));
    expect(results.map((r) => r.status), [
      BookmarkStatus.added,
      BookmarkStatus.existing,
      BookmarkStatus.existing,
    ]);
    expect(savedPixivWorkId(row), '101');
    for (final item in [
      _online(id: '0'),
      _online(id: '001'),
      _online(source: SourceId.bluesky),
      _online(source: SourceId.danbooru),
      _online(workId: 'custom:101'),
      _online(page: 'https://www.pixiv.net/artworks/222'),
    ]) {
      await expectLater(
          repo.bookmarkImage(item), throwsA(isA<BookmarkFailure>()));
    }
    expect((await repo.database.watchActive().first).single.id, row.id);
  });

  test('离线副本返回原 ID，恢复保留归属；重新核对旧标签和当前权限', () async {
    const original =
        'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/101_p0.jpg';
    await repo.save(
        item: _online(url: original, tags: ['older']),
        bytes: Uint8List.fromList([1, 2, 3]));
    final row = (await repo.database.watchActive().first).single;
    final folder = await repo.database.createCollection('原归属');
    await repo.setItemCollections(row.id, {folder});
    final blocked = <String>[];
    Future<BookmarkResult> save({int? restoreId}) =>
        repo.bookmarkImage(_online(),
            knownOriginalUrl: original,
            restoreItemId: restoreId,
            currentBlockedTags: () => blocked);
    final cold = await repo.bookmarkImage(_online(url: ''));
    expect(cold.itemId, row.id);
    expect(cold.status, BookmarkStatus.existing);
    final master = await repo.bookmarkImage(_online(
        url:
            'https://i.pximg.net/img-master/img/2026/12/01/00/00/00/101_p0_master1200.jpg'));
    expect(master.itemId, row.id);
    final existing = await save();
    expect(existing.itemId, row.id);
    expect(existing.status, BookmarkStatus.existing);
    await repo.moveToTrash(row);
    final pending = await save();
    expect(pending.itemId, row.id);
    expect(pending.status, BookmarkStatus.trashed);
    expect(pending.active, isFalse);
    blocked.add('older');
    await expectLater(save(restoreId: row.id), throwsA(isA<BookmarkFailure>()));
    blocked.clear();
    await expectLater(
        save(restoreId: row.id + 1), throwsA(isA<BookmarkFailure>()));
    expect((await repo.database.getDeleted()).single.id, row.id);
    final restored = await save(restoreId: row.id);
    expect(restored.itemId, row.id);
    expect(restored.status, BookmarkStatus.restored);
    expect(await repo.database.getCollectionIdsForItem(row.id), {folder});
    expect(await File(repo.filePathOf(row)).readAsBytes(), [1, 2, 3]);
    await repo.deletePermanently(row);
    await expectLater(save(restoreId: row.id), throwsA(isA<BookmarkFailure>()));
    expect(await repo.database.watchActive().first, isEmpty);
  });

  test('offlineHash 优先匹配本地记录，不要求可复用地址且拒绝退化为在线引用', () async {
    const hash =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    final pluginWork = FeedItem(
      id: 'plugin:org.example.image:42',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://reference.invalid/$hash',
      pageUrl: '',
      authorName: 'plugin-author',
      tags: const ['sky'],
      publishedAt: DateTime.utc(2026),
      pluginAccess: _OfflinePluginAccess('plugin:org.example.image:42'),
    );

    await expectLater(
      repo.bookmarkImage(pluginWork, offlineHash: hash),
      throwsA(isA<BookmarkFailure>().having(
        (error) => error.problem,
        'problem',
        BookmarkProblem.stale,
      )),
    );
    expect(await repo.database.watchActive().first, isEmpty);

    await repo.bookmarkImage(
      _online(workId: 'custom:ref', page: 'https://art.example.org/post/1'),
    );
    final onlineRef = (await repo.database.watchActive().first).single;
    await expectLater(
      repo.bookmarkImage(pluginWork, offlineHash: onlineRef.sha256),
      throwsA(isA<BookmarkFailure>().having(
        (error) => error.problem,
        'problem',
        BookmarkProblem.stale,
      )),
    );

    final id = await repo.database.insertItem(SavedItemsCompanion.insert(
      sha256: hash,
      pageUrl: '',
      source: SourceId.custom.name,
      mediaUrl: 'https://reference.invalid/offline-$hash',
      authorName: 'plugin-author',
      kind: MediaKind.image.name,
      rating: ContentRating.general.name,
      tags: '["sky"]',
      savedAt: DateTime.utc(2026),
    ));
    final folder = await repo.database.createCollection('插件离线');
    await repo.setItemCollections(id, {folder});

    final existing = await repo.bookmarkImage(pluginWork, offlineHash: hash);
    expect(existing.itemId, id);
    expect(existing.status, BookmarkStatus.existing);

    final row = (await repo.database.watchActive().first)
        .singleWhere((item) => item.id == id);
    await repo.moveToTrash(row);
    final trashed = await repo.bookmarkImage(pluginWork, offlineHash: hash);
    expect(trashed.itemId, id);
    expect(trashed.status, BookmarkStatus.trashed);

    await expectLater(
      repo.bookmarkImage(
        pluginWork,
        offlineHash: hash,
        restoreItemId: id,
        blockedTags: const ['sky'],
      ),
      throwsA(isA<BookmarkFailure>().having(
        (error) => error.problem,
        'problem',
        BookmarkProblem.blocked,
      )),
    );

    final restored = await repo.bookmarkImage(
      pluginWork,
      offlineHash: hash,
      restoreItemId: id,
    );
    expect(restored.itemId, id);
    expect(restored.status, BookmarkStatus.restored);
    expect(await repo.database.getCollectionIdsForItem(id), {folder});

    await (repo.database.update(repo.database.savedItems)
          ..where((t) => t.id.equals(id)))
        .write(const SavedItemsCompanion(tags: Value('["#REAL_PERSON"]')));
    await expectLater(
      repo.bookmarkImage(pluginWork, offlineHash: hash),
      throwsA(isA<BookmarkFailure>().having(
        (error) => error.problem,
        'problem',
        BookmarkProblem.blocked,
      )),
    );
  });

  test('拒绝错作品或 p1 原图；共用预览、同一作品其他页不命中旧记录', () async {
    const base = 'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/';
    const other = '${base}222_p0.jpg';
    const second = '${base}101_p1.jpg';
    for (final invalid in [other, second]) {
      await expectLater(
          repo.bookmarkImage(_online(), knownOriginalUrl: invalid),
          throwsA(isA<BookmarkFailure>()));
    }
    await repo.save(
        item: _online(id: '222', url: other), bytes: Uint8List.fromList([7]));
    await repo.save(item: _online(url: second), bytes: Uint8List.fromList([8]));
    final rows = await repo.database.watchActive().first;
    await repo.moveItemsToTrash(rows.map((item) => item.id).toSet());
    final result = await repo.bookmarkImage(_online(url: '', thumbnail: other));
    expect(result.status, BookmarkStatus.added);
    expect(await repo.database.getDeleted(), hasLength(2));
    final row = (await repo.database.watchActive().first).single;
    expect(row.id, result.itemId);
    expect(row.onlinePreviewUrl, isNull);
  });

  test('Pixiv 预览仅限同作品 p0 的可信缩略图', () async {
    const base = 'https://i.pximg.net/img-master/img/2026/12/01/00/00/00/';
    for (final entry in {
      '1': '${base}1_p0_master1200.jpg',
      '2': '${base}2_p1_master1200.jpg',
      '3': '${base}1_p0_master1200.jpg',
      '4': 'https://art.example.org/4_p0_master1200.jpg',
    }.entries) {
      final result = await repo
          .bookmarkImage(_online(id: entry.key, thumbnail: entry.value));
      final row = (await repo.database.watchActive().first)
          .singleWhere((r) => r.id == result.itemId);
      expect(row.onlinePreviewUrl, entry.key == '1' ? entry.value : null);
    }
  });

  test('跨来源标签持久化；拒绝用旧宽松分级恢复，合法恢复合并标签并保留原 ID', () async {
    final result =
        await repo.bookmarkImage(_online(), currentTags: () => ['translated']);
    final row = (await repo.database.watchActive().first).single;
    expect(jsonDecode(row.tags), ['illustration', 'translated']);
    await repo.moveToTrash(row);
    for (final rating in [ContentRating.sensitive, ContentRating.adult]) {
      await expectLater(
        repo.bookmarkImage(_online(rating: rating),
            restoreItemId: result.itemId),
        throwsA(isA<BookmarkFailure>().having(
            (error) => error.problem, 'problem', BookmarkProblem.restricted)),
      );
    }
    await expectLater(
        repo.bookmarkImage(_online(),
            restoreItemId: result.itemId,
            currentTags: () => ['new'],
            blockedTags: ['new']),
        throwsA(isA<BookmarkFailure>()));
    expect((await repo.database.getDeleted()).single.id, row.id);
    final restored = await repo.bookmarkImage(_online(tags: ['new']),
        restoreItemId: result.itemId);
    expect(restored.status, BookmarkStatus.restored);
    final after = (await repo.database.watchActive().first).single;
    expect(after.id, row.id);
    expect(jsonDecode(after.tags), ['illustration', 'translated', 'new']);
  });

  test('写入和恢复过程中权限撤销会回滚，不留下半条记录', () async {
    var checks = 0;
    Future<BookmarkResult> deniedDuringWrite([int? id]) =>
        repo.bookmarkImage(_online(),
            restoreItemId: id, canAccess: () => ++checks < 3);
    await expectLater(deniedDuringWrite(), throwsA(isA<BookmarkFailure>()));
    expect(await repo.database.watchActive().first, isEmpty);
    final result = await repo.bookmarkImage(_online());
    await repo.moveItemsToTrash({result.itemId});
    checks = 0;
    await expectLater(
        deniedDuringWrite(result.itemId), throwsA(isA<BookmarkFailure>()));
    expect((await repo.database.getDeleted()).single.id, result.itemId);
  });

  testWidgets('后台收藏页不预取原图，旧行重复 URL 也不请求，点开仍可查看大图', (tester) async {
    const url = 'https://cdn.example.org/art/full.png';
    await tester.pumpWidget(MaterialApp(
        home: IndexedStack(
            index: 0,
            children: [const SizedBox(), SavedPage(repository: repo)])));
    await _settle(tester);
    await tester.runAsync(() => repo.bookmarkImage(_online(
        workId: 'custom:1',
        page: 'https://art.example.org/post/1',
        url: url,
        thumbnail: url)));
    await _settle(tester);
    final row = (await tester.runAsync(
        () async => (await repo.database.watchActive().first).single))!;
    expect(row.onlinePreviewUrl, isNull);
    expect(row.onlineImageUrl, url);
    await tester.runAsync(() => (repo.database.update(repo.database.savedItems)
          ..where((it) => it.id.equals(row.id)))
        .write(const SavedItemsCompanion(onlinePreviewUrl: Value(url))));
    await _settle(tester);
    expect(
        find.text('QA Pixiv Artist 101', skipOffstage: false), findsOneWidget);
    expect(
        find.byWidgetPredicate(
            (w) =>
                w is Image &&
                (w.image is NetworkImage ||
                    (w.image is ResizeImage &&
                        (w.image as ResizeImage).imageProvider
                            is NetworkImage)),
            skipOffstage: false),
        findsNothing);
    await tester.pumpWidget(MaterialApp(home: SavedPage(repository: repo)));
    await _settle(tester);
    await tester.tap(find.text('QA Pixiv Artist 101'));
    await _settle(tester);
    expect(find.text('查看大图'), findsOneWidget);
    expect(find.text('下载原图'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('发现和搜索归入同一记录；取消恢复、屏蔽变更、确认恢复分开处理', (tester) async {
    final tags = CustomBlockedTagsStore.memory();
    final controller = FeedController(sources: [_OnlineSource()]);
    final reference = FeedControllerReference(controller);
    addTearDown(() {
      reference.dispose();
      controller.dispose();
      tags.dispose();
    });
    await tester.runAsync(controller.refresh);
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repo,
      onlineSourcesBuilder: (_) => [_OnlineSource()],
    )));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'illustration');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    await tester.tap(find.text('QA Pixiv Artist 101'));
    await _settle(tester);
    final context = tester.element(find.byType(SearchPage));
    final actions = OnlineMediaActions(
        controllerRef: reference,
        nsfwFilter: () => NsfwFilter.sfwOnly,
        customBlockedTagsStore: tags,
        repository: () async => repo);
    final detail = actions.buildDetail(context, _online(url: ''))!;
    addTearDown(detail.release);
    final first = detail.bookmark!.submit(context);
    await tester.tap(find.text('收藏图片'));
    await _settle(tester);
    await first;
    final row = (await tester.runAsync(
        () async => (await repo.database.watchActive().first).single))!;
    expect(detail.bookmark!.receipt?.itemId, row.id);
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);
    expect(repo.filesDirectory.listSync(), isEmpty);

    await tester.runAsync(() => repo.moveToTrash(row));
    final next = actions.buildDetail(context, _online(url: ''))!;
    addTearDown(next.release);
    final archive = next.bookmark!;
    Future<String?> respond(String action, {bool block = false}) async {
      final future = archive.submit(context);
      await _settle(tester);
      expect(find.text('从回收站恢复？'), findsOneWidget);
      if (block) await tags.add('illustration');
      await tester.tap(find.text(action));
      await _settle(tester);
      return future;
    }

    expect(await respond('取消'), isNull);
    expect(archive.receipt, isNull);
    expect(await respond('恢复', block: true), BookmarkProblem.blocked.message);
    expect(archive.archived, isFalse);
    expect(
        (await tester.runAsync(repo.database.getDeleted))!.single.id, row.id);
    await tags.remove('illustration');
    expect(await respond('恢复'), '已从回收站恢复。');
    expect(archive.receipt?.status, BookmarkStatus.restored);
    expect(archive.receipt?.itemId, row.id);
    expect(
        (await tester.runAsync(() => repo.database.watchActive().first))!
            .single
            .id,
        row.id);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  test('backup and restore keep references and original files distinct',
      () async {
    const original =
        'https://i.pximg.net/img-original/img/2026/12/01/00/00/00/101_p0.png';
    final offline = _online(id: '102', url: 'https://example.test/old.png');
    const oldBytes = [55, 88, 99];
    await repo.save(item: offline, bytes: Uint8List.fromList(oldBytes));
    final legacy = File(p.join(dir.path, 'old.hakobak'));
    await repo.exportPortableBackup(legacy, const SavedBackupPreferences());
    expect(ascii.decode((await legacy.readAsBytes()).take(8).toList()),
        'HAKOBK01');
    final legacyManifest = await repo.preparePortableBackup(legacy);
    expect(legacyManifest.items, 1);
    expect(legacyManifest.originalsBytes, oldBytes.length);
    await legacyManifest.discard();

    await repo.bookmarkImage(_online(), knownOriginalUrl: original);
    final rows = await repo.database.watchActive().first;
    final ref = rows.singleWhere((row) => row.isOnlineReference == true);
    final folder = await repo.database.createCollection('mixed');
    for (final row in rows) {
      await repo.database.setItemCollections(row.id, {folder});
    }
    final archive = File(p.join(dir.path, 'mixed.hakobak'));
    final result = await repo.exportPortableBackup(
        archive, const SavedBackupPreferences());
    final raw = await archive.readAsBytes();
    expect(ascii.decode(raw.take(8).toList()), 'HAKOBK02');
    expect(latin1.decode(raw), isNot(contains('secret')));
    expect(result.items, 2);
    expect(result.omittedItems, 0);

    final target = SavedRepository(
      database: SavedDatabase(NativeDatabase.memory()),
      filesDirectory: Directory(p.join(dir.path, 'target')),
    );
    addTearDown(target.database.close);
    final prepared = await target.preparePortableBackup(archive);
    expect(prepared.originalsBytes, oldBytes.length);
    final merged = await target.mergePortableBackup(prepared);
    expect(merged.addedItems, 2);
    final copied = await target.database.watchActive().first;
    final restored = copied.singleWhere((row) => row.isOnlineReference == true);
    expect(restored.pageUrl, ref.pageUrl);
    expect(restored.onlineImageUrl, original);
    expect(await File(target.filePathOf(restored)).exists(), isFalse);
    final local = copied.singleWhere((row) => row.isOnlineReference != true);
    expect(await File(target.filePathOf(local)).readAsBytes(), oldBytes);
    expect((await target.database.getCollectionIdsForItem(restored.id)),
        hasLength(1));
    expect((await target.bookmarkImage(_online())).status,
        BookmarkStatus.existing);
  });

  testWidgets('自定义站名可刷新；取名 Pixiv 不获得 Pixiv 原图或多页解析', (tester) async {
    const custom = CustomSourceConfig(
        id: 'a',
        type: CustomSourceType.moebooru,
        host: 'art.example.org',
        name: '画集',
        enabled: false);
    final store = SourcesStore.memory(
        initial: const SourcesPreferences(customSources: [custom]));
    addTearDown(store.dispose);
    expect(savedSourceNames(store.prefs), {'art.example.org': '画集'});
    await tester.runAsync(() => repo.bookmarkImage(_online(
        workId: 'custom:1', page: 'https://art.example.org/artworks/101')));
    final row =
        (await tester.runAsync(() => repo.database.watchActive().first))!
            .single;
    expect(savedPixivWorkId(row), isNull);
    await tester.pumpWidget(
        MaterialApp(home: SavedPage(repository: repo, sourcesStore: store)));
    await _settle(tester);
    expect(find.text('画集.'), findsOneWidget);
    await store.update(
        store.prefs.copyWith(customSources: [custom.copyWith(name: 'Pixiv')]));
    await _settle(tester);
    expect(find.text('Pixiv.'), findsOneWidget);
    await tester.tap(find.text('QA Pixiv Artist 101'));
    await _settle(tester);
    expect(find.text('Pixiv'), findsWidgets);
    expect(find.text('打开原站'), findsOneWidget);
    expect(find.text('下载原图'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('online Search favorites appear in Saved with on-site fallback',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SearchPage(
      repository: repo,
      onlineSourcesBuilder: (_) => [_OnlineSource()],
    )));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'illustration');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    await tester.tap(find.text('QA Pixiv Artist 101'));
    await _settle(tester);
    expect(find.text('收藏图片'), findsOneWidget);
    expect(find.text('下载原图'), findsOneWidget);
    await tester.tap(find.text('收藏图片'));
    await _settle(tester);
    expect(find.text('已收藏 · 收藏夹'), findsOneWidget);
    expect(repo.filesDirectory.listSync(), isEmpty);

    await tester.pumpWidget(MaterialApp(
      key: const ValueKey('saved-tab'),
      home: SavedPage(repository: repo),
    ));
    await _settle(tester);
    expect(find.text('QA Pixiv Artist 101'), findsOneWidget);
    await tester.tap(find.text('QA Pixiv Artist 101'));
    await _settle(tester);
    expect(find.text('打开原站'), findsOneWidget);
    expect(find.textContaining('不保存原图'), findsOneWidget);
    expect(find.text('下载原图'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
