import 'package:flutter_test/flutter_test.dart';

import 'package:hako/features/video/hls_playlist.dart';
import 'package:hako/features/video/video_download_exception.dart';

final _base =
    Uri.parse('https://video.example.test/watch/did/cid/playlist.m3u8');

/// 和 Bluesky 真实的主播放列表同样的形状：两档画质，带宽后面还跟着 AVERAGE-BANDWIDTH。
const _master = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:PROGRAM-ID=0,BANDWIDTH=861040,AVERAGE-BANDWIDTH=779125,CODECS="avc1.4d401e",RESOLUTION=360x540
360p/video.m3u8?session_id=abc
#EXT-X-STREAM-INF:PROGRAM-ID=0,BANDWIDTH=2960122,AVERAGE-BANDWIDTH=2725283,CODECS="avc1.4d401f",RESOLUTION=720x1080
720p/video.m3u8?session_id=abc
''';

/// 和 Bluesky 真实的媒体播放列表同样的形状：点播，普通 ts 分片，地址带查询参数。
const _media = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-PLAYLIST-TYPE:VOD
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-TARGETDURATION:6
#EXTINF:6.000,
video0.ts?session_id=abc&dur=6.000000
#EXTINF:4.800,
video1.ts?session_id=abc&dur=4.800000
#EXT-X-ENDLIST
''';

void main() {
  void expectUnsupported(String text, String reason) {
    expect(
      () => parseHlsPlaylist(text, _base),
      throwsA(
        isA<VideoDownloadException>()
            .having((e) => e.message, 'message', contains(reason)),
      ),
    );
  }

  group('主播放列表', () {
    test('选带宽最高的一档，相对地址按列表自己的地址补全，查询参数保留', () {
      final playlist = parseHlsPlaylist(_master, _base) as HlsMasterPlaylist;

      expect(playlist.variants, hasLength(2));
      expect(
        playlist.best.url.toString(),
        'https://video.example.test/watch/did/cid/720p/video.m3u8?session_id=abc',
      );
      expect(playlist.best.bandwidth, 2960122);
    });

    test('比较的是 BANDWIDTH，不会被 AVERAGE-BANDWIDTH 干扰', () {
      const text = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=100,AVERAGE-BANDWIDTH=900
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=500,AVERAGE-BANDWIDTH=50
high.m3u8
''';

      final playlist = parseHlsPlaylist(text, _base) as HlsMasterPlaylist;

      expect(playlist.best.url.path, endsWith('/high.m3u8'));
    });

    test('没写带宽的画质记为 0，带宽一样大时取靠前的', () {
      const text = '''
#EXTM3U
#EXT-X-STREAM-INF:RESOLUTION=100x100
a.m3u8
#EXT-X-STREAM-INF:RESOLUTION=200x200
b.m3u8
''';

      final playlist = parseHlsPlaylist(text, _base) as HlsMasterPlaylist;

      expect(playlist.variants.map((v) => v.bandwidth), [0, 0]);
      expect(playlist.best.url.path, endsWith('/a.m3u8'));
    });

    test('音频是单独的轨道时不支持，否则存下来的视频没有声音', () {
      expectUnsupported(
        '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="main",URI="audio.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=100,AUDIO="aud"
video.m3u8
''',
        '单独的轨道',
      );
    });

    test('画质声明后面缺地址是格式错误', () {
      expectUnsupported(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\n#EXT-X-ENDLIST\n',
        '缺少画质的地址',
      );
    });
  });

  group('媒体播放列表', () {
    test('按顺序列出分片，地址相对列表补全，查询参数保留', () {
      final mediaUrl = Uri.parse(
        'https://video.example.test/watch/did/cid/720p/video.m3u8?session_id=abc',
      );

      final playlist = parseHlsPlaylist(_media, mediaUrl) as HlsMediaPlaylist;

      expect(playlist.segments.map((u) => u.toString()), [
        'https://video.example.test/watch/did/cid/720p/video0.ts?session_id=abc&dur=6.000000',
        'https://video.example.test/watch/did/cid/720p/video1.ts?session_id=abc&dur=4.800000',
      ]);
    });

    test('绝对地址的分片原样保留', () {
      const text = '''
#EXTM3U
#EXTINF:2.0,
https://cdn.example.test/a.ts
#EXT-X-ENDLIST
''';

      final playlist = parseHlsPlaylist(text, _base) as HlsMediaPlaylist;

      expect(
          playlist.segments.single.toString(), 'https://cdn.example.test/a.ts');
    });

    test('允许 METHOD=NONE 的 KEY 声明和换行符是 CRLF 的列表', () {
      final text =
          '#EXTM3U\r\n#EXT-X-KEY:METHOD=NONE\r\n#EXTINF:2.0,\r\na.ts\r\n'
          '#EXT-X-ENDLIST\r\n';

      final playlist = parseHlsPlaylist(text, _base) as HlsMediaPlaylist;

      expect(playlist.segments.single.path, endsWith('/a.ts'));
    });

    test('加密的视频不支持', () {
      expectUnsupported(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXTINF:2.0,\na.ts\n#EXT-X-ENDLIST\n',
        '加密',
      );
    });

    test('分段 mp4（带初始化段）不支持', () {
      expectUnsupported(
        '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:2.0,\na.m4s\n#EXT-X-ENDLIST\n',
        '分段 mp4',
      );
    });

    test('按字节范围切分的分片不支持', () {
      expectUnsupported(
        '#EXTM3U\n#EXTINF:2.0,\n#EXT-X-BYTERANGE:100@0\na.ts\n#EXT-X-ENDLIST\n',
        '字节范围',
      );
    });

    test('没有结束标记的是直播流，不能保存', () {
      expectUnsupported('#EXTM3U\n#EXTINF:2.0,\na.ts\n', '直播');
    });

    test('没有分片的列表是错误', () {
      expectUnsupported('#EXTM3U\n#EXTINF:2.0,\n#EXT-X-ENDLIST\n', '没有视频分片');
    });
  });

  test('不是 HLS 播放列表的内容报错', () {
    expectUnsupported('<html>not a playlist</html>', '不是有效的 HLS');
    expectUnsupported('', '不是有效的 HLS');
    expectUnsupported('#EXTM3U\n#EXT-X-VERSION:3\n', '不是有效的 HLS');
  });
}
