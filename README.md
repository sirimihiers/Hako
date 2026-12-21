<p align="center">
  <img src="docs/images/banner.svg" width="100%" alt="Hako · 白发龙娘在星空下展示两张山景插画">
</p>

<p align="center"><strong>跨站找图，把喜欢的作品收进 Hako。</strong></p>
<p align="center">本地优先的二次元插画与视频客户端。无需注册 Hako 账号，收藏留在本机。</p>

<p align="center">
  <a href="https://github.com/sirimihiers/Hako/releases/tag/v0.4.0-beta.1"><img src="https://img.shields.io/badge/Preview-v0.4.0--beta.1-108579" alt="下载 v0.4.0-beta.1 预览版"></a>
  <a href="#下载"><img src="https://img.shields.io/badge/Android-7%2B-147568" alt="Android 7.0+"></a>
  <a href="#下载"><img src="https://img.shields.io/badge/iOS-15%2B-465875" alt="iOS 15.0+"></a>
</p>

<p align="center">
  <a href="#下载">下载</a> · <a href="#快速上手">快速上手</a> · <a href="#来源与榜单">数据源</a> · <a href="#常见问题">常见问题</a> · <a href="#反馈">反馈</a>
</p>

> **18+** 仅限成年人使用。第三方来源的成人内容默认隐藏。[使用须知](DISCLAIMER.md)

## 下载

