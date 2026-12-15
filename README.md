# Hako

Hako 是一个开源、**本地优先（Local-First）**、**不含任何分享功能**的二次元图片与视频浏览 / 收藏客户端，目标平台为 **Android、iOS 与 Windows**。你可以在多个来源浏览作品、按标签搜索、整理收藏夹，并把允许下载的媒体保存到本地；收藏库、偏好与浏览记录保存在设备上。

- 当前公开源码版本：`0.4.0-beta.1+3`
- 许可证：[GPL-3.0-only](LICENSE)
- 发布状态：**首次仅发布源码**。本快照不包含安装包；Android / iOS / Windows 原生构建、设备验收与原生媒体栈分发许可清单**待后续独立验证**。

> **「收藏图片」只保存在线引用。** 要保留一份离线原图，请点「下载原图」。原站失效后，只有在线引用的作品可能无法打开。

[首次使用](#首次使用) · [无需账号体验](#无需账号体验) · [来源与榜单](#来源与榜单) · [收藏与备份](#收藏与备份) · [隐私与内容保护](#隐私与内容保护) · [开发与测试](#开发与测试) · [Android 打包](#android-打包) · [项目文档](#项目文档)

## 首次使用

1. 打开 **设置 → 发现页订阅源**，启用所需来源并保存。新安装默认关闭外部订阅源，发现页可能为空。使用 Pixiv 时，先到 **设置 → 内置网页抓图 / 登录** 完成登录（无需账号也可使用免登录 Booru、Bluesky 与 X 公开帖预览等能力）。
2. 在 **发现** 顶部选择来源和媒体类型。向下浏览时筛选条收起，往回轻滑即可重新显示。标签框右侧可筛画幅、调整已加载作品的排序。双击顶栏回到顶部，不会触发刷新。
3. 想跨来源找作品，进入 **搜索 → 在线搜索**。只找自己收过的作品，切换到 **搜索 → 收藏库**。两个模式分别记录最近搜索，无痕模式下不读取或写入搜索历史。
4. 打开图片详情，点 **收藏图片**。需要归类时，直接点最近使用的收藏夹，或点 **已收藏 · 收藏夹** 选择其他收藏夹。也可以先收藏，稍后到 **收藏库 → 未分类** 批量整理。

设置页右上角可切换跟随系统、浅色和深色。iOS 26 及以上使用原生液态玻璃导航，其他平台使用频道样式的胶囊顶栏。

## 无需账号体验

不想连接任何第三方站点或使用真实账号时，可以直接运行离线的 Component Lab：

```sh
flutter pub get --enforce-lockfile
flutter run --debug -t lib/dev/component_lab/main.dart
```

Component Lab 只使用合成示例检查主题、宽度、字体缩放、媒体状态、来源选择和设置组件，不读取账号、真实收藏或线上素材，也不加入生产导航。也可以运行组件回归测试：

```sh
flutter test --no-pub test/dev/component_lab_test.dart
```

## 来源与榜单

| 来源 | 可以做什么 | 使用边界 |
| --- | --- | --- |
| Pixiv | 关注动态、热门推荐、榜单、标签检索、单画师作品。多图作品在列表合为一张卡，全屏时按原序翻页 | 需用户自行在本机内置浏览器登录并同步会话；不内置任何账号或 Cookie |
| Danbooru | 最新作品、标签搜索、站内排序、热门日榜 / 周榜 / 月榜，支持图片和部分视频变体 | 免登录公开接口；搜索排序与发现页热门榜是两个入口。精选榜未开放 |
| Yande.re、Konachan.net、Sakugabooru | 最新、近 24 小时热门、日榜 / 周榜 / 月榜 | 免登录公开接口；热门榜按站方固定列表展示，无第二页 |
| 自定义 Booru | 支持 Moebooru、Danbooru、Gelbooru 三种协议，提供 Yande.re、Konachan、Safebooru 预设 | 可用能力取决于协议和实际返回；请只添加你信任的站点 |
| Bluesky、DeviantArt | 浏览配置的画师或来源 | Bluesky 每位画师只取第一页；DeviantArt 需要构建时通过 `--dart-define` 注入自己的 API 凭据 |
| X | 内置浏览器可匿名预览公开单帖的作者和原帖地址；移动端可交给系统打开公开作者、媒体页或列表。X 画师动态使用本机登录态或用户自行配置的 RSSHub / Nitter 镜像 | 公开帖预览只请求 X 官方公开嵌入服务，不发送登录态；镜像请求不携带 Hako 保存的 X 会话 Cookie；不提供整帖多图入库或私人书签同步 |
| Hanime1 | 实验性目录、分类、榜单、在线书签和继续观看 | **默认关闭**；仅限达到所在地成人年龄的用户；仅在线观看，不提供保存；播放前重新复核作品资格 |

### 发现与搜索的区别

- **发现** 在当前频道筛选。Booru 热门榜只在明确选择后加载，不混入默认最新流。单选有序榜单时保留站方顺序，标签只筛榜内结果，退出后恢复原本地排序。
- **在线搜索** 按已启用来源的能力检索。可选择来源、切换推荐标签，或在搜索框右侧打开筛选面板。一个来源加载失败时可以单独重试。跨频道重复作品合并已知标签，并采用更严格的分级。
- **收藏库搜索** 支持自由文本、来源、收藏夹、画幅、媒体类型和分级。用 `#landscape` 包含标签，用 `-#night` 排除标签，带空格的标签写成 `#"blue sky"`。

Booru 卡片优先显示画师或社团署名。没有真实头像时不显示首字母圆圈。可识别的原帖链接放在详情的「原出处」，不作为作品标题。

### 内置浏览器与播放

- **扫描媒体** 在 Pixiv 首页先选作品，再选择要下载的图片。普通网页必须能读到标签并通过内容检查。**网页操作 → 已加载媒体** 只显示当前页面已加载的资源记录，不能从这里直接保存。
- **网页操作 → X 链接** 可预览当前公开帖或粘贴单帖链接，媒体仍在原帖查看。X 画师订阅单独使用本机会话或用户配置的镜像，与公开帖预览分开。
- **视频播放** 支持 MP4、WebM 和 HLS。原生播放器可调倍速，具有稳定作品编号的在线视频与本地收藏可续播，也可关闭进度记录。YouTube、Bilibili、niconico 及其短链只使用官方嵌入播放器，不提取、下载或保存媒体。
- **Hanime1** 启用并保存后，在发现页切到「含 NSFW」并选择该来源。可管理常用筛选和分类组合。在线书签只存作品编号，播放前重新检查作品资格。目录、画质与原站播放限制见[数据源说明](docs/SOURCES.md)。

使用任何第三方来源前，请自行确认所在地法律与目标站点的使用条款；本项目与上述站点没有关联或授权关系，详见 [DISCLAIMER.md](DISCLAIMER.md)。

## 收藏与备份

| 操作 | 保存内容与位置 |
| --- | --- |
| 发现或在线搜索 → 收藏图片 | 在 Hako 收藏库保存在线引用和检索信息，不下载原图。再次收藏已有作品可直接管理归属 |
| 下载原图、保存到相册或导出到本地 | 单独写出媒体文件。移动端使用系统相册，桌面端使用下载目录 |
| 内置浏览器 → 扫描媒体 → 下载所选 | 通过检查后下载所选媒体并加入 Hako 收藏库。已有本地原文件仍保留 |
| 收藏库 → 下载管理 | 查看排队、下载中和失败的任务，调整并发或重试 |
| 设置 → 本地收藏库 | 只读检查本地文件、缩略图、缺失引用、未关联文件和占用。不会删除文件 |

收藏库顶部集中放置「收藏夹」「浏览历史」「下载管理」。长按卡片进入多选，批量加入收藏夹会保留原有归属。收藏夹达到 7 个时，选择器显示搜索框。回收站位于收藏库右上角，恢复作品会保留原收藏夹关系。

### Android 本地备份

在 **设置 → 本地备份** 点「导出」或「导入」，使用系统文件选择器读写 `.hakobak`。备份上限为 2 GiB，**文件未加密**。请保存在受保护的位置，只导入自己信任的备份。

- 包含可用的本地原文件、收藏夹、可移植的在线引用、Hanime1 在线书签编号、部分安全设置与画质偏好。
- 不包含登录凭据、私人链接、回收站、缩略图、缓存或播放历史。在线引用不会在备份时变成离线文件。
- 导入会先校验并显示预览。遇到冲突可选择「跳过已有」或「更新已有元数据」。后者会更新标签、作者和分级，保留文件与收藏夹关系。两种方式都不会自动恢复回收站作品。

iOS 和 Windows 暂未接入备份文件选择入口。格式与合并规则见[架构文档](docs/ARCHITECTURE.md)。

## 隐私与内容保护

- Hako 没有自建服务器、账号系统、遥测或分享功能；收藏库、偏好、缓存与浏览记录保存在设备本地。在线来源与内置浏览器会直接连接你启用的第三方站点，详见 [PRIVACY.md](PRIVACY.md)。
- 发现、搜索和收藏库默认隐藏成人内容，敏感缩略图默认模糊。顶栏眼睛按钮可切换「隐藏 NSFW」「含 NSFW」「仅 NSFW」。**未成年人和真人相关标签永久屏蔽**，在列表与保存时均执行，不提供关闭开关。
- **设置 → 分级与安全规则** 可配置个人屏蔽词和额外的内容过滤。**隐私与安全** 分组还提供多任务预览遮罩、应用锁与自动锁定。
- **设置 → 发现页订阅源** 可分别清除 Pixiv 和 X 的本机会话。旧版登录信息迁移或清除失败时，设备可能仍保留旧数据，请解锁设备后重试。
- **设置 → 收藏与备份 → 浏览器与缓存** 可分别清理网页缓存、网站存储、Cookie 与浏览历史。清缓存会保留登录状态，清除 Cookie 则会同步退出 Hako 保存的 Pixiv 和 X 登录。
- **设置 → 网络代理** 可配置手动 HTTP 代理，优先于系统代理。**设置 → 订阅源日志** 可筛选和选择记录，Android 支持通过系统文件选择器导出脱敏 TXT；日志不包含网址、搜索词、Cookie 或原始响应。

## 开发与测试

项目使用 Flutter / Dart、`material_ui`、`cupertino_native_better`、Drift（SQLite，Schema 4）、`flutter_inappwebview` 与 `media_kit`。媒体依赖固定到 Git 提交，原因见 [pubspec.yaml](pubspec.yaml)。CI 使用 Flutter 3.50.1，建议本地复用同一版本。

Android 工程使用 Java 17 和 compileSdk 37。iOS 构建需要 macOS 与 Xcode。Windows 构建需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载。完整要求见[构建说明](docs/BUILD.md)。

```sh
flutter pub get --enforce-lockfile
flutter devices
flutter run
```

使用 DeviantArt 时，仅用 `--dart-define` 注入你自己的 `DEVIANTART_CLIENT_ID` 和 `DEVIANTART_CLIENT_SECRET`。**不要把凭据、Cookie 或私有地址写入源码、日志或仓库。**

### 提交前检查

```sh
flutter analyze --no-pub --fatal-infos
flutter test --no-pub
git diff --check
make -n apk
```

也可用 `make check` 运行以上检查。`make -n apk` 仅预览命令，不生成安装包。修改 [saved_database.dart](lib/features/saved/data/saved_database.dart) 后运行 `dart run build_runner build` 并核对生成文件及迁移逻辑。

本地可启用提交前密钥扫描钩子：`git config core.hooksPath .githooks`。自动化工作流与发布边界见 [docs/AUTOMATION.md](docs/AUTOMATION.md)：外部 Fork PR 使用普通 `pull_request` 只读检查（`contents: read`，不引用 Secrets）；普通源码 `v*` 标签只触发只读 CI，不会构建或发布安装包；`android-v*` 标签只执行构建与签名校验、不上传产物或创建 Release；Android 正式发布仅支持 `workflow_dispatch` 并受 `android-release` 环境保护审批。

- [Component Lab](lib/dev/component_lab/main.dart) 使用离线样例检查主题、宽度、字体缩放和媒体状态。运行 `flutter run --debug -t lib/dev/component_lab/main.dart` 预览，或运行 `flutter test --no-pub test/dev/component_lab_test.dart` 做组件回归。
- [设备集成测试](integration_test/) 覆盖液态玻璃、网页扫描、播放和保存。需要在对应设备上单独运行，例如 `flutter test integration_test/liquid_glass_shell_test.dart -d "$IOS_DEVICE_ID"`。常规测试不替代原生验收。
- `flutter test tool/hanime_live_smoke_test.dart` 会实际请求公开目录和详情，不验证设备解码和原站播放。

本源码快照不附带构建产物，也不在文档中宣称未执行的构建或真机验收已通过；请在干净环境按上述命令验证，并将自动化、实站与设备结果分开记录。

## Android 打包

| 命令 | 用途 |
| --- | --- |
| `make apk` | 默认 Release 构建，输出并校验 arm64-v8a、armeabi-v7a、x86_64 三个独立 APK |
| `make apk-preview` | 使用 preview 渠道，沿用相同的分架构构建和校验 |
| `make apk-universal` | 仅在明确需要时生成包含三种架构的通用单包 |
| `make release-check` | 检查版本格式、更新日志和项目测试，预览分包命令，不实际发包 |

产物位于 `build/app/outputs/flutter-apk/`。打包命令会清理该目录中的旧 APK 和对应校验文件，需保留的历史产物请提前归档。

**覆盖安装前请检查包名、签名和版本号。** 分架构包的 versionCode 含 ABI 偏移（`armeabi-v7a +1000`、`arm64-v8a +2000`、`x86_64 +4000`）。仓库默认构建号见 `pubspec.yaml`；从分架构包换装通用包可能触发降级限制。请先备份并核对签名，不要通过卸载或清数据解决版本冲突。

项目已支持可选正式签名。未提供配置时沿用本机调试证书，配置不完整时构建会中止。渠道选择与签名配置相互独立，详见[发布手册](docs/RELEASE.md)与[自动化说明](docs/AUTOMATION.md)。**当前仅发布源码，原生分发待验证**：在完成实际二进制许可清单、第三方声明与设备验收前，不提供安装包。

## 版本与验证状态

- 当前公开源码版本为 `0.4.0-beta.1+3`，首次发布只包含源码。
- 公开版本从 `0.4.0-beta.1+3` 开始，不复用旧预览构建号与旧安装包。
- 自动化测试、静态检查和托管 CI 的结果以仓库实际配置与运行记录为准；真实站点、原生播放器、WebView、相册与备份系统选择器等仍需在对应平台单独验收。
- **原生分发待验证**：Android、iOS、Windows 的构建、签名、升级与原生媒体栈许可义务尚未随本快照完成验证；Android APK 原生库许可另见 [NATIVE_APK_LICENSES.md](NATIVE_APK_LICENSES.md)。
- **素材与 AI 辅助**：应用图标为维护者提供的 Gemini 生成图标（AI 辅助），部分项目内容由 AI 辅助生成；卡片来源标识由可编辑单色 SVG [assets/images/source_emblem.svg](assets/images/source_emblem.svg) 与原生 Flutter 绘制共享同一几何设计。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 项目文档

[架构与模块边界](docs/ARCHITECTURE.md) · [设计系统](docs/DESIGN_SYSTEM.md) · [来源与内容规则](docs/SOURCES.md) · [浏览器与缓存](docs/BROWSER_STORAGE.md) · [构建说明](docs/BUILD.md) · [发布手册](docs/RELEASE.md) · [功能路线图](docs/ROADMAP.md)

[隐私说明](PRIVACY.md) · [安全策略](SECURITY.md) · [贡献指南](CONTRIBUTING.md) · [免责声明](DISCLAIMER.md) · [第三方与素材说明](THIRD_PARTY_NOTICES.md) · [原生 APK 许可清单](NATIVE_APK_LICENSES.md) · [自动化与发布安全](docs/AUTOMATION.md) · [作者与署名](AUTHORS.md) · [开发协作规范](AGENTS.md) · [更新日志](CHANGELOG.md)

## 许可

本项目以 **GNU General Public License v3.0 only（GPL-3.0-only）** 发布，完整条款见 [LICENSE](LICENSE)。

Copyright (C) 2026 sirimihiers

本项目不提供任何明示或暗示担保，包括适销性或特定用途适用性。第三方依赖与素材的许可信息见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。本仓库包含或允许访问成人向内容相关功能，使用者须自行确认已达到所在地法定成人年龄，并遵守当地法律及第三方站点条款。
