import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/pixiv_http_bridge.dart';
import 'package:hako/features/discover/data/pixiv_original_resolver.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/original_request_queue.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

FeedItem _pixiv(int id) => FeedItem(
      id: 'pixiv:$id',
      source: SourceId.custom,
      kind: MediaKind.image,
      rating: ContentRating.general,
      mediaUrl: 'https://i.pximg.net/img-master/fixture/$id.jpg',
      pageUrl: 'https://www.pixiv.net/artworks/$id',
      authorName: 'Synthetic',
      tags: const ['landscape'],
      publishedAt: DateTime.utc(2026),
    );

void main() {
  test('reserved slot, nested focus, stale disposal and background resumption',
      () async {
    final queue = OriginalRequestQueue(maxWaiting: 4);
    final started = <String>[];
    final blockers = List.generate(3, (_) => Completer<String>());
    final existing = List.generate(
      3,
      (i) => queue.schedule(() {
        started.add('stalled $i');
        return blockers[i].future;
      }, foreground: () => false, needed: () => true, dropped: () => 'stale'),
    );
    var obsoleteVisible = true;
    final obsolete = queue.schedule(() async {
      started.add('obsolete');
      return 'unexpected';
    },
        foreground: () => false,
        needed: () => obsoleteVisible,
        dropped: () => 'stale');
    final queuedGrid = queue.schedule(() async {
      started.add('queued grid');
      return 'grid';
    }, foreground: () => false, needed: () => true, dropped: () => 'stale');

    final detail = OriginalImageFocus();
    final fullscreen = OriginalImageFocus();
    addTearDown(detail.close);
    addTearDown(fullscreen.close);
    expect(
        await queue.schedule(() async {
          started.add('current original');
          return 'foreground';
        }, foreground: () => true, needed: () => true, dropped: () => 'stale'),
        'foreground');
    expect(
        started, ['stalled 0', 'stalled 1', 'stalled 2', 'current original']);
    blockers[0].complete('first');
    expect(await existing[0], 'first');
    detail.close();
    expect(started, hasLength(4), reason: 'fullscreen still holds focus');

    obsoleteVisible = false;
    fullscreen.close();
    expect(await obsolete, 'stale');
    expect(await queuedGrid, 'grid');
    expect(started.last, 'queued grid');
    expect(started, isNot(contains('obsolete')));
    blockers[1].complete('second');
    blockers[2].complete('third');
    await Future.wait(existing);
  });

  test('same Pixiv request is promoted and shared with a saturated grid',
      () async {
    final calls = <int>[];
    final blockers = List.generate(3, (_) => Completer<void>());
    final client = MockClient((request) async {
      final id = int.parse(request.url.pathSegments[2]);
      calls.add(id);
      if (id <= 3) await blockers[id - 1].future;
      return http.Response(
          jsonEncode({
            'body': [
              {
                'urls': {
                  'original': 'https://i.pximg.net/img-original/fixture/$id.png'
                }
              }
            ],
          }),
          200);
    });
    final resolver =
        PixivOriginalResolver(bridge: PixivHttpBridge(client: client));
    addTearDown(resolver.dispose);
    Future<String?> lookup(int id, {bool foreground = false}) =>
        resolver.resolve(_pixiv(id),
            cookie: 'synthetic=1',
            stillNeeded: () => true,
            foreground: foreground);
    final existing = [lookup(1), lookup(2), lookup(3)];
    final firstQueued = lookup(4);
    final matchingGrid = lookup(5);
    await Future<void>.delayed(Duration.zero);
    expect(calls, [1, 2, 3]);
    final focus = OriginalImageFocus();
    addTearDown(focus.close);
    final opened = lookup(5, foreground: true);
    expect(await opened, endsWith('/5.png'));
    expect(await matchingGrid, await opened);
    expect(calls, [1, 2, 3, 5]);
    blockers.first.complete();
    await existing.first;
    expect(calls, [1, 2, 3, 5]);
    focus.close();
    expect(await firstQueued, endsWith('/4.png'));
    expect(calls, [1, 2, 3, 5, 4]);

    blockers[1].complete();
    blockers[2].complete();
    await Future.wait(existing);
  });
}
