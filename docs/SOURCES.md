# Hako 数据源适配、抓图与内容安全规范

本文档定义 Hako 所有在线数据源、内置浏览器抓图、视频嵌入/下载以及内容安全过滤的协议实现与扩展标准。

## 1. 数据源总览矩阵

| 数据源 | 适配器类 | `SourceId` / `FeedSource.key` 规则 | 认证 / 凭据方式 | 媒体能力 | 分页策略 |
| --- | --- | --- | --- | --- | --- |
| **Hanime1（实验性）** | `HanimeFeedSource` | `hanime` / `hanimeBookmarks` | 默认关闭，公开 HTML，不同步会话 | 在线视频、按 ID 保存在线书签 | 页码与页内偏移，每批最多 8 条 |
| **Sakugabooru** | `SakugabooruFeedSource` | `SourceId.sakugabooru` / `sakugabooru` | 免登录 | 图片 + MP4/WebM 视频 | 页码游标（`page=1, 2, ...`） |
| **Danbooru** | `DanbooruFeedSource` | `SourceId.danbooru` / `danbooru` | 免登录（匿名查询最多 2 个 tag） | 图片 + MP4/WebM + Ugoira 视频变体 | 页码游标（`page=1, 2, ...`） |
| **本地来源插件** | `PluginFeedSource` | `SourceId.custom` / `plugin:<插件 ID>:default:<频道>` | 公开 HTTPS，不复用登录态 | 图片原图、直链视频，逐作品检查保存条件 | 由模板或规则指定 |
| **自定义 Booru** | `CustomBooruFeedSource` | `SourceId.custom` / `custom:<config.id>` | 免登录（支持 Moebooru / Danbooru / Gelbooru 三协议） | 图片 + 支持的视频后缀 | Moebooru/Danbooru 用 `page`；Gelbooru 用 `pid`（从 `0` 起） |
| **Pixiv 关注动态** | `PixivFollowLatestFeedSource` | `SourceId.custom` / `pixiv:follow_latest` | 内置网页登录同步 `PHPSESSID` | 插画（`master1200`） | 页码游标（`p=1, 2, ...`） |
| **Pixiv 热门推荐** | `PixivTopFeedSource` | `SourceId.custom` / `pixiv:top` | 内置网页登录同步 `PHPSESSID` | 插画 | 首页一页（无后续游标） |
| **Pixiv 排行榜** | `PixivRankingFeedSource` | `SourceId.custom` / `pixiv:ranking:<mode>:<sfw\|r18>` | 内置网页登录同步 `PHPSESSID` | 插画（今日/本周榜 + 可选 R-18） | 页码游标（`p=1, 2, ...`） |
| **Pixiv 全站标签搜索** | `PixivTagSearchFeedSource` | `SourceId.custom` / `pixiv:tag_search` | 内置网页登录同步 `PHPSESSID` | 插画（含 `tagTranslation`） | 页码游标（`p=1, 2, ...`） |
| **Pixiv 画师动态** | `PixivArtistFeedSource` | `SourceId.custom` / `pixiv:artist:<artist.id>` | 内置网页登录同步 `PHPSESSID` | 插画 | 按批次分页请求 `/ajax/user/<id>/profile/illusts` |
| **X（Twitter）画师** | `XArtistFeedSource` | `SourceId.custom` / `x:artist:<artist.id>` | 优先内置网页 X Cookie（`auth_token` + `ct0`），回退 RSSHub/Nitter 镜像 | 图片 + 视频 | 单页最新动态 |
| **Bluesky** | `BlueskyFeedSource` | `SourceId.bluesky` / `bluesky` | 免登录公开 AppView API | 图片 + HLS 视频 | 聚合仅第一页，单作者按 DID 和 cursor 翻页（`limit=25`） |
| **DeviantArt** | `DeviantArtFeedSource` | `SourceId.deviantArt` / `deviantart:<tag>` | `--dart-define` 注入 OAuth2 Client Credentials | 图片 | `offset` 游标 |
| **内置网页抓图** | `BrowserPage` + `CandidateSaver` | `SourceId.browser` | 复用 WebView 原生会话与 Cookie | 图片 + MP4/WebM/HLS `.m3u8` | 按页扫描保存 |

## 2. 核心抽象与接口契约

### 2.1 `FeedSource` 与 `FeedItem`
- 所有在线列表适配器必须继承 `FeedSource`（`lib/features/discover/data/feed_source.dart`）：
  - `id` 返回所属 `SourceId`；
  - `key` 必须能唯一区分同 `SourceId` 下的多个频道/站点实例（如多 Pixiv 频道、多自定义 Booru、多画师），供 `FeedController` 隔离游标、错误状态与单频道条目；
  - `fetchPage({String? cursor})` 返回 `FeedPage(items, nextCursor)`；
  - 发现页默认流中的 Danbooru、Sakugabooru、自定义 Booru、Booru/页码类本地插件及 Hanime1 非榜单最新流接入 `BooruRefreshPager`：首次加载与超过 3 分钟后从起始页抓最新，窗口内连续刷新自动轮转后续页码（空页或尾页回绕起始页）；若刷新后当前筛选 0 命中且仍有下一页，发现页协调器自动补拉最多 2 页。
  - 缺少必要配置（如无 API 凭据、未同步 Pixiv/X 登录态）时抛出 `FeedSourceException(message, notConfigured: true)`，由界面引导配置而非当网络故障报错。