[**v0.4.0-beta.1 预览版**](https://github.com/sirimihiers/Hako/releases/tag/v0.4.0-beta.1) · [SHA-256 校验值](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/SHA256SUMS.txt)

| 设备 | 安装包 |
| --- | --- |
| 大多数 Android 手机 | **[ARM64 APK](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/app-arm64-v8a-release.apk)** |
| 32 位 ARM 设备 | [ARMv7 APK](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/app-armeabi-v7a-release.apk) |
| x86_64 设备或模拟器 | [x86_64 APK](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/app-x86_64-release.apk) |
| iPhone / iPad 真机 | **[未签名 IPA](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-0.4.0-beta.1-ios-arm64-unsigned.ipa)** |

- **Android 7.0+**　APK 使用正式签名，不能直接覆盖旧的调试签名版。旧版用户请先[备份](#android-本地备份)，确认可恢复前不要卸载或清除数据。
- **iOS / iPadOS 15+**　需用自己的证书为应用及全部内嵌框架重新签名后安装。系统显示版本为 `0.4.0 (3)`。
- **Windows**　暂未发布安装包，可按[构建说明](docs/BUILD.md)从源码构建。

发布时已核对安装包签名状态和文件完整性，尚未在真机上验证安装、启动或升级。

下文介绍预览版的用法。作者页、翻译和视频下载见[主分支的新功能](#主分支的新功能)。

## 快速上手

### 首次使用

1. 打开 **设置 → 发现页订阅源**，启用 **Danbooru** 并保存。这个来源无需登录。
2. 回到 **发现** 浏览最新作品，或在 **搜索 → 在线搜索** 输入 `landscape`。想看热门作品，可在发现页选择日榜、周榜或月榜。
3. 打开作品详情，点 **收藏图片**，选择收藏夹。想离线查看时，另点 **下载原图**。

### 发现与搜索的区别

- **发现** 在当前频道内筛选。单独选择榜单时保留站方排名，标签只筛选榜内结果。
- **在线搜索** 会查询已启用且支持搜索的来源。可以限定站点，一个来源失败时可以单独重试。
- **收藏库搜索** 只查本机收藏。例如 `#landscape -#night` 会找出带风景标签、不带夜景标签的作品。标签含空格时写成 `#"blue sky"`。

## 来源与榜单

| 来源 | 主要功能与限制 |
| --- | --- |
| Pixiv | 在内置浏览器登录后，可看关注动态、推荐、榜单和画师作品，支持标签搜索与多图翻页。 |
| Danbooru | 最新作品、标签搜索、站内排序和热门日榜、周榜、月榜。 |
| Yande.re、Konachan.net、Sakugabooru | 最新作品、近 24 小时热门与日、周、月榜。热门榜仅展示原站提供的固定列表。 |
| 自定义 Booru | 支持 Moebooru、Danbooru 和 Gelbooru 协议。请只添加可信站点。 |
| Bluesky、DeviantArt | 浏览配置的画师或来源。Bluesky 聚合动态只取每位画师的第一页，DeviantArt 需自行构建并注入凭据。 |
| X | 可匿名预览公开单帖的作者和原帖链接。画师动态另用本机会话或自行配置的镜像，镜像请求不携带 X 会话。 |
| Hanime1 | 实验性来源，默认关闭。支持目录、分类、榜单、在线书签与继续观看，仅限成年人在线观看，不能保存。 |

### 内置浏览器与播放

内置浏览器支持登录和扫描媒体。普通网页必须提供作品标签并通过内容检查才能保存。「已加载媒体」只显示资源记录，不能直接保存。

原生播放器支持 MP4、WebM 和 HLS，可调倍速，部分视频支持续播。YouTube、Bilibili、niconico 及其短链只使用官方嵌入播放器，不提取、下载或保存媒体。详见[数据源说明](docs/SOURCES.md)。

## 收藏与备份

**预览版的图片收藏保存在线引用。** 原站删除作品后，收藏夹中的链接可能失效。要保留离线副本，请在来源允许时下载原图。下载进度、并发数和失败重试都在 **收藏库 → 下载管理**。

长按卡片可批量整理，加入新收藏夹时会保留原有归属。从回收站恢复作品时，也会恢复原来的收藏夹关系。

### Android 本地备份

在 **设置 → 本地备份** 导入或导出 `.hakobak` 文件。备份上限为 2 GiB，**文件未加密**，请妥善保管，只导入可信文件。

备份包含已有的本地原文件、收藏夹、可迁移的在线引用和部分偏好，不含登录凭据、私人链接、缓存、回收站或播放历史。导出不会把在线引用自动下载为原图。iOS 和 Windows 暂无备份导入导出入口。

## 隐私与内容保护

Hako 没有自建服务器、遥测或分享功能。启用在线来源后，设备会直接连接对应的第三方站点。详见[隐私说明](PRIVACY.md)。

- 发现、搜索和收藏库默认隐藏成人内容，敏感缩略图默认模糊。**未成年人和真人相关标签永久屏蔽**，列表与下载保存时均会检查。
- 在 **设置 → 隐私与安全** 中可启用应用锁、自动锁定和多任务预览遮罩。无痕模式不写入浏览历史、搜索记录和播放进度。
- Pixiv 和 X 会话仅保存在本机。清理网页缓存会保留登录状态，清除 Cookie 则会同步退出这两个来源。详见[浏览器与缓存](docs/BROWSER_STORAGE.md)。

## 常见问题

**为什么刚安装时发现页是空的？**<br>
外部订阅源默认关闭。请在设置里至少启用一个来源并保存。使用 Pixiv 时，还要通过内置浏览器完成登录。

**为什么只有一个来源加载失败？**<br>
先单独重试该来源，再检查登录状态和网络代理。可在 **设置 → 订阅源日志** 查看错误类型，Android 支持导出脱敏日志。

**可以安装第三方插件吗？**<br>
预览版可以添加兼容的自定义 Booru 站点。[当前源码](#本地来源插件未发布)还支持手动导入来源文件。在线插件仓库和自动更新尚未开放。

## 主分支的新功能

以下功能已合入 `main`，尚未包含在上方的 `v0.4.0-beta.1` 安装包中。

- **首次设置**　首次启动时可设置成人内容隐藏和敏感缩略图模糊，两项保护默认开启。
- **浏览作者作品**　在 Pixiv 或 Bluesky 作品详情中，点带箭头的作者名或头像，继续翻看这位作者的作品。「本地标记」只保存在本机，不会改变你在原站的关注状态。
- **按需翻译**　翻译默认关闭。你可以在 **设置 → 作品显示与翻译** 配置自己的 LibreTranslate 兼容 HTTPS 服务。只有点击翻译时，Hako 才会向它发送选中的原文。点标签搜索仍用原词。
- **视频播放与下载**　播放器会提示能识别的失败原因。Danbooru 作品页明确提供下载且视频通过内容检查时，详情页会显示下载按钮。有多种画质时可自行选择。进度见 **收藏库 → 下载管理**。Hanime1 仍仅支持在线观看。

Google Drive 和夸克网盘同步尚未接入。需要迁移收藏时，请使用 [Android 本地备份](#android-本地备份)。后续计划见[路线图](docs/ROADMAP.md)。

## 本地来源插件（未发布）

使用当前源码构建时，打开 **设置 → 发现页订阅源 → 来源插件**，导入可信的 `.hakosource` 文件，或输入公开 Booru 站点地址进行探测。确认后可启停、更新、回退或卸载插件。

- **图片**　插件作品通过内容检查后，点「收藏图片」会把所选原图保存到 Hako。内置图源仍默认收藏在线引用。
- **视频**　仅当站点明确提供同一文件的下载链接并通过校验时，才可将 MP4 或 WebM 加入下载管理。停用插件后，已保存的本地文件仍可使用。

## 开发与测试

建议使用与 [CI](.github/workflows/ci.yml) 一致的 Flutter 3.50.1。Android 需要 Java 17 和 compileSdk 37，iOS 需要 macOS 与 Xcode。依赖版本见 [pubspec.yaml](pubspec.yaml)。

```sh
flutter pub get --enforce-lockfile
flutter devices
flutter run
```

DeviantArt 只通过 `--dart-define` 注入自己的 `DEVIANTART_CLIENT_ID` 和 `DEVIANTART_CLIENT_SECRET`。请勿将凭据、Cookie 或私有地址写入源码、日志或仓库。

### 网站适配

在 [Source Kit](sources/README.md) 中选择模板或已有站点，运行 `dart run tool/source_kit.dart test sources/` 离线回放全部样本。Iwara 和 ExHentai 目前仅有元数据解析样例，尚未接入应用。接入步骤见[数据源规范](docs/SOURCES.md#5-新增数据源接入-checklist)。

### 无需账号体验

要离线预览组件，可运行 `flutter run --debug -t lib/dev/component_lab/main.dart`。[Component Lab](lib/dev/component_lab/main.dart) 仅使用合成数据，不访问真实收藏或账号。

### 提交前检查

```sh
flutter analyze --no-pub --fatal-infos
flutter test --no-pub
git diff --check
make -n apk
```

也可运行 `make check`。执行 `git config core.hooksPath .githooks` 可启用本地密钥扫描。修改 [Drift 数据库](lib/features/saved/data/saved_database.dart) 后需运行 `dart run build_runner build` 并核对迁移。原生能力另需[设备集成测试](integration_test/)。

### Android 打包

`make apk` 默认生成并校验三个分架构 Release APK。`make apk-preview` 使用预览渠道。仅明确需要通用包时才用 `make apk-universal`。打包会清理输出目录中的旧 APK，请提前归档。

### 版本与验证状态

预览版 `v0.4.0-beta.1` 的源码版本为 `0.4.0-beta.1+3`，对应[发布提交](https://github.com/sirimihiers/Hako/commit/2b1c76c75c8eff478eff1c3b8cb4523ac1bd7782)。发布时的[主分支 CI](https://github.com/sirimihiers/Hako/actions/runs/49499143042) 与[标签 CI](https://github.com/sirimihiers/Hako/actions/runs/49502012851) 均已通过。安装包在本地构建，设备和真实站点的验证范围见[发布说明](https://github.com/sirimihiers/Hako/releases/tag/v0.4.0-beta.1)。

## 反馈

请到 [Issues](https://github.com/sirimihiers/Hako/issues) 反馈使用问题。提交前请移除账号、Cookie、私有链接和未脱敏截图。安全问题请按[安全策略](SECURITY.md)私下报告。参与开发请先读[贡献指南](CONTRIBUTING.md)和[工程规范](AGENTS.md)。

## 项目文档

[架构](docs/ARCHITECTURE.md) · [设计系统](docs/DESIGN_SYSTEM.md) · [构建](docs/BUILD.md) · [发布](docs/RELEASE.md) · [自动化](docs/AUTOMATION.md) · [更新日志](CHANGELOG.md)

## 许可

Hako 源码按 [GPL-3.0-only](LICENSE) 发布。第三方组件各自保留原许可，详见[第三方声明](THIRD_PARTY_NOTICES.md)与[原生库核查清单](NATIVE_APK_LICENSES.md)。横幅由 OpenAI 图像生成工具绘制，灵感来自 ZipZipPipe 的 [GPT 白龙娘](https://genderswapai.com/zh-TW/ai-gijinka/gpt) 社区形象。Hako 与 OpenAI 无官方关联。应用图标由维护者提供，使用 Gemini 生成。

- Android · [原生许可](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-Android-0.4.0-beta.1-licenses.zip) · [第三方源码](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-Android-0.4.0-beta.1-ThirdParty-Sources.tar.gz)
- iOS · [原生许可](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-0.4.0-beta.1-ios-native-licenses.tar.gz) · [第三方源码](https://github.com/sirimihiers/Hako/releases/download/v0.4.0-beta.1/Hako-0.4.0-beta.1-ios-native-sources.tar.gz)

Copyright © 2026 sirimihiers
