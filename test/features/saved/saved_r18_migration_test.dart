import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/content_rules.dart';
import 'package:hako/features/discover/data/pixiv_feed_sources.dart';
import 'package:hako/features/saved/data/saved_database.dart';
import 'package:hako/features/saved/data/saved_rating_filter.dart';
import 'package:hako/features/saved/data/saved_repository.dart';
import 'package:hako/features/saved/saved_page.dart';
import 'package:hako/features/search/search_page.dart';
import 'package:material_ui/material_ui.dart';

/// Creates the preceding saved.sqlite schema, not a current schema with a
/// mocked version. The migration runs when Drift opens it.
SavedRepository _repository(Directory dir) {
  final files = Directory('${dir.path}/saved_files')..createSync();
  File('${files.path}/old-media').writeAsStringSync('old fixture bytes');
  final db = SavedDatabase(
    NativeDatabase(
      File('${dir.path}/saved.sqlite'),
      setup: (raw) {
        raw.execute('''
          CREATE TABLE saved_items (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            sha256 TEXT NOT NULL UNIQUE,
            page_url TEXT NOT NULL,
            source TEXT NOT NULL,
            media_url TEXT NOT NULL UNIQUE,
            author_name TEXT NOT NULL,
            kind TEXT NOT NULL,
            rating TEXT NOT NULL,
            width INTEGER,
            height INTEGER,
            tags TEXT NOT NULL,
            saved_at INTEGER NOT NULL,
            deleted_at INTEGER
          );
          CREATE TABLE collections (
            id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE collection_items (
            collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
            item_id INTEGER NOT NULL REFERENCES saved_items(id) ON DELETE CASCADE,
            added_at INTEGER NOT NULL,
            PRIMARY KEY(collection_id, item_id)
          );
          INSERT INTO collections VALUES (10, '固定收藏夹', 1797000000);
          PRAGMA user_version = 2;
        ''');
        void seed(
          int id,
          String author, {
          String rating = 'adult',
          String source = 'custom',
          List<String> tags = const [],
          String? pageUrl,
        }) =>
            raw.execute(
              'INSERT INTO saved_items VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)',
              [
                id,
                id == 1 ? 'old-media' : 'old-media-$id',
                pageUrl ?? 'https://www.pixiv.net/artworks/$id',
                source,
                'https://fixture.invalid/legacy-$id.jpg',
                author,
                'image',
                rating,
                640,
                480,
                jsonEncode(tags),
                1797000000 + id,
              ],
            );

        seed(1, 'legacy-unknown', tags: ['adult']);
        seed(2, 'legacy-confirmed', tags: ['R-18']);
        seed(3, 'legacy-conflicting', tags: ['R-18', 'R18G']);
        seed(4, 'legacy-sensitive', rating: 'sensitive', tags: ['R-15']);
        seed(5, 'legacy-other-source',
            source: 'bluesky',
            pageUrl: 'https://fixture.invalid/not-pixiv',
            tags: ['R-18']);
        raw.execute('INSERT INTO collection_items VALUES (10, 1, 1797000000)');
      },
    ),
  );
  return SavedRepository(database: db, filesDirectory: files);
}

Future<void> _save(
    SavedRepository repository, String author, int restriction) async {
  final outcome = await repository.save(
    item: parsePixivIllustMap({
      'id': author,
      'url': 'https://fixture.invalid/$author.jpg',
      'userName': author,
      'xRestrict': restriction,
      if (restriction == 0) 'sl': 6,
    })!,
    bytes: Uint8List.fromList(utf8.encode('fixture $author')),
  );
  expect(outcome, SaveOutcome.saved);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  test('v2 to v3 keeps rows, media and collections; durable proof round-trips',
      () async {
    final dir = await Directory.systemTemp.createTemp('hako-r18-migration.');
    addTearDown(() => dir.delete(recursive: true));
    final repository = _repository(dir);

    final oldRows = await repository.database.watchActive().first;
    final old = oldRows.singleWhere((item) => item.id == 1);
    expect(oldRows, hasLength(5));
    expect(oldRows.map((item) => item.isR18Confirmed), everyElement(isNull));
    expect(old.rating, 'adult');
    expect(old.tags, '["adult"]');
    expect(old.mediaUrl, 'https://fixture.invalid/legacy-1.jpg');
    expect(File(repository.filePathOf(old)).readAsStringSync(),
        'old fixture bytes');
    expect(
        (await repository.database.watchActive(collectionId: 10).first).single,
        old);

    await _save(repository, 'new-confirmed', 1);
    await _save(repository, 'new-unconfirmed', 0);
    await repository.database.close();

    final newRepository = SavedRepository(
      database: SavedDatabase(NativeDatabase(File('${dir.path}/saved.sqlite'))),
      filesDirectory: repository.filesDirectory,
    );
    addTearDown(newRepository.database.close);
    final rows = await newRepository.database.watchActive().first;
    Iterable<String> visible(NsfwFilter mode) => rows
        .where((item) => matchesSavedRating(item, mode))
        .map((item) => item.authorName);

    expect(rows, hasLength(7));
    expect(visible(NsfwFilter.sfwOnly), ['legacy-sensitive']);
    expect(visible(NsfwFilter.includeNsfw), hasLength(7));
    expect(visible(NsfwFilter.nsfwOnly),
        unorderedEquals(['legacy-confirmed', 'new-confirmed']));
    expect(
        rows
            .singleWhere((item) => item.authorName == 'new-confirmed')
            .isR18Confirmed,
        isTrue);
    final restricted =
        rows.singleWhere((item) => item.authorName == 'new-unconfirmed');
    expect(restricted.isR18Confirmed, isFalse);
    expect(restricted.rating, 'adult');
  });

  for (final localSearch in [false, true]) {
    final view = localSearch ? 'Search (local)' : 'Saved';
    testWidgets('$view toolbar keeps only confirmed R-18 after two taps',
        (tester) async {
      final local = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('hako-r18-widget.');
        final repository = _repository(dir);
        await _save(repository, 'new-confirmed', 1);
        return (repository, dir);
      });
      final (repository, dir) = local!;
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: localSearch
            ? SearchPage(repository: repository)
            : SavedPage(repository: repository),
      ));
      await _settle(tester);
      if (localSearch) {
        await tester.tap(find.text('收藏库'));
        await _settle(tester);
      }
      expect(find.text('legacy-sensitive'), findsOneWidget);
      expect(find.text('legacy-unknown'), findsNothing);
      expect(find.text('new-confirmed'), findsNothing);

      await tester.tap(find.byTooltip('NSFW：已隐藏（点击显示）'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('NSFW：显示全部（点击仅看 NSFW）'));
      await tester.pumpAndSettle();

      expect(find.text('legacy-confirmed'), findsOneWidget);
      expect(find.text('new-confirmed'), findsOneWidget);
      expect(find.text('legacy-sensitive'), findsNothing);
      expect(find.text('legacy-unknown'), findsNothing);
      expect(find.text('legacy-conflicting'), findsNothing);
      expect(find.text('legacy-other-source'), findsNothing);
      expect(tester.takeException(), isNull);
      // Drift's stream-disposal timers use the test zone; pump them while
      // closing instead of awaiting teardown entirely in the real-time zone.
      await tester.pumpWidget(const SizedBox.shrink());
      var closed = false;
      final close = repository.database.close().then((_) => closed = true);
      await _settle(tester);
      expect(closed, isTrue);
      await close;
      await tester.runAsync(() => dir.delete(recursive: true));
    });
  }
}