- 统一条目模型 `FeedItem`（`lib/features/discover/model/feed_item.dart`）：
  - `id` 遵循 `<来源>:<原始唯一标识>` 格式用于去重；
  - 自定义与聚合来源通过 `sourceLabelOverride` 覆写界面显示来源名（如 `Yande.re`、`Pixiv 关注`、`X · @handle`）；
  - `pixivXRestrict` 记录 Pixiv 限制级别（`2` 表示 R-18G）；
  - `pixivPageCount` 仅记录源返回的页数，多图卡片显示「多图」。全屏在现有会话和作品访问检查下按 `/ajax/illust/<id>/pages` 返回顺序翻页，不猜测地址、不预取其余原图；缺页不影响其他页。
  - 发现与在线搜索的图片详情/全屏打开期间，新后台原图下载和 Pixiv 原图地址查询暂缓，当前图可以使用各自保留的一条请求槽；已开始的传输继续，同一原图/地址查询复用，返回列表后恢复。详情已绘制的原图沿用到全屏；若只有预览，则复用预览、继续取得原图。
  - `rating` 严格映射为 `ContentRating.general` / `sensitive` / `adult`。

### 2.2 频道隔离与跨来源标签并集（`FeedController`）
- 同一作品可能同时出现在多个频道（例如 Pixiv 关注动态仅有原文日文标签，而 Pixiv 全站标签搜索附带 `tagTranslation` 译名）。
- `FeedController` 维护全局去重列表 `_allAllowedItems` 的同时，按 `FeedSource.key` 维护独立分桶 `_itemsBySourceKey`，并合并同一 `item.id` 在所有已加载频道中出现过的标签并集 `_tagsByItemId`。
- 发现页与筛选页做本地关键词匹配或重口/猎奇判断时，应使用 `controller.tagsFor(item)` 获取标签并集，避免先到记录缺少译名导致漏检或漏拦截。

### 2.3 来源识别与分组（`lib/features/discover/source_filter.dart`）
- `DiscoverSourceOption` 与 `DiscoverSourceKind` 统一承载发现页、筛选页在线模式与本地已保存记录的来源分组。
- `SourcesPreferences`（`lib/features/discover/sources_store.dart`）提供三套来源构建方法：
  - `buildSources(...)`：发现页默认浏览频道集合；
  - `buildTagSearchSources(...)`：筛选页默认全站标签搜索（已登录 Pixiv 全站搜索 + 已启用 Booru 和 Hanime1）；
  - `buildDiscoverTagSources(...)` / `buildSelectedOnlineSearchSources(...)`：按用户多选频道与标签组合精准请求，按 `FeedSource.key` 去重。

## 3. 各平台适配要点

### 3.1 Pixiv 网络通道与防盗链
- **API 通道（`PixivHttpBridge` / `PixivWebViewSession`）**：
  - 真机上优先通过常驻 `HeadlessInAppWebView` 停留在 `https://www.pixiv.net/` 执行同源 `fetch(url, {credentials: 'include'})`，复用系统代理、真实浏览器 TLS 指纹与完整 Cookie，避免 Dart `HttpClient` 握手被拦截。
  - 若 WebView 未就绪、处于 `FLUTTER_TEST` 或当前平台不支持，则自动回退到 `http.Client`，使用桌面 Chrome UA（`pixivApiUserAgent`，移动端 UA 请求 `ranking.php?format=json` 会返回 HTML）与同步的 Cookie。
- **图片请求头（`lib/shared/media_headers.dart`）**：
  - `networkMediaHeaders` 在图片与媒体下载请求中使用 Hako 客户端 UA。Pixiv 媒体附带 `Referer: https://www.pixiv.net/`，该 Referer 用于 `i.pximg.net` 防盗链校验。
- **会话生命周期**　Pixiv 和 X 的登录数据由系统安全存储保护。清除会话按站处理，应用保存的凭据和内置浏览器的 Cookie 分别清理。网络请求或 Cookie 读取晚于退出完成时，不应重新写回退出前的登录态。详见[本地存储](ARCHITECTURE.md)。
- **内置网页隐私**　缓存、Cookie、网页存储是三个操作，作用于 Hako 的 WebView 数据，不触碰外部浏览器、Hako 收藏和已保存文件。清 Cookie 会同时注销同步到 Hako 的 Pixiv/X；清网页存储不清 Cookie，具体范围由 Android WebStorage / WebKit 数据类型决定（WebKit 选择本地存储、会话存储、IndexedDB、WebSQL）；Windows 只启用已支持的 Cookie 操作，不作逐站或清除全部网站数据的承诺。页面前进/后退与扫描结果不存为浏览历史。空白页设置仅在未指定网址时生效。
- **登录态同步（`applyPixivCookie`）**：
  - 订阅源的登录和重新登录入口直接打开 Pixiv 账号页。返回 Pixiv 主站后，`BrowserPage` 用发现页相同的网络通道验证关注动态接口；仅有 `PHPSESSID` 或收到 HTTP 403 不能视为登录成功。首次验证并同步成功时自动开启关注动态、热门与今日榜。

### 3.2 自定义 Booru 与画师主页解析

