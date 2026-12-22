# Hako 系统架构与模块边界

本文档描述 Hako 的整体技术架构、目录组织、核心数据流、持久化模型、模块边界约束及跨平台原生桥接实现。

## 1. 架构概览

Hako 是开源、本地优先（Local-First）的二次元图片与视频客户端。它整合多站点的浏览、搜索与收藏，不提供分享功能。优先开发和验收 **Android**，同时支持 **iOS**（含 iOS 26+ 原生液态玻璃）与 **Windows**。

### 核心技术栈（见 `pubspec.yaml`）

| 层级 | 技术方案 | 说明 |
| --- | --- | --- |
| 应用框架 | Flutter + Dart (`^3.5.0`) | 统一跨平台业务与状态逻辑 |
| UI 组件基座 | `material_ui` (`^1.13.0`) | 全项目 UI 文件统一导入，提供 iOS/macOS 默认 `CupertinoPageTransitionsBuilder` 与组件基座 |
| iOS 26+ 原生容器 | `cupertino_native_better` (`^2.20.1`) | `CNTabBar`、`CNTabBarRouteObserver`、`CNButton`、`CNGlassButtonGroup`、`CNScrollEdgeEffect` |
| 本地数据库 | `drift` (`^2.35.4`) + `drift_dev` | 强类型 SQLite 持久化与响应式 `Stream` 查询 |
| 内置网页与抓取 | `flutter_inappwebview` (`^6.1.5`) | 内置浏览器、Cookie 读取、Headless 同源 Pixiv 请求、官方视频站嵌入 |
| 视频播放 | `media_kit` + `media_kit_video` + 三端原生库 | 锁定 Git commit `16ea5564266ae7e6a53df62c6cff4ba69e9288d9` 适配 Flutter 3.44+ |
| 网络与工具 | `http` (`^1.6.0`), `crypto` (`^3.0.8`), `path_provider` (`^2.1.6`), `path` (`^1.9.1`) | HTTP 客户端、SHA-256 去重校验、目录定位 |

## 2. 目录结构

```text
lib/
├── main.dart                      # 启动初始化（MediaKit -> NetworkProxyRuntime -> HakoApp）
├── app.dart                       # 根组件与去 MD3 化主题（HakoApp.buildTheme）
├── shell/
│   └── home_shell.dart            # 四主标签容器（发现/搜索/收藏库/设置）与二级路由出口
├── shared/                        # 跨模块复用的设计系统、导航栏、网络代理、相册导出
│   ├── channel_style.dart         # 频道视觉系统（背景、卡片、筛选球、详情弹窗等）
│   ├── glass_top_bar.dart         # iOS 26+ 液态玻璃顶栏 / 其余端冷灰顶栏适配
│   ├── channel_filter_popup.dart  # 锚点跟随模糊浮层（showChannelFilterPopup / ChannelFilterPanel）
│   ├── media/channel_media_detail.dart # 统一媒体详情数据模型与能力驱动动作声明
│   ├── image_viewer_page.dart     # 全屏缩放预览页（ChannelImageViewerPage）
│   ├── local_media_exporter.dart  # 本地相册 / 桌面下载目录导出器（LocalMediaExporter）
│   ├── network_proxy.dart         # 系统代理桥接与全局 HttpOverrides（NetworkProxyRuntime）
│   └── media_headers.dart         # 浏览器 UA 与 Pixiv/站点 Referer 生成
└── features/
    ├── discover/                  # 发现流（data/适配器、model/能力模型、state/协调器、actions/在线动作、widgets/）
    ├── search/                    # 筛选主标签（local/本地引擎与视图、online/会话动作与 Facet、filter/筛选面板、widgets/）
    ├── saved/                     # 本地收藏库（Drift DB、Repository、saved_media_detail、收藏夹、回收站）
    ├── browser/                   # 内置 WebView 抓图/视频与登录态 Cookie 同步
    ├── video/                     # media_kit 播放器、直链/HLS 下载器、流媒体嵌入页
    └── settings/                  # 设置主页、分级安全二级页、订阅源管理二级页
```

## 3. 启动与核心数据流

