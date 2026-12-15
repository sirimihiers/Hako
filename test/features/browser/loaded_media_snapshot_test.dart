import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/browser/loaded_media_sheet.dart';
import 'package:hako/features/browser/loaded_media_snapshot.dart';
import 'package:material_ui/material_ui.dart';

final _page = Uri.parse('https://blog.example.test/gallery?q=1#slides');

Map<String, String> _entry(String url, String initiator) => {
      'url': url,
      'initiatorType': initiator,
    };

Map<String, Object> _snapshot(List<Object?> entries, [Uri? page]) => {
      'pageUrl': (page ?? _page).toString(),
      'entries': entries,
    };

void main() {
  late LoadedMediaCapture capture;
  late int ticket;
  setUp(() {
    capture = LoadedMediaCapture();
    ticket = capture.startCapture();
  });
  tearDown(() => capture.dispose());

  LoadedMediaSnapshot? parse(Object? payload) =>
      capture.accept(ticket, before: _page, after: _page, payload: payload);

  test('normal loaded media are labeled without path, parameters or fragments',
      () {
    final result = parse(jsonEncode(jsonEncode(_snapshot([
      _entry(
        'https://cdn.example.test/opaque-SIGNED-PATH/photo.JPG?secret=0#frag',
        'img',
      ),
      _entry(
        'https://cdn.example.test/opaque-SIGNED-PATH/photo.JPG?secret=1',
        'img',
      ),
      _entry('https://other.example.test/no-extension?private=1', 'image'),
      _entry('https://assets.example.test/grid.avif', 'css'),
      _entry('https://cdn.example.test/ordinary.mp4?signature=SAMPLE', 'video'),
    ]))))!;
    expect(
      result.entries.map((entry) => (entry.kind, entry.host, entry.extension)),
      [
        (LoadedMediaKind.image, 'cdn.example.test', 'jpg'),
        (LoadedMediaKind.image, 'other.example.test', null),
        (LoadedMediaKind.image, 'assets.example.test', 'avif'),
        (LoadedMediaKind.video, 'cdn.example.test', 'mp4'),
      ],
    );
    expect(() => result.entries.clear(), throwsUnsupportedError);
  });

  test('specialized pages, streaming CDNs, manifests and segments are excluded',
      () {
    for (final uri in [
      'https://www.pixiv.net/',
      'https://accounts.pixiv.net/',
      'https://www.youtube.com./',
      'https://www.bilibili.com/',
      'https://nico.ms/',
      'https://hanime1.me/',
      'https://vdownload.hembed.com/',
      'https://media.googlevideo.com/',
      'data:image/webp,hello',
      'https://name@example.test/',
    ]) {
      expect(
        supportsLoadedMediaSnapshot(Uri.parse(uri)),
        isFalse,
        reason: uri,
      );
      expect(loadedMediaSnapshotScriptFor(Uri.parse(uri)), isNull);
      expect(
        capture.accept(
          ticket,
          before: Uri.parse(uri),
          after: Uri.parse(uri),
          payload: _snapshot([], Uri.parse(uri)),
        ),
        isNull,
      );
    }
    final result = parse(_snapshot([
      _entry('https://www.youtube.com/hidden.jpg', 'img'),
      _entry('https://rr1.googlevideo.com/movie.mp4', 'video'),
      _entry('https://vdownload.hembed.com/movie.mp4', 'video'),
      _entry('https://i.pximg.net/hidden.jpg', 'img'),
      _entry('blob:https://blog.example.test/video.mp4', 'video'),
      _entry('data:image/png,ignored', 'img'),
      _entry('https://user:password@example.test/hidden.jpg', 'img'),
      _entry('https://@example.test/hidden.jpg', 'img'),
      _entry('https://cdn.example.test/playlist.m3u8', 'video'),
      _entry('https://cdn.example.test/playlist', 'video'),
      _entry('https://cdn.example.test/dash.mpd', 'video'),
      _entry('https://cdn.example.test/seq.m4s', 'video'),
      _entry('https://cdn.example.test/segments/video.mp4', 'video'),
      _entry('https://cdn.example.test/fetched.mp4', 'fetch'),
      _entry('https://cdn.example.test/key', 'xmlhttprequest'),
      _entry('/relative.jpg', 'img'),
      _entry('https://cdn.example.test/safe.webp', 'img'),
    ]))!;
    expect(result.entries.map((entry) => entry.extension), ['webp']);
  });

  test('navigation, history changes, and newer tickets reject stale results',
      () {
    expect(parse(_snapshot([]))!.entries, isEmpty);
    expect(parse(_snapshot([], _page.replace(fragment: 'other'))), isNull);
    expect(
      capture.accept(
        ticket,
        before: _page,
        after: _page.replace(query: 'q=2'),
        payload: _snapshot([]),
      ),
      isNull,
    );
    capture.invalidate();
    expect(parse(_snapshot([])), isNull);
    final next = capture.startCapture();
    expect(parse(_snapshot([])), isNull);
    expect(
      capture.accept(next, before: _page, after: _page, payload: _snapshot([])),
      isNotNull,
    );
    final noSlash = Uri.parse('https://blog.example.test');
    final withSlash = Uri.parse('https://blog.example.test/');
    expect(
      capture.accept(
        next,
        before: noSlash,
        after: withSlash,
        payload: _snapshot([], withSlash),
      ),
      isNotNull,
    );
  });

  test('payload size and inspected records are bounded', () {
    final result = parse(_snapshot([
      null,
      _entry('https://example.test/${'x' * 1024}.png', 'img'),
      for (var i = 0; i < 300; i++)
        _entry('https://cdn.example.test/$i.jpg', 'img'),
      _entry('https://should-not-appear.example.test/late.mp4', 'video'),
    ]))!;
    expect(result.entries, hasLength(198));
    expect(parse('x' * (300 * 1024)), isNull);
    expect(parse(jsonEncode(jsonEncode(jsonEncode(_snapshot([]))))), isNull);
    expect(parse(<String, Object?>{'pageUrl': _page.toString()}), isNull);
  });

  testWidgets('read-only groups hide when navigation invalidates open results',
      (tester) async {
    final snapshot = parse(_snapshot([
      _entry('https://image.example.test/PATH-TOKEN.webp?secret=hello', 'img'),
      _entry('https://video.example.test/PATH-TOKEN.mp4?secret=hello', 'video'),
    ]))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoadedMediaSheet(
            capture: capture,
            ticket: ticket,
            snapshot: snapshot,
          ),
        ),
      ),
    );
    expect(find.text('图片 · 1'), findsOneWidget);
    expect(find.text('视频 · 1'), findsOneWidget);
    expect(find.text('image.example.test'), findsOneWidget);
    expect(find.text('video.example.test'), findsOneWidget);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.textContaining('PATH-TOKEN'), findsNothing);
    expect(find.textContaining('secret=hello'), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(
      tester.widgetList<ListTile>(find.byType(ListTile)).every(
            (row) => row.onTap == null && row.onLongPress == null,
          ),
      isTrue,
    );

    capture.invalidate();
    await tester.pump();
    expect(find.text('网页已变化，请关闭后重新查看。'), findsOneWidget);
    expect(find.text('image.example.test'), findsNothing);
    expect(find.text('video.example.test'), findsNothing);
  });
}