- Booru 媒体请求携带 Hako 客户端 UA 与作品页 Referer。有 `file_url` 时，发现页详情、全屏、收藏及导出均请求原图。
- **自定义 Booru（`custom_booru_source.dart`）**：
  - `normalizeCustomSourceHost` 规范化用户输入的域名或完整 URL（支持端口）。
  - 预设列表 `customSourcePresets` 内置 `Yande.re`（Moebooru）、`Konachan`（Moebooru）、`Safebooru`（Gelbooru）。
- **画师主页链接自动识别（`artist_profile_parser.dart`）**：
  - `parseArtistProfileUrl` 可识别 `x.com` / `twitter.com`（过滤 `home`/`explore`/`status` 等非主页路径）、`pixiv.net/users/<id>`（含语言前缀与旧版 `member.php?id=`）、`bsky.app/profile/<handle>`、以及 Danbooru / Moebooru / Gelbooru 作者标签主页链接，转换为 `FollowedArtist`。
- **X 画师动态（`artist_feed_sources.dart`）**：
  - 同步 X Cookie（需同时包含 `auth_token` 与 `ct0`）后直连 `/i/api/1.1/statuses/user_timeline.json`（携带 `x-csrf-token` 与 `OAuth2Session` 头）；失败或未登录时通过 `buildXMirrorFeedUri` 拼接用户配置的 RSSHub / Nitter 镜像拉取 RSS/Atom XML。

### 3.3 内置浏览器抓图与流媒体合规（`lib/features/browser/` & `lib/features/video/`）
- **按页面选择扫描策略**：
  - 命中 Pixiv 作品页（`pixivArtworkId`）且 DOM 已渲染作品图时，执行 `pixivScanFunctionBody` 同源读取 `/ajax/illust/<id>` 与 `/ajax/illust/<id>/pages`，拿到全部多页原图、日英标签与作者名；遇到登录墙返回 `{needsLogin: true}`。
  - Pixiv 首页及列表只列当前文档已渲染的同站作品（优先列当前视口内，最多 16 项）；选中后只在已打开并核对该作品时复用单作品扫描，不批量请求或把列表缩略图作为原图。
  - 其他网页执行通用 `scanPageScript`，采集 `keywords`/`article:tag`/`rel="tag"` 标签、`<img>`/`og:image` 图片与 `<video>`/`<source>`/`og:video`/`.mp4|.webm|.m3u8` 链接。
- **已加载媒体（只读）**：普通网页可从扫描结果或「网页操作」查看当前主文档记录的图片／视频。只显示主机与可识别格式，换页后旧记录失效，不拦截网络、不显示或复制原地址、不从此列表保存。未实际加载的资源可能不在列表里；Pixiv 及仅在线观看来源不走此路径。
- **强制保存门禁（`decideSave` in `save_rules.dart`）**：
  1. 仅在线观看来源（`isStreamingOnlySite`：Hanime1 / YouTube / Bilibili / niconico 及其短链 `youtu.be` / `b23.tv` / `nico.ms`）直接拒绝保存；
  2. 读不到任何标签的页面拒绝保存（无法校验黑名单）；
  3. 标签命中永久黑名单或个人屏蔽词拒绝保存；
  4. 过滤宽和高均小于 `minImageSide`（`200`）的小图标与头像后，无候选媒体则拒绝保存。
- **官方嵌入播放器（`video_link.dart` / `EmbedPlayerPage`）**：
  - YouTube / Bilibili / niconico 链接在浏览器输入或页面加载时交由 `EmbedPlayerPage` 使用官方嵌入 URL 播放（YouTube 嵌入强制带 `Referer: https://dev.hako.app`，否则报 153 错误）。

### 开发者离线适配

每站独立放在 [sources/](../sources/README.md)。普通规则通过 `dart run tool/source_kit.dart create sources/my-site json image` 创建，`test` 复用应用的清单、请求、归一化和详情检查，`pack` 只输出经过回放的规则文件。复杂站点可先编写独立 Dart 解析器，用合成输入检查元数据。Iwara 和 ExHentai 样例仅在开发工具注册，不获得应用会话或媒体访问权限。

### 插件图源与视频源

在来源设置中导入本地 `.hakosource`，每份清单声明一种媒体类型。发现和在线搜索共用同一套检查。只接收公开 HTTPS 站点与清单列出的精确媒体域名。YouTube、Bilibili、niconico 及其短链和 Hanime1 不可作为插件站点或媒体域名。

- **图片**　`media` 为 `["image"]` 时，「收藏图片」将所选原图写入 Hako 的本地收藏库。「下载原图」在手机上写入系统相册，在桌面端写入下载目录。多图可在详情或全屏切换后导出当前页。配置了详情解析的频道先核对作品编号、分级和标签，再从详情提供的图集中选择原图。预览图不能代替原图。单张上限为 24 MiB。
- **视频**　`media` 为 `["video"]` 时，封面预览通过插件句柄直连读取，作品的公开 MP4 或 WebM 直链须与站点给出的文件链接一致。JSON 读取同一条原始记录的 `download_url` 或 `file_url`，Booru 读取 `file_url`，静态 HTML 读取作品内的 `a[download][href]`。例如 JSON 记录可含 `{"id":"42","media":"/clip.mp4","download_url":"/clip.mp4","tags":["sky"],"rating":"g"}`。清单只映射作品字段，不能自行声明下载许可。若另有视频详情规则，详情也须确认同一文件。只有播放地址、临时查询参数、重定向、直播及 HLS 均不走插件下载。在未建立等价网络隔离前，插件视频暂不支持直接在线播放，允许下载的影片可在保存到本地收藏库后离线播放。单条上限为 500 MiB。
- **保存检查**　缺少原始标签或可识别分级、成人分级、命中永久或个人屏蔽规则的插件作品不能保存。文件写入前复查实时授权。普通 JSON 和 HTML 规则无法自行标为全年龄，继续按敏感内容保护。数据库不记录插件图片的内部句柄或临时查询参数。
- **下载管理**　插件视频下载到 Hako 收藏库。暂停和继续依赖当前启用的插件实例。进程重启、插件停用、更新、回退或卸载后，未完成任务需要从作品重新发起。已经保存的本地文件保留。