本地来源通过 `PluginFeedSource` 接入发现与在线搜索。宿主校验清单、请求范围和作品权限。插件图片按所选页复核原图，视频在入队与写入时核对下载条件。停用、更新或卸载插件后，旧实例的授权失效。开发工具 `tool/source_kit.dart` 复用规则解析逻辑，应用不加载 `sources/` 中的开发样本或脚本。

```mermaid
flowchart LR
    Main["main.dart<br/>MediaKit + NetworkProxyRuntime"] --> App["HakoApp<br/>Theme + CNTabBarRouteObserver"]
    App --> Shell["HomeShell<br/>IndexedStack + SourcesStore"]
    Shell --> Discover["DiscoverPage<br/>FeedController + ChannelSourceMenu"]
    Shell --> Search["SearchPage<br/>在线搜标签 / 本地已保存"]
    Shell --> Saved["SavedPage<br/>Collections + Trash"]
    Shell --> Settings["SettingsPage<br/>Sources + Safety + Proxy"]
    Discover --> Rules["ContentRules / SensitiveBlurStore"]
    Search --> Rules
    Shell --> Browser["BrowserPage<br/>scanPageScript / Cookie 同步"]
    Discover --> Saver["FeedImageSaver / VideoPlayerPage"]
    Browser --> CandidateSaver["CandidateSaver / VideoSaver"]
    Saver --> Repo["SavedRepository<br/>Drift + saved_files/SHA-256"]
    CandidateSaver --> Repo
    Saved --> Repo
    Search --> Repo
```

### 3.1 启动初始化链路（`lib/main.dart`）
1. `WidgetsFlutterBinding.ensureInitialized()`
2. `MediaKit.ensureInitialized()`（确保视频播放器后端就绪）
3. `await NetworkProxyRuntime.initialize()`：先加载 `network_proxy.json` 手动代理，再通过 `hako/network_proxy` 读取系统 HTTP 代理，最后安装全局 `HttpOverrides`（`HakoHttpOverrides`）。这样在后续所有 `http` / `Image.network` / 下载请求发出前即可自动走代理。
4. `runApp(const HakoApp())`

### 3.2 主导航容器（`lib/shell/home_shell.dart`）
- 使用 `IndexedStack` 承载四个主标签页，保持各页滚动位置与状态：
  1. `DiscoverPage`（**发现**）
  2. `SearchPage`（**筛选**）
  3. `SavedPage`（**已保存**）
  4. `SettingsPage`（**设置**）
- 在 `HomeShell` 持有并加载唯一共享的 `SourcesStore`，通过回调 `_openBrowser` / `_openSources` 将 `BrowserPage`（内置网页抓图/登录）和 `SourcesSettingsPage`（发现页订阅源）作为二级页面推入导航栈。
- 发现页下拉刷新会把各来源的第一页一起暂存：留在顶部则一次更新，滚开后点提示再应用。暂存期间仍可浏览现有卡片，但暂停旧游标翻页；应用后继续从新游标加载。普通续页只在底部追加去重后的新作品。切换来源、类型、分类或排序时清除提示并回到顶部。内容屏蔽与分级不等待手动应用。
- 底栏根据 `PlatformVersion.isIOS26OrLater` 在 `CNTabBar`（`extendBody: true`）与频道定制样式的 `NavigationBar` 之间切换。

## 4. 模块边界与职责约束

