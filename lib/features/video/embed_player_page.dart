import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show InAppWebView, InAppWebViewSettings, URLRequest, WebUri;
import 'package:material_ui/material_ui.dart';

import 'video_link.dart';

/// 官方嵌入播放器：在内置 WebView 里加载 YouTube、Bilibili、niconico 自己的嵌入地址。
///
/// 只负责显示，不读取、不下载视频地址，也没有保存入口。
class EmbedPlayerPage extends StatelessWidget {
  const EmbedPlayerPage({super.key, required this.embed});

  final VideoEmbed embed;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(embed.site.label)),
      body: InAppWebView(
        initialUrlRequest: URLRequest(
          url: WebUri(embed.embedUrl.toString()),
          headers: embed.headers,
        ),
        // iOS 默认会把视频弹成全屏，这里让它在页面里播放。
        initialSettings: InAppWebViewSettings(allowsInlineMediaPlayback: true),
      ),
    );
  }
}
