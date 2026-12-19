import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/data/hanime_feed_cache.dart';
import 'package:hako/features/discover/data/hanime_parser.dart';
import 'package:hako/features/discover/feed_channel_card.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/shared/title_display_preference.dart';

FeedItem _work(String extra) => parseHanimeDetail('''
<html><head><title>Page title - hanime1.me</title></head><body>
<h1>Original</h1><div id="video-artist-name">作者名</div>
<div class="video-tags-wrapper">
<div class="single-video-tag"><a href="/search?tags[]=animation">animation</a></div>
<div class="single-video-tag"><a href="/search?tags[]=music">music</a></div>
</div>
<div class="video-description-panel"><a href="/search?genre=2D動畫">2D動畫</a></div>
$extra</body></html>''', '123')!.item;

void main() {
  test('仅清理本站明确署名和尾缀，保留字幕、集数、不确定的版本与原文', () {
    for (final entry in {
      '［作者名］作品名称 - hanime1.me': '作品名称',
      '[作者名] 作品名称 第02集': '作品名称 第02集',
      '［作者名］作品名称 ～特别篇～': '作品名称 ～特别篇～',
      '[OVA] 作品名称 [中文字幕]': '[OVA] 作品名称 [中文字幕]',
      '[Unknown] 作品名称 [HD]': '[Unknown] 作品名称 [HD]',
      '作品名称 Episode 03': '作品名称 Episode 03',
      '作品名称 / Version B': '作品名称 / Version B',
      '[作者名]': '[作者名]',
    }.entries) {
      expect(
          formatWorkTitle(
              title: entry.key, source: SourceId.hanime, authorName: '作者名'),
          entry.value);
      expect(
          formatWorkTitle(
              title: entry.key,
              source: SourceId.bluesky,
              authorName: '作者名',
              template: TitleDisplayTemplate.authorPrefix),
          entry.key);
    }
  });

  test('中文字段、纯日期、时长和简介在分级合并与缓存重开后保持一致', () async {
    final item = _work('''
      <h1 lang="zh-Hant">［作者名］作品 第02集 [中文字幕]</h1>
      <div class="video-description-text">作品简介</div>
      <script type="application/ld+json">{"@type":"VideoObject","duration":"PT1H5S","uploadDate":"2026-12-15"}</script>''');
    final merged = _work('').mergeSourceDuplicate(item);
    final dir = await Directory.systemTemp.createTemp('hako_meta');
    addTearDown(() => dir.delete(recursive: true));
    HanimeFeedCache open() => HanimeFeedCache(
        resolveFile: () async => File('${dir.path}/cache.json'));
    final cache = open();
    await cache.load();
    await cache.write(merged);
    final next = open();
    await next.load();
    for (final value in [item, merged, next.read(item.id)!]) {
      expect(formatFeedItemTitle(value), '作品 第02集 [中文字幕]');
      expect(
          formatFeedItemTitle(value,
              template: TitleDisplayTemplate.rawOriginal),
          'Original');
      expect(value.description, '作品简介');
      expect(feedMediaCardData(value, revealed: false).metaRight, '1:00:05');
      expect(formatVerifiedPublishedDate(value), '2026-12-15');
    }
  });

  test('简介、编辑时间、推荐卡片及非视频结构化数据均不作为发布日期或时长', () {
    final item = _work('''
      <div class="video-description-panel"><p>纪念 2001-04-10</p></div>
      <time itemprop="dateModified" datetime="2026-02-01"></time>
      <div class="horizontal-card"><span itemprop="uploadDate">2023-12-30</span></div>
      <script type="application/ld+json">{"@type":"Article","duration":"PT1H","datePublished":"2025-02-25"}</script>''');
    expect(formatVerifiedPublishedDate(item), isNull);
    expect(item.durationSeconds, isNull);
    final card = parseHanimeCards(
            '''<div class="content-padding-new"><div class="horizontal-card">
      <a href="/watch?v=123" class="title">Episode 12:30</a>
      <div class="subtitle">更新 2020-04-20</div>
      <span class="duration">03:41</span></div></div>''', 1)
        .cards
        .single;
    expect(card.durationSeconds, 221);
    expect(card.hasVerifiedPublishedAt, isFalse);
  });

  test('异常时间、单位和非正时长不展示', () {
    for (final text in [
      '2026-02-30',
      '2026-02-13T26:00:00Z',
      '2026-02-13T12:00:00+27:00',
      '0'
    ]) {
      expect(parseFlexiblePublishedDate(text).date, isNull);
    }
    expect(parseFlexiblePublishedDate('Tue Dec 15 01:02:03 +0800 2026').date,
        DateTime.utc(2026, 12, 14, 17, 2, 3));
    for (final raw in [
      0,
      -2,
      1e35,
      '99:60',
      '01:61:00',
      '12ms',
      'PT9999999999999H'
    ]) {
      expect(parseDurationSecondsText(raw), isNull, reason: '$raw');
    }
    expect(formatMediaDuration(3599), '59:59');
    expect(formatMediaDuration(3600), '1:00:00');
  });
}