| 模块 | 对外暴露的核心能力 | 允许依赖 | 禁止行为 |
| --- | --- | --- | --- |
| `discover/model` | `FeedItem`、`SourceId`、`MediaKind`、`ContentRating`、`SourceCapabilities`、`SourceStatus`、`FeedFailureKind` | 无业务依赖 | 不得反向依赖 UI、数据库或来源实现 |
| `discover/data` | `FeedSource`、`FeedPage`、`FeedSourceException`、各站点适配器、`ContentRules`、`CustomBlockedTagsStore`、`SensitiveBlurStore`、`ContentBlockPreferences` | `discover/model`、`shared/media_headers.dart`、`flutter_inappwebview`（仅 `pixiv_webview_fetcher.dart`） | 不得直接依赖 `saved` 数据库或页面 Widget |
| `discover` | `FeedController`、`DiscoverFeedCoordinator`、`DiscoverBrowseState`、`OnlineMediaActions`、`SourcesStore`、`DiscoverSourceOption`、`ChannelSourceMenu`、`DiscoverTagQuery`、`FeedImageSaver` | `discover/data`、`discover/model`、`saved/data`、`shared/*` | 页面不得绕过 `FeedSource` 直接拼装第三方 HTTP JSON |
| `search` | `SearchPage`、`local/`（本地查询引擎与视图）、`online/`（在线会话/动作与 `OnlineSourceFacet`）、`filter/`（筛选面板） | `discover/*`（模型/控制器/规则/来源筛选）、`saved/data`、`video/online_video.dart`、`shared/*` | 不得私建本地数据库查询，来源特有筛选逻辑须隔离在 `online/facets/` |
| `saved` | `SavedDatabase`、`SavedRepository`、`SavedPage`、`CollectionsPage`、`TrashPage` | `saved/data` 仅依赖 `discover/model/feed_item.dart` | `saved/data` 严禁依赖 UI、`browser`、`settings` 或在线源适配器 |
| `browser` | `BrowserPage`、`PageScan`、`decideSave`、`CandidateSaver`、`pixivScanFunctionBody` | `discover/model`、`discover/data/content_rules.dart`、`discover/sources_store.dart`、`saved/data`、`video/*` | 严禁绕过 `decideSave` 门禁或对流媒体三站提供下载保存 |
| `video` | `openOnlineVideo`、`HanimePlayerPage`、`VideoPlayerPage`、`EmbedPlayerPage`、`VideoDownloader`、`HlsPlaylist`、`VideoSaver`、`videoEmbedFor` | `discover/model`、`discover/data/content_rules.dart`、`discover/data/hanime_*.dart`、`discover/sources_store.dart`、`saved/data` | 严禁在 `EmbedPlayerPage` 中解析或保存 YouTube/Bilibili/niconico 媒体流 |
| `settings` | `SettingsPage`、`SafetySettingsPage`、`SourcesSettingsPage` | `discover/*`、`saved/*`、`browser/*`、`shared/*` | 严禁把硬编码密钥或真实 Cookie 写入源码 |
| `shared` | UI 主题控件、玻璃顶栏、浮层面板、大图预览、本地导出、全局代理、媒体请求头 | `discover/model`、`discover/data/content_rules.dart`（仅 `channel_style.dart` 的分级展示/模糊） | 不得依赖具体功能页（`DiscoverPage`、`SavedPage` 等） |

## 5. 本地存储与数据库模型

发现与搜索共用在线图片收藏回执：新增、已有、回收站与恢复状态携带稳定记录 ID。详情和全屏共享忙碌与已收藏状态；内置图源的在线收藏保存链接而非原图字节，列表也不会把原图当成后台缩略图。来源显示名称不用于解析权限、去重或登录。

### 5.1 存储目录分离
- **`ApplicationSupportDirectory`**（配置与状态 JSON）：
  - `source_plugins/` 保存插件索引、版本和启用状态。可回退的规则与已保存的媒体文件分开存储。
  - `sources_prefs.json`：`SourcesStore`（各数据源开关、标签、Pixiv 频道选项、自定义 Booru、关注画师列表、Hanime1 书签编号、X 镜像域名）。新写入的配置不含 Pixiv/X Cookie。
  - `sources_session_revocations.json` 仅在清除会话时记录待撤销的站点标识，防止系统存储恢复后重新加载已退出账号。
  - `video_playback_progress.json` 保存记录开关、作品标识或本地文件哈希的摘要与毫秒位置。该文件不保存网址、标题、标签或登录信息。
  - `custom_blocked_tags.json`：`CustomBlockedTagsStore`（用户个人雷区屏蔽词）
  - `sensitive_blur_prefs.json`：`SensitiveBlurStore`（敏感/NSFW 模糊开关与重口/猎奇过滤偏好）
  - `network_proxy.json`：`NetworkProxyStore`（手动 HTTP 代理主机与端口）
- **`ApplicationDocumentsDirectory`**（核心收藏资产与 SQLite，见 `SavedRepository` / `openSavedRepository`）：
  - `saved.sqlite`：Drift 数据库（`NativeDatabase.createInBackground`）
  - `saved_files/<sha256>`：按内容 SHA-256 命名的原始图片或视频文件（不进系统相册）
  - `saved_files/<sha256>.thumb`：视频封面缩略图字节（可选）
  - `saved_tmp/`：视频流式下载临时目录，与 `saved_files/` 同父目录以便直接 `rename` 移动落盘

