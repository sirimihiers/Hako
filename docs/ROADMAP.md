# Hako 功能进度与路线图

本文档严格依据当前代码库真实状态维护，**严禁将开发中或计划中的功能标为已完成**。状态定义如下：

- **已实现（Implemented）**：源码已落地，已有对应主流程调用与单元测试覆盖。
- **开发中 / 当前工作区迭代（In Progress）**：代码正在当前分支/工作区演进中，尚未收尾合并或仍在打磨验证。
- **计划中（Planned）**：仅存在入口占位（如 `ComingSoon`）、代码注释说明待做，或属于后续工程目标。

## 2026-12-16 播放与作品浏览（当前工作区，未发布）

- **已实现**　Hanime1 人工验证与原请求重试、首帧及播放失败诊断、标题模板、卡片时长和详情发布日期。Pixiv 和 Bluesky 原生作者页支持分页，Pixiv 站内关注只读，本地标记与账号关系分开。
- **已实现**　共享详情支持用户配置后按需翻译。Danbooru 视频按站方下载入口和档位入队，并在入库前复核。魅族 2005 已实测单档 MP4 下载入库与回放、Bluesky 作者页翻页返回和 SAF 日志读回。
- **待验收**　Hanime1 验证后目录恢复与现网播放、真实 Pixiv 账号关系、翻译服务联网、实站多档下载和 Windows。
- **未开放**　Hanime1 暂未确认逐作品下载许可，当前全站成人分级也不满足保存规则。保留在线书签，不放宽保存与网页扫描限制。

---

## 迭代顺序与验收

