import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/feed_diagnostic_log.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/settings/feed_diagnostic_export.dart';
import 'package:hako/features/video/playback_diagnostics.dart';

void main() {
  test('HTTP 429 只在明确的媒体响应中记录，导出不含原始异常', () {
    final log = FeedDiagnosticLog.shared..clear();
    addTearDown(log.clear);
    final diagnostics =
        PlaybackDiagnostics(SourceId.hanime, PlaybackStage.frame);
    final issue = diagnostics.failure(Exception('HTTP error 429 private'));
    expect(issue.rateLimited, isTrue);
    expect(issue.denied, isFalse);
    expect(log.entries.single.operation, '播放 · 媒体流');
    expect(log.entries.single.httpStatus, 429);
    final text = formatFeedDiagnosticExport(log.entries);
    expect(text, contains('请求过于频繁'));
    expect(text, isNot(contains('private')));
    final other = PlaybackDiagnostics(SourceId.hanime, PlaybackStage.frame);
    expect(other.failure(Exception('file 429')).rateLimited, isFalse);
  });
}