`SourcesStore` 串行更新偏好和会话。旧版 JSON 的登录字段迁移至 `SourceSessionVault`，系统记录优先。迁移失败时保留原文件并提示重试，不以明文写入新会话。清除操作还会尝试移除对应站点的 WebView Cookie，失败时显示提示。

`SavedRepository` 在同一应用实例内按存储目录串行处理文件写入和核对。先写临时文件，再移动至目标位置。数据库写入失败时仅回滚本次创建的文件。文件系统与 SQLite 无法组成单个原子事务，异常退出后可调用 `checkStorage()` 核对有效引用、缺失媒体和未关联文件。核对包含回收站，不会自动修复、删除或校验每个文件的内容哈希。

内置图源的在线收藏只写入可复用的作品链接、图片地址和筛选元数据，从收藏库按需联网查看。插件图片收藏会把选中的原图写入 `saved_files/`，不持久化内部句柄或临时查询参数。旧文件、浏览器明确下载与本地导入保持原状。存储核对不会把在线引用算成缺失文件，备份中的可移植在线引用不含媒体载荷。

### 5.2 Drift Schema（`SavedDatabase`, `schemaVersion = 6`）
- 开启外键约束：`PRAGMA foreign_keys = ON`；`onCreate` 与 `onUpgrade` 将 DDL 与 `PRAGMA user_version` 纳入同一事务原子提交。
- **`SavedItems`**：`id`（自增主键）、`sha256`（唯一）、`mediaUrl`（唯一，含回收站条目占位，避免重复下载）、`pageUrl`、`source`（`SourceId.name`）、`authorName`、`kind`（`MediaKind.name`）、`rating`（`ContentRating.name`）、`isR18Confirmed`（v3）、`width`、`height`、`tags`（JSON 字符串数组）、`savedAt`、`deletedAt`（非空表示软删除在回收站）。v4 添加可空的 `isOnlineReference`、`onlineImageUrl`、`onlinePreviewUrl`；v5 添加 `durationSeconds`、`pageCount`；v6 为 `collection_items(item_id)`、`saved_items(deleted_at, saved_at DESC, id DESC)`、`saved_items(page_url)` 建立索引。
- **`Collections`**：`id`、`name`（非空且唯一）、`createdAt`。
- **`CollectionItems`**：`collectionId`（外键级联删除）、`itemId`（外键级联删除）、`addedAt`，联合主键 `{collectionId, itemId}`。

## 6. 跨平台原生桥接

| 通道名 | 方法 | Android（`MainActivity.kt`） | iOS（`AppDelegate.swift`） | Windows / 桌面端 |
| --- | --- | --- | --- | --- |
| `hako/source_sessions` | `read` / `write` | Android Keystore 保护 AES-GCM 密钥，密文存入 `noBackupFilesDir` | Keychain，仅设备解锁且限本机 | Windows 使用当前用户 DPAPI，其他未实现平台显示存储不可用 |
| `hako/local_media_export` | `saveToGallery` | Android 10+ 写 `MediaStore`（`Pictures/Hako`、`Movies/Hako`）；低版本写公共目录并触发 `MediaScannerConnection` | 请求 `PHPhotoLibrary.requestAuthorization(for: .addOnly)` 后通过 `PHAssetChangeRequest` 写入相册 | 未注册通道；Dart 层 `LocalMediaExporter` 自动回退复制到系统下载目录（`getDownloadsDirectory()` / `HOME` / `USERPROFILE`） |
| `hako/network_proxy` | `getProxy` | 优先读取 `ConnectivityManager.defaultProxy`，回退 `http.proxyHost` / `http.proxyPort` | 读取 `CFNetworkCopySystemProxySettings()` 的 HTTP 代理开关与端口 | 未注册通道；捕获 `MissingPluginException` 返回 `null`，依靠手动代理或直连 |
| `hako/backup_document` | `export` / `import` / `exportDiagnosticLog` | 使用 Storage Access Framework 选择文档：`export` / `import` 仅传应用私有 `saved_tmp/backup-picker-*/Hako.hakobak` 路径流式拷贝；`exportDiagnosticLog` 直接将 UTF-8 `ByteArray`（上限 256 KiB）写入所选文本文档 | 未注册（当前仅 Android 提供文件选择器入口） | 未注册（当前仅 Android 提供文件选择器入口） |
| `hako/device_auth` | `isAvailable` / `authenticate` | 通过 `KeyguardManager.isDeviceSecure` 与 `KeyguardManager.createConfirmDeviceCredentialIntent` 调起系统设备凭据确认界面（不存明文 PIN） | 未注册（仅走应用内 PIN 验证） | 未注册（仅走应用内 PIN 验证） |
| `hako/x_public_links` | `open` | 校验白名单正则（仅允许 `https://x.com/` 公开主页、`/media` 或列表页）后通过 `ACTION_VIEW` + `CATEGORY_BROWSABLE` 打开外部浏览器 | 相同正则校验后通过 `UIApplication.shared.open` 打开 | 未注册 |
| `hako/player_controls` | `getBrightness` / `setBrightness` / `resetBrightness` / `getVolume` / `setVolume` | 读写 `window.attributes.screenBrightness`（退出恢复 `BRIGHTNESS_OVERRIDE_NONE`）及 `AudioManager.STREAM_MUSIC`（无系统音量弹窗） | 读写 `UIScreen.main.brightness`（退出恢复进入前亮度）；音量返回未实现由 Dart 层回退至 `player.setVolume` | 未注册；亮度静默忽略，音量回退至 `player.setVolume` |

