import 'package:flutter_test/flutter_test.dart';
import 'package:hako/features/discover/model/feed_item.dart';
import 'package:hako/features/saved/data/saved_source_label.dart';

String _label(String? url, [Map<String, String> names = const {}]) =>
    resolveSavedSourceLabel(
      source: SourceId.custom,
      pageUrl: url,
      customSourceNames: names,
    );

void main() {
  test('非自定义来源只看枚举，不受链接或用户取名影响', () {
    for (final source in SourceId.values.where((id) => id != SourceId.custom)) {
      expect(
        resolveSavedSourceLabel(
          source: source,
          pageUrl: 'https://www.pixiv.net/artworks/4',
          customSourceNames: const {'www.pixiv.net': '其他'},
        ),
        source.label,
      );
    }
  });

  test('认可的作品页主机优先，历史和原文件的查询参数不显示', () {
    const examples = {
      'https://pixiv.net/artworks/7': 'Pixiv',
      'https://www.PIXIV.net:443/en/artworks/42': 'Pixiv',
      'https://x.com/user/status/98': 'X',
      'https://www.twitter.com/user/status/98': 'X',
      'https://mobile.twitter.com/user/status/98': 'X',
      'https://yande.re/post/show/11': 'Yande.re',
      'http://www.konachan.net/post/show/2': 'Konachan',
      'https://konachan.com/post/show/4': 'Konachan',
      'https://safebooru.org/index.php?page=post&s=view&id=9': 'Safebooru',
    };
    for (final example in examples.entries) {
      final host = Uri.parse(example.key).host;
      expect(_label(example.key, {host: '自取名'}), example.value);
    }
  });

  test('重命名即时生效；仅配置的完整主机和端口匹配', () {
    const page = 'https://Art.Example.org/post/11?token=discard#part';
    expect(_label(page, {'art.example.org': '  旧名 '}), '旧名');
    expect(_label(page, {'ART.example.org': '新名'}), '新名');
    expect(_label(page, {'art.example.org': ' '}), 'art.example.org');
    expect(_label(page, {'example.org': '父域'}), 'art.example.org');
    expect(_label('https://art.example.org:8443/1', {'art.example.org': '主站'}),
        'art.example.org:8443');
    expect(
        _label(
            'https://art.example.org:8443/1', {'art.example.org:8443': '站点 B'}),
        '站点 B');
  });

  test('不把相似域名、未列明的子域名和路径当作内置来源', () {
    for (final host in [
      'evilpixiv.net',
      'pixiv.net.example.org',
      'unknown.pixiv.net',
      'notx.com',
      'x.com.evil.org',
      'twitter.com.example.org',
      'evilkonachan.com',
      'safebooru.org.example.org',
      'yande.re.example.org',
    ]) {
      expect(_label('https://$host/https://pixiv.net/artworks/5'), host);
    }
  });

  test('超长数字端口不能令来源显示抛异常或误认成内置主机', () {
    final port = '9' * 512;
    expect(_label('https://pixiv.net:$port/artworks/7'), SourceId.custom.label);
    expect(_label('https://pixiv.net:0/artworks/7'), SourceId.custom.label);
  });

  test('备份清空链接、缺主机、协议或凭据异常都退回自定义', () {
    for (final value in [
      null,
      '',
      ' ',
      'file:///pixiv.net',
      '//pixiv.net/artworks/7',
      'https:///artworks/7',
      'https://pixiv.net@other.org/a',
      'https://user:pwd@pixiv.net/a',
      'https://@pixiv.net/a',
      'https://%70ixiv.net/artworks/7',
      'https://pixiv.net:65536/artworks/7',
      'https://not..valid/a',
      'https://127.0.0.1/a',
    ]) {
      expect(_label(value), SourceId.custom.label, reason: value);
    }
  });
}
