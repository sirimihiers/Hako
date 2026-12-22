import 'package:flutter_test/flutter_test.dart';

import 'package:hako/features/video/video_link.dart';

void main() {
  VideoEmbed? embedOf(String url) => videoEmbedFor(Uri.parse(url));

  group('YouTube', () {
    test('各种视频链接都换成官方嵌入地址，并带上 Referer', () {
      const expected = 'https://www.youtube.com/embed/AbCdEfGh123';
      for (final url in [
        'https://www.youtube.com/watch?v=AbCdEfGh123',
        'https://youtube.com/watch?v=AbCdEfGh123&t=30s',
        'https://m.youtube.com/watch?v=AbCdEfGh123',
        'https://youtu.be/AbCdEfGh123',
        'https://youtu.be/AbCdEfGh123?si=xyz',
        'https://www.youtube.com/shorts/AbCdEfGh123',
        'https://www.youtube.com/live/AbCdEfGh123',
        'https://www.youtube.com/embed/AbCdEfGh123',
      ]) {
        final embed = embedOf(url);
        expect(embed, isNotNull, reason: url);
        expect(embed!.site, VideoSite.youtube, reason: url);
        expect(embed.embedUrl.toString(), expected, reason: url);
        expect(embed.headers, {'Referer': youtubeEmbedReferer}, reason: url);
      }
    });

    test('Referer 是小写 bundle id 加 https', () {
      expect(youtubeEmbedReferer, 'https://dev.hako.app');
    });

    test('不是视频页，或视频 id 格式不对时不识别', () {
      for (final url in [
        'https://www.youtube.com/',
        'https://www.youtube.com/watch',
        'https://www.youtube.com/watch?v=short',
        'https://www.youtube.com/watch?v=has space1',
        'https://www.youtube.com/@someone',
        'https://www.youtube.com/playlist?list=PL12345678901',
        'https://youtu.be/',
        'https://www.youtube.com/shorts/AbCdEfGh123/extra',
      ]) {
        expect(embedOf(url), isNull, reason: url);
      }
    });
  });

  group('Bilibili', () {
    test('BV 号换成官方播放器，默认第 1 个分 P', () {
      final embed = embedOf('https://www.bilibili.com/video/BV1xx411c7mD');
      expect(embed!.site, VideoSite.bilibili);
      expect(
        embed.embedUrl.toString(),
        'https://player.bilibili.com/player.html?bvid=BV1xx411c7mD&p=1',
      );
      expect(embed.headers, isEmpty);
    });

    test('分 P 和 av 号', () {
      expect(
        embedOf('https://www.bilibili.com/video/BV1xx411c7mD/?p=3')!
            .embedUrl
            .toString(),
        'https://player.bilibili.com/player.html?bvid=BV1xx411c7mD&p=3',
      );
      expect(
        embedOf('https://m.bilibili.com/video/av170001')!.embedUrl.toString(),
        'https://player.bilibili.com/player.html?aid=170001&p=1',
      );
      // 分 P 不是正整数时按第 1 个处理。
      expect(
        embedOf('https://www.bilibili.com/video/BV1xx411c7mD?p=0')!
            .embedUrl
            .queryParameters['p'],
        '1',
      );
    });

    test('不是视频页时不识别', () {
      for (final url in [
        'https://www.bilibili.com/',
        'https://space.bilibili.com/123',
        'https://www.bilibili.com/video/BVshort',
        'https://www.bilibili.com/bangumi/play/ep1',
        // 短链接要联网才能还原，不处理。
        'https://b23.tv/abc123',
      ]) {
        expect(embedOf(url), isNull, reason: url);
      }
    });
  });

  group('niconico', () {
    test('sm、nm、so 和纯数字的视频 id', () {
      for (final id in ['sm9', 'nm12345', 'so98765', '1173108780']) {
        final embed = embedOf('https://www.nicovideo.jp/watch/$id');
        expect(embed!.site, VideoSite.niconico, reason: id);
        expect(
          embed.embedUrl.toString(),
          'https://embed.nicovideo.jp/watch/$id',
          reason: id,
        );
        expect(embed.headers, isEmpty);
      }
    });

    test('短链接和手机版', () {
      expect(
        embedOf('https://nico.ms/sm9')!.embedUrl.toString(),
        'https://embed.nicovideo.jp/watch/sm9',
      );
      expect(
        embedOf('https://sp.nicovideo.jp/watch/sm9?ref=x')!
            .embedUrl
            .toString(),
        'https://embed.nicovideo.jp/watch/sm9',
      );
    });

    test('直播、用户页和格式不对的 id 不识别', () {
      for (final url in [
        'https://www.nicovideo.jp/',
        'https://live.nicovideo.jp/watch/lv123456',
        'https://www.nicovideo.jp/user/123',
        'https://www.nicovideo.jp/watch/abc',
        'https://www.nicovideo.jp/watch/sm9/extra',
      ]) {
        expect(embedOf(url), isNull, reason: url);
      }
    });
  });

  test('别的网站即使路径像视频页也不识别', () {
    for (final url in [
      'https://www.example.test/watch?v=AbCdEfGh123',
      'https://youtube.com.example.test/watch?v=AbCdEfGh123',
      'https://notyoutu.be/AbCdEfGh123',
    ]) {
      expect(embedOf(url), isNull, reason: url);
    }
  });

  group('isStreamingOnlySite', () {
    test('三个站的页面、子域名和短链接都算', () {
      for (final url in [
        'https://www.youtube.com/',
        'https://music.youtube.com/watch?v=x',
        'https://youtu.be/x',
        'https://www.bilibili.com/video/BV1xx411c7mD',
        'https://space.bilibili.com/1',
        'https://b23.tv/x',
        'https://www.nicovideo.jp/watch/sm9',
        'https://live.nicovideo.jp/watch/lv1',
        'https://nico.ms/sm9',
        'https://WWW.YouTube.com/',
      ]) {
        expect(isStreamingOnlySite(Uri.parse(url)), isTrue, reason: url);
      }
    });

    test('名字相近的别的站不算', () {
      for (final url in [
        'https://www.pixiv.net/',
        'https://example.test/youtube.com',
        'https://notyoutube.com/',
        'https://youtube.com.example.test/',
        'https://fakebilibili.com/',
      ]) {
        expect(isStreamingOnlySite(Uri.parse(url)), isFalse, reason: url);
      }
    });

    test('带 DNS 末尾点的主域、子域和短链同样命中禁存判断与官方嵌入', () {
      for (final url in [
        'https://youtube.com./watch?v=AbCdEfGh123',
        'https://www.youtube.com./watch?v=AbCdEfGh123',
        'https://youtu.be./AbCdEfGh123',
        'https://www.bilibili.com./video/BV1xx411c7mD',
        'https://b23.tv./abc123',
        'https://www.nicovideo.jp./watch/sm9',
        'https://nico.ms./sm9',
        'https://hanime1.me./watch?v=1',
        'https://hanime1.me../watch?v=1',
      ]) {
        expect(isStreamingOnlySite(Uri.parse(url)), isTrue, reason: url);
      }
      expect(
        embedOf('https://www.youtube.com./watch?v=AbCdEfGh123')
            ?.embedUrl
            .toString(),
        'https://www.youtube.com/embed/AbCdEfGh123',
      );
      expect(
        embedOf('https://youtu.be./AbCdEfGh123')?.embedUrl.toString(),
        'https://www.youtube.com/embed/AbCdEfGh123',
      );
      expect(
        embedOf('https://www.bilibili.com./video/BV1xx411c7mD')
            ?.embedUrl
            .toString(),
        'https://player.bilibili.com/player.html?bvid=BV1xx411c7mD&p=1',
      );
      expect(
        embedOf('https://nico.ms./sm9')?.embedUrl.toString(),
        'https://embed.nicovideo.jp/watch/sm9',
      );
    });
  });
}