### 平台差异关键约束
1. **iOS 26+ 液态玻璃边界**：`PlatformVersion.isIOS26OrLater` 是唯一合法判断入口；禁用 `shouldUseNativeGlass`（它在 macOS 26+ 上也为 `true`，会导致在 macOS 上跑 `flutter test` 时误挂载原生平台视图）。
2. **Headless WebView 通道边界**：`PixivWebViewSession` 仅在非 `FLUTTER_TEST` 环境且为 Android / iOS / macOS / Windows 时启用；测试环境与不支持平台自动回退到 `http.Client`。
3. **测试隔离钩子**：
   - 浏览器测试通过 `FakeInAppWebViewPlatform` 替换原生 WebView；
   - 本地导出测试通过 `LocalMediaExporter.override` 或构造回调隔离原生相册；
   - 页面级测试通过 `repository`、`onPlayVideo`、`onSaveImage`、`onExportToLocal`、`onlineSourcesBuilder` 等注入点避免触及真机原生后端。

### Android 本地备份 v1

设置使用 Storage Access Framework 创建／打开文档，经 `hako/backup_document`
流式传输到应用私有暂存区。格式 `.hakobak` 为 `HAKOBK01` 标记、4 字节大端
清单长度、32 字节清单 SHA-256、UTF-8 JSON，以及按清单顺序拼接的原文件。
格式没有 ZIP 条目路径，文件名只从验证过的 SHA-256 生成；总大小不超过 2 GiB，
清单上限 16 MiB。为校验和取消操作，导入峰值暂存可能接近备份文件的两倍。
文件未加密；只应导入自己的备份，哈希校验不验证文件创建者。

收藏数据按文件哈希／可安全保留的网址去重，重名收藏夹合并，回收站不导出或复活。
导入前校验清单与每个原件，点击确认后在同一 Drift 事务中插入条目及归类；
发生错误时回滚新记录及本次新写文件。部分来源的私人／带查询／签名链接均舍弃；
不复制原数据库、缩略图、缓存、会话、Cookie、代理或中继配置，也不备份播放历史。
Hanime 在线书签只保留数字作品 ID，不导出视频流或自动开启来源。安全选项只增不减，
Hanime 画质仅在设备尚无选择时补入。偏好各自单独持久化；单项写入失败可重复合并，
不会覆盖现有数据。当前 iOS 和 Windows 未提供文件入口。

### X 免费入口的权限边界

公开帖信息请求独立于 BrowserPage 会话；系统导航通道 `hako/x_public_links` 只接收规范的 X 作者、作者媒体和列表链接，不打开其他域名，也不读取账号、浏览器私有状态或书签。X1/X2 的单帖扫描和书签实验不是这些入口的依赖。
