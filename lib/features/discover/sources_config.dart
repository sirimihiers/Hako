import 'package:http/http.dart' as http;

import 'data/bluesky_source.dart';
import 'data/deviantart_source.dart';
import 'data/feed_source.dart';

/// 发现页使用的来源。想增删来源就改这里。
///
/// Bluesky：填入你想关注的二次元画师的 handle，例如 `artist.bsky.social`。
/// 当前列表为空，因此默认不启用该来源；保留适配器代码供用户自行配置。
const blueskyArtistHandles = <String>[];

/// DeviantArt：每个标签一个来源，例如 `anime`。目前是空的，所以这个来源不启用。
/// 启用前需要配置凭据，见 deviantart_source.dart 的说明，凭据不写在这里。
const deviantArtTags = <String>[];

/// 根据上面的配置生成来源。没有配置的来源不加入，默认列表为空。
List<FeedSource> buildFeedSources({http.Client? client}) => [
      if (blueskyArtistHandles.isNotEmpty)
        BlueskyFeedSource(handles: blueskyArtistHandles, client: client),
      for (final tag in deviantArtTags)
        DeviantArtFeedSource(tag: tag, client: client),
    ];
