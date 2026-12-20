import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/feed_source.dart';
import 'package:hako/features/discover/data/plugins/contracts/source_contract.dart';
import 'package:hako/features/discover/feed_controller.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/discover/source_request_queue.dart';
import 'package:hako/features/discover/sources_store.dart';

void main() {
  test('native key, grouping and default capabilities stay unchanged', () {
    const prefs = SourcesPreferences(
      enableHanime: true,
      enableDanbooru: true,
      customSources: [
        CustomSourceConfig(
          id: 'id-42',
          name: 'Gallery',
          type: CustomSourceType.danbooru,
          host: 'danbooru.donmai.us',
        ),
      ],
    );
    final sources = prefs.buildSources();
    addTearDown(() {
      for (final source in sources) {
        source.dispose();
      }
    });
    expect(sources.map((source) => source.key), [
      SourceId.hanime.name,
      SourceId.danbooru.name,
      'custom:id-42',
    ]);
    final descriptor = SourceRegistry.describe(sources.last);
    expect(descriptor.channelKey('test', 'latest'), 'custom:id-42');
    expect(descriptor.siteKey, sources[1].requestSiteKey);
    expect(descriptor.channels.single.features,
        contains(SourcePluginFeature.search));
  });

  test('identity is distinct from channel and version', () {
    SourceDescriptor descriptor(String host, String version) =>
        SourceDescriptor(
          pluginId: 'org.example.site',
          version: version,
          protocol: SourcePluginProtocol.json,
          siteKey: host,
          requestHosts: [host],
          channels: [
            SourceChannel('latest', [SourcePluginFeature.browse])
          ],
        );
    final a = descriptor('gallery.example', '1.0.0');
    final b = descriptor('gallery.example', '1.0.1');
    expect(a.channelKey('one', 'latest'), isNot(a.channelKey('two', 'latest')));
    expect(a.workId('item:42'), b.workId('item:42'));
    expect(a.workId('item:42'),
        isNot(descriptor('other.example', '1.0.0').workId('item:42')));
    expect(() => a.requestHosts.add('other.example'), throwsUnsupportedError);
  });

  test('Discover and Search share site and global limits; queued work cancels',
      () async {
    final queue = SourceRequestQueue(globalLimit: 4, siteLimit: 2);
    final requests = <String>[];
    final a = _PausedSource('a', 'same', requests);
    final b = _PausedSource('b', 'same', requests);
    final c = _PausedSource('c', 'same', requests);
    final d = _PausedSource('d', 'other1', requests);
    final e = _PausedSource('e', 'other2', requests);
    final f = _PausedSource('f', 'other3', requests);
    final discover = FeedController(sources: [a, b], requestQueue: queue);
    final search = FeedController(sources: [c, d, e, f], requestQueue: queue);
    final p = discover.refresh();
    final q = search.refresh();
    expect(requests, ['a', 'b', 'd', 'e']);
    search.dispose();
    await q;
    a.finish();
    b.finish();
    await p;
    await Future<void>.delayed(Duration.zero);
    expect(requests, ['a', 'b', 'd', 'e']);
    expect([d.closed, e.closed], everyElement(isTrue));
    discover.dispose();
  });
}

final class _PausedSource extends FeedSource {
  _PausedSource(this.key, this.requestSiteKey, this.calls);
  final List<String> calls;
  final _active = Completer<FeedPage>();
  bool closed = false;
  @override
  final String key;
  @override
  final String requestSiteKey;
  @override
  SourceId get id => SourceId.custom;
  @override
  Future<FeedPage> fetchPage({String? cursor}) {
    calls.add(key);
    return _active.future;
  }

  void finish() {
    if (!_active.isCompleted) _active.complete(const FeedPage(items: []));
  }

  @override
  void dispose() {
    closed = true;
    finish();
  }
}