**产品方向**　以多站点资源整合为核心，优先在 Android 上开发和验收。持续扩大站点覆盖，按[逐站验收清单](SOURCES.md#52-逐站验收)补齐各站特色功能。新站优先用插件接入，复杂站点采用内置适配器。

下表的 M1～M9 是产品迭代顺序。[UI 组件化历史记录](UI_COMPONENT_M1.md) 中的 M1、M2 只描述较早的视觉工作。

| 阶段 | 关键交付 | 验收条件 |
| --- | --- | --- |
| M1 工程基线 | 固定 Flutter 版本、依赖锁、回归测试、截图基线和分包检查 | 干净环境运行静态检查及全部测试，已有金图无非预期差异；原生设备结果分平台记录 |
| M2 浏览和隐私 | 来源独立返回与重试、全程应用屏蔽词、受保护的登录会话 | 慢源不挡首屏，重试不重复其他请求；增删屏蔽标签立即生效；登录迁移、失败恢复和退出在各平台验证 |
| M3 视频 | 新来源实测、原生续播、从头播放、倍速与历史管理 | 使用本地样片验证解码与重启续播，另验原站访问、验证页、详情变更和播放回退 |
| M4 来源与搜索 | 来源声明浏览、搜索、分页、书签、下载权限，拆分在线和本地查询 | 同一来源在发现与搜索中行为一致；不支持的操作无入口，底层仍有独立校验 |
| M5 多端界面 | 手机维持现有风格，宽屏按可用空间排版，逐页验证键鼠和触控 | 旋转、拖动窗口、放大字体和返回列表时检查滚动位置、点击区域与内容遮盖 |
| M6 媒体库 | 在现有四个主标签下组织在线书签、本地收藏、近期观看和下载管理 | 稳定作品 ID 与本地文件哈希分离；失效书签可单独移除；关闭历史记录后不再写入 |
| M7 数据可靠性 | 并发保存、防止半成品、只读目录核对、备份与恢复 | 注入写入失败，验证旧文件不变；用隔离的空库演练恢复，逐项核对收藏夹、回收站和哈希 |
| M8 可选同步 | 完成 M7 恢复演练后，再接入用户授权的 Google Drive 与夸克网盘 | 多设备冲突与删除可恢复。同步范围排除登录会话、代理和播放历史，默认不上传 |
| M9 分发 | 自动化检查、独立 Release 签名与跨平台构建 | 验证签名和旧版本可升级性；检查三种 ABI，使用正式证书前保留现有本机开发方式 |

优先完成 M1～M3。目录核对、宽屏网格和持续集成可独立实施。每轮按模块验收，保留旧数据与现有四个导航入口。真实会话、媒体及本地配置不进入仓库、测试夹具或 CI 日志。

## 1. 已实现功能（Implemented）

### 应用骨架与跨平台视觉
- **四主标签导航（`HomeShell`）**：**发现｜搜索｜收藏库｜设置**，使用 `IndexedStack` 保留各页面状态与滚动位置；内置浏览器与订阅源管理作为二级页面推入。
- **A 版交互细节（隔离工作区候选，未发布）**：保留设置中英卡片标题与四个底栏入口；精简备份操作排布、区分缓存清理的影响、订阅开关统一确认。刷新结果暂存时不挤压列表；普通与减少动态效果分别保留同级导航和平台原生返回。实际体验需在兼容的测试设备复验。
- **iOS 26+ 原生液态玻璃适配**：`CNTabBar` 底栏、`CNTabBarRouteObserver` 弹窗避让、`LargeTitleSliver` + `topBarTitle` 滚动过渡、`TopScrollEdge` 顶部边缘模糊、`TopBarActionGroup` 一体化玻璃按钮组。
- **全端去 MD3 化与冷灰频道主题（`HakoApp.buildTheme` / `channel_style.dart`）**：Android/桌面冷灰顶栏与底栏、Apple 平台禁用墨水涟漪及 `AlertDialog.adaptive` 原生风格弹窗、手机双列、宽屏最多六列的瀑布流大圆角 `ChannelMediaCard`、左下角立体筛选气泡 `ChannelFilterBubble`、统一详情弹窗 `showChannelDetailSheet`、全屏缩放预览 `ChannelImageViewerPage`（双指 1.0x~4.5x / 双击 2.5x 缩放）。

### 发现页与数据源接入
- **内置免登录 Booru 源**：
  - `SakugabooruFeedSource`（MP4/WebM 作画视频与关键帧图片，支持标签与分页）
  - `DanbooruFeedSource`（插画、MP4/WebM 及 Ugoira 变体视频，支持标签与分页）
- **Bluesky 与 DeviantArt 适配器**：
  - `BlueskyFeedSource`（公开 AppView `getAuthorFeed`，读取图片与 HLS 视频；默认关闭）
  - `DeviantArtFeedSource`（OAuth2 `client_credentials` + 标签浏览，通过 `--dart-define` 注入凭据；默认关闭）
- **自定义 Booru 订阅源（`CustomBooruFeedSource`）**：支持 `Moebooru`、`Danbooru`、`Gelbooru` 三种协议及一键预设（`Yande.re`、`Konachan`、`Safebooru`），支持域名规范化、独立开关与默认标签。
- **Pixiv 深度接入（`pixiv_feed_sources.dart` + `PixivHttpBridge`）**：
  - 支持从内置浏览器同步 `PHPSESSID` 登录态（首次登录自动开启关注动态、热门、今日榜）；
  - 支持 `PixivFollowLatestFeedSource`（关注画师最新动态）、`PixivTopFeedSource`（首页推荐热门）、`PixivRankingFeedSource`（今日/本周榜及可选 R-18 榜）、`PixivTagSearchFeedSource`（全站标签搜索）及 `PixivArtistFeedSource`（单画师主页动态）；
  - 发现与在线搜索中的多图作品沿用单卡。大图查看器打开时查询作品页列表、按原顺序翻页，并仅加载当前一张。
  - 真机优先走 `PixivWebViewSession` 常驻 `HeadlessInAppWebView` 同源 `fetch` 复用系统代理与 TLS 指纹，失败或单测环境自动回退 `http.Client`。图片加载与下载统一通过 `networkMediaHeaders` 携带 Hako 客户端 UA 与 `Referer: https://www.pixiv.net/`。
- **作者主页链接自动订阅（`artist_profile_parser.dart` / `artist_feed_sources.dart`）**：
  - 粘贴作者主页链接或 `@handle` 自动识别 **X / Pixiv / Bluesky / Danbooru / Moebooru / Gelbooru**；
  - X 画师支持复用内置网页登录态 Cookie（`auth_token` + `ct0`）与自定义 RSSHub / Nitter 镜像回退。

### 筛选与检索能力（`SearchPage` & `DiscoverPage`）
- **筛选主标签页双模式**：
  - **在线搜标签**：直连 Pixiv 全站标签搜索（已登录时）与已启用 Booru，支持多维筛选面板（来源选择、常用/最近标签包含与排除、画幅比例、媒体类型、NSFW 级别、排序方式）与分页加载、一键保存或导出本地；
  - **收藏库**：按关键词、`#tag` / `-#tag`（含带空格引号精确标签）、收藏夹、来源、画幅、媒体类型、NSFW 分级实时筛选本地 SQLite 收藏库。
- **发现页标签栏**：支持多标签 `AND`、`-tag` 排除、`~tag` / `OR` 布尔、元标签（`rating:` / `type:` / `width:` / `height:`）及长按快速排除。

### 内容安全与隐私规则（`content_rules.dart` / `SafetySettingsPage`）
- **三态 NSFW 快捷切换**：顶栏按钮在「隐藏 NSFW / 含 NSFW / 仅 NSFW」间切换（发现、筛选、收藏库均默认隐藏成人内容）。
- **敏感/NSFW 缩略图模糊持久化开关（`SensitiveBlurStore`）**：默认开启，点击卡片可临时揭开，开关持久化于 `sensitive_blur_prefs.json`。
- **重口 / 猎奇（R-18G）独立屏蔽开关（`ContentBlockPreferences`）**：持久化控制发现页与在线筛选隐藏 `heavyTags` / `guroTags` 与 Pixiv `xRestrict == 2`。
- **永久黑名单与自定义屏蔽词**：内置未成年人及真人相关 `ContentRules.blockedTags`（不可关闭，在列表与保存链路强制拦截），并支持用户在「分级与安全规则」页增删个人雷区词（`CustomBlockedTagsStore`）。

### 本地收藏库、内置抓图与视频能力
- **Drift v4 本地数据库与文件去重（`SavedDatabase` / `SavedRepository`）**：按文件 SHA-256 存盘（`saved_files/`）并校验 `mediaUrl` 与 `sha256` 双重唯一；支持视频缩略图保存，并覆盖旧库升级。
- **自定义收藏夹与回收站**：支持新建/重命名/删除收藏夹及作品多对多归类（`CollectionsPage`）；支持软删除进回收站（底部 Snackbar 一键撤销）、恢复、单条彻底删除（清理文件与缩略图）及清空回收站（`TrashPage`）。
- **本地相册 / 下载目录导出（`LocalMediaExporter`）**：详情页与全屏大图页支持「下到本地」，Android/iOS 写入系统相册，桌面端回退复制到系统下载目录。
- **内置浏览器抓图 / 抓视频（`BrowserPage`）**：通用页面扫描脚本提取标签/大图/视频（`.mp4` / `.webm` / `.m3u8`），Pixiv 作品页专用脚本读取多页原图、日英标签与作者；强制经过 `decideSave` 门禁（无标签不保存、黑名单不保存、小图过滤 `< 200`）；支持同步 Pixiv 与 X 登录态 Cookie。
- **视频播放与下载**：`VideoPlayerPage` 基于 `media_kit` 边下边播直链与 HLS 点播流并支持取消与下载入库（最大 500 MB）；YouTube / Bilibili / niconico（含短链）自动跳 `EmbedPlayerPage` 官方嵌入播放。
- **全局网络代理（`NetworkProxyRuntime`）**：启动前自动读取 Android/iOS 系统代理并安装全局 `HakoHttpOverrides`，设置页支持配置或清除手动 HTTP 代理（手动优先）。

---

## 2. 开发中 / 当前工作区迭代（In Progress）

### 数据源插件与云端备份

- **本地来源插件（未发布）**　当前源码支持导入、Booru 探测、启停、回退和卸载。插件图片可按页收藏或导出，站点提供下载文件的 MP4、WebM 通过复核后可入队。真实站点、各平台文件选择和原生播放仍需单独验收。在线插件仓库与自动更新尚未开放。
- **网站适配工具**　[Source Kit](../sources/README.md) 支持创建、校验、离线回放和打包规则。图集与视频使用合成示例。Iwara、ExHentai 仅完成元数据样本解析，尚未接入应用。
- **云端备份**：M8 目标调整为 Google Drive 与夸克网盘。当前未接入授权、远端清单或同步引擎，设置页暂不增加云同步入口。

### V3 当前隔离工作区（2026-12-14）

- **已在开发版合入**：M1 作者、头像、标题和原出处模型及去重证据；U1 三态主题持久化、搜索导航和共享顶栏；S1 未分类观察、批量事务归类及最近使用记录，仍为 Schema v4；B1 四站榜单数据适配，不改变默认最新与搜索。
- **证据**：G0 为 801 项，M1/U1/S1 在同一开发版全量 851 项通过。B1 集成专项 361 项；Danbooru 三榜现网请求各有两页，Yande.re、Konachan、Sakugabooru 各四榜的现网 JSON 已用实际解析器验证。iOS 27.2 模拟器已见原生底栏和新「搜索」Tab，不等于原生手势或真机验收。
- **I1 已接**：发现、搜索与全屏共用在线收藏回执和恢复流程，收藏不下载原图，权益在写入期间复核；来源名统一到五处展示，不作为 Pixiv 权限。专项 205 项通过，连同 B1 和底座的同一隔离版全量 1026 项通过。
- **D1 已接**：发现页来源与媒体类型共用轻量条，标签输入与画幅/排序单列；清除旧底部气泡，刷新结果不会在浏览时自行插入。99 项集成专项和视觉用例通过。魅族 20 Pro 同签名覆盖验证启动、来源菜单、类型切换、画幅/排序面板与详情返回；没有测冷图帧耗时。
- **D2 已接**：通过发现页来源菜单进入站方榜单，单榜保序，退回普通发现恢复本地排序。榜内标签不扩大成全站搜索，失效来源不扩大到全部。集成专项 399 项，另有 430×790 渲染证据；端到端现网/真机待 G1。
- **Q1 / L1 已接**：搜索在线与收藏库历史分别记录，无痕时不读写这些历史；收藏页支持未分类、批量管理，在线收藏后可快速加入最近使用的收藏夹。合入后搜索专项 71 项、收藏专项 133 项通过，三张收藏/搜索视觉基准核对通过。
- **T1 已接**：四组设置、次级页动作与读数、三态主题、关于页真实版本和 Schema。新收藏入口已验证，旧重复入口已迁移；清除网站数据、Cookie 和历史仍分别操作。
- **G1 隔离版验收**：Flutter 静态检查零问题、1076 项测试全部通过，Golden 差异逐项核对。魅族 20 Pro 同包名同签名覆盖，实测 Danbooru 日榜出卡、发现切换与详情、收藏历史入口、搜索双模式、缓存页、订阅源日志入口及关于读取 0.1.0（2001）/ Schema 4。iOS 27.2 模拟器成功安装启动。Windows 原生、旧 iOS 真机、冷图帧耗时、Android SAF 实际写文件及真账号登录清理不计为已验。X1/X2 独立验证，未接真实 X 账号或加入主交付。


- **Sprint 6.2 / 6.3 多端与发布基线（验收中）**：宽屏侧栏、详情分栏、键盘交互、渠道标识与可选 Android 正式签名已纳入当前工作区；Windows、iOS 和 Android 设备及正式签名覆盖升级仍待验证。6.1 Google Drive 与夸克网盘云同步本轮暂缓，不增加入口。发布操作见 [发布手册](RELEASE.md)。

各平台设备验收不等同于全平台发布验收，需按发布目标单独复核。

- **Sprint 5 本地库隐私与可靠性（M2 / M6 / M7，当前工作区）**：已落地无痕浏览（`IncognitoPreference`，开启后浏览历史、视频进度与近期搜索标签一律不写，已有记录保留）；应用锁（`AppLockPreference` 用随机盐 + SHA-256 保存 PIN，4–8 位数字，修改 / 关闭都需验证当前 PIN；`AppLockTimeout` 立即 / 1 / 5 / 15 分钟；`AppLockGate` 冷启动与后台超时上锁，Android 走 `hako/device_auth` 系统锁屏凭据桥接，其他平台自动回退 PIN）；下载管理挂载默认执行器（复用 `FeedImageSaver` / `VideoSaver`，黑名单与流媒体三站门禁不绕过）；本地备份升级为恢复前摘要（本地原文件 / 在线引用 / 收藏夹 / 冲突项 / 预计新增 / 总大小）、`BackupConflictStrategy`（跳过已有 / 更新已有元数据 / 仅补缺失）、清单版本与逐文件 SHA-256 校验，并把磁盘空间与权限失败转成可读提示。新增 `incognito_preference_test`、`app_lock_test`、`saved_backup_reliability_test`、`library_download_executor_test` 覆盖。待验边界：魅族 20 Pro 真机的系统凭据 / 生物识别弹窗与取消回退、真实进程切换下的自动锁定、备份系统文件选择器完整演练。
- **Sprint 4 视觉、动效与交互统一（M5，当前工作区）**：已落地 `HakoInteraction` 热区/状态图标/禁用透明度 token；Component Lab 纳入设置组件、详情主/次/破坏性动作、来源 401/403 登录恢复与 `DiscoverTagBar` 离线样例，并覆盖 320dp 紧凑宽度、160% 字号与亮暗主题；`sources_settings_page.dart` 与分级安全二级页统一改用 `SettingsSubpage` 壳；内置浏览器进度条对齐 `channelAccent`、失败遮罩复用 `ChannelEmptyCard`、候选面板补手柄；播放器清晰度菜单与失败重试热区统一到 44pt；发现/在线搜索/收藏库/本地搜索的敏感卡揭开改为单卡 `SensitiveRevealBuilder` 订阅，`MediaMasonryGrid` 缓存分列并增加 `RepaintBoundary`，新增“单卡揭开不重建相邻卡片/不重复分列”回归测试。仍需在魅族 20 Pro Profile 实测：单卡揭开的帧耗时与长列表滚动、浏览器进度与失败遮罩、播放器清晰度菜单热区；iOS 26 液态玻璃顶栏与原生播放器仍需真机确认。
- **统一来源能力模型与发现/搜索模块化拆分（M4 / Sprint 3）**：已落地 8 维 `SourceCapabilities`、`FeedFailureKind`、`SourceStatus` 与 12 个适配器的能力/取消/格式异常收口；落地统一 `ChannelMediaDetail` 详情模型（`DiscoverPage` / `SearchPage` / `SavedPage` 统一接入）；完成 `DiscoverPage`（拆出 `DiscoverBrowseState`、`DiscoverFeedCoordinator`、`OnlineMediaActions`、`DiscoverTagBar`、`DiscoverStatusBanners`）与 `SearchPage`（拆出 `local/`、`online/`、`online/facets/`、`filter/`）模块解耦，并建立覆盖全部真实适配器的契约与故障隔离回归套件（136 项）及 [docs/SOURCES.md](SOURCES.md) 接入模板规范。
- **Android 稳定预览基线（`v0.2.0-preview.1`，Sprint 1–2）**：已在魅族 20 Pro 完成五源冷启动（含 Pixiv 与 Hanime1 3D 日榜）、内置浏览器扫描与返回键 `goBack()`、Hanime1 按需内联播放与 `480p → 720p` 全屏切档续播实测；首次手输登录 Pixiv、浏览器实际下载写入与多端分发仍待后续专项验证。
- **工程验收（M1、M9）** CI 检查锁定依赖、静态分析、离线测试及分包命令。Android ARM64 预览完成同签名覆盖安装；正式发布签名和跨平台设备回归不在此次验收范围。
- **加载和隐私（M2）** 发现与在线筛选按来源展示结果，支持失败来源独立重试。共享个人屏蔽词，保存前重新检查。Pixiv/X 会话迁移与按站清除、WebView 登出及移动端任务切换器遮盖仍待设备烟测。
- **原生播放（M3、M6）** 支持倍速、按作品或收藏文件续播、关闭记录和清空进度。网页播放器、临时链接没有续播记录。尚无跨来源观看历史列表。
- **宽屏与收藏（M5、M7）** 共享瀑布流按可用宽度显示 2～6 列，保存按目录串行处理，设置页可只读核对收藏文件。Android 本地备份已实现原文件 SHA-256 校验、恢复前摘要与三种冲突策略；系统选择器真机验收、iOS／Windows 入口、自动清理和云同步待完成。
- **Hako UI 等效组件化（M1 验收中）**：主题 tokens、频道骨架、媒体展示和来源筛选拆分，增加离线 Component Lab；仍需按设备检查原生能力和同图前后差异，之后才开始视觉精修（M2）。
- **多级来源筛选菜单与共享毛玻璃浮层**：新增 `ChannelSourceMenu`（支持 `全部来源` -> `Pixiv` -> `Pixiv 排行榜` / `画师订阅` 多级钻取导航）与 `ChannelFilterPanel`（`BackdropFilter` 毛玻璃浮层 + 锚点自适应定位），并在发现页与筛选页联动应用。
- **跨频道标签并集与独立频道追踪**：`FeedController` 新增 `tagsFor`、`itemsForSourceKeys`、`sourceKeysForItem`，解决同一作品在不同频道（如 Pixiv 关注流 vs 全站带译名标签搜索）标签不一致导致筛选漏图或漏拦截的问题；`ContentBlockPreferences.allows` 同步支持传入标签并集。
- **Android 分架构打包工程化落地**：确立 `Makefile`（`make apk` / `make apk-universal`）、`useLegacyPackaging = true` 与 `docs/` 规范体系。

---

## 3. 计划中功能（Planned）

以下能力**尚未实现**（或仅有 UI 占位 / 明确限制），后续开发按需排期，不得提前对外宣传为已完成：

1. **Google Drive / 夸克网盘云同步**
   - 目标：多端增量同步 `saved.sqlite` 与 `saved_files/`（文件按 SHA-256 天然幂等去重，数据库需设计冲突合并策略）。
   - 现状：已移除占位入口，待 M8 实现（尚无授权流程、远端清单与同步引擎实现）。
2. **Bluesky 分页游标支持**
   - 目标：支持 `BlueskyFeedSource` 读取 `getAuthorFeed` 的 `cursor` 实现多页翻页加载。
   - 现状：当前仅拉取每位画师第一页（`limit = 25`）。
3. **复杂 HLS 流下载兼容扩展**
   - 目标：评估对分段 MP4（`#EXT-X-MAP`）或独立音轨点播 HLS 流的转封装/保存支持。
   - 现状：`hls_playlist.dart` 对加密流、分段 MP4、字节范围切片及独立音轨均明确拦截报错，仅支持直链视频与非加密普通 TS 点播拼接。
4. **通用网页作者与分级精细识别**
   - 目标：为除 Pixiv 外的常见图站补充站点级元数据扫描适配器，提升作者名与分级准确度。
   - 现状：通用网页扫描对所有非 Pixiv 页面默认记为 `ContentRating.sensitive` 与「未知作者」。
5. **正式 Release 签名与多端分发流水线**
   - 目标：配置 Android 正式 Release Keystore（通过本地环境变量或安全密钥文件注入，不入库）、完善 Windows 安装包与 iOS IPA 侧载导出流程。
   - 现状：可选正式签名配置已加入，默认仍使用 debug 签名；正式签名产物和跨平台发布流程尚待实测。

### V3 本轮交付边界

- X 公开单帖信息免费预览；公开作者和列表交给系统打开 X，不伪装成应用内时间线。私有自动同步、Windows 原生验收及 Google Drive / 夸克网盘云同步不纳入本轮。
- 单帖多媒体扫描、逐项复核和保存顺序必须另过线上安全样本及旧库兼容门禁。未过门禁前不会在预览包开放；v4 不悄悄迁移。