### 在线标签搜索的排序范围

- 在线标签搜索包含内置 Danbooru、且只输入一个普通正向标签时，工具栏「排序」或筛选面板规格中的「收藏数／赞成票／净评分／最新／最早（站内）」直接向 [Danbooru](https://safebooru.donmai.us/wiki_pages/help%3Acheatsheet) 发送 `order:favcount`、`order:upvotes`、`order:score`、`order:id_desc` 或 `order:id_asc`。每页保持站方顺序；收藏数、赞成票和净评分各自独立，最新／最早按帖子上传 ID。多选来源时，「Danbooru 站内排序」视图只显示 Danbooru 的站方顺序；切回「全部来源」仍能看到其他来源，按已加载结果排序，不将站方分数混排。
- 匿名查询上限两项，排序占一项。多标签与手工排序表达式照常搜索，不删标签、不追加另一条排序。普通在线排序仅作用于已加载结果，不跨站比较收藏或点赞。
- Pixiv 的热门搜索为 [Premium 权益](https://www.pixiv.help/hc/en-us/articles/235583788-What-sorts-of-benefits-are-available-to-pixiv-Premium-members)，当前标签搜索未接入该模式，也未批量请求详情计数。Hanime1 保留已支持的站内排序选项。

### 3.4 Hanime1 公开页面适配（实验性）

- `hanime_source.dart` 对最新上传和搜索使用 `/search`，从结果卡片收集本站作品 ID 与候选展示字段，只有 `/watch` 详情通过内容规则才能展示。404 和 410 略过单条，访问被拒、验证页和异常列表结构报告来源错误。不开后台会话或验证码自动处理。
- 在发现的「浏览范围」或在线搜索的来源筛选中进入 Hanime1 子菜单，可与 Pixiv 等来源同时选中。Hanime1 的设置只作用于该来源，可组合站内日榜、周榜、月榜和「全部／里番／3D 动画／泡面番／Motion Anime／2D 动画／MMD／2.5D」，点「完成」或「应用筛选」后生效。排行沿用站方结果顺序，不按发布日期重排；3D 筛选只请求站内 3DCG 分类，不把 MMD 或 2.5D 当作同一分类。2.5D 单独筛选，只接受详情里同时有本站 2.5D 分类链接和另一项已认可动画分类链接的作品；普通标签中的 2.5D 仍会被拦截。这些选项不影响其他来源和在线书签，结果仍通过原有作品复核与分级过滤。
- Hanime1 类型可以多选，点「全部」清空类型条件。「默认／最新」按类型分别请求，展示已加载结果的合集并去重，每轮至多轮询两个类型；未处理的类型继续分页。部分类型无法读取时提示刷新。「日榜／周榜／月榜」多选时按标签页分别看各类型的站内榜单，只请求当前页，切换不改变已选类型，不拼成假全站榜。
- 发现页只选 Hanime1 时显示「常用筛选」：默认「3D · 日榜」「里番 · 周榜」，点击立即应用。可在「管理」保存当前排序与一个或多个类型，或移除组合，点「完成」持久化到本机。组合不保存关键词、分级、作品或播放地址，不对书签、在线搜索或其他来源生效。
- 单独浏览 Hanime1 时区分站点未返回作品、结果经核验和筛选后为空、以及来源拒绝或核验未完成。重试保留原分类和排行；重置浏览筛选清除关键词、分类和画幅等普通条件，不改变已选来源、排行或内容分级。
- `hanime_parser.dart` 校验明确的动画类别、非空标签、永久黑名单及站内繁简中文别名。按成人内容保护，只有单条 R-18 标签才作为明确分级。初次使用请选「含 NSFW」。
- `FeedItem.id` 为 `hanime:<数字编号>`，`mediaUrl` 留空。发现和搜索通过 `openOnlineVideo` 统一路由。播放前重新读取详情，只允许通过来源域名校验的 HTTPS MP4、WebM 或 HLS 交给 `media_kit`。
- Hanime1 专属发现页顶部在存在本轮已加载且符合筛选的未完作品时显示「继续观看」，按最近检查点排序，最多 6 条。卡片不加载封面，点击仍通过原生播放路由重新核验详情；原生播放器从保存的进度打开，不二次弹窗。关闭记录或清空进度后入口自动隐藏。未加载的作品不主动抓取。
- 原生播放器已实现全屏清理。切流、转到原站、撤销访问资格或卸载播放器页面时，移除旧播放器的全屏路由并等待原生全屏退出。清理期间旧控件重新发起的全屏请求也会被清理。
- Android 在创建原站 WebView 前检查 `WebViewFeature.DOCUMENT_START_SCRIPT`。只有确认支持文档起始脚本注入才创建 WebView 并加载页面，检查失败或设备不支持时显示阻断提示。原站 WebView 只允许当前作品的主文档及 通过媒体域名校验的 HTTPS HTML5 媒体。检测到子框架或嵌入文档时阻断页面。同页标签或播放器内容变化时重新遮盖、暂停媒体并复查。该页面不提供通用扫描或保存。
- `SourcesPreferences.hanimeBookmarks` 只持久化去重后的作品编号，重新打开时复查详情。书签频道仅在用户选中后请求，不参与默认聚合。关闭来源保留书签。此功能不写入 Drift 文件收藏库。
- 设备和联网验收按发布目标分别进行；页面要求验证或无法确认标签时，保持关闭或等待恢复，不放宽规则。

### 3.5 作品信息与作者页

- 只把有站方发布依据的日期标为 `hasVerifiedPublishedAt`，仅日期使用 `publishedAtDateOnly` 保留日历日。排序占位和修改时间不展示。时长由站方标注解析，不探测媒体流。Hanime1 缓存保留原题、明确的中文字段、简介、时长和日期依据。
- Pixiv 用用户 ID 请求画师作品，按 ID 快照偏移翻页。进入详情后核验登录会话，同一传输通道返回匹配用户 ID 的 `isFollowed` 布尔值才显示站内状态。Bluesky 核对 DID 和帖子 URI，作者页过滤非本人动态。旧昵称标记保留，不能据此推断账号。
- 翻译服务只在配置、启用并主动选择后发出请求。标签查询、屏蔽、分级和保存始终使用原文。内存缓存按服务、语种和原文区分，无痕模式禁用。

### 3.6 请求中断与视频下载

- 仅验证页证据触发受限 WebView。普通 403、429、手动验证和格式异常分开记录。部分成功后遇到限流或验证时，`FeedPage.partialFailure` 保留已核验结果，停止继续派发和预取，用户可重试原游标。目录和 WebView 未共享会话时不保证恢复。
- 播放失败诊断只记录固定来源、阶段、状态、时间和明确的 HTTP 码。媒体流 403 或 429 停止自动轮换，播放历史等待首帧确认。
- 在线视频下载首批只核验 Danbooru。匹配[作品下载入口](https://github.com/danbooru/danbooru/blob/master/app/views/posts/show.html.erb#L96-L100)与[当前作品元数据](https://github.com/danbooru/danbooru/blob/master/app/helpers/posts_helper.rb#L40-L60)，检查来源开关、作品 ID、标签、分级、文件类型与域名。入队、执行及重试、入库前重新核验。MP4、WebM 和普通未加密 HLS 点播仅展示实际可用档位。下载档位独立于播放偏好，档位消失须重新选择。
- 新任务使用稳定作品页加档位标识，临时下载地址仅在内存中使用。旧任务无档位时必须能匹配仍有效的明确下载入口。Hanime1 与在线书签维持仅在线，三站官方嵌入及通用网页门禁保持不变。

## 4. 内容安全与分级过滤链路

`FeedController` 按来源键跟踪刷新、分页、失败和重试，单个来源成功即通知页面。第一页成功时替换该来源的旧记录，失败保留旧记录。重试沿用失败页游标，过时响应不会覆盖新结果。相同作品 ID 合并各频道标签并采用更严格的分级，命中过永久黑名单的 ID 在该控制器生命周期内持续拦截。

1. **永久标签黑名单（`ContentRules.blockedTags`）**：包含未成年人与真人相关标签（完整小写精确匹配，不做子串误伤）。在 `FeedController` 入列、`decideSave` 页面门禁、`FeedImageSaver` 与 `VideoSaver` 保存落盘前**全链路强制生效，无任何关闭开关**。
2. **自定义屏蔽标签（`CustomBlockedTagsStore`）**：仅叠加拦截，禁止覆盖永久黑名单；持久化于 `custom_blocked_tags.json`。由 `HomeShell` 共享实例。发现和在线筛选监听变更，网页候选保存与媒体保存执行前复核。
3. **重口 / 猎奇屏蔽（`ContentBlockPreferences`）**：`blockHeavy` 与 `blockGuro`（含 Pixiv `xRestrict == 2`）独立作用于发现页和在线筛选显示，非破坏性隐藏（不影响本地已有收藏及永久规则）。
4. **分级控制与模糊（`NsfwFilter` / `SensitiveBlurStore`）**：发现、筛选、已保存页默认处于 `NsfwFilter.sfwOnly`；敏感/成人内容在 `sensitiveBlurEnabled` 为 `true`（默认）时施加 16px 高斯模糊，点击卡片可临时揭开。

## 5. 新增数据源接入 Checklist

### 5.1 选择接入方式

- **优先使用插件**。能用 Booru 模板、JSON 或静态 HTML 规则表达的站点复用 `PluginFeedSource`。用 [Source Kit](../sources/README.md) 回放脱敏样本。图片和直链视频分别声明清单。
- **复杂站点使用内置适配器**。需要插件无法安全处理的登录会话、交互或播放流程时，说明缺少的能力，再按下方步骤接入。两种方式都由宿主执行内容过滤、域名限制与保存检查。

### 5.2 逐站验收

按本次范围记录每项能力的结果，区分已验证、待验证、尚未适配、站点不支持和策略禁止。离线样本、真实站点和 Android 真机结果分开记录。

| 场景 | 验收要点 |
| --- | --- |
| 多站点整合 | 在发现和在线搜索中用同一组标签查询多个来源，逐站核对请求、结果和作品归属。相同作品 ID 去重，未选来源不发请求。单站失败可单独重试，其他来源仍能翻页。 |
| 登录与访问 | 对需要登录的站点验证未登录提示、授权后返回、会话失效和退出。确认账号权限与公开内容的边界。 |
| 站内浏览 | 核对分类、标签、筛选、排序、榜单与作者页，验证翻页和末页。保留站方排序与查询限制。 |
| 作品详情 | 从结果打开作品，核对来源、作者、标签与分级。按媒体类型验证多图浏览或播放，返回后保留列表位置。 |
| 收藏与下载 | 分开验证在线书签、本地收藏与下载权限。禁止的操作不显示入口，底层也必须拒绝。 |

### 5.3 新增内置适配器

1. 在 `lib/features/discover/data/` 新增适配器实现 `FeedSource` 与纯函数 JSON/XML 解析器（方便单测）。
2. 如需独立 `SourceId` 或复用 `SourceId.custom`，明确定义全局唯一的 `FeedItem.id` 前缀与 `FeedSource.key`。
3. 严格将来源敏感/成熟/成人标记映射到 `ContentRating`，严禁跳过黑名单规则。
4. 若需要特定请求头/Referer，统一收口到 `lib/shared/media_headers.dart`。
5. 在 `SourcesPreferences`（`sources_store.dart`）与 `DiscoverSourceOption`（`source_filter.dart`）中补齐配置持久化、开关汇总与来源匹配逻辑；如有需要更新 `SourcesSettingsPage` UI。
6. 在 `test/features/discover/` 下使用 `MockClient` / 本地 fixture JSON 编写离线单元测试（解析、分级、分页、错误提示与开关联动），不依赖外网通过 `flutter test`。

## 6. `SourceCapabilities` 八维声明规范

每个 `FeedSource` 必须通过 `capabilities` 明确声明自身能力，界面与控制器只读该声明，不按适配器类型分支。默认值见 `lib/features/discover/model/source_capabilities.dart`；复用 `SourceId.custom` 的实例必须显式覆写，禁止依赖 `defaultCapabilitiesFor` 的兜底。

| 维度 | 字段 | 取值 / 约定 |
| --- | --- | --- |
| 1. 浏览 | `paginationMode` | `none` / `pageNumber` / `offset` / `cursor`；`supportsIncrementalCache` 表示是否缓存候选页 |
| 2. 搜索 | `supportsRemoteTagSearch` | 是否支持站点侧标签检索；`trustsRemoteTagAliases` 为真时在线搜索可信任远端筛选结果，不再用本地标题/作者撞词；`supportsExcludeTags` 表示站点是否接受排除语法 |
| 3. 筛选 | `remoteSortKind` | `none` / `danbooruTagOrder` / `hanimeSortAndRank` / `pixivRankingMode`；`supportsServerRating`、`supportsCategoryFilter` 声明服务端分级与分类筛选 |
| 4. 身份 | `authKind` | `none` / `oauthClientCredentials` / `inAppCookieSession` / `sessionOrMirror`；`supportsInAppLoginRecovery` 控制失败横幅是否给出「去登录」 |
| 5. 图片 | `supportsImageMedia`、`supportsLazyOriginalResolution`、`requiresMediaReferer` | 后两者决定全屏是否延迟取原图、媒体请求是否注入站点 Referer |
| 6. 视频 | `supportsVideoMedia`、`usesHanimePlayer` | 后者统一路由到 Hanime1 原生/内联播放链路 |
| 7. 保存 | `isOnlineOnly`、`supportsLocalSave`、`supportsOnlineBookmarks` | 仅在线观看来源禁止落盘；在线书签动作单独声明 |
| 8. 状态 | `supportsDiagnostics`、`supportsPartialAvailability` | 是否写诊断日志、是否可能返回 `FeedAvailability.incomplete` 部分结果 |

### 6.1 现有适配器能力表

| 适配器 | 分页 | 远端标签 / 别名 | 站内排序 | 身份 | 图片 | 视频 | 在线独占 | 部分结果 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `DanbooruFeedSource` | `pageNumber` | 是 / 是 | `danbooruTagOrder` | 匿名 | 是 | 是 | 否 | 否 |
| `SakugabooruFeedSource` | `pageNumber` | 是 / 是 | 无 | 匿名 | 是 | 是 | 否 | 否 |
| `CustomBooruFeedSource`（Moebooru） | `pageNumber` | 是 / 是 | 无 | 匿名 | 是 | 是 | 否 | 否 |
| `CustomBooruFeedSource`（Danbooru） | `pageNumber` | 是 / 是 | 无 | 匿名 | 是 | 是 | 否 | 否 |
| `CustomBooruFeedSource`（Gelbooru） | `pageNumber`（`pid`） | 是 / 是 | 无 | 匿名 | 是 | 是 | 否 | 否 |
| `BlueskyFeedSource` | 聚合 `none`，单作者 `cursor` | 否 / 否 | 无 | 匿名 | 是 | 是 | 否 | 否 |
| `DeviantArtFeedSource` | `offset` | 否 / 否 | 无 | OAuth2 Client Credentials | 是 | 否 | 否 | 否 |
| `PixivFollowLatestFeedSource` | `pageNumber` | 否 / 否 | 无 | 内置 Cookie 会话 | 是 | 否 | 否 | 否 |
| `PixivTopFeedSource` | `none` | 否 / 否 | 无 | 内置 Cookie 会话 | 是 | 否 | 否 | 否 |
| `PixivRankingFeedSource` | `pageNumber` | 否 / 否 | `pixivRankingMode` | 内置 Cookie 会话 | 是 | 否 | 否 | 否 |
| `PixivTagSearchFeedSource` | `pageNumber` | 是 / 否 | 无 | 内置 Cookie 会话 | 是 | 否 | 否 | 否 |
| `PixivArtistFeedSource` | `offset` | 否 / 否 | 无 | 内置 Cookie 会话 | 是 | 否 | 否 | 否 |
| `XArtistFeedSource` | `none` | 否 / 否 | 无 | 会话或镜像 | 是 | 是 | 否 | 否 |
| `HanimeFeedSource` | `cursor` | 是 / 是 | `hanimeSortAndRank` | 匿名 HTML | 否 | 是 | 是 | 是 |
| `HanimeFeedSource`（在线书签） | `pageNumber` | 否 / 否 | 无 | 匿名 HTML | 否 | 是 | 是 | 否 |

## 7. 新来源适配器模板

以下骨架可直接复制到 `lib/features/discover/data/`。要求：网络错误统一转 `FeedSourceException`；解析器为纯函数；分页游标不携带私网地址、Cookie 或原始响应正文。

```dart
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/feed_item.dart';
import '../model/source_capabilities.dart';
import 'feed_source.dart';

/// 纯函数解析器：输入已解码 JSON，输出统一条目，便于契约测试复用。
List<FeedItem> parseExamplePosts(
  List<dynamic> rawPosts, {
  String host = 'example.com',
}) {
  final items = <FeedItem>[];
  for (final raw in rawPosts) {
    if (raw is! Map<String, dynamic>) continue;
    final id = raw['id'];
    final fileUrl = raw['file_url'];
    if (id == null || fileUrl is! String) continue;
    final rating = switch (raw['rating']) {
      'e' => ContentRating.adult,
      'q' || 's' => ContentRating.sensitive,
      _ => ContentRating.general,
    };
    items.add(FeedItem(
      id: 'example:$id',
      source: SourceId.custom,
      sourceLabelOverride: 'Example',
      kind: MediaKind.image,
      rating: rating,
      hasExplicitAdultRating: rating == ContentRating.adult,
      mediaUrl: fileUrl,
      pageUrl: 'https://$host/posts/$id',
      authorName: (raw['artist'] as String?)?.trim() ?? 'Example',
      tags: (raw['tags'] as String? ?? '')
          .split(RegExp(r'\s+'))
          .where((tag) => tag.isNotEmpty)
          .toList(),
      publishedAt: DateTime.tryParse('${raw['created_at'] ?? ''}')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    ));
  }
  return items;
}

class ExampleFeedSource extends FeedSource {
  ExampleFeedSource({this.tags = '', this.limit = 25, http.Client? client})
      : _client = client ?? http.Client();

  final String tags;
  final int limit;
  final http.Client _client;

  @override
  SourceId get id => SourceId.custom;

  @override
  String get key => 'custom:example';

  @override
  String get displayName => 'Example';

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
        paginationMode: SourcePaginationMode.pageNumber,
        supportsRemoteTagSearch: true,
        trustsRemoteTagAliases: false,
        authKind: SourceAuthKind.none,
        supportsVideoMedia: false,
      );

  @override
  Future<FeedPage> fetchPage({String? cursor}) async {
    final page = int.tryParse(cursor ?? '') ?? 1;
    final response = await _request(Uri.https('example.com', '/posts.json', {
      'page': '$page',
      'limit': '$limit',
      if (tags.trim().isNotEmpty) 'tags': tags.trim(),
    }));
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List) {
        throw const FeedSourceException(
          'Example 返回格式异常',
          failureKind: FeedFailureKind.parseError,
        );
      }
      return FeedPage(
        items: parseExamplePosts(decoded),
        nextCursor: decoded.length >= limit ? '${page + 1}' : null,
      );
    } on FeedSourceException {
      rethrow;
    } on FormatException {
      throw const FeedSourceException(
        'Example 返回格式异常',
        failureKind: FeedFailureKind.parseError,
      );
    }
  }

  Future<http.Response> _request(Uri uri) async {
    try {
      final response = await _client.get(uri, headers: {
        'Accept': 'application/json',
        'User-Agent': 'hako/0.1 (personal anime archive)',
      });
      if (response.statusCode != 200) {
        throw FeedSourceException(
          'Example 返回 HTTP ${response.statusCode}',
          httpStatus: response.statusCode,
        );
      }
      return response;
    } on FeedSourceException {
      rethrow;
    } on TimeoutException {
      throw const FeedSourceException(
        'Example 连接超时',
        failureKind: FeedFailureKind.timeout,
      );
    } catch (_) {
      throw const FeedSourceException(
        'Example 连接失败',
        failureKind: FeedFailureKind.network,
      );
    }
  }
}
```

接入时同步补齐：

1. `SourcesPreferences`（`sources_store.dart`）的开关/凭据持久化与 `buildSources` 系列方法。
2. `DiscoverSourceOption`（`source_filter.dart`）的 `key`、`displayName`、`label`、`matchesFeedSource` 与设置页入口。
3. 内容安全：`ContentRating` 映射、`ContentRules` 黑名单与保存门禁；流媒体站只能走官方嵌入播放器。
4. 文档：更新本文档能力表与 `docs/ROADMAP.md` 状态，禁止把占位入口写成已完成。

## 8. 契约测试与故障隔离测试接入

### 8.1 注册一个契约用例

在 `test/features/discover/feed_source_contract_test.dart` 中追加：

```dart
runFeedSourceContract(FeedSourceContractCase(
  name: 'Example',
  idPrefix: 'example:',
  build: (client) => ExampleFeedSource(tags: 'fixture', limit: 1, client: client),
  successResponder: (_) => jsonResponse([
    {
      'id': 1,
      'file_url': 'https://assets.example.test/1.jpg',
      'rating': 'g',
      'tags': 'fixture',
      'artist': 'Contract Artist',
      'created_at': '2026-01-01T00:00:00Z',
    },
  ]),
  paginates: true,
  isSecondPageRequest: (uri) => uri.queryParameters['page'] == '2',
  malformedBody: '{"fixture":"private-contract-token"',
));
```

`runFeedSourceContract` 会自动验证：

- 成功页解析、条目 id 唯一、标识前缀、媒体地址、标签非空与分级合法；
- 分页游标非空、第二页请求携带正确参数（Hanime1 页内偏移设置 `expectsSecondListRequest: false`）；
- HTTP 401 / 403 / 429 / 500 / 503 映射为 `authExpired` / `accessDenied` / `rateLimited` / `serverError`；
- 超时与连接异常映射为 `timeout` / `network`；
- 畸形 JSON/HTML 映射为 `parseError`，且异常文本不含响应正文；
- 成功条目、`FeedSource.key` 与 `displayName` 不包含合成 Cookie/私网标记。

夹具只能用 `example.test` 合成域名，不得写入真实 Cookie、用户 ID 或私网地址。

### 8.2 故障隔离

`test/features/discover/feed_source_isolation_test.dart` 与 `test/features/search/search_failure_isolation_test.dart` 覆盖单源 401/403/500/超时/畸形格式故障：

- 同一 `FeedController` 下其他真实来源的浏览、条数与分页不受影响；
- 单源 `retrySource` 只恢复故障来源，不重拉健康来源；
- Widget 级切换「收藏库」后本地搜索、来源筛选与详情不受在线故障影响。

新增来源不需要修改隔离测试；只要契约用例通过，控制器与搜索页的通用隔离路径即已覆盖。

## 9. 实站验收清单

### V3 Booru 榜单（隔离开发版）

| 来源 | 模式 | 游标 |
| --- | --- | --- |
| Danbooru | 日榜、周榜、月榜 | 续页固定首轮站方日历周期；重复整页停止。候选精选路径返回 404，不开放。 |
| Yande.re、Konachan.net、Sakugabooru | 近 24 小时、日榜、周榜、月榜 | 固定单页，不再请求下一页。近 24 小时与站方自然日不同。 |

只对显式选中的已验证站点建立榜单实例。作品 ID 沿用最新流，榜单实例键独立，原始标签与更严分级仍参与门禁。现网验证只抓匿名 JSON，不抓取作品文件或验证播放。未凭上游文档推断其他自定义站点可用。


自动化测试与真机/实站验收必须分开记录，不得用热缓存或单测替代冷路径实测。上线前逐项确认：

- [ ] 首页：冷启动首次请求、空列表与列表卡片作者/封面/来源标签正确。
- [ ] 标签：单标签、多标签、`-tag` 排除、别名/译名与未知标签的表现符合能力声明。
- [ ] 分页：第一页、加载更多、站方末页、重复条目去重与刷新后游标重置。
- [ ] 分级：`general` / `sensitive` / `adult` 映射正确，默认 `sfwOnly` 不展示成人内容，敏感图默认模糊。
- [ ] 媒体：图片原图/缩略图、视频直链或官方嵌入播放器、Referer 与防盗链头按 `capabilities` 生效。
- [ ] 401 / 403：失败横幅显示来源名与重试；需要登录的来源提供「去登录」，不展示响应正文或站点验证页面。
- [ ] 429：提示请求过于频繁，保留已加载内容，不自动循环重试。
- [ ] 超时隔离：拔网/弱网时仅该来源失败，其他来源仍可浏览与分页，重试沿用失败页游标。
- [ ] 诊断日志：只记录来源名、操作、状态、耗时、条数与 HTTP 状态码，不含网址、查询词、Cookie、响应正文或私网地址。
- [ ] 多端分记：Android 真机、iOS（26+ 与低版本分支）、Windows 分别记录实际结果与未测项；魅族 20 Pro 仅同包名同签名覆盖安装。

### V3：X 的免费公开入口

内置浏览器「网页操作 → X 链接」只在用户选择预览当前公开帖或主动提交公开单帖时，独立匿名访问 X 官方公开嵌入服务，只显示作者和规范链接。不使用 WebView 会话、OAuth 或付费 API；不执行响应 HTML，不抓取媒体或受保护内容。公开作者、作者媒体和列表只通过 Android/iOS 系统链接打开 X，不作为发现页订阅源。没有新增私人书签/关注同步。
