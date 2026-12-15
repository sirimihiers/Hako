import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/data/hanime_source.dart';
import 'package:hako/features/discover/model/feed_item.dart';

// 在允许访问的环境显式运行：flutter test tool/hanime_live_smoke_test.dart
void main() {
  test('Hanime1 公开目录和详情可解析', () async {
    final page = await HanimeFeedSource().fetchPage();
    expect(page.items.isNotEmpty, isTrue, reason: '首批无符合内容规则的作品。');
    expect(
      page.items.every((item) =>
          item.source == SourceId.hanime &&
          item.rating == ContentRating.adult &&
          item.mediaUrl.isEmpty &&
          eligibleHanimeTags(item.tags)),
      isTrue,
      reason: '列表结果未满足成人内容保护或延迟解析条件。',
    );
    final detail = await resolveHanimeVideo(page.items.first);
    expect(detail != null, isTrue, reason: '重读首个合规详情失败。');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
